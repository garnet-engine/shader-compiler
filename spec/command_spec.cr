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
end
