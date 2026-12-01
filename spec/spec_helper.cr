require "spec"
require "file_utils"
require "../src/garnet-shader-compiler"

FIXTURE_SHADERS = File.join(__DIR__, "fixtures", "shaders")

# One Slang global session for the whole suite; creating one is slow.
SLANG = Slang::Compiler.new

# Copies the fixture shader directory into a temporary tree with an empty
# Crystal output directory, yields its shader directory and removes it.
def with_fixture_copy(&)
  root = File.tempname("garnet-shader-compiler-spec")
  shaders = File.join(root, "shaders")
  begin
    Dir.mkdir_p(File.join(root, "src"))
    FileUtils.cp_r(FIXTURE_SHADERS, shaders)
    FileUtils.rm_rf(File.join(shaders, "generated"))
    yield shaders
  ensure
    FileUtils.rm_rf(root)
  end
end

# Writes a single-program shader directory whose program is *source*.
def with_program(source : String, name = "probe", &)
  root = File.tempname("garnet-shader-compiler-spec")
  begin
    Dir.mkdir_p(root)
    File.write(File.join(root, "#{name}.slang"), source)
    File.write(File.join(root, "shaders.json"), %({"namespace": "Probe", "crystal": "src", "programs": ["#{name}.slang"]}))
    yield root
  ensure
    FileUtils.rm_rf(root)
  end
end

def build(dir : String, check = false) : Array(String)
  Garnet::ShaderCompiler::Builder.new(Garnet::ShaderCompiler::Config.load(dir), SLANG, IO::Memory.new).build(check)
end
