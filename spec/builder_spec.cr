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
        surface.json surfaceFragment.essl surfaceFragment.glsl surfaceFragment.ios.metal surfaceFragment.metal
        surfaceFragment.spv surfaceVertex.essl surfaceVertex.glsl surfaceVertex.ios.metal surfaceVertex.metal surfaceVertex.spv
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

  it "rejects program names that make no Crystal constant" do
    with_program(%([shader("fragment")] float4 shade() : SV_Target { return float4(1.0); }), "_") do |dir|
      expect_raises(Error, /no letters for a Crystal constant/) { build(dir) }
    end
  end
end
