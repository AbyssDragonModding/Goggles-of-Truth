#version 450
// egui fragment shader: blending happens in gamma space on a UNORM (non-sRGB) framebuffer,
// matching egui_glow's non-sRGB path. Both inputs are premultiplied.

layout(set = 0, binding = 0) uniform sampler2D u_texture;

layout(location = 0) in vec4 v_color;
layout(location = 1) in vec2 v_uv;

layout(location = 0) out vec4 out_color;

void main() {
    out_color = v_color * texture(u_texture, v_uv);
}
