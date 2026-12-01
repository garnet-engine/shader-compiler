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

layout(location = 0) in vec3 position;
out vec2 garnet_varying0;
out vec3 garnet_varying1;

mat4 spvWorkaroundRowMajor(mat4 wrap) { return wrap; }

void main()
{
    gl_Position = (vec4(position, 1.0) * spvWorkaroundRowMajor(surface.bones.data[uint(gl_InstanceID) % 2u])) * spvWorkaroundRowMajor(surface.transform);
    garnet_varying0 = position.xy + surface.offsets.data[uint(gl_InstanceID) % 3u];
    garnet_varying1 = vec3(0.0, 0.0, 1.0);
    gl_Position.z = 2.0 * gl_Position.z - gl_Position.w;
}

