require "json"
require "compiler/crystal/formatter"
require "slang"
require "spirv"
require "spirv_cross"
require "./garnet-shader-compiler/config"
require "./garnet-shader-compiler/model"
require "./garnet-shader-compiler/reflection"
require "./garnet-shader-compiler/hlsl"
require "./garnet-shader-compiler/translator"
require "./garnet-shader-compiler/codegen"
require "./garnet-shader-compiler/instruction_report"
require "./garnet-shader-compiler/builder"
require "./garnet-shader-compiler/command"

# Builds Slang shader programs for every Garnet renderer backend.
#
# A shard opts in with a `shaders.json` beside its `.slang` sources. Each
# program compiles to SPIR-V for Vulkan once per backend family, with
# `GARNET_VULKAN`, `GARNET_METAL` or `GARNET_GL` defined so one source can
# branch on real platform differences. SPIRV-Cross translates the Metal and
# GL families to MSL (macOS and iOS), GLSL 330 and ESSL 300, and the Metal
# family to HLSL shader model 5.1 for Direct3D 12. Resources keep their
# SPIR-V binding numbers everywhere: Metal buffer, texture and sampler
# indices and HLSL registers equal them, and GL varyings are renamed by
# location.
#
# The build checks that every backend lays out each uniform block exactly as
# Slang reflects it, then writes the artifacts, a reflection manifest and a
# Crystal module that embeds the artifacts and packs each block in a typed
# struct.
module Garnet::ShaderCompiler
  VERSION = "0.1.0"

  class Error < Exception
  end
end
