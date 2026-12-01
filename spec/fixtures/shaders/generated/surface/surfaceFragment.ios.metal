#include <metal_stdlib>
#include <simd/simd.h>

using namespace metal;

struct _Array_std140_vector_float_2_3
{
    float4 data[3];
};

struct _Array_std140_matrix_float_4_4_2
{
    float4x4 data[2];
};

struct Surface_std140
{
    float4x4 transform;
    float exposure;
    char _m2_pad[12];
    packed_float3 tint;
    int mode;
    int lit;
    _Array_std140_vector_float_2_3 offsets;
    _Array_std140_matrix_float_4_4_2 bones;
};

struct surfaceFragment_out
{
    float4 entryPointParam_surfaceFragment [[color(0)]];
};

struct surfaceFragment_in
{
    float2 input_uv [[user(locn0)]];
    float3 input_normal [[user(locn1)]];
};

fragment surfaceFragment_out surfaceFragment(surfaceFragment_in in [[stage_in]], constant Surface_std140& surface [[buffer(2)]], texture2d<float> image [[texture(0)]], sampler imageSmplr [[sampler(0)]])
{
    surfaceFragment_out out = {};
    float4 _sampled = image.sample(imageSmplr, in.input_uv);
    float3 color_1 = float3(surface.tint) * _sampled.xyz;
    float3 color;
    if (surface.lit != 0)
    {
        color = color_1 * precise::max(in.input_normal.z, 0.0);
    }
    else
    {
        color = color_1;
    }
    if (surface.mode == 1)
    {
        color = float3(1.0) - color;
    }
    out.entryPointParam_surfaceFragment = float4(color * surface.exposure, 1.0);
    return out;
}

