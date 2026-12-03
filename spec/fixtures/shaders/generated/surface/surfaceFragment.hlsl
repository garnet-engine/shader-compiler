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

Texture2D<float4> image : register(t0, space0);
SamplerState _image_sampler : register(s0, space0);

static float2 input_uv;
static float3 input_normal;
static float4 entryPointParam_surfaceFragment;

struct SPIRV_Cross_Input
{
    float2 input_uv : TEXCOORD0;
    float3 input_normal : TEXCOORD1;
    float4 garnet_link_position : SV_Position;
};

struct SPIRV_Cross_Output
{
    float4 entryPointParam_surfaceFragment : SV_Target0;
};

void frag_main()
{
    float4 _sampled = image.Sample(_image_sampler, input_uv);
    float3 color_1 = surface_tint * _sampled.xyz;
    float3 color;
    if (surface_lit != 0)
    {
        color = color_1 * max(input_normal.z, 0.0f);
    }
    else
    {
        color = color_1;
    }
    if (surface_mode == 1)
    {
        color = 1.0f.xxx - color;
    }
    entryPointParam_surfaceFragment = float4(color * surface_exposure, 1.0f);
}

SPIRV_Cross_Output main(SPIRV_Cross_Input stage_input)
{
    input_uv = stage_input.input_uv;
    input_normal = stage_input.input_normal;
    frag_main();
    SPIRV_Cross_Output stage_output;
    stage_output.entryPointParam_surfaceFragment = entryPointParam_surfaceFragment;
    return stage_output;
}
