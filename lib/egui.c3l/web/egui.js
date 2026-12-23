/**
 * egui.js: the JavaScript side of egui_web / eframe::WebRunner (the C3 port of Rust's eframe web
 * target). It
 *
 *  - loads the app's .wasm and provides its `egui` imports (see src/egui_web/web.c3),
 *  - paints egui's meshes with WebGPU like egui-wgpu (or WebGL2 when WebGPU is unavailable),
 *  - forwards DOM input (pointer/touch, wheel, keyboard, clipboard, focus, resize) to the wasm,
 *  - runs the frame loop with requestAnimationFrame, calling the exported `egui_frame` when there
 *    was input or egui asked for a repaint.
 *
 * Usage (see web/index.html):
 *
 *   import { run } from "./egui.js";
 *   run("./app.wasm");                    // calls the app's exported `main`
 *   run("./app.wasm", { forceWebGL: true });
 *   run("./app.wasm", { imports: { app: { draw_triangle } } });   // extra wasm import modules
 *
 * Paint callbacks (egui_web::CallbackFn) run synchronously while egui paints; they draw through
 * the app's own imports, which get the graphics objects from `paintCallbackContext()`.
 */

// ---------------------------------------------------------------------------------- shaders

/** WGSL version of egui-wgpu's egui.wgsl: gamma-space vertex colors, premultiplied alpha. */
const WGSL = /* wgsl */ `
struct VertexOutput {
    @location(0) tex_coord: vec2<f32>,
    @location(1) color: vec4<f32>,          // gamma space 0-1, premultiplied alpha
    @builtin(position) position: vec4<f32>,
};

struct Locals {
    screen_size: vec2<f32>,                 // in points
    _padding: vec2<f32>,
};
@group(0) @binding(0) var<uniform> r_locals: Locals;

@vertex
fn vs_main(
    @location(0) a_pos: vec2<f32>,
    @location(1) a_tex_coord: vec2<f32>,
    @location(2) a_color: vec4<f32>,        // unorm8x4: sRGBA bytes / 255
) -> VertexOutput {
    var out: VertexOutput;
    out.tex_coord = a_tex_coord;
    out.color = a_color;
    out.position = vec4<f32>(
        2.0 * a_pos.x / r_locals.screen_size.x - 1.0,
        1.0 - 2.0 * a_pos.y / r_locals.screen_size.y,
        0.0,
        1.0,
    );
    return out;
}

@group(1) @binding(0) var r_tex_color: texture_2d<f32>;
@group(1) @binding(1) var r_tex_sampler: sampler;

fn linear_from_gamma_rgb(srgb: vec3<f32>) -> vec3<f32> {
    let cutoff = srgb < vec3<f32>(0.04045);
    let lower = srgb / vec3<f32>(12.92);
    let higher = pow((srgb + vec3<f32>(0.055)) / vec3<f32>(1.055), vec3<f32>(2.4));
    return select(higher, lower, cutoff);
}

// The texture is rgba8unorm, so samples are gamma-space too: blend in gamma space like egui.
@fragment
fn fs_main_gamma_framebuffer(in: VertexOutput) -> @location(0) vec4<f32> {
    let tex_gamma = textureSample(r_tex_color, r_tex_sampler, in.tex_coord);
    return in.color * tex_gamma;
}

// For an *-srgb swapchain format: the GPU converts linear -> sRGB when writing.
@fragment
fn fs_main_linear_framebuffer(in: VertexOutput) -> @location(0) vec4<f32> {
    let tex_gamma = textureSample(r_tex_color, r_tex_sampler, in.tex_coord);
    let out_color_gamma = in.color * tex_gamma;
    return vec4<f32>(linear_from_gamma_rgb(out_color_gamma.rgb), out_color_gamma.a);
}
`;

/** GLSL ES 3.0 version of the same shader, for the WebGL2 fallback. */
const GLSL_VS = `#version 300 es
uniform vec2 u_screen_size;
in vec2 a_pos;
in vec2 a_tc;
in vec4 a_srgba;
out vec4 v_rgba;
out vec2 v_tc;
void main() {
    gl_Position = vec4(2.0 * a_pos.x / u_screen_size.x - 1.0, 1.0 - 2.0 * a_pos.y / u_screen_size.y, 0.0, 1.0);
    v_rgba = a_srgba;
    v_tc = a_tc;
}`;
const GLSL_FS = `#version 300 es
precision mediump float;
uniform sampler2D u_sampler;
in vec4 v_rgba;
in vec2 v_tc;
out vec4 f_color;
void main() {
    f_color = v_rgba * texture(u_sampler, v_tc);
}`;

// Paint command opcodes (src/egui_web/paint.c3).
const CMD_END = 0, CMD_BEGIN = 1, CMD_SET_TEXTURE = 2, CMD_DRAW = 3, CMD_FREE_TEXTURE = 4, CMD_CALLBACK = 5;
const VERTEX_SIZE = 20;

/** What a running paint callback may draw with; null outside a callback. */
let callbackContext = null;

/**
 * The graphics objects of the paint callback that is running (null outside one), for the app's
 * own wasm imports: `{ api: "webgpu", device, pass, format, viewport, clip }` (draw into `pass`) or
 * `{ api: "webgl2", gl, viewport, clip }`. `viewport` and `clip` are [x, y, w, h] in physical
 * pixels, top-left origin. The viewport and scissor are already set; egui restores its own state
 * after the callback.
 */
export function paintCallbackContext() {
    return callbackContext;
}

/** Smallest power of two that is at least `n`. */
function nextPow2(n) {
    let p = 1024;
    while (p < n) p *= 2;
    return p;
}

/** Map key of an egui TextureId (kind + 64-bit id). */
function texKey(kind, lo, hi) {
    return kind + ":" + lo + ":" + hi;
}

