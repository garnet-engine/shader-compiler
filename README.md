# Garnet Shader Compiler

Builds [Slang](https://shader-slang.org) shader programs for every Garnet renderer from one source, and generates a typed Crystal module for each. Everything runs in process: [slang.cr](../slang.cr) compiles, [spirv-cross.cr](../spirv-cross.cr) translates, and [spirv.cr](../spirv.cr) checks the result. No external shader tools are needed.

## Usage

Put a `shaders.json` beside your `.slang` files:

```json
{
  "namespace": "Garnet::Graphics::Shaders",
  "crystal": "../src/garnet-graphics/shaders",
  "programs": ["mesh3d.slang"],
  "include": ["../../shared-shaders"]
}
```

Paths are relative to the directory holding `shaders.json`. Then build:

```sh
garnet shaders build graphics/shaders            # writes artifacts and Crystal modules
garnet shaders build graphics/shaders --check    # exits 3 if anything is stale
```

`garnet shaders` builds this shard's `garnet-shaders` tool on first use and rebuilds it when its sources change. The CLI itself stays free of native dependencies.

Imports resolve against the `shaders.json` directory, then `include`, then the `shaders` directory of every dependency of the project or shard that owns it, which the CLI passes as `--include` options. That is how a game's programs `import garnet.lighting` from the graphics shard without listing paths. Run the tool directly with `--include PATH` to add search paths yourself.

## What a build produces

For each program `NAME.slang`:

| Output | Contents |
| --- | --- |
| `generated/NAME/ENTRY.spv` | SPIR-V 1.3 for Vulkan, with the entry point's own name |
| `generated/NAME/ENTRY.metal`, `ENTRY.ios.metal` | MSL 2.1 for macOS and iOS |
| `generated/NAME/ENTRY.glsl`, `ENTRY.essl` | GLSL 330 core and ESSL 300 |
| `generated/NAME/NAME.json` | Manifest: entry points, resources, GL block names and uniform layouts with Slang user attributes |
| `CRYSTAL/NAME.cr` | `NAMESPACE::Name`: the embedded artifacts and a typed packer per uniform block |

Commit the outputs, so people who use the shaders don't need the compiler. Outputs are deterministic and already formatted, and files a program no longer produces are removed.

### Backends

Each program compiles to SPIR-V once per backend family, with every family macro defined: `GARNET_VULKAN`, `GARNET_METAL` and `GARNET_GL` are each `1` for its own family and `0` otherwise. Branch on them only for real platform differences, such as Vulkan's flipped clip-space Y. Entry points must be the same in every family.

Translation rules:

- Resources keep their SPIR-V binding numbers everywhere. Metal `buffer`, `texture` and `sampler` indices equal them.
- GLSL 330 has no binding qualifiers and links stages by name, so names stand in for bindings: varyings are `garnet_varying<location>` on both sides, uniform blocks `garnet_block<binding>` (also listed in `GL_BLOCKS`) and combined samplers `garnet_sampler<binding>`. A renderer binds each block to the same-numbered block binding and each sampler to the same-numbered texture unit, for any program. GL vertex stages remap depth to -1..1.
- For GL, `NMin`/`NMax`/`NClamp` become plain `min`/`max`/`clamp`. GLSL has no NaN-aware forms and would otherwise emulate them.
- Matrices use column-major layout, matching GLSL: `mul(m, v)` is GLSL's `m * v`.

### Checks

A build fails, naming the program, entry point and backend, when:

- a varying lacks a location;
- a stage uses `BaseInstance`, `BaseVertex` or `DrawIndex`, which need Vulkan draw parameters (use `SV_VulkanInstanceID`);
- any backend's SPIR-V lays out a uniform block differently from Slang's reflection, which would break the shared packer;
- a uniform field is not a scalar, vector, square matrix or array of those;
- Slang reports an error. Its diagnostics are passed through.

## The generated module

```crystal
block = Garnet::Graphics::Shaders::Mesh3D::Draw3D.new
block.view_projection = frame.view_projection   # Mat4 or any Indexable(Float32), column-major
block.set_models(0, transform)                  # array element, bounds-checked
block.tint = StaticArray[1_f32, 1_f32, 1_f32, 1_f32]
upload(block.bytes)                             # std140, Draw3D::SIZE bytes

entry = Garnet::Graphics::Shaders::Mesh3D::MESH3D_FRAGMENT
entry.spirv; entry.metal; entry.metal_ios; entry.metal_function; entry.glsl; entry.essl
Garnet::Graphics::Shaders::Mesh3D::BINDINGS   # => {"base" => 0, "draw" => 2, ...}
Garnet::Graphics::Shaders::Mesh3D::Draw3D::FIELDS.first.attributes # Slang user attributes
```

Setters check component counts, matrix sizes and array bounds. `FIELDS` records each field's type, offset, array length and attributes such as `[Range(0, 4)]` or `[Color]`, for editors and tools.

## Development

```sh
garnet env --for shader-compiler/spec/builder_spec.cr   # prints CRYSTAL_PATH
crystal spec
crystal run src/main.cr -- build spec/fixtures/shaders  # after changing the fixture or the generator
crystal tool format --check src spec
ameba
```

`spec/fixtures/shaders/surface.slang` covers every field kind the generator supports. Its committed output is checked for staleness and loaded at run time by the packer specs.

## License

MIT. See [LICENSE](LICENSE).
