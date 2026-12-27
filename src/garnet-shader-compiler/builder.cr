module Garnet::ShaderCompiler
  # Builds every program in a `Config`.
  class Builder
    MANIFEST_SCHEMA = 1

    # The backend families a program compiles for, with the macro each defines.
    FAMILIES = {vulkan: "GARNET_VULKAN", metal: "GARNET_METAL", gl: "GARNET_GL"}

    # Files written by the last `#build`.
    getter written = [] of String
    # Files removed by the last `#build`.
    getter removed = [] of String

    def initialize(@config : Config, @compiler : Slang::Compiler, @output : IO = STDOUT, @report : InstructionReport? = nil)
    end

    # Builds all programs and returns the paths that changed. With *check*,
    # nothing is written: the result lists the paths that are out of date.
    def build(check : Bool = false) : Array(String)
      @written.clear
      @removed.clear
      @config.programs.flat_map { |program| program(program, check) }
    end

    private def program(file : String, check : Bool) : Array(String)
      name = File.basename(file, ".slang")
      Codegen.constant(name) # fail early on names that make no Crystal constant
      source_path = @config.source(file)
      raise Error.new("#{file}: no such file in #{@config.dir}") unless File.file?(source_path)
      source = File.read(source_path)
      programs = FAMILIES.map do |family, macro_name|
        # Define every family macro, so `#if GARNET_VULKAN` is never undefined.
        macros = FAMILIES.values.to_h { |defined| {defined, defined == macro_name ? "1" : "0"} }
        {family, @compiler.program(source_path, source: source, search_paths: @config.search_paths, macros: macros)}
      end.to_h
      begin
        artifacts(file, name, programs, check)
      ensure
        programs.each_value(&.close)
      end
    end

    private def artifacts(file : String, name : String, programs : Hash(Symbol, Slang::Program), check : Bool) : Array(String)
      reflection = Reflection.parse(programs[:vulkan].reflection, file)
      programs.each_value do |program|
        warnings = Builder.warnings(program.warnings, reflection)
        @output.puts "#{file}: #{warnings}" unless warnings.empty?
      end
      entries = programs[:vulkan].entry_points.map { |point| Entry.new(point.name, point.stage) }
      raise Error.new("#{file}: no [shader(...)] entry points") if entries.empty?
      programs.each do |family, program|
        unless program.entry_points.map(&.name) == entries.map(&.name)
          raise Error.new("#{file}: entry points differ under #{FAMILIES[family]}; keep entry points outside backend branches")
        end
      end
      generated = @config.generated_dir(file)
      # Forward slashes on every platform, so the generated module is identical everywhere.
      relative = ::Path[generated].relative_to(@config.crystal_dir).to_posix.to_s
      files = {} of String => Bytes
      paths = {} of String => Hash(String, String)
      functions = {} of String => String
      gl_blocks = {} of String => String
      varyings = HLSL.varyings(programs[:metal].reflection, file)
      entries.each do |entry|
        translate(file, entry, programs, reflection, varyings[entry.name]? || [] of HLSL::Varying, files, functions, gl_blocks)
        paths[entry.name] = {
          "spirv" => "#{relative}/#{entry.name}.spv", "metal" => "#{relative}/#{entry.name}.metal",
          "metal_ios" => "#{relative}/#{entry.name}.ios.metal", "glsl" => "#{relative}/#{entry.name}.glsl",
          "essl" => "#{relative}/#{entry.name}.essl", "hlsl" => "#{relative}/#{entry.name}.hlsl",
        }
      end
      files["#{name}.json"] = manifest(name, file, entries, reflection, gl_blocks).to_slice
      crystal = Codegen.module_source(@config.namespace, name, entries, functions, reflection, gl_blocks, paths)
      changed = [] of String
      files.each do |relative_file, content|
        path = File.join(generated, relative_file)
        changed << path if write(path, content, check)
      end
      crystal_path = File.join(@config.crystal_dir, "#{name}.cr")
      changed << crystal_path if write(crystal_path, crystal.to_slice, check)
      changed.concat(prune(generated, files.keys, check))
      @output.puts "#{check ? "checked" : "built"} #{file}: #{entries.size} entry points, #{reflection.blocks.size} uniform blocks#{changed.empty? ? "" : ", #{changed.size} #{check ? "stale" : "updated"}"}"
      changed
    end

    # Slang's *warnings* without its explicit-binding-overlap warnings
    # (E39001) between uniform blocks: blocks may share a binding when no
    # entry point uses two of them, which `Translator.check` verifies.
    def self.warnings(warnings : String, reflection : Reflection) : String
      blocks = reflection.resources.select(&.kind.uniform_block?).map(&.name)
      diagnostics = [] of String
      warnings.each_line(chomp: false) do |line|
        if diagnostics.empty? || line.matches?(/\A\S.*\b(?:warning|error)\[/)
          diagnostics << line
        else
          diagnostics[-1] += line
        end
      end
      diagnostics.reject! do |diagnostic|
        match = diagnostic.match(/warning\[E39001\].*?parameter '(\w+)' overlaps with parameter '(\w+)'/m)
        match && blocks.includes?(match[1]) && blocks.includes?(match[2])
      end
      diagnostics.join.strip
    end

    private def translate(file : String, entry : Entry, programs : Hash(Symbol, Slang::Program), reflection : Reflection,
                          varyings : Array(HLSL::Varying), files : Hash(String, Bytes), functions : Hash(String, String), gl_blocks : Hash(String, String)) : Nil
      modules = programs.map do |family, program|
        spirv = program.spirv(entry.name)
        mod = SPIRV::Module.parse(spirv)
        Translator.check(mod, entry, FAMILIES[family], reflection, file)
        {family, {spirv, mod}}
      end.to_h
      files["#{entry.name}.spv"] = modules[:vulkan][0]
      metal, function = Translator.metal(modules[:metal][0], entry, :mac_os)
      ios, ios_function = Translator.metal(modules[:metal][0], entry, :ios)
      raise Error.new("#{file}: #{entry.name} has different Metal names on macOS and iOS") unless function == ios_function
      files["#{entry.name}.metal"] = metal.to_slice
      # Direct3D shares Metal's clip space, depth range and framebuffer orientation.
      files["#{entry.name}.hlsl"] = Translator.hlsl(modules[:metal][0], entry, reflection, varyings, file).to_slice
      files["#{entry.name}.ios.metal"] = ios.to_slice
      functions[entry.name] = function
      # GLSL lacks NaN-aware min/max/clamp, which translators emulate with
      # extra isnan tests; GL shaders use the plain forms, as GLSL authors would.
      gl_spirv = SPIRV::Transform.relax_nan_min_max(modules[:gl][0])
      gl_module = SPIRV::Module.parse(gl_spirv)
      @report.try &.add(@config.dir, file, entry, modules[:vulkan][1], modules[:metal][1], gl_module)
      files["#{entry.name}.glsl"] = Translator.glsl(gl_spirv, gl_module, es: false, compute: entry.stage.compute?).to_slice
      files["#{entry.name}.essl"] = Translator.glsl(gl_spirv, gl_module, es: true, compute: entry.stage.compute?).to_slice
      gl_module.resources.select(&.kind.uniform_block?).each do |resource|
        next unless binding = resource.binding
        if reflected = Translator.reflected_block(reflection, resource)
          gl_blocks[reflected.name] = Translator.block_name(binding)
        end
      end
    end

    private def manifest(name : String, file : String, entries : Array(Entry), reflection : Reflection,
                         gl_blocks : Hash(String, String)) : String
      JSON.build(2) do |json|
        json.object do
          json.field "schema", MANIFEST_SCHEMA
          json.field "program", name
          json.field "source", file
          json.field "slang", Slang::RELEASE
          json.field "entries" do
            json.array do
              entries.each { |entry| json.object { json.field "name", entry.name; json.field "stage", entry.stage_name } }
            end
          end
          json.field "resources", reflection.resources
          json.field "gl_blocks", gl_blocks
          json.field "hlsl" do
            json.object do
              json.field "shader_model", "5_1"
              json.field "entry_function", "main"
              json.field "registers", HLSLRegister.for(reflection)
            end
          end
          json.field "blocks", reflection.blocks
        end
      end + "\n"
    end

    private def write(path : String, content : Bytes, check : Bool) : Bool
      current = File.file?(path) ? File.open(path, "rb", &.getb_to_end) : nil
      return false if current == content
      unless check
        Dir.mkdir_p(File.dirname(path))
        temporary = "#{path}.tmp-#{Process.pid}"
        File.open(temporary, "wb", &.write(content))
        File.rename(temporary, path)
        @written << path
      end
      true
    end

    # Removes generated files a program no longer produces.
    private def prune(dir : String, keep : Array(String), check : Bool) : Array(String)
      return [] of String unless Dir.exists?(dir)
      stale = Dir.children(dir).reject { |child| keep.includes?(child) }.map { |child| File.join(dir, child) }
      stale.select! { |path| File.file?(path) }
      unless check
        stale.each { |path| File.delete(path) }
        @removed.concat(stale)
      end
      stale
    end
  end
end
