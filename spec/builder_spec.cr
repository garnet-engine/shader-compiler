require "./spec_helper"

private alias Error = Garnet::ShaderCompiler::Error

private def read(dir : String, name : String) : String
  File.read(File.join(dir, "generated", "surface", name))
end

describe Garnet::ShaderCompiler::Builder do
  it "keeps the committed fixture output current" do
    build(FIXTURE_SHADERS, check: true).should be_empty
  end

  it "writes artifacts, a manifest and a Crystal module" do
    with_fixture_copy do |dir|
      changed = build(dir)
      generated = File.join(dir, "generated", "surface")
      Dir.children(generated).sort.should eq(%w[
        surface.json surfaceFragment.essl surfaceFragment.glsl surfaceFragment.hlsl surfaceFragment.ios.metal
        surfaceFragment.metal surfaceFragment.spv surfaceVertex.essl surfaceVertex.glsl surfaceVertex.hlsl
        surfaceVertex.ios.metal surfaceVertex.metal surfaceVertex.spv
      ])
      crystal = File.join(dir, "..", "src", "surface.cr")
      changed.map { |path| File.expand_path(path) }.should contain(File.expand_path(crystal))
      File.read(crystal).should eq(File.read(File.join(__DIR__, "fixtures", "src", "surface.cr")))
      build(dir).should be_empty # deterministic: a second build changes nothing
    end
  end

  it "keeps SPIR-V entry point names, locations and bindings for Vulkan" do
    mod = SPIRV::Module.parse(File.open(File.join(FIXTURE_SHADERS, "generated", "surface", "surfaceVertex.spv"), "rb", &.getb_to_end))
    entry = mod.entry_points.first
    entry.name.should eq("surfaceVertex")
    mod.outputs(entry).compact_map(&.location).should eq([0, 1])
    mod.resources.map { |resource| {resource.name, resource.binding} }.should eq([{"surface", 2_u32}])
  end

  it "translates to Metal with SPIR-V bindings as indices" do
    metal = read(FIXTURE_SHADERS, "surfaceFragment.metal")
    metal.should contain("fragment surfaceFragment_out surfaceFragment(")
    metal.should contain("[[buffer(2)]]")
    metal.should contain("[[texture(0)]]")
    metal.should contain("[[sampler(0)]]")
    read(FIXTURE_SHADERS, "surfaceVertex.metal").should contain("[[user(locn1)]]")
  end

  it "translates to GLSL 330 and ESSL 300 with linked varying names" do
    vertex = read(FIXTURE_SHADERS, "surfaceVertex.glsl")
    fragment = read(FIXTURE_SHADERS, "surfaceFragment.glsl")
    vertex.should start_with("#version 330")
    vertex.should contain("out vec2 garnet_varying0;")
    vertex.should contain("out vec3 garnet_varying1;")
    fragment.should contain("in vec2 garnet_varying0;")
    fragment.should contain("in vec3 garnet_varying1;")
    fragment.should contain("uniform garnet_block2")
    fragment.should_not contain("binding")
    # GL maps depth to -1..1, and NaN-aware max is relaxed to plain max.
    vertex.should contain("gl_Position.z = 2.0 * gl_Position.z - gl_Position.w;")
    fragment.should_not contain("isnan")
    read(FIXTURE_SHADERS, "surfaceFragment.essl").should start_with("#version 300 es\nprecision highp float;")
  end

  it "translates to HLSL 5.1 with bindings as registers and sets as spaces" do
    vertex = read(FIXTURE_SHADERS, "surfaceVertex.hlsl")
    fragment = read(FIXTURE_SHADERS, "surfaceFragment.hlsl")
    fragment.should contain("cbuffer Surface_std140 : register(b2, space0)")
    fragment.should contain("Texture2D<float4> image : register(t0, space0);")
    fragment.should contain("SamplerState _image_sampler : register(s0, space0);")
    # std140 offsets survive as packoffsets, so the shared packer serves Direct3D.
    fragment.should contain("float surface_exposure : packoffset(c4);")
    vertex.should contain("float3 position : TEXCOORD0;")
    vertex.should contain("uint gl_InstanceIndex : SV_InstanceID;")
    vertex.should_not contain("SPIRV_Cross_VertexInfo")
    # The Metal family: no Vulkan y flip.
    vertex.should_not contain("-gl_Position.y")
    fragment.should contain("SPIRV_Cross_Output main(SPIRV_Cross_Input stage_input)")
  end

  it "declares every varying so Direct3D links stages by register" do
    with_program(<<-SLANG) do |dir|
      struct Varyings {
          float4 position : SV_Position;
          [[vk::location(0)]] float2 uv : TEXCOORD0;
          [[vk::location(1)]] float3 normal : NORMAL;
          [[vk::location(2)]] nointerpolation int layer : LAYER;
          [[vk::location(3)]] float4 color : COLOR;
      };
      [shader("vertex")]
      Varyings linkVertex(uint id : SV_VulkanVertexID) {
          Varyings output;
          output.position = float4(float(id), 0.0, 0.0, 1.0);
          output.uv = float2(0.0);
          output.normal = float3(0.0);
          output.layer = int(id);
          output.color = float4(1.0);
          return output;
      }
      [shader("fragment")]
      float4 linkFragment(Varyings input, bool front : SV_IsFrontFace) : SV_Target {
          return front ? input.color : float4(input.position.xy, 0.0, 1.0);
      }
      SLANG
      build(dir)
      generated = File.join(dir, "generated", "probe")
      signature = ->(file : String, name : String) do
        File.read(File.join(generated, file))[/struct #{name}\n\{\n(.*?)\n\};/m, 1].lines.map(&.strip)
      end
      signature.call("linkVertex.hlsl", "SPIRV_Cross_Output").map(&.split(" : ").last).should eq([
        "TEXCOORD0;", "TEXCOORD1;", "TEXCOORD2;", "TEXCOORD3;", "SV_Position;",
      ])
      fragment = signature.call("linkFragment.hlsl", "SPIRV_Cross_Input")
      fragment.map(&.split(" : ").last).should eq(["TEXCOORD0;", "TEXCOORD1;", "TEXCOORD2;", "TEXCOORD3;", "SV_Position;", "SV_IsFrontFace;"])
      fragment[0].should eq("float2 garnet_link0 : TEXCOORD0;")
      fragment[1].should eq("float3 garnet_link1 : TEXCOORD1;")
      fragment[2].should eq("nointerpolation int garnet_link2 : TEXCOORD2;")
    end
  end

  it "branches on the backend family macros" do
    vulkan = SPIRV::Module.parse(File.open(File.join(FIXTURE_SHADERS, "generated", "surface", "surfaceVertex.spv"), "rb", &.getb_to_end))
    vulkan.instructions.size.should be > 0
    read(FIXTURE_SHADERS, "surfaceVertex.glsl").should_not contain("-gl_Position.y")
    read(FIXTURE_SHADERS, "surfaceVertex.metal").should_not contain("-out.gl_Position.y")
  end

  it "records resources, GL block names and attributed layouts in the manifest" do
    manifest = JSON.parse(read(FIXTURE_SHADERS, "surface.json"))
    manifest["slang"].should eq(Slang::RELEASE)
    manifest["entries"].as_a.map(&.["stage"]).should eq(["vertex", "fragment"])
    manifest["resources"].as_a.map { |resource| {resource["name"], resource["kind"], resource["binding"]} }.should eq([
      {"image", "sampler2d", 0}, {"surface", "uniform_block", 2},
    ])
    manifest["gl_blocks"].should eq({"surface" => "garnet_block2"})
    manifest["hlsl"]["shader_model"].should eq("5_1")
    manifest["hlsl"]["entry_function"].should eq("main")
    manifest["hlsl"]["registers"].as_a.map { |register| {register["name"], register["kind"], register["register"], register["space"]} }.should eq([
      {"image", "srv", "t0", 0}, {"image", "sampler", "s0", 0}, {"surface", "cbv", "b2", 0},
    ])
    block = manifest["blocks"][0]
    block["size"].should eq(288)
    exposure = block["fields"].as_a.find!(&.["name"].==("exposure"))
    exposure["attributes"].should eq({"Range" => [0.0, 4.0], "Label" => ["Exposure"]})
    bones = block["fields"].as_a.find!(&.["name"].==("bones"))
    {bones["offset"], bones["count"], bones["stride"]}.should eq({160, 2, 64})
  end

  it "reports stale outputs in check mode without writing" do
    with_fixture_copy do |dir|
      build(dir)
      File.write(File.join(dir, "surface.slang"), File.read(File.join(dir, "surface.slang")).sub("1.0 - color", "0.5 - color"))
      before = read(dir, "surfaceFragment.spv")
      stale = build(dir, check: true)
      stale.map { |path| File.basename(path) }.should contain("surfaceFragment.spv")
      read(dir, "surfaceFragment.spv").should eq(before)
    end
  end

  it "removes artifacts a program no longer produces" do
    with_fixture_copy do |dir|
      build(dir)
      stray = File.join(dir, "generated", "surface", "oldEntry.spv")
      File.write(stray, "old")
      build(dir, check: true).should eq([stray])
      build(dir).should eq([stray])
      File.exists?(stray).should be_false
    end
  end

  it "reports Slang errors with their diagnostics" do
    with_program("float4 broken(") do |dir|
      error = expect_raises(Slang::Error) { build(dir) }
      error.diagnostics.should contain("probe.slang")
    end
  end

  it "rejects programs without entry points" do
    with_program("float helper() { return 1.0; }") do |dir|
      expect_raises(Error, /no \[shader\(\.\.\.\)\] entry points/) { build(dir) }
    end
  end

  it "rejects entry points that only some backends define" do
    with_program(<<-SLANG) do |dir|
      #if GARNET_METAL
      [shader("fragment")]
      float4 onlyMetal() : SV_Target { return float4(1.0); }
      #endif
      [shader("fragment")]
      float4 everywhere() : SV_Target { return float4(0.0); }
      SLANG
      expect_raises(Error, /entry points differ under GARNET_METAL/) { build(dir) }
    end
  end

  it "rejects draw-parameter built-ins" do
    with_program(<<-SLANG) do |dir|
      [shader("vertex")]
      float4 placed(uint instance : SV_InstanceID) : SV_Position { return float4(float(instance), 0.0, 0.0, 1.0); }
      SLANG
      expect_raises(Error, /BaseInstance, which needs Vulkan draw parameters. Use SV_VulkanInstanceID/) { build(dir) }
    end
  end

  it "rejects uniform fields the packer cannot write" do
    with_program(<<-SLANG) do |dir|
      struct Inner { float value; };
      struct Outer { Inner inner; };
      [[vk::binding(0, 0)]] ConstantBuffer<Outer> outer;
      [shader("fragment")]
      float4 shade() : SV_Target { return float4(outer.inner.value); }
      SLANG
      expect_raises(Error, /Outer\)\.inner: unsupported uniform field type struct/) { build(dir) }
    end
  end

  it "lets entry points read different uniform blocks at one binding" do
    with_program(<<-SLANG) do |dir|
      struct Tone { float exposure; float curve; };
      struct Edge { float4 color; float intensity; };
      [[vk::binding(4, 0)]] ConstantBuffer<Tone> tone;
      [[vk::binding(4, 0)]] ConstantBuffer<Edge> edge;
      [shader("fragment")]
      float4 toneFragment() : SV_Target { return float4(tone.exposure, tone.curve, 0.0, 1.0); }
      [shader("fragment")]
      float4 edgeFragment() : SV_Target { return edge.color * edge.intensity; }
      SLANG
      output = IO::Memory.new
      Garnet::ShaderCompiler::Builder.new(Garnet::ShaderCompiler::Config.load(dir), SLANG, output).build
      output.to_s.should_not contain("E39001")
      crystal = File.read(File.join(dir, "src", "probe.cr"))
      crystal.should contain(%("tone" => 4,))
      crystal.should contain(%("edge" => 4,))
      crystal.should contain(%("tone" => "garnet_block4",))
      crystal.should contain(%("edge" => "garnet_block4",))
      crystal.should contain("struct Tone\n    SIZE = 16")
      crystal.should contain("struct Edge\n    SIZE = 32")
      hlsl = File.read(File.join(dir, "generated", "probe", "edgeFragment.hlsl"))
      hlsl.should contain("register(b4, space0)")
      hlsl.should_not contain("exposure")
    end
  end

  it "rejects an entry point that reads two uniform blocks at one binding" do
    with_program(<<-SLANG) do |dir|
      struct Tone { float exposure; };
      struct Edge { float4 color; };
      [[vk::binding(4, 0)]] ConstantBuffer<Tone> tone;
      [[vk::binding(4, 0)]] ConstantBuffer<Edge> edge;
      [shader("fragment")]
      float4 both() : SV_Target { return edge.color * tone.exposure; }
      SLANG
      expect_raises(Error, /uniform blocks .* share binding 4 in set 0; an entry point may use only one block per binding/) { build(dir) }
    end
  end

  it "rejects a uniform block sharing a binding with a texture" do
    with_program(<<-SLANG) do |dir|
      struct Tone { float exposure; };
      [[vk::binding(1, 0)]] ConstantBuffer<Tone> tone;
      [[vk::binding(1, 0)]] Sampler2D image;
      [shader("fragment")]
      float4 shade(float2 uv : TEXCOORD0) : SV_Target { return image.Sample(uv); }
      [shader("fragment")]
      float4 expose() : SV_Target { return float4(tone.exposure); }
      SLANG
      expect_raises(Error, /share binding 1 in set 0; only uniform blocks may share a binding/) { build(dir) }
    end
  end

  it "rejects program names that make no Crystal constant" do
    with_program(%([shader("fragment")] float4 shade() : SV_Target { return float4(1.0); }), "_") do |dir|
      expect_raises(Error, /no letters for a Crystal constant/) { build(dir) }
    end
  end
end