/**
 * Walk the command buffer at `ptr` (in u32 words) and call the painter's handlers;
 * `invokeCallback(index)` runs paint callback `index` in the wasm.
 */
function runCommands(memory, ptr, count, p, invokeCallback) {
    const u32 = new Uint32Array(memory.buffer, ptr, count);
    const f32 = new Float32Array(memory.buffer, ptr, count);
    let i = 0;
    while (i < count) {
        switch (u32[i]) {
            case CMD_BEGIN: {
                const c = u32[i + 3];
                p.begin({
                    clear: [(c & 255) / 255, ((c >>> 8) & 255) / 255, ((c >>> 16) & 255) / 255, (c >>> 24) / 255],
                    ppp: f32[i + 4],
                    vertexPtr: u32[i + 5], vertexCount: u32[i + 6],
                    indexPtr: u32[i + 7], indexCount: u32[i + 8],
                });
                i += 9;
                break;
            }
            case CMD_SET_TEXTURE:
                p.setTexture(texKey(u32[i + 1], u32[i + 2], u32[i + 3]), {
                    hasPos: u32[i + 4] !== 0, x: u32[i + 5], y: u32[i + 6], w: u32[i + 7], h: u32[i + 8],
                    mag: u32[i + 9], min: u32[i + 10], wrap: u32[i + 11], pixelsPtr: u32[i + 12],
                });
                i += 13;
                break;
            case CMD_DRAW:
                p.draw(texKey(u32[i + 1], u32[i + 2], u32[i + 3]),
                    u32[i + 4], u32[i + 5], u32[i + 6], u32[i + 7], u32[i + 8], u32[i + 9]);
                i += 10;
                break;
            case CMD_CALLBACK: {
                const index = u32[i + 1];
                const viewport = [u32[i + 2], u32[i + 3], u32[i + 4], u32[i + 5]];
                const clip = [u32[i + 6], u32[i + 7], u32[i + 8], u32[i + 9]];
                i += 10;
                p.callback(viewport, clip, () => invokeCallback(index));
                break;
            }
            case CMD_FREE_TEXTURE:
                p.end();
                p.freeTexture(texKey(u32[i + 1], u32[i + 2], u32[i + 3]));
                i += 4;
                break;
            case CMD_END:
                p.end();
                return;
            default:
                throw new Error("egui.js: bad paint command " + u32[i]);
        }
    }
    p.end();
}

/** Clamp a scissor rect to the target; null if empty. */
function clampScissor(x, y, w, h, tw, th) {
    const x0 = Math.min(x, tw), y0 = Math.min(y, th);
    const x1 = Math.min(x + w, tw), y1 = Math.min(y + h, th);
    if (x1 <= x0 || y1 <= y0) return null;
    return [x0, y0, x1 - x0, y1 - y0];
}

// ---------------------------------------------------------------------------------- WebGPU

/** egui-wgpu's Renderer, for one canvas. */
class WebGpuPainter {
    constructor(canvas, device, adapterName, memory) {
        this.api = 1;
        this.canvas = canvas;
        this.device = device;
        this.memory = memory;
        this.adapterName = adapterName;
        this.maxTextureSide = device.limits.maxTextureDimension2D;
        this.context = canvas.getContext("webgpu");
        if (!this.context) throw new Error("no webgpu canvas context");
        this.format = navigator.gpu.getPreferredCanvasFormat();
        this.context.configure({ device, format: this.format, alphaMode: "opaque" });
        const srgb = this.format.endsWith("-srgb");
        this.srgb = srgb;

        const module = device.createShaderModule({ label: "egui", code: WGSL });
        this.uniformBuffer = device.createBuffer({ label: "egui uniforms", size: 16, usage: GPUBufferUsage.UNIFORM | GPUBufferUsage.COPY_DST });
        const uniformLayout = device.createBindGroupLayout({
            entries: [{ binding: 0, visibility: GPUShaderStage.VERTEX, buffer: { type: "uniform" } }],
        });
        this.textureLayout = device.createBindGroupLayout({
            entries: [
                { binding: 0, visibility: GPUShaderStage.FRAGMENT, texture: { sampleType: "float" } },
                { binding: 1, visibility: GPUShaderStage.FRAGMENT, sampler: { type: "filtering" } },
            ],
        });
        this.uniformBindGroup = device.createBindGroup({
            layout: uniformLayout,
            entries: [{ binding: 0, resource: { buffer: this.uniformBuffer } }],
        });
        this.pipeline = device.createRenderPipeline({
            label: "egui",
            layout: device.createPipelineLayout({ bindGroupLayouts: [uniformLayout, this.textureLayout] }),
            vertex: {
                module, entryPoint: "vs_main",
                buffers: [{
                    arrayStride: VERTEX_SIZE, stepMode: "vertex",
                    attributes: [
                        { shaderLocation: 0, offset: 0, format: "float32x2" },
                        { shaderLocation: 1, offset: 8, format: "float32x2" },
                        { shaderLocation: 2, offset: 16, format: "unorm8x4" },
                    ],
                }],
            },
            primitive: { topology: "triangle-list", cullMode: "none" },
            fragment: {
                module, entryPoint: srgb ? "fs_main_linear_framebuffer" : "fs_main_gamma_framebuffer",
                targets: [{
                    format: this.format,
                    blend: {
                        color: { srcFactor: "one", dstFactor: "one-minus-src-alpha", operation: "add" },
                        alpha: { srcFactor: "one-minus-dst-alpha", dstFactor: "one", operation: "add" },
                    },
                    writeMask: GPUColorWrite.ALL,
                }],
            },
        });
        this.vertexBuffer = null;
        this.indexBuffer = null;
        this.textures = new Map();   // key -> { texture, bindGroup, w, h }
        this.samplers = new Map();
        this.pass = null;
    }

