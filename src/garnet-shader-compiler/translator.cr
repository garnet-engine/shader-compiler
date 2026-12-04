module Garnet::ShaderCompiler
  # Translates one entry point's SPIR-V to each backend's language and checks
  # the parts of its interface the renderers rely on.
  module Translator
    # Built-ins that need Vulkan draw-parameter features Garnet's renderers do not enable.
    DRAW_PARAMETERS = {SPIRV::BuiltIn::BaseVertex, SPIRV::BuiltIn::BaseInstance, SPIRV::BuiltIn::DrawIndex}
    MSL_VERSION     = SPIRVCross.msl_version(2, 1)
    # Shader model 5.1: the newest `D3DCompile` (d3dcompiler_47) accepts, and
    # the first with register spaces.
    HLSL_SHADER_MODEL = 51_u32

    # MSL for *platform*, with SPIR-V bindings as buffer, texture and sampler
    # indices. Returns the source and the entry point's function name.
    def self.metal(spirv : Bytes, entry : Entry, platform : SPIRVCross::MSLPlatform) : Tuple(String, String)
      context = SPIRVCross::Context.new
      begin
        compiler = context.compiler(spirv, :msl)
        compiler.set(:msl_version, MSL_VERSION).set(:msl_platform, platform).set(:msl_enable_decoration_binding, true)
        source = compiler.compile
        point = compiler.entry_points.find!(&.name.==(entry.name))
        {source, compiler.cleansed_name(point)}
      ensure
        context.close
      end
    end

    # GLSL 330 core, or ESSL 300 with *es*. GLSL 330 has no binding layouts,
    # so names stand in for them: uniform blocks are named
    # `garnet_block<binding>` and combined samplers `garnet_sampler<binding>`,
    # which renderers bind to the same-numbered block binding and texture
    # unit, and varyings are named `garnet_varying<location>` on both sides,
    # because GLSL 330 matches them by name. The vertex stage maps depth to
    # GL's -1..1 range.
    def self.glsl(spirv : Bytes, mod : SPIRV::Module, es : Bool, *, compute : Bool = false) : String
      context = SPIRVCross::Context.new
      begin
        compiler = context.compiler(spirv, :glsl)
        version = if compute
                    es ? 310 : 430
                  else
                    es ? 300 : 330
                  end
        compiler.set(:glsl_version, version).set(:glsl_es, es)
        compiler.set(:glsl_enable420pack_extension, false).set(:glsl_support_nonzero_base_instance, false)
        compiler.set(:fixup_depth_convention, true) unless compute
        if es
          compiler.set(:glsl_es_default_float_precision_highp, true).set(:glsl_es_default_int_precision_highp, true)
        end
        varyings(mod).each { |variable| compiler.rename(variable.id, "garnet_varying#{variable.location}") }
        mod.resources.each do |resource|
          next unless binding = resource.binding
          case resource.kind
          when .uniform_block? then compiler.rename(resource.type.id, block_name(binding))
          when .sampled_image? then compiler.rename(resource.id, sampler_name(binding))
          end
        end
        compiler.compile
      ensure
        context.close
      end
    end

    # HLSL for Direct3D 12 at shader model 5.1, which `D3DCompile`
    # (d3dcompiler_47) compiles to DXBC. *spirv* is the Metal family's,
    # whose clip space (y up, depth 0..1) and framebuffer orientation (row 0
    # at the top) are Direct3D's too. Each resource keeps its SPIR-V binding
    # as its register and its descriptor set as its space: a uniform block at
    # binding N is `register(bN, space0)`, a texture `tN`, a sampler `sN` and
    # a combined sampler both `tN` and `sN`. The entry point is `main`, and
    # vertex inputs and varyings use the `TEXCOORD<location>` semantics;
    # `HLSL.link` declares all of *varyings*, so stages link by register.
    def self.hlsl(spirv : Bytes, entry : Entry, reflection : Reflection, varyings : Array(HLSL::Varying), label : String) : String
      where = "#{label} #{entry.name} (HLSL)"
      context = SPIRVCross::Context.new
      source = begin
        compiler = context.compiler(spirv, :hlsl)
        compiler.set(:hlsl_shader_model, HLSL_SHADER_MODEL)
        compiler.compile
      ensure
        context.close
      end
      check_hlsl(source, reflection, where)
      HLSL.link(source, entry.stage, varyings, where)
    end

    # The registers HLSL declares, as `{class, index, space}`.
    def self.hlsl_registers(source : String) : Array(Tuple(Char, Int32, Int32))
      source.scan(/:\s*register\(([a-z])(\d+),\s*space(\d+)\)/).map { |match| {match[1][0], match[2].to_i, match[3].to_i} }
    end

    # Checks that *source* declares exactly the registers `HLSLRegister.for`
    # derives from *reflection*, and no base-vertex constants.
    private def self.check_hlsl(source : String, reflection : Reflection, where : String) : Nil
      if source.includes?("SPIRV_Cross_VertexInfo")
        raise Error.new("#{where}: needs base vertex or instance constants, which Garnet's Direct3D 12 renderer does not provide")
      end
      expected = HLSLRegister.for(reflection).map { |register| {register.class_char, register.index, register.space} }
      hlsl_registers(source).each do |register|
        unless expected.includes?(register)
          raise Error.new("#{where}: declares register(#{register[0]}#{register[1]}, space#{register[2]}), which no reflected resource maps to")
        end
      end
    end

    # The GLSL name of the uniform block at *binding*.
    def self.block_name(binding : Int) : String
      "garnet_block#{binding}"
    end

    # The GLSL name of the combined sampler at *binding*.
    def self.sampler_name(binding : Int) : String
      "garnet_sampler#{binding}"
    end

    # The vertex outputs or fragment inputs that link stages.
    def self.varyings(mod : SPIRV::Module) : Array(SPIRV::Interface)
      entry = mod.entry_points.first
      list = case entry.model
             when .vertex?   then mod.outputs(entry)
             when .fragment? then mod.inputs(entry)
             else                 [] of SPIRV::Interface
             end
      list.reject(&.builtin)
    end

    # Checks *mod*, the SPIR-V of *entry* for *backend*: varyings need
    # locations, draw-parameter built-ins are not available, and every
    # uniform block must match Slang's reflected layout so one packer serves
    # every backend.
    def self.check(mod : SPIRV::Module, entry : Entry, backend : String, reflection : Reflection, label : String) : Nil
      where = "#{label} #{entry.name} (#{backend})"
      point = mod.entry_points.find(&.name.==(entry.name)) || raise Error.new("#{where}: SPIR-V lacks the entry point")
      varyings(mod).each do |variable|
        raise Error.new("#{where}: varying #{variable.name} has no location") unless variable.location
      end
      (mod.inputs(point) + mod.outputs(point)).each do |variable|
        if (builtin = variable.builtin) && DRAW_PARAMETERS.includes?(builtin)
          raise Error.new("#{where}: uses #{builtin}, which needs Vulkan draw parameters. Use SV_VulkanInstanceID or SV_VulkanVertexID")
        end
      end
      blocks = mod.resources.select(&.kind.uniform_block?)
      blocks.group_by { |resource| {resource.set, resource.binding} }.each do |(set, binding), shared|
        next unless shared.size > 1
        raise Error.new("#{where}: uniform blocks #{shared.join(", ", &.name)} share binding #{binding} in set #{set}; an entry point may use only one block per binding")
      end
      blocks.each do |resource|
        reflected = reflected_block(reflection, resource)
        block = reflected.try(&.block).try { |name| reflection.blocks.find(&.name.==(name)) } ||
                raise Error.new("#{where}: uniform block at binding #{resource.binding} is missing from reflection")
        compare(mod.block(resource.type.id), block, where)
      end
    end

    # The reflected uniform block that SPIR-V *resource* is. Uniform blocks
    # used by different entry points may share a binding, so a binding with
    # several is matched by name too.
    def self.reflected_block(reflection : Reflection, resource : SPIRV::Resource) : Resource?
      candidates = reflection.resources.select { |candidate| candidate.binding == resource.binding && candidate.set == resource.set }
      candidates.size > 1 ? candidates.find(&.name.==(resource.name)) : candidates.first?
    end

    private def self.compare(actual : SPIRV::Block, expected : Block, where : String) : Nil
      unless actual.members.size == expected.fields.size
        raise Error.new("#{where}: #{expected.name} has #{actual.members.size} members in SPIR-V but #{expected.fields.size} in reflection")
      end
      actual.members.zip(expected.fields) do |member, field|
        unless member.name == field.name && member.offset == field.offset && member.size == field.size
          raise Error.new("#{where}: #{expected.name}.#{field.name} is #{member.name} at #{member.offset} (#{member.size} bytes) in SPIR-V but at #{field.offset} (#{field.size} bytes) in reflection")
        end
      end
    end
  end
end
