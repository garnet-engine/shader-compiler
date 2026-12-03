require "spec"
require "file_utils"
require "../src/garnet-shader-compiler"

describe "Garnet::ShaderCompiler compute shaders" do
  it "compiles Slang compute entry points with storage buffers and storage images for all backends" do
    dir = File.tempname("garnet-compute-shader-spec")
    Dir.mkdir_p(File.join(dir, "shaders"))
    begin
      File.write(File.join(dir, "shaders", "shaders.json"), <<-JSON)
        {
          "namespace": "ComputeSpec",
          "crystal": "../generated_cr",
          "programs": ["double_values.slang"]
        }
        JSON
      File.write(File.join(dir, "shaders", "double_values.slang"), <<-SLANG)
        struct Params {
            float scale;
            uint count;
        };

        [[vk::binding(0, 0)]] ConstantBuffer<Params> params;
        [[vk::binding(1, 0)]] StructuredBuffer<float4> inputData;
        [[vk::binding(2, 0)]] RWStructuredBuffer<float4> outputData;
        [[vk::binding(3, 0)]] RWTexture2D<float4> outputImage;

        [shader("compute")]
        [numthreads(64, 1, 1)]
        void doubleMain(uint3 tid : SV_DispatchThreadID) {
            if (tid.x >= params.count) return;
            float4 val = inputData[tid.x] * params.scale;
            outputData[tid.x] = val;
            outputImage[int2(tid.x, 0)] = val;
        }
        SLANG

      config = Garnet::ShaderCompiler::Config.load(File.join(dir, "shaders"))
      compiler = Slang::Compiler.new
      begin
        output = IO::Memory.new
        builder = Garnet::ShaderCompiler::Builder.new(config, compiler, output)
        changed = builder.build
        changed.should_not be_empty
      ensure
        compiler.close
      end

      gen_dir = File.join(dir, "shaders", "generated", "double_values")
      File.exists?(File.join(gen_dir, "doubleMain.spv")).should be_true
      File.read(File.join(gen_dir, "doubleMain.metal")).should contain("kernel void doubleMain")
      File.read(File.join(gen_dir, "doubleMain.hlsl")).should contain("register(u2, space0)")
      File.read(File.join(gen_dir, "doubleMain.hlsl")).should contain("register(u3, space0)")
      File.read(File.join(gen_dir, "doubleMain.glsl")).should contain("#version 430")
      File.read(File.join(gen_dir, "doubleMain.essl")).should contain("#version 310 es")

      manifest = JSON.parse(File.read(File.join(gen_dir, "double_values.json")))
      manifest["entries"][0]["stage"].as_s.should eq("compute")
      kinds = manifest["resources"].as_a.to_h { |res| {res["name"].as_s, res["kind"].as_s} }
      kinds["params"].should eq("uniform_block")
      kinds["inputData"].should eq("storage_buffer")
      kinds["outputData"].should eq("rw_storage_buffer")
      kinds["outputImage"].should eq("storage_image")

      crystal_mod = File.read(File.join(dir, "generated_cr", "double_values.cr"))
      crystal_mod.should contain(":compute")
      crystal_mod.should contain(%({"outputData", :uav, 2, 0}))
      crystal_mod.should contain(%({"outputImage", :uav, 3, 0}))
    ensure
      FileUtils.rm_rf(dir)
    end
  end
end
