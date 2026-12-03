struct _Array_std140_vector_float_2_3
{
    float2 data[3];
};

struct _Array_std140_matrix_float_4_4_2
{
    column_major float4x4 data[2];
};

cbuffer Surface_std140 : register(b2, space0)
{
    column_major float4x4 surface_transform : packoffset(c0);
    float surface_exposure : packoffset(c4);
    float3 surface_tint : packoffset(c5);
    int surface_mode : packoffset(c5.w);
    int surface_lit : packoffset(c6);
    _Array_std140_vector_float_2_3 surface_offsets : packoffset(c7);
    _Array_std140_matrix_float_4_4_2 surface_bones : packoffset(c10);
};


static float4 gl_Position;
static int gl_InstanceIndex;
static float3 position;
static float2 entryPointParam_surfaceVertex_uv;
static float3 entryPointParam_surfaceVertex_normal;

struct SPIRV_Cross_Input
{
    float3 position : TEXCOORD0;
    uint gl_InstanceIndex : SV_InstanceID;
};

struct SPIRV_Cross_Output
{
    float2 entryPointParam_surfaceVertex_uv : TEXCOORD0;
    float3 entryPointParam_surfaceVertex_normal : TEXCOORD1;
    float4 gl_Position : SV_Position;
};

void vert_main()
{
    gl_Position = mul(surface_transform, mul(surface_bones.data[uint(gl_InstanceIndex) % 2u], float4(position, 1.0f)));
    entryPointParam_surfaceVertex_uv = position.xy + surface_offsets.data[uint(gl_InstanceIndex) % 3u];
    entryPointParam_surfaceVertex_normal = float3(0.0f, 0.0f, 1.0f);
}

SPIRV_Cross_Output main(SPIRV_Cross_Input stage_input)
{
    gl_InstanceIndex = int(stage_input.gl_InstanceIndex);
    position = stage_input.position;
    vert_main();
    SPIRV_Cross_Output stage_output;
    stage_output.gl_Position = gl_Position;
    stage_output.entryPointParam_surfaceVertex_uv = entryPointParam_surfaceVertex_uv;
    stage_output.entryPointParam_surfaceVertex_normal = entryPointParam_surfaceVertex_normal;
    return stage_output;
}