    /** The sampler for these texture options (cached). */
    sampler(mag, min, wrap) {
        /** A keydown/keyup handler. */
        const key = mag * 9 + min * 3 + wrap;
        let s = this.samplers.get(key);
        if (!s) {
            const mode = ["clamp-to-edge", "repeat", "mirror-repeat"][wrap] || "clamp-to-edge";
            s = this.device.createSampler({
                magFilter: mag === 0 ? "nearest" : "linear",
                minFilter: min === 0 ? "nearest" : "linear",
                addressModeU: mode, addressModeV: mode,
            });
            this.samplers.set(key, s);
        }
        return s;
    }

    /** Return `buffer`, or a larger replacement if it is smaller than `size`. */
    ensureBuffer(buffer, size, usage, label) {
        if (buffer && buffer.size >= size) return buffer;
        if (buffer) buffer.destroy();
        return this.device.createBuffer({ label, size: nextPow2(size), usage: usage | GPUBufferUsage.COPY_DST });
    }

    /** Start a frame: resize, upload the meshes and clear. */
    begin(b) {
        const q = this.device.queue;
        this.width = this.canvas.width;
        this.height = this.canvas.height;
        this.frame = b;
        q.writeBuffer(this.uniformBuffer, 0, new Float32Array([this.width / b.ppp, this.height / b.ppp, 0, 0]));
        if (b.vertexCount > 0) {
            this.vertexBuffer = this.ensureBuffer(this.vertexBuffer, b.vertexCount * VERTEX_SIZE, GPUBufferUsage.VERTEX, "egui vertices");
            this.indexBuffer = this.ensureBuffer(this.indexBuffer, b.indexCount * 4, GPUBufferUsage.INDEX, "egui indices");
            q.writeBuffer(this.vertexBuffer, 0, this.memory.buffer, b.vertexPtr, b.vertexCount * VERTEX_SIZE);
            q.writeBuffer(this.indexBuffer, 0, this.memory.buffer, b.indexPtr, b.indexCount * 4);
        }
        this.pass = null;
    }

    /** Create or (partially) update a texture (TexturesDelta::set). */
    setTexture(key, t) {
        const q = this.device.queue;
        let entry = this.textures.get(key);
        if (!t.hasPos) {
            if (entry) entry.texture.destroy();
            const texture = this.device.createTexture({
                label: "egui texture " + key,
                size: [t.w, t.h],
                format: "rgba8unorm",
                usage: GPUTextureUsage.TEXTURE_BINDING | GPUTextureUsage.COPY_DST,
            });
            const bindGroup = this.device.createBindGroup({
                layout: this.textureLayout,
                entries: [
                    { binding: 0, resource: texture.createView() },
                    { binding: 1, resource: this.sampler(t.mag, t.min, t.wrap) },
                ],
            });
            entry = { texture, bindGroup, w: t.w, h: t.h };
            this.textures.set(key, entry);
        }
        if (!entry || t.w === 0 || t.h === 0) return;
        q.writeTexture(
            { texture: entry.texture, origin: [t.x, t.y] },
            this.memory.buffer,
            { offset: t.pixelsPtr, bytesPerRow: t.w * 4, rowsPerImage: t.h },
            [t.w, t.h],
        );
    }

    /** Open the render pass of this frame. */
    startPass() {
        const b = this.frame;
        this.encoder = this.device.createCommandEncoder({ label: "egui" });
        const pre = (v) => this.srgb ? Math.pow(v, 2.2) : v;   // clear color is gamma space
        this.pass = this.encoder.beginRenderPass({
            colorAttachments: [{
                view: this.context.getCurrentTexture().createView(),
                clearValue: { r: pre(b.clear[0]), g: pre(b.clear[1]), b: pre(b.clear[2]), a: b.clear[3] },
                loadOp: "clear",
                storeOp: "store",
            }],
        });
        this.bindState();
    }

    /** Set egui's pipeline, bind groups, buffers and the full-target viewport (again after a callback). */
    bindState() {
        this.pass.setViewport(0, 0, this.width, this.height, 0, 1);
        this.pass.setPipeline(this.pipeline);
        this.pass.setBindGroup(0, this.uniformBindGroup);
        if (this.frame.vertexCount > 0) {
            this.pass.setVertexBuffer(0, this.vertexBuffer);
            this.pass.setIndexBuffer(this.indexBuffer, "uint32");
        }
    }

    /**
     * Run a paint callback inside the render pass (egui-wgpu's CallbackTrait::paint): the viewport
     * is the callback rect (already clamped to the canvas; WebGPU requires that), the scissor its
     * clip rect.
     */
    callback(viewport, clip, invoke) {
        if (!this.pass) this.startPass();
        const r = clampScissor(clip[0], clip[1], clip[2], clip[3], this.width, this.height);
        const x0 = Math.min(Math.max(viewport[0], 0), this.width), y0 = Math.min(Math.max(viewport[1], 0), this.height);
        const x1 = Math.min(Math.max(viewport[0] + viewport[2], 0), this.width), y1 = Math.min(Math.max(viewport[1] + viewport[3], 0), this.height);
        if (!r || x1 <= x0 || y1 <= y0) return;
        this.pass.setViewport(x0, y0, x1 - x0, y1 - y0, 0, 1);
        this.pass.setScissorRect(r[0], r[1], r[2], r[3]);
        callbackContext = { api: "webgpu", device: this.device, pass: this.pass, format: this.format, viewport, clip };
        try {
            invoke();
        } finally {
            callbackContext = null;
            this.bindState();
        }
    }

