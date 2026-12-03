require "./spec_helper"
require "./fixtures/src/surface"

private alias Codegen = Garnet::ShaderCompiler::Codegen
private alias Surface = Fixture::Shaders::Surface

private def float(bytes : Bytes, offset : Int) : Float32
  IO::ByteFormat::LittleEndian.decode(Float32, bytes[offset, 4])
end

private def int(bytes : Bytes, offset : Int) : Int32
  IO::ByteFormat::LittleEndian.decode(Int32, bytes[offset, 4])
end

describe Garnet::ShaderCompiler::Codegen do
  it "names modules, entry constants and setters" do
    Codegen.constant("mesh3d").should eq("Mesh3D")
    Codegen.constant("lit_sprite").should eq("LitSprite")
    Codegen.constant("mesh3dVertex", upper: true).should eq("MESH3D_VERTEX")
    Codegen.constant("surfaceFragment", upper: true).should eq("SURFACE_FRAGMENT")
    Codegen.snake("viewProjection").should eq("view_projection")
    Codegen.snake("uvU").should eq("uv_u")
    expect_raises(Garnet::ShaderCompiler::Error, /no letters/) { Codegen.constant("__") }
    expect_raises(Garnet::ShaderCompiler::Error, /does not make a Crystal constant/) { Codegen.constant("3d") }
  end
end

describe "generated shader module" do
  it "embeds every backend's artifacts" do
    Surface::ENTRIES.map { |entry| {entry.name, entry.stage} }.should eq([{"surfaceVertex", :vertex}, {"surfaceFragment", :fragment}])
    vertex = Surface::SURFACE_VERTEX
    SPIRV::Module.parse(vertex.spirv).entry_points.first.name.should eq("surfaceVertex")
    vertex.metal.should contain("vertex surfaceVertex_out surfaceVertex(")
    vertex.metal_ios.should contain("surfaceVertex")
    vertex.metal_function.should eq("surfaceVertex")
    vertex.glsl.should start_with("#version 330")
    vertex.essl.should start_with("#version 300 es")
    vertex.hlsl.should contain("SPIRV_Cross_Output main(SPIRV_Cross_Input stage_input)")
  end

  it "lists Direct3D registers for root signatures" do
    Surface::HLSL_REGISTERS.should eq([{"image", :srv, 0, 0}, {"image", :sampler, 0, 0}, {"surface", :cbv, 2, 0}])
    Surface::SURFACE_FRAGMENT.hlsl.should contain("Texture2D<float4> image : register(t0, space0);")
  end

  it "lists bindings and GL block names" do
    Surface::BINDINGS.should eq({"image" => 0, "surface" => 2})
    Surface::GL_BLOCKS.should eq({"surface" => "garnet_block2"})
    Surface::SURFACE_FRAGMENT.glsl.should contain("uniform garnet_block2")
    Surface::SURFACE_FRAGMENT.glsl.should contain("uniform sampler2D garnet_sampler0;")
  end

  it "describes fields with offsets and attributes" do
    fields = Surface::Surface::FIELDS
    Surface::Surface::SIZE.should eq(288)
    fields.map { |field| {field.name, field.type, field.offset, field.count} }.should eq([
      {"transform", "float4x4", 0, nil}, {"exposure", "float", 64, nil}, {"tint", "float3", 80, nil},
      {"mode", "int", 92, nil}, {"lit", "bool", 96, nil}, {"offsets", "float2", 112, 3}, {"bones", "float4x4", 160, 2},
    ])
    fields[1].attributes.should eq({"Range" => [0.0, 4.0] of Float64 | String, "Label" => ["Exposure"] of Float64 | String})
    fields[2].attributes.should eq({"Color" => [] of Float64 | String})
  end

  it "packs scalars, vectors and booleans at their offsets" do
    block = Surface::Surface.new
    block.bytes.size.should eq(288)
    block.exposure = 2.5_f32
    block.tint = StaticArray[0.25_f32, 0.5_f32, 0.75_f32]
    block.mode = -3
    block.lit = true
    bytes = block.bytes
    float(bytes, 64).should eq(2.5_f32)
    {float(bytes, 80), float(bytes, 84), float(bytes, 88)}.should eq({0.25_f32, 0.5_f32, 0.75_f32})
    int(bytes, 92).should eq(-3)
    int(bytes, 96).should eq(1)
    block.lit = false
    int(bytes, 96).should eq(0)
  end

  it "packs matrices column by column" do
    block = Surface::Surface.new
    block.transform = Array.new(16, &.to_f32)
    16.times { |index| float(block.bytes, index * 4).should eq(index.to_f32) }
  end

  it "packs arrays with their element stride and zeroes unset elements" do
    block = Surface::Surface.new
    block.set_offsets(2, StaticArray[1_f32, 2_f32])
    {float(block.bytes, 144), float(block.bytes, 148)}.should eq({1_f32, 2_f32})
    block.offsets = [StaticArray[3_f32, 4_f32]]
    {float(block.bytes, 112), float(block.bytes, 116), float(block.bytes, 144)}.should eq({3_f32, 4_f32, 0_f32})
    block.set_bones(1, Array.new(16) { |index| (100 + index).to_f32 })
    float(block.bytes, 160 + 64).should eq(100_f32)
    float(block.bytes, 160 + 64 + 60).should eq(115_f32)
  end

  it "rejects wrong sizes and indices" do
    block = Surface::Surface.new
    expect_raises(ArgumentError, /Expected 3 components, not 2/) { block.tint = [1_f32, 2_f32] }
    expect_raises(ArgumentError, /Expected 16 matrix values/) { block.transform = [1_f32] }
    expect_raises(IndexError, /offsets index 3 outside 0...3/) { block.set_offsets(3, [0_f32, 0_f32]) }
    expect_raises(ArgumentError, /holds 2 elements, not 3/) { block.bones = Array.new(3) { Array.new(16, 0_f32) } }
  end

  it "clears every field" do
    block = Surface::Surface.new
    block.exposure = 1_f32
    block.clear.bytes.all?(&.zero?).should be_true
  end
end
