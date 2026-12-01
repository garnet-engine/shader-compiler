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

struct surfaceVertex_out
{
    float2 entryPointParam_surfaceVertex_uv [[user(locn0)]];
    float3 entryPointParam_surfaceVertex_normal [[user(locn1)]];
    float4 gl_Position [[position]];
};

struct surfaceVertex_in
{
    float3 position [[attribute(0)]];
};

vertex surfaceVertex_out surfaceVertex(surfaceVertex_in in [[stage_in]], constant Surface_std140& surface [[buffer(2)]], uint gl_InstanceIndex [[instance_id]])
{
    surfaceVertex_out out = {};
    out.gl_Position = surface.transform * (surface.bones.data[uint(int(gl_InstanceIndex)) % 2u] * float4(in.position, 1.0));
    out.entryPointParam_surfaceVertex_uv = in.position.xy + surface.offsets.data[uint(int(gl_InstanceIndex)) % 3u].xy;
    out.entryPointParam_surfaceVertex_normal = float3(0.0, 0.0, 1.0);
    return out;
}

