module Garnet::ShaderCompiler
  # The value type of a uniform field: a scalar, vector or square matrix.
  struct FieldType
    SCALARS = {"float32" => {"float", "Float32"}, "int32" => {"int", "Int32"},
               "uint32" => {"uint", "UInt32"}, "bool" => {"bool", "Bool"}}

    # The Slang scalar type name, such as `float32`.
    getter scalar : String
    # Vector components, or matrix rows.
    getter rows : Int32
    # Matrix columns; 1 for scalars and vectors.
    getter columns : Int32

    def initialize(@scalar, @rows = 1, @columns = 1)
      raise Error.new("Unsupported scalar #{scalar}") unless SCALARS.has_key?(scalar)
    end

    def matrix? : Bool
      columns > 1
    end

    def vector? : Bool
      !matrix? && rows > 1
    end

    # The Slang spelling, such as `float4` or `float4x4`.
    def name : String
      base = SCALARS[scalar][0]
      matrix? ? "#{base}#{rows}x#{columns}" : (rows == 1 ? base : "#{base}#{rows}")
    end

    def crystal_scalar : String
      SCALARS[scalar][1]
    end
  end

  # A user attribute argument: a number or a string.
  alias AttributeValue = Float64 | String

  # One field of a uniform block. Array fields have a *count* and *stride*.
  record Field, name : String, type : FieldType, offset : Int32, size : Int32,
    count : Int32? = nil, stride : Int32? = nil,
    attributes : Hash(String, Array(AttributeValue)) = {} of String => Array(AttributeValue) do
    def to_json(json : JSON::Builder) : Nil
      json.object do
        json.field "name", name
        json.field "type", type.name
        json.field "offset", offset
        json.field "size", size
        json.field "count", count if count
        json.field "stride", stride if stride
        json.field "attributes", attributes unless attributes.empty?
      end
    end
  end

  # A uniform block: the struct behind a `ConstantBuffer<T>`.
  record Block, name : String, size : Int32, fields : Array(Field) do
    def to_json(json : JSON::Builder) : Nil
      json.object do
        json.field "name", name
        json.field "size", size
        json.field "fields", fields
      end
    end
  end

  # A bound resource and its SPIR-V set and binding.
  record Resource, name : String, kind : Kind, set : Int32, binding : Int32, block : String? = nil do
    enum Kind
      UniformBlock
      Sampler2D
      Texture2D
      Sampler
      StorageBuffer
      RWStorageBuffer
      StorageImage
    end

    # The manifest spelling: `uniform_block`, `sampler2d`, `texture2d`,
    # `sampler`, `storage_buffer`, `rw_storage_buffer` or `storage_image`.
    def kind_name : String
      case kind
      in .uniform_block?     then "uniform_block"
      in .sampler2_d?        then "sampler2d"
      in .texture2_d?        then "texture2d"
      in .sampler?           then "sampler"
      in .storage_buffer?    then "storage_buffer"
      in .rw_storage_buffer? then "rw_storage_buffer"
      in .storage_image?     then "storage_image"
      end
    end

    def to_json(json : JSON::Builder) : Nil
      json.object do
        json.field "name", name
        json.field "kind", kind_name
        json.field "set", set
        json.field "binding", binding
        json.field "block", block if block
      end
    end
  end

  # A Direct3D register an HLSL resource is bound to. *kind* is the
  # descriptor type a root signature range declares: `cbv` (`b` registers),
  # `srv` (`t`) or `sampler` (`s`). The index is the SPIR-V binding and the
  # space the descriptor set.
  record HLSLRegister, name : String, kind : Kind, index : Int32, space : Int32 do
    enum Kind
      CBV
      SRV
      UAV
      Sampler
    end

    # The registers of every resource in *reflection*, in resource order. A
    # combined sampler takes an SRV and a sampler register.
    def self.for(reflection : Reflection) : Array(HLSLRegister)
      reflection.resources.flat_map do |resource|
        kinds = case resource.kind
                in .uniform_block?     then [Kind::CBV]
                in .sampler2_d?        then [Kind::SRV, Kind::Sampler]
                in .texture2_d?        then [Kind::SRV]
                in .sampler?           then [Kind::Sampler]
                in .storage_buffer?    then [Kind::SRV]
                in .rw_storage_buffer? then [Kind::UAV]
                in .storage_image?     then [Kind::UAV]
                end
        kinds.map { |kind| new(resource.name, kind, resource.binding, resource.set) }
      end
    end

    # The manifest and generated-module spelling: `cbv`, `srv`, `uav` or `sampler`.
    def kind_name : String
      kind.to_s.downcase
    end

    # The HLSL register class letter.
    def class_char : Char
      case kind
      in .cbv?     then 'b'
      in .srv?     then 't'
      in .uav?     then 'u'
      in .sampler? then 's'
      end
    end

    def to_json(json : JSON::Builder) : Nil
      json.object do
        json.field "name", name
        json.field "kind", kind_name
        json.field "register", "#{class_char}#{index}"
        json.field "index", index
        json.field "space", space
      end
    end
  end

  # An entry point and its stage.
  record Entry, name : String, stage : Slang::Stage do
    def stage_name : String
      stage.to_s.downcase
    end
  end
end
