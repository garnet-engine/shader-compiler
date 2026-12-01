// The shader compiler's spec fixture: one uniform block with every field
// kind the code generator handles.
import lib.tone;

[__AttributeUsage(_AttributeTargets.Var)]
struct RangeAttribute { float min; float max; };
[__AttributeUsage(_AttributeTargets.Var)]
struct LabelAttribute { string text; };
[__AttributeUsage(_AttributeTargets.Var)]
struct ColorAttribute {};

struct Surface {
    float4x4 transform;
    [Range(0, 4)] [Label("Exposure")] float exposure;
    [Color] float3 tint;
    int mode;
    bool lit;
    float2 offsets[3];
    float4x4 bones[2];
};

[[vk::binding(0, 0)]] Sampler2D image;
[[vk::binding(2, 0)]] ConstantBuffer<Surface> surface;

struct VertexOutput {
    float4 position : SV_Position;
    [[vk::location(0)]] float2 uv : TEXCOORD0;
    [[vk::location(1)]] float3 normal : NORMAL;
};

[shader("vertex")]
VertexOutput surfaceVertex([[vk::location(0)]] float3 position : POSITION, uint instance : SV_VulkanInstanceID) {
    VertexOutput output;
    float4x4 bone = surface.bones[instance % 2];
    output.position = mul(surface.transform, mul(bone, float4(position, 1.0)));
#if GARNET_VULKAN
    output.position.y = -output.position.y;
#endif
    output.uv = position.xy + surface.offsets[instance % 3];
    output.normal = float3(0.0, 0.0, 1.0);
    return output;
}

[shader("fragment")]
float4 surfaceFragment(VertexOutput input) : SV_Target {
    float3 color = surface.tint * image.Sample(input.uv).rgb;
    if (surface.lit) color *= max(dot(input.normal, float3(0.0, 0.0, 1.0)), 0.0);
    if (surface.mode == 1) color = 1.0 - color;
    return float4(tone(color, surface.exposure), 1.0);
}
