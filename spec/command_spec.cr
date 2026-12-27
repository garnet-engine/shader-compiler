require "./spec_helper"

private alias Command = Garnet::ShaderCompiler::Command

private PROBE = <<-SLANG
  import shared.tint;

  [shader("fragment")]
  float4 probeFragment(float4 position : SV_Position) : SV_Target {
      return sharedTint();
  }
  SLANG

private def run(arguments : Array(String)) : Tuple(Int32, String, String)
  output, errors = IO::Memory.new, IO::Memory.new
  {Command.run(arguments, output, errors), output.to_s, errors.to_s}
end

# A directory holding the `shared.tint` module the probe imports.
private def with_module(&)
  root = File.tempname("garnet-shader-compiler-module")
  begin
    Dir.mkdir_p(File.join(root, "shared"))
    File.write(File.join(root, "shared", "tint.slang"), "module tint;\npublic float4 sharedTint() { return float4(1.0, 0.5, 0.25, 1.0); }\n")
    yield root
  ensure
    FileUtils.rm_rf(root)
  end
end

describe Garnet::ShaderCompiler::Command do
  it "shows usage for a missing subcommand and help" do
    run([] of String)[0].should eq(2)
    status, output, _ = run(["build", "--help"])
    {status, output.includes?("--include PATH")}.should eq({0, true})
    run(["build", "--bogus"])[0].should eq(2)
  end

  it "searches --include paths for imported modules" do
    with_module do |modules|
      with_program(PROBE) do |dir|
        status, _, errors = run(["build", dir])
        status.should eq(1)
        errors.should contain("shared.tint")
        status, output, _ = run(["build", dir, "--include", modules])
        {status, output.includes?("built probe.slang")}.should eq({0, true})
        File.read(File.join(dir, "generated", "probe", "probeFragment.glsl")).should contain("0.25")
        # A program without resources gets an empty, typed bindings table.
        File.read(File.join(dir, "src", "probe.cr")).should contain("BINDINGS = {} of String => Int32")
        run(["build", dir, "--include", modules, "--check"])[0].should eq(0)
        File.write(File.join(modules, "shared", "tint.slang"), "module tint;\npublic float4 sharedTint() { return float4(0.0); }\n")
        status, _, errors = run(["build", dir, "--include", modules, "--check"])
        {status, errors.includes?("out of date")}.should eq({3, true})
      end
    end
  end

  it "reports per-entry SPIR-V counts without changing the artifacts or stale check" do
    with_fixture_copy do |dir|
      status, output, errors = run(["build", dir, "--stats", "--check"])
      status.should eq(3)
      errors.should contain("out of date")
      Dir.exists?(File.join(dir, "generated")).should be_false
      report = JSON.parse(output)
      report["schema"].should eq(1)
      report["families"]["metal"].should eq(["metal", "metal_ios", "hlsl"])
      entries = report["entries"].as_a
      entries.size.should eq(2)
      run(["build", dir])[0].should eq(0)
      status, output, _ = run(["build", dir, "--check", "--stats"])
      status.should eq(0)
      JSON.parse(output).should eq(report)
      entries.each do |entry|
        entry["program"].should eq("surface")
        entry["directory"].should eq(File.expand_path(dir))
        name = entry["name"].as_s
        mod = SPIRV::Module.parse(File.read(File.join(dir, "generated", "surface", "#{name}.spv")).to_slice)
        expected = mod.instruction_stats(mod.entry_points.first)
        counts = entry["spirv"]
        counts.as_h.keys.sort!.should eq(%w[gl metal vulkan])
        counts["vulkan"]["instructions"].should eq(expected.total)
        counts["vulkan"]["branches"].should eq(expected.branches)
        counts["vulkan"]["loops"].should eq(expected.loops)
        counts["vulkan"]["image_writes"].should eq(0)
        counts["vulkan"]["functions"].should eq(expected.functions)
        counts["metal"]["image_reads"].should eq(entry["stage"] == "fragment" ? 1 : 0)
      end
    end
  end

  it "does not emit a partial report when a later directory fails" do
    with_program("invalid shader") do |dir|
      status, output, errors = run(["build", FIXTURE_SHADERS, dir, "--check", "--stats"])
      status.should eq(1)
      output.should be_empty
      errors.should contain("checked surface.slang")
      errors.should contain("probe.slang")
    end
  end

  it "counts the module actually compiled for each backend family" do
    with_program(<<-SLANG) do |dir|
      [[vk::binding(0)]] Sampler2D image;
      [shader("fragment")]
      float4 probeFragment(float4 position : SV_Position) : SV_Target {
          float4 color = image.Sample(position.xy);
      #if GARNET_GL
          color += image.Sample(position.yx);
      #elif GARNET_METAL
          color += image.Sample(position.yx) + image.Sample(-position.xy);
      #endif
          return color;
      }
      SLANG
      status, output, errors = run(["build", "--stats", dir])
      status.should eq(0), errors
      families = JSON.parse(output)["entries"][0]["spirv"]
      families["vulkan"]["image_reads"].should eq(1)
      families["gl"]["image_reads"].should eq(2)
      families["metal"]["image_reads"].should eq(3)
    end
  end
end
