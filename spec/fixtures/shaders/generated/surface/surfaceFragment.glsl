#version 330

struct _Array_std140_vector_float_2_3
{
    vec2 data[3];
};

struct _Array_std140_matrix_float_4_4_2
{
    mat4 data[2];
};

layout(std140) uniform garnet_block2
{
    layout(row_major) mat4 transform;
    float exposure;
    vec3 tint;
    int mode;
    int lit;
    _Array_std140_vector_float_2_3 offsets;
    layout(row_major) _Array_std140_matrix_float_4_4_2 bones;
} surface;

uniform sampler2D garnet_sampler0;

in vec2 garnet_varying0;
in vec3 garnet_varying1;
layout(location = 0) out vec4 entryPointParam_surfaceFragment;

void main()
{
    vec4 _sampled = texture(garnet_sampler0, garnet_varying0);
    vec3 color_1 = surface.tint * _sampled.xyz;
    vec3 color;
    if (surface.lit != 0)
    {
        color = color_1 * max(garnet_varying1.z, 0.0);
    }
    else
    {
        color = color_1;
    }
    if (surface.mode == 1)
    {
        color = vec3(1.0) - color;
    }
    entryPointParam_surfaceFragment = vec4(color * surface.exposure, 1.0);
}

