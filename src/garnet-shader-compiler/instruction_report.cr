module Garnet::ShaderCompiler
  # Static counts for the SPIR-V that each family consumes. The driver can
  # still optimize or expand instructions when compiling its native program.
  class InstructionReport
    private alias Counts = NamedTuple(instructions: Int32, functions: Int32, image_reads: Int32,
      image_writes: Int32, branches: Int32, loops: Int32)
    private alias Row = NamedTuple(directory: String, program: String, name: String, stage: String,
      spirv: NamedTuple(vulkan: Counts, metal: Counts, gl: Counts))

    @entries = [] of Row

    def add(directory : String, file : String, entry : Entry, vulkan : SPIRV::Module, metal : SPIRV::Module, gl : SPIRV::Module) : Nil
      @entries << {
        directory: directory,
        program:   File.basename(file, ".slang"),
        name:      entry.name,
        stage:     entry.stage_name,
        spirv:     {vulkan: counts(vulkan, entry), metal: counts(metal, entry), gl: counts(gl, entry)},
      }
    end

    def to_json(json : JSON::Builder) : Nil
      json.object do
        json.field "schema", 1
        json.field "families", {vulkan: %w[spirv], metal: %w[metal metal_ios hlsl], gl: %w[glsl essl]}
        json.field "entries", @entries
      end
    end

    private def counts(mod : SPIRV::Module, entry : Entry) : Counts
      stats = mod.instruction_stats(mod.entry_points.find!(&.name.==(entry.name)))
      {instructions: stats.total, functions: stats.functions, image_reads: stats.image_reads,
       image_writes: stats.image_writes, branches: stats.branches, loops: stats.loops}
    end
  end
end