    /** Draw one clipped mesh. */
    draw(key, x, y, w, h, first, count) {
        if (!this.pass) this.startPass();
        const tex = this.textures.get(key);
        const r = clampScissor(x, y, w, h, this.width, this.height);
        if (!tex || !r) return;
        this.pass.setScissorRect(r[0], r[1], r[2], r[3]);
        this.pass.setBindGroup(1, tex.bindGroup);
        this.pass.drawIndexed(count, 1, first, 0, 0);
    }

    /** Finish and submit the frame. */
    end() {
        if (!this.frame) return;
        if (!this.pass) this.startPass();
        this.pass.end();
        this.device.queue.submit([this.encoder.finish()]);
        this.pass = null;
        this.frame = null;
    }

    /** Free a texture (TexturesDelta::free). */
    freeTexture(key) {
        const entry = this.textures.get(key);
        if (entry) {
            entry.texture.destroy();   // destroyed once the submitted work is done
            this.textures.delete(key);
        }
    }

    /** Release all GPU resources. */
    destroy() {
        for (const t of this.textures.values()) t.texture.destroy();
        this.textures.clear();
        this.vertexBuffer?.destroy();
        this.indexBuffer?.destroy();
        this.uniformBuffer.destroy();
        this.context.unconfigure();
    }
}

// ---------------------------------------------------------------------------------- WebGL2

/** The WebGL2 fallback (like egui_glow on the web). */
class WebGlPainter {
    constructor(canvas, memory) {
        this.api = 2;
        this.canvas = canvas;
        this.memory = memory;
        const gl = canvas.getContext("webgl2", { alpha: false, antialias: false, depth: false, premultipliedAlpha: true, preserveDrawingBuffer: false });
        if (!gl) throw new Error("no webgl2");
        this.gl = gl;
        this.adapterName = "WebGL2" + (gl.getParameter(gl.RENDERER) ? " (" + gl.getParameter(gl.RENDERER) + ")" : "");
        this.maxTextureSide = gl.getParameter(gl.MAX_TEXTURE_SIZE);
        const compile = (type, src) => {
            const s = gl.createShader(type);
            gl.shaderSource(s, src);
            gl.compileShader(s);
            if (!gl.getShaderParameter(s, gl.COMPILE_STATUS)) throw new Error(gl.getShaderInfoLog(s));
            return s;
        };
        const prog = gl.createProgram();
        gl.attachShader(prog, compile(gl.VERTEX_SHADER, GLSL_VS));
        gl.attachShader(prog, compile(gl.FRAGMENT_SHADER, GLSL_FS));
        gl.bindAttribLocation(prog, 0, "a_pos");
        gl.bindAttribLocation(prog, 1, "a_tc");
        gl.bindAttribLocation(prog, 2, "a_srgba");
        gl.linkProgram(prog);
        if (!gl.getProgramParameter(prog, gl.LINK_STATUS)) throw new Error(gl.getProgramInfoLog(prog));
        this.program = prog;
        this.uScreenSize = gl.getUniformLocation(prog, "u_screen_size");
        this.uSampler = gl.getUniformLocation(prog, "u_sampler");
        this.vao = gl.createVertexArray();
        this.vbo = gl.createBuffer();
        this.ebo = gl.createBuffer();
        gl.bindVertexArray(this.vao);
        gl.bindBuffer(gl.ARRAY_BUFFER, this.vbo);
        gl.enableVertexAttribArray(0);
        gl.vertexAttribPointer(0, 2, gl.FLOAT, false, VERTEX_SIZE, 0);
        gl.enableVertexAttribArray(1);
        gl.vertexAttribPointer(1, 2, gl.FLOAT, false, VERTEX_SIZE, 8);
        gl.enableVertexAttribArray(2);
        gl.vertexAttribPointer(2, 4, gl.UNSIGNED_BYTE, true, VERTEX_SIZE, 16);
        gl.bindBuffer(gl.ELEMENT_ARRAY_BUFFER, this.ebo);
        gl.bindVertexArray(null);
        this.textures = new Map();   // key -> { tex, w, h }
        this.frame = null;
    }

    /** Start a frame: resize, upload the meshes and clear. */
    begin(b) {
        const gl = this.gl;
        this.width = this.canvas.width;
        this.height = this.canvas.height;
        this.frame = b;
        gl.bindFramebuffer(gl.FRAMEBUFFER, null);
        gl.viewport(0, 0, this.width, this.height);
        gl.disable(gl.SCISSOR_TEST);
        gl.colorMask(true, true, true, true);
        gl.clearColor(b.clear[0], b.clear[1], b.clear[2], b.clear[3]);
        gl.clear(gl.COLOR_BUFFER_BIT);
        this.bindState();
        const mem = this.memory.buffer;
        gl.bindBuffer(gl.ARRAY_BUFFER, this.vbo);
        gl.bufferData(gl.ARRAY_BUFFER, new Uint8Array(mem, b.vertexPtr, b.vertexCount * VERTEX_SIZE), gl.STREAM_DRAW);
        gl.bufferData(gl.ELEMENT_ARRAY_BUFFER, new Uint8Array(mem, b.indexPtr, b.indexCount * 4), gl.STREAM_DRAW);
    }

    /** Set egui's GL state (egui_glow's prepare_painting; again after a callback). */
    bindState() {
        const gl = this.gl, b = this.frame;
        gl.bindFramebuffer(gl.FRAMEBUFFER, null);
        gl.viewport(0, 0, this.width, this.height);
        gl.enable(gl.SCISSOR_TEST);
        gl.disable(gl.CULL_FACE);
        gl.disable(gl.DEPTH_TEST);
        gl.disable(gl.STENCIL_TEST);
        gl.colorMask(true, true, true, true);
        gl.enable(gl.BLEND);
        gl.blendEquationSeparate(gl.FUNC_ADD, gl.FUNC_ADD);
        gl.blendFuncSeparate(gl.ONE, gl.ONE_MINUS_SRC_ALPHA, gl.ONE_MINUS_DST_ALPHA, gl.ONE);
        gl.useProgram(this.program);
        gl.uniform2f(this.uScreenSize, this.width / b.ppp, this.height / b.ppp);
        gl.uniform1i(this.uSampler, 0);
        gl.activeTexture(gl.TEXTURE0);
        gl.bindVertexArray(this.vao);
        gl.bindBuffer(gl.ARRAY_BUFFER, this.vbo);
    }

