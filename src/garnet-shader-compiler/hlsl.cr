module Garnet::ShaderCompiler
  # Makes HLSL stage signatures link under Direct3D.
  #
  # Direct3D matches a pixel shader's inputs to the vertex shader's outputs
  # by register as well as by semantic, and `D3DCompile` assigns registers in
  # declaration order. SPIR-V only keeps the varyings a stage uses, so a
  # fragment stage that skips one would shift every later register. `link`
  # therefore declares every varying of the entry point's Slang interface,
  # in location order (`TEXCOORD<location>`), then `SV_Position`, then the
  # stage's other system values, padding the ones the stage does not use.
  module HLSL
    # A varying: its location and the HLSL type that declares it.
    record Varying, location : Int32, type : String

    SCALARS = {"float32" => "float", "int32" => "int", "uint32" => "uint", "bool" => "bool"}

    # The varyings that link each entry point to the other stage, keyed by
    # entry point name: a vertex stage's outputs and a fragment stage's
    # inputs, read from Slang's reflection *json*.
    def self.varyings(json : String, label : String) : Hash(String, Array(Varying))
      JSON.parse(json)["entryPoints"].as_a.to_h do |point|
        name = point["name"].as_s
        where = "#{label} #{name}"
        list = [] of Varying
        case point["stage"].as_s
        when "vertex"
          if result = point["result"]?
            collect(result, "varyingOutput", 0, list, where)
          end
          point["parameters"]?.try &.as_a.each { |parameter| collect(parameter, "varyingOutput", 0, list, where) }
        when "fragment"
          point["parameters"]?.try &.as_a.each { |parameter| collect(parameter, "varyingInput", 0, list, where) }
        end
        {name, list.sort_by!(&.location)}
      end
    end

    # Adds the varyings of *node* (a parameter, result or field) whose binding
    # is *kind* to *list*. Field locations are relative to their struct's.
    private def self.collect(node : JSON::Any, kind : String, base : Int32, list : Array(Varying), where : String) : Nil
      binding = node["binding"]?
      return if binding && binding["kind"]?.try(&.as_s) != kind
      type = node["type"]
      location = base + (binding.try(&.["index"]?.try(&.as_i)) || 0)
      if type["kind"].as_s == "struct"
        type["fields"].as_a.each { |field| collect(field, kind, location, list, where) }
      elsif binding
        list << Varying.new(location, varying_type(type, kind, "#{where}: varying #{node["name"]?}"))
      end
    end

    private def self.varying_type(type : JSON::Any, kind : String, where : String) : String
      scalar, count = case type["kind"].as_s
                      when "scalar" then {type["scalarType"].as_s, 1}
                      when "vector" then {type["elementType"]["scalarType"].as_s, type["elementCount"].as_i}
                      else               raise Error.new("#{where}: only scalar and vector varyings link under Direct3D")
                      end
      base = SCALARS[scalar]? || raise Error.new("#{where}: unsupported varying scalar #{scalar}")
      name = count == 1 ? base : "#{base}#{count}"
      # Integer pixel shader inputs cannot be interpolated.
      kind == "varyingInput" && base != "float" ? "nointerpolation #{name}" : name
    end

    MEMBER = /\A\s*(.+?)\s+(\w+)\s*:\s*([A-Za-z_]+?)(\d*);\z/

    # Rewrites the stage signature of *source*, the HLSL of a *stage* entry
    # point, to declare every one of *varyings* in the order Direct3D links.
    def self.link(source : String, stage : Slang::Stage, varyings : Array(Varying), where : String) : String
      struct_name = stage.vertex? ? "SPIRV_Cross_Output" : "SPIRV_Cross_Input"
      return source unless stage.vertex? || stage.fragment?
      declaration = /^struct #{struct_name}\n\{\n(.*?)\n\};$/m
      return source unless match = source.match(declaration)
      members = match[1].split('\n').map do |line|
        MEMBER.match(line) || raise Error.new("#{where}: unexpected HLSL signature member #{line.strip.inspect}")
      end
      texcoords = members.select { |member| member[3] == "TEXCOORD" }
      position = members.find { |member| member[3] == "SV_Position" }
      others = members - texcoords - [position].compact
      texcoords.each do |member|
        location = member[4].to_i
        unless varyings.any?(&.location.==(location))
          raise Error.new("#{where}: TEXCOORD#{location} is missing from the reflected varyings")
        end
      end
      padded = [] of Varying
      lines = varyings.map do |varying|
        texcoords.find(&.[4].==(varying.location.to_s)).try(&.[0]) || begin
          padded << varying
          "    #{varying.type} #{padding_name(varying.location)} : TEXCOORD#{varying.location};"
        end
      end
      if position
        lines << position[0]
      elsif stage.vertex?
        raise Error.new("#{where}: a vertex stage must write SV_Position")
      else
        lines << "    float4 garnet_link_position : SV_Position;"
      end
      lines.concat(others.map(&.[0]))
      result = source.sub(declaration, "struct #{struct_name}\n{\n#{lines.join('\n')}\n};")
      stage.vertex? ? initialize_padding(result, padded, where) : result
    end

    private def self.padding_name(location : Int32) : String
      "garnet_link#{location}"
    end

    # Zeroes the padded outputs of a vertex stage, which `D3DCompile`
    # requires to be written.
    private def self.initialize_padding(source : String, padded : Array(Varying), where : String) : String
      return source if padded.empty?
      anchor = "    SPIRV_Cross_Output stage_output;\n"
      raise Error.new("#{where}: cannot find the HLSL stage output to pad") unless source.includes?(anchor)
      writes = padded.join { |varying| "    stage_output.#{padding_name(varying.location)} = (#{varying.type})0;\n" }
      source.sub(anchor, anchor + writes)
    end
  end
end
