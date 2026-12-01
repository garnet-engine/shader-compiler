module Garnet::ShaderCompiler
  # A shader directory's `shaders.json`.
  #
  # ```json
  # {"namespace": "Garnet::Graphics::Shaders",
  #  "crystal": "../src/garnet-graphics/shaders",
  #  "programs": ["mesh3d.slang"],
  #  "include": ["../../shared-shaders"]}
  # ```
  #
  # Paths are relative to the directory holding `shaders.json`. Generated
  # artifacts go in its `generated/<program>/` directory and the Crystal
  # module for each program in `crystal`.
  class Config
    FILE = "shaders.json"
    KEYS = %w[namespace crystal programs include]

    getter dir : String, namespace : String, crystal : String, programs : Array(String), includes : Array(String)
    # Absolute module search paths from outside `shaders.json`, such as the
    # `shaders` directories of the project's dependencies, searched after `include`.
    getter extra_includes : Array(String)

    def initialize(dir : String, @namespace, @crystal, @programs, @includes = [] of String, @extra_includes = [] of String)
      @dir = File.expand_path(dir)
    end

    # This configuration with *paths* searched after its own includes.
    def with_includes(paths : Array(String)) : self
      Config.new(dir, namespace, crystal, programs, includes, extra_includes + paths.map { |path| File.expand_path(path) })
    end

    # Reads `shaders.json` from *dir*.
    def self.load(dir : String) : self
      path = File.join(dir, FILE)
      raise Error.new("No #{FILE} in #{dir}") unless File.file?(path)
      parse(File.read(path), dir, path)
    end

    # Parses *source*, the `shaders.json` of *dir*. *label* names it in errors.
    def self.parse(source : String, dir : String, label : String = FILE) : self
      json = begin
        JSON.parse(source)
      rescue error : JSON::ParseException
        raise Error.new("#{label}: #{error.message}")
      end
      object = json.as_h? || raise Error.new("#{label}: expected an object")
      unknown = object.keys - KEYS
      raise Error.new("#{label}: unknown keys #{unknown.join(", ")}") unless unknown.empty?
      namespace = object["namespace"]?.try(&.as_s?) || raise Error.new("#{label}: namespace must be a string")
      unless namespace.matches?(/\A[A-Z]\w*(::[A-Z]\w*)*\z/)
        raise Error.new("#{label}: namespace #{namespace.inspect} is not a Crystal constant path")
      end
      crystal = object["crystal"]?.try(&.as_s?) || raise Error.new("#{label}: crystal must be a directory path")
      programs = strings(object["programs"]?, "programs", label)
      raise Error.new("#{label}: programs is empty") if programs.empty?
      programs.each do |program|
        if !program.ends_with?(".slang") || program.includes?('/') || program.includes?('\\')
          raise Error.new("#{label}: #{program} is not a .slang file in this directory")
        end
        raise Error.new("#{label}: duplicate program #{program}") if programs.count(program) > 1
      end
      new(dir, namespace, crystal, programs, strings(object["include"]?, "include", label))
    end

    private def self.strings(value : JSON::Any?, key : String, label : String) : Array(String)
      return [] of String if value.nil?
      list = value.as_a? || raise Error.new("#{label}: #{key} must be an array of strings")
      list.map { |item| item.as_s? || raise Error.new("#{label}: #{key} must be an array of strings") }
    end

    # The source file of *program*.
    def source(program : String) : String
      File.join(dir, program)
    end

    # Where the artifacts of *program* go.
    def generated_dir(program : String) : String
      File.join(dir, "generated", File.basename(program, ".slang"))
    end

    # The directory that receives generated Crystal modules.
    def crystal_dir : String
      File.expand_path(crystal, dir)
    end

    # Module search paths: this directory, then `include`, then the extra includes.
    def search_paths : Array(String)
      ([dir] + includes.map { |path| File.expand_path(path, dir) } + extra_includes).uniq
    end
  end
end