    /** Run a paint callback (egui_glow's CallbackFn): viewport = callback rect, scissor = clip rect. */
    callback(viewport, clip, invoke) {
        const gl = this.gl;
        const r = clampScissor(clip[0], clip[1], clip[2], clip[3], this.width, this.height);
        if (!r || !this.frame) return;
        gl.viewport(viewport[0], this.height - viewport[1] - viewport[3], viewport[2], viewport[3]);   // GL's origin is bottom-left
        gl.scissor(r[0], this.height - r[1] - r[3], r[2], r[3]);
        callbackContext = { api: "webgl2", gl, viewport, clip };
        try {
            invoke();
        } finally {
            callbackContext = null;
            this.bindState();
        }
    }

    /** Create or (partially) update a texture (TexturesDelta::set). */
    setTexture(key, t) {
        const gl = this.gl;
        let entry = this.textures.get(key);
        const pixels = new Uint8Array(this.memory.buffer, t.pixelsPtr, t.w * t.h * 4);
        gl.pixelStorei(gl.UNPACK_ALIGNMENT, 1);
        if (!t.hasPos) {
            if (!entry) {
                entry = { tex: gl.createTexture() };
                this.textures.set(key, entry);
            }
            entry.w = t.w;
            entry.h = t.h;
            gl.bindTexture(gl.TEXTURE_2D, entry.tex);
            const wrap = [gl.CLAMP_TO_EDGE, gl.REPEAT, gl.MIRRORED_REPEAT][t.wrap] || gl.CLAMP_TO_EDGE;
            gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, t.mag === 0 ? gl.NEAREST : gl.LINEAR);
            gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, t.min === 0 ? gl.NEAREST : gl.LINEAR);
            gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_S, wrap);
            gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_T, wrap);
            gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA8, t.w, t.h, 0, gl.RGBA, gl.UNSIGNED_BYTE, pixels);
        } else if (entry) {
            gl.bindTexture(gl.TEXTURE_2D, entry.tex);
            gl.texSubImage2D(gl.TEXTURE_2D, 0, t.x, t.y, t.w, t.h, gl.RGBA, gl.UNSIGNED_BYTE, pixels);
        }
    }

    /** Draw one clipped mesh. */
    draw(key, x, y, w, h, first, count) {
        const gl = this.gl;
        const entry = this.textures.get(key);
        const r = clampScissor(x, y, w, h, this.width, this.height);
        if (!entry || !r) return;
        gl.scissor(r[0], this.height - r[1] - r[3], r[2], r[3]);   // GL's origin is bottom-left
        gl.bindTexture(gl.TEXTURE_2D, entry.tex);
        gl.drawElements(gl.TRIANGLES, count, gl.UNSIGNED_INT, first * 4);
    }

    /** Finish and submit the frame. */
    end() {
        if (!this.frame) return;
        this.gl.disable(this.gl.SCISSOR_TEST);
        this.gl.bindVertexArray(null);
        this.frame = null;
    }

    /** Free a texture (TexturesDelta::free). */
    freeTexture(key) {
        const entry = this.textures.get(key);
        if (entry) {
            this.gl.deleteTexture(entry.tex);
            this.textures.delete(key);
        }
    }

    /** Release all GPU resources. */
    destroy() {
        for (const e of this.textures.values()) this.gl.deleteTexture(e.tex);
        this.textures.clear();
    }
}

// ---------------------------------------------------------------------------------- runner

const encoder = new TextEncoder();
const decoder = new TextDecoder();

/**
 * Load `wasmUrl`, prepare WebGPU (or WebGL2) and call the app's exported `main`, which starts an
 * eframe::WebRunner on its canvas.
 * @param {string} wasmUrl
 * @param {{forceWebGL?: boolean, imports?: Object<string, Object>}} options  `imports`: extra wasm
 *   import modules of the app (e.g. what its paint callbacks call)
 */
