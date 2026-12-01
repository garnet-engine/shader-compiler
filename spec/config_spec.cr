require "./spec_helper"

private alias Config = Garnet::ShaderCompiler::Config
private alias Error = Garnet::ShaderCompiler::Error

# *path* as this platform spells it absolutely (a drive letter on Windows).
private def abs(path : String) : String
  File.expand_path(path)
end

describe Garnet::ShaderCompiler::Config do
  it "reads namespace, output directory, programs and includes" do
    config = Config.parse(%({"namespace": "A::B", "crystal": "../src/a", "programs": ["one.slang"], "include": ["../common"]}), "/work/shaders")
    config.namespace.should eq("A::B")
    config.programs.should eq(["one.slang"])
    config.crystal_dir.should eq(abs("/work/src/a"))
    config.generated_dir("one.slang").should eq(File.join(abs("/work/shaders"), "generated", "one"))
    config.search_paths.should eq([abs("/work/shaders"), abs("/work/common")])
    config.source("one.slang").should eq(File.join(abs("/work/shaders"), "one.slang"))
  end

  it "searches extra include paths after its own" do
    config = Config.parse(%({"namespace": "A", "crystal": "src", "programs": ["a.slang"], "include": ["lib"]}), "/work/shaders")
    extended = config.with_includes(["/engine/shaders", "/work/shaders"])
    extended.search_paths.should eq([abs("/work/shaders"), abs("/work/shaders/lib"), abs("/engine/shaders")])
    extended.extra_includes.should eq([abs("/engine/shaders"), abs("/work/shaders")])
    config.search_paths.should eq([abs("/work/shaders"), abs("/work/shaders/lib")])
  end

  it "loads shaders.json from a directory" do
    Config.load(FIXTURE_SHADERS).programs.should eq(["surface.slang"])
    expect_raises(Error, /No shaders.json/) { Config.load(File.join(FIXTURE_SHADERS, "lib")) }
  end

  it "rejects invalid configuration" do
    {
      %(not json)                                                                           => /unexpected/i,
      %([])                                                                                 => /expected an object/,
      %({"namespace": "A", "crystal": "src", "programs": ["a.slang"], "extra": 1})          => /unknown keys extra/,
      %({"crystal": "src", "programs": ["a.slang"]})                                        => /namespace must be a string/,
      %({"namespace": "lower::case", "crystal": "src", "programs": ["a.slang"]})            => /not a Crystal constant path/,
      %({"namespace": "A", "programs": ["a.slang"]})                                        => /crystal must be a directory/,
      %({"namespace": "A", "crystal": "src", "programs": []})                               => /programs is empty/,
      %({"namespace": "A", "crystal": "src", "programs": ["a.hlsl"]})                       => /not a .slang file/,
      %({"namespace": "A", "crystal": "src", "programs": ["sub/a.slang"]})                  => /not a .slang file/,
      %({"namespace": "A", "crystal": "src", "programs": ["a.slang", "a.slang"]})           => /duplicate program/,
      %({"namespace": "A", "crystal": "src", "programs": ["a.slang"], "include": "common"}) => /include must be an array/,
    }.each do |source, message|
      expect_raises(Error, message) { Config.parse(source, "/work/shaders") }
    end
  end
end
