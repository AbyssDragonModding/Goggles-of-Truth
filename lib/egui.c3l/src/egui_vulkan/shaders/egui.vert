#version 450
// egui vertex shader: positions in logical points -> NDC. Vulkan's y axis points down, like egui's.

layout(push_constant) uniform PushConstants {
    vec2 screen_size; // in points
} pc;

layout(location = 0) in vec2 a_pos;   // points
layout(location = 1) in vec2 a_uv;    // normalized texture coordinates
layout(location = 2) in vec4 a_color; // premultiplied sRGBA (R8G8B8A8_UNORM, gamma space)

layout(location = 0) out vec4 v_color;
layout(location = 1) out vec2 v_uv;

void main() {
    gl_Position = vec4(2.0 * a_pos.x / pc.screen_size.x - 1.0,
                       2.0 * a_pos.y / pc.screen_size.y - 1.0,
                       0.0, 1.0);
    v_color = a_color;
    v_uv = a_uv;
}
