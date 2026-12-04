module Garnet::ShaderCompiler
  # The parts of Slang's reflection JSON that shader programs expose to Crystal.
  class Reflection
    getter resources : Array(Resource)
    getter blocks : Array(Block)

    def initialize(@resources, @blocks)
    end

    # Reads Slang's `ProgramLayout` JSON for the program *label*.
    def self.parse(json : String, label : String) : self
      document = JSON.parse(json)
      resources = [] of Resource
      blocks = [] of Block
      document["parameters"].as_a.each do |parameter|
        name = parameter["name"].as_s
        location = "#{label}: #{name}"
        binding = parameter["binding"]
        unless binding["kind"]?.try(&.as_s) == "descriptorTableSlot"
          raise Error.new("#{location}: expected a descriptor binding, not #{binding["kind"]?}. Use ConstantBuffer<T>, Sampler2D, Texture2D or SamplerState")
        end
        set = binding["space"]?.try(&.as_i) || 0
        index = binding["index"].as_i
        type = parameter["type"]
        case kind = type["kind"].as_s
        when "constantBuffer"
          element = type["elementType"]
          block = block(element["name"].as_s, element["fields"].as_a, location)
          resources << Resource.new(name, :uniform_block, set, index, block.name)
          blocks << block unless blocks.any?(&.name.==(block.name))
        when "resource"
          resources << Resource.new(name, resource_kind(type, location), set, index)
        when "samplerState"
          resources << Resource.new(name, :sampler, set, index)
        else
          raise Error.new("#{location}: unsupported parameter kind #{kind}")
        end
      end
      resources.group_by { |resource| {resource.set, resource.binding} }.each do |(set, index), shared|
        next if shared.size < 2 || shared.all?(&.kind.uniform_block?)
        raise Error.new("#{label}: #{shared.join(", ", &.name)} share binding #{index} in set #{set}; only uniform blocks may share a binding")
      end
      new(resources, blocks)
    end

    private def self.resource_kind(type : JSON::Any, location : String) : Resource::Kind
      shape = type["baseShape"]?.try(&.as_s)
      combined = type["combined"]?.try(&.as_bool) || false
      access = type["access"]?.try(&.as_s?)
      case shape
      when "texture2D"
        return Resource::Kind::StorageImage if access == "readWrite"
        combined ? Resource::Kind::Sampler2D : Resource::Kind::Texture2D
      when "structuredBuffer", "byteAddressBuffer"
        access == "readWrite" ? Resource::Kind::RWStorageBuffer : Resource::Kind::StorageBuffer
      else
        raise Error.new("#{location}: unsupported resource shape #{shape}")
      end
    end

    private def self.block(name : String, fields : Array(JSON::Any), location : String) : Block
      parsed = fields.map { |field| field(field, "#{location} (#{name})") }
      end_offset = parsed.max_of? { |field| field.offset + field.size } || 0
      # std140 rounds a block up to a 16-byte multiple.
      Block.new(name, (end_offset + 15) // 16 * 16, parsed)
    end

    private def self.field(field : JSON::Any, location : String) : Field
      name = field["name"].as_s
      where = "#{location}.#{name}"
      binding = field["binding"]
      offset, size = binding["offset"].as_i, binding["size"].as_i
      attributes = {} of String => Array(AttributeValue)
      field["userAttribs"]?.try &.as_a.each do |attribute|
        attributes[attribute["name"].as_s] = attribute["arguments"].as_a.map { |argument| attribute_value(argument, where) }
      end
      type = field["type"]
      if type["kind"].as_s == "array"
        count = type["elementCount"].as_i
        raise Error.new("#{where}: unsized arrays cannot live in a uniform block") if count == 0
        Field.new(name, field_type(type["elementType"], where), offset, size, count, binding["elementStride"].as_i, attributes)
      else
        Field.new(name, field_type(type, where), offset, size, attributes: attributes)
      end
    end

    private def self.attribute_value(value : JSON::Any, where : String) : AttributeValue
      value.as_s? || value.as_f? || value.as_i64?.try(&.to_f64) ||
        raise Error.new("#{where}: attribute arguments must be numbers or strings")
    end

    private def self.field_type(type : JSON::Any, where : String) : FieldType
      case kind = type["kind"].as_s
      when "scalar"
        FieldType.new(type["scalarType"].as_s)
      when "vector"
        FieldType.new(type["elementType"]["scalarType"].as_s, type["elementCount"].as_i)
      when "matrix"
        rows, columns = type["rowCount"].as_i, type["columnCount"].as_i
        raise Error.new("#{where}: only square matrices are supported") unless rows == columns && rows >= 2
        FieldType.new(type["elementType"]["scalarType"].as_s, rows, columns)
      else
        raise Error.new("#{where}: unsupported uniform field type #{kind}; use scalars, vectors, square matrices or arrays of them")
      end
    rescue error : Error
      raise Error.new(error.message.try { |message| message.starts_with?(where) ? message : "#{where}: #{message}" })
    end
  end
end