export async function run(wasmUrl, options = {}) {
    let ex = null;           // wasm exports
    let memory = null;
    let canvas = null;
    let agent = null;        // the hidden <input> that receives text (eframe's "text agent")
    let viewsContainer = null; // the <div> before the canvas for embedded views below egui (EmbeddedViews.container)
    let viewsParent = null;  // the canvas' parent when the <div> was made
    let composing = false;   // an IME composition is running in the agent
    let dropComposition = false; // egui interrupted the composition: its result gives no text
    let lastPointerType = "mouse";
    let pressPending = false; // a pointerdown that egui has not seen in a frame yet
    let painter = null;
    let raf = 0;
    let dirty = true;
    let nextFrameAt = null;  // performance.now() of the next frame egui wants, null = on input
    let lastCss = [0, 0, 0];
    let failed = false;
    const listeners = [];
    const lineBuffers = { 1: "", 2: "" };

    // WebGPU needs async setup: do it before the app starts (js_start must be synchronous).
    let gpu = null;
    if (!options.forceWebGL && navigator.gpu) {
        try {
            const adapter = await navigator.gpu.requestAdapter({ powerPreference: "high-performance" });
            if (adapter) {
                const device = await adapter.requestDevice();
                const info = adapter.info || {};
                const name = info.description || [info.vendor, info.architecture].filter(Boolean).join(" ") || "WebGPU";
                gpu = { adapter, device, name: "WebGPU (" + name + ")" };
                device.lost.then((e) => console.error("egui: WebGPU device lost:", e.message));
            }
        } catch (e) {
            console.warn("egui: WebGPU unavailable, using WebGL2:", e);
        }
    }

    /** Decode a UTF-8 string from wasm memory. */
    const str = (ptr, len) => decoder.decode(new Uint8Array(memory.buffer, ptr, len));

    /** Write strings into the wasm scratch buffer; returns their byte lengths. */
    function writeScratch(...strings) {
        const bytes = strings.map((s) => encoder.encode(s));
        const total = bytes.reduce((n, b) => n + b.length, 0);
        const ptr = ex.egui_scratch(Math.max(total, 1));
        const view = new Uint8Array(memory.buffer, ptr, total);
        let off = 0;
        for (const b of bytes) {
            view.set(b, off);
            off += b.length;
        }
        return bytes.map((b) => b.length);
    }

    /** Report a fatal error once and stop running frames. */
    function fail(e) {
        if (failed) return;
        failed = true;
        cancelAnimationFrame(raf);
        console.error("egui: the app crashed:", e);
        const div = document.getElementById("loading_text") || document.body.appendChild(document.createElement("div"));
        div.className = "centered";
        div.style.display = "";
        div.textContent = "The app has crashed. See the developer console for details.";
    }

    /** Call into wasm for an input event, then schedule a frame. */
    function input(fn) {
        if (failed || !ex) return;
        try {
            fn();
        } catch (e) {
            fail(e);
        }
        dirty = true;
    }

    /** Forward the modifier keys of an event to egui. */
    function modifiers(e) {
        ex.egui_on_modifiers((e.altKey ? 1 : 0) | (e.ctrlKey ? 2 : 0) | (e.shiftKey ? 4 : 0) | (e.metaKey ? 8 : 0));
    }

    /** Pointer position of an event, in points relative to the canvas. */
    function pos(e) {
        const r = canvas.getBoundingClientRect();
        return [e.clientX - r.left, e.clientY - r.top];
    }

    /** addEventListener that is remembered for removal. */
    function on(target, type, fn, opts) {
        target.addEventListener(type, fn, opts);
        listeners.push([target, type, fn, opts]);
    }

    let reportedFocus = null;
    /** Tell egui when the canvas gains or loses focus. */
    function reportFocus() {
        const f = focused();
        if (f !== reportedFocus) {
            reportedFocus = f;
            input(() => ex.egui_on_focus(f ? 1 : 0));
        }
    }

    /** Resize the canvas backing store when its CSS size or the pixel ratio changes. */
    function checkResize() {
        const r = canvas.getBoundingClientRect();
        const dpr = window.devicePixelRatio || 1;
        if (r.width === lastCss[0] && r.height === lastCss[1] && dpr === lastCss[2]) return;
        lastCss = [r.width, r.height, dpr];
        canvas.width = Math.max(1, Math.round(r.width * dpr));
        canvas.height = Math.max(1, Math.round(r.height * dpr));
        input(() => ex.egui_on_resize(r.width, r.height, dpr));
    }

    /** The requestAnimationFrame loop. */
    function tick() {
        raf = requestAnimationFrame(tick);
        checkResize();
        const now = performance.now();
        if (!dirty && (nextFrameAt === null || now < nextFrameAt)) return;
        runFrame(now);
    }

    // Persistence: save the app's Storage when the page goes away (eframe::WebRunner.save).
    window.addEventListener("pagehide", () => { try { ex?.egui_save?.(); } catch (e) { console.warn("egui: save failed:", e); } });

    /** Run one egui frame now and note when the next one is wanted. */
    function runFrame(now) {
        if (failed) return;
        dirty = false;
        pressPending = false;
        placeViewsContainer();
        try {
            const wait = ex.egui_frame(1);
            nextFrameAt = wait < 0 ? null : now + wait * 1000;
        } catch (e) {
            fail(e);
        }
    }

    /**
     * The text agent: a transparent <input> over the canvas that has the keyboard focus. Hardware
     * keys arrive as keydown (egui gets Key + Text events from them, and the default action is
     * prevented); IME compositions, on-screen keyboards and inserted text arrive as `input`.
     */
    function createTextAgent() {
        agent = document.createElement("input");
        agent.type = "text";
        agent.id = "egui_text_agent";
        agent.autocapitalize = "off";
        agent.autocomplete = "off";
        agent.spellcheck = false;
        agent.setAttribute("aria-hidden", "true");
        Object.assign(agent.style, {
            position: "absolute", left: "0px", top: "0px", width: "1px", height: "1px",
            opacity: "0", border: "none", padding: "0", outline: "none", background: "transparent",
            caretColor: "transparent", pointerEvents: "none", zIndex: "-1",
        });
        canvas.insertAdjacentElement("afterend", agent);
    }

    /** True if the canvas or the text agent has the keyboard focus. */
    const focused = () => document.activeElement === canvas || document.activeElement === agent;

    /** Give the text agent the keyboard focus. */
    function focusAgent() {
        agent.focus({ preventScroll: true });
    }

    /** Keep the top left corner of the embedded views' <div> on the canvas' top left corner. */
    function placeViewsContainer() {
        if (!viewsContainer || !canvas) return;
        const left = canvas.offsetLeft + "px", top = canvas.offsetTop + "px";
        if (viewsContainer.style.left !== left) viewsContainer.style.left = left;
        if (viewsContainer.style.top !== top) viewsContainer.style.top = top;
    }

    /** Hook up the DOM events of the canvas and the text agent. */
    function installListeners() {
        canvas.tabIndex = 0;
        createTextAgent();
        on(canvas, "pointerdown", (e) => {
            lastPointerType = e.pointerType;
            // Touch: only show the on-screen keyboard when egui wants text (see js_text_agent).
            if (e.pointerType !== "touch") focusAgent();
            canvas.setPointerCapture?.(e.pointerId);
            const [x, y] = pos(e);
            input(() => { modifiers(e); ex.egui_on_pointer_button(x, y, e.button, 1); });
            pressPending = true;
            e.preventDefault();
        });
        on(canvas, "pointerup", (e) => {
            const [x, y] = pos(e);
            // A press and release in the same frame (fast taps, automation) would reach egui as
            // one batch, which some widgets don't treat as a click: let egui see the press first.
            if (pressPending) runFrame(performance.now());
            input(() => {
                modifiers(e);
                ex.egui_on_pointer_button(x, y, e.button, 0);
                if (e.pointerType === "touch") ex.egui_on_pointer_leave();   // touch has no hover
            });
            e.preventDefault();
        });
        on(canvas, "pointercancel", () => input(() => ex.egui_on_pointer_leave()));
        on(canvas, "pointermove", (e) => {
            const [x, y] = pos(e);
            input(() => { modifiers(e); ex.egui_on_pointer_move(x, y); });
            e.preventDefault();
        });
        on(canvas, "pointerleave", (e) => {
            if (e.pointerType !== "touch") input(() => ex.egui_on_pointer_leave());
        });
        on(canvas, "contextmenu", (e) => e.preventDefault());
        on(canvas, "wheel", (e) => {
            input(() => { modifiers(e); ex.egui_on_wheel(e.deltaMode, e.deltaX, e.deltaY); });
            e.preventDefault();
        }, { passive: false });
        /** A keydown/keyup handler. */
        const key = (pressed) => (e) => {
            // IME / Android virtual keyboards: the text comes through the agent's input events.
            if (e.isComposing || e.keyCode === 229 || e.key === "Unidentified" || e.key === "Process") return;
            let prevent = 2;
            input(() => {
                modifiers(e);
                const [kl, cl] = writeScratch(e.key || "", e.code || "");
                prevent = ex.egui_on_key(kl, cl, pressed, e.repeat ? 1 : 0);
            });
            if (prevent & 1) e.preventDefault();
            if (prevent & 2) e.stopPropagation();
        };
        for (const target of [canvas, agent]) {
            on(target, "keydown", key(1));
            on(target, "keyup", key(0));
            // Report focus changes after they settle (moving between canvas and agent is no change).
            on(target, "focus", () => setTimeout(reportFocus));
            on(target, "blur", () => setTimeout(reportFocus));
        }
        on(agent, "compositionstart", () => { composing = true; dropComposition = false; });
        on(agent, "compositionend", (e) => {
            composing = false;
            const text = dropComposition ? "" : (e.data || agent.value);
            dropComposition = false;
            agent.value = "";
            if (text) input(() => { const [len] = writeScratch(text); ex.egui_on_text(len); });
        });
        on(agent, "input", (e) => {
            if (composing || e.isComposing) return;
            const text = agent.value;
            agent.value = "";
            if (text) input(() => { const [len] = writeScratch(text); ex.egui_on_text(len); });
        });
        on(document, "copy", (e) => { if (focused()) { input(() => ex.egui_on_copy()); e.preventDefault(); } });
        on(document, "cut", (e) => { if (focused()) { input(() => ex.egui_on_cut()); e.preventDefault(); } });
        on(document, "paste", (e) => {
            if (!focused()) return;
            const text = e.clipboardData?.getData("text/plain") || "";
            input(() => { const [len] = writeScratch(text); ex.egui_on_paste(len); });
            e.preventDefault();
        });
        on(window, "resize", () => { dirty = true; placeViewsContainer(); });
    }

    const imports = {
        egui: {
            js_now: () => performance.now(),
            js_paint: (ptr, count) => runCommands(memory, ptr, count, painter, (index) => ex.egui_paint_callback(index)),
            js_start: (idPtr, idLen, forceWebGL) => {
                const id = str(idPtr, idLen);
                canvas = document.getElementById(id);
                if (!(canvas instanceof HTMLCanvasElement)) {
                    console.error("egui: no <canvas id=\"" + id + "\">");
                    return 0;
                }
                try {
                    painter = (gpu && !forceWebGL) ? new WebGpuPainter(canvas, gpu.device, gpu.name, memory) : null;
                } catch (e) {
                    console.warn("egui: WebGPU canvas setup failed, using WebGL2:", e);
                    painter = null;
                }
                if (!painter) {
                    try {
                        painter = new WebGlPainter(canvas, memory);
                    } catch (e) {
                        console.error("egui: neither WebGPU nor WebGL2 is available:", e);
                        return 0;
                    }
                }
                console.info("egui: painting with " + painter.adapterName);
                // eframe makes the container of the embedded views below egui at startup, next to the canvas.
                if (canvas.parentElement) {
                    viewsContainer = document.createElement("div");
                    viewsContainer.id = id + "_egui_embedded_views";
                    Object.assign(viewsContainer.style, {
                        position: "absolute", left: "0px", top: "0px", width: "0px", height: "0px",
                        overflow: "visible", pointerEvents: "none", isolation: "isolate",
                    });
                    canvas.insertAdjacentElement("beforebegin", viewsContainer);
                    viewsParent = canvas.parentElement;
                    placeViewsContainer();
                }
                installListeners();
                lastCss = [0, 0, 0];    // send the size before the first frame
                dirty = true;
                focusAgent();
                document.getElementById("loading_text")?.remove();
                raf = requestAnimationFrame(tick);
                return painter.api;
            },
            js_embedded_views_container: (idPtr, idLen, buf, cap) => {
                if (!viewsContainer || !canvas || canvas.id !== str(idPtr, idLen)) return -1;
                if (canvas.parentElement !== viewsParent || !canvas.isConnected) return -1;
                // Keep the canvas in front of the <div>: a positioned element paints over a static one.
                if (getComputedStyle(canvas).position === "static") canvas.style.position = "relative";
                placeViewsContainer();
                const bytes = encoder.encode(viewsContainer.id);
                if (bytes.length > cap) return bytes.length;
                new Uint8Array(memory.buffer, buf, cap).set(bytes);
                return bytes.length;
            },
            js_stop: () => {
                viewsContainer?.remove();
                viewsContainer = null;
                cancelAnimationFrame(raf);
                for (const [t, type, fn, opts] of listeners) t.removeEventListener(type, fn, opts);
                listeners.length = 0;
                agent?.remove();
                agent = null;
                painter?.destroy();
                painter = null;
            },
            js_max_texture_side: () => painter ? painter.maxTextureSide : 2048,
            js_adapter_name: (buf, cap) => {
                const bytes = encoder.encode(painter ? painter.adapterName : "");
                new Uint8Array(memory.buffer, buf, cap).set(bytes.subarray(0, cap));
                return bytes.length;
            },
            js_set_cursor: (ptr, len) => { if (canvas) canvas.style.cursor = str(ptr, len); },
            js_copy_text: (ptr, len) => {
                const text = str(ptr, len);
                navigator.clipboard?.writeText(text).catch((e) => console.warn("egui: clipboard write failed:", e));
            },
            js_open_url: (ptr, len, newTab) => {
                const url = str(ptr, len);
                if (newTab) window.open(url, "_blank", "noopener");
                else window.location.href = url;
            },
            js_text_agent_interrupt: () => {
                // Rust `TextAgent::interrupt_ime_composition`: forget the composition's text.
                if (!agent) return;
                if (composing) dropComposition = true;
                composing = false;
                agent.value = "";
            },
            js_text_agent: (want, x, y) => {
                if (!agent) return;
                agent.style.left = (canvas.offsetLeft + x) + "px";
                agent.style.top = (canvas.offsetTop + y) + "px";
                if (want) focusAgent();
                else if (lastPointerType === "touch" && document.activeElement === agent) canvas.focus({ preventScroll: true });
            },
            js_set_title: (ptr, len) => { document.title = str(ptr, len); },
            js_write: (fd, ptr, len) => {
                let text = lineBuffers[fd] + str(ptr, len);
                let nl;
                while ((nl = text.indexOf("\n")) >= 0) {
                    (fd === 2 ? console.error : console.log)(text.slice(0, nl));
                    text = text.slice(nl + 1);
                }
                lineBuffers[fd] = text;
            },
            js_prefers_dark: () => window.matchMedia?.("(prefers-color-scheme: dark)").matches ? 1 : 0,
            js_storage_get: (kp, kl, buf, cap) => {
                let value = null;
                try { value = window.localStorage?.getItem(str(kp, kl)); } catch (e) { value = null; }
                if (value === null || value === undefined) return -1;
                const bytes = encoder.encode(value);
                if (cap > 0) new Uint8Array(memory.buffer, buf, cap).set(bytes.subarray(0, cap));
                return bytes.length;
            },
            js_storage_set: (kp, kl, vp, vl) => {
                try { window.localStorage.setItem(str(kp, kl), str(vp, vl)); return 1; } catch (e) { console.warn("egui: localStorage:", e); return 0; }
            },
            js_log10: Math.log10,
            // eframe::web (src/eframe/web_api.c3)
            js_web_string: (which, buf, cap) => {
                let value;
                try {
                    const l = window.location;
                    value = [navigator.userAgent, l.href, l.protocol, l.host, l.hostname, l.port, l.hash, l.search, l.origin][which];
                } catch (e) { value = undefined; }
                if (value === undefined || value === null) return -1;
                const bytes = encoder.encode(value);
                if (cap > 0) new Uint8Array(memory.buffer, buf, cap).set(bytes.subarray(0, cap));
                return bytes.length;
            },
            js_device_pixel_ratio: () => window.devicePixelRatio || 1,
            js_prefers_color_scheme: (dark) => {
                const m = window.matchMedia?.("(prefers-color-scheme: " + (dark ? "dark" : "light") + ")");
                return m ? (m.matches ? 1 : 0) : -1;
            },
            js_storage_remove: (kp, kl) => {
                try { window.localStorage?.removeItem(str(kp, kl)); } catch (e) { console.warn("egui: localStorage:", e); }
            },
            js_speak: (ptr, len) => {
                const synth = window.speechSynthesis;
                if (!synth) return;
                synth.cancel();
                const u = new SpeechSynthesisUtterance(str(ptr, len));
                u.rate = 1.0; u.pitch = 1.0; u.volume = 1.0;
                synth.speak(u);
            },
            js_console: (level, ptr, len) => {
                const text = str(ptr, len);
                (level === 0 ? console.debug : level === 1 ? console.info : console.warn)(text);
            },
            js_is_safari: () => Object.prototype.hasOwnProperty.call(window, "safari") ? 1 : 0,
        },
    };

    for (const [name, mod] of Object.entries(options.imports || {})) {
        imports[name] = name === "egui" ? { ...imports.egui, ...mod } : mod;
    }

    const response = await fetch(wasmUrl);
    if (!response.ok) throw new Error("egui: could not load " + wasmUrl + ": " + response.status);
    const { instance } = await WebAssembly.instantiate(await response.arrayBuffer(), imports);
    ex = instance.exports;
    memory = ex.memory;
    try {
        ex._initialize?.();
        ex.main();
    } catch (e) {
        fail(e);
    }
    return ex;
}
