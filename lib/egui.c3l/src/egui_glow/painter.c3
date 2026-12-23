<*
 egui_glow - draws egui's tessellated output with OpenGL (the egui_glow crate). A fallback for
 systems without Vulkan: it works with OpenGL 3.3 core, OpenGL ES 3.0 / WebGL2 and, with a
 `#version 120` shader, OpenGL 2.1.

 It calls OpenGL through the official C3 vendor binding `opengl` (`c3c vendor-fetch opengl`),
 whose function pointers `Painter.init` loads with the given resolver. The module is compiled
 only when the project enables the `EGUI_GLOW` feature.

 The GL context is not owned: create it with egui_glfw (or anything else), make it current,
 and give the painter a function that resolves GL entry points.
 ```
 egui_glow::Painter painter;
 painter.init(&egui_glfw::get_proc_address)!;     // or: Painter painter = painter::new(...)!;
 defer painter.destroy();
 // each frame:
 painter.clear(window.inner_size_px(), egui_glow::color32_to_gamma_rgba(clear_color));
 painter.paint_and_update_textures(window.inner_size_px(), ppp, primitives, &textures_delta)!;
 window.swap_buffers();
 ```

 Colour pipeline (like egui_glow on a non-sRGB framebuffer): textures are RGBA8 holding
 premultiplied sRGBA, vertex colours are premultiplied sRGBA bytes, the fragment shader
 outputs `vertex_color * texture(uv)` and blending happens in gamma space with
 ONE, ONE_MINUS_SRC_ALPHA (colour) and ONE_MINUS_DST_ALPHA, ONE (alpha).
*>
module egui_glow @feat(EGUI_GLOW & !WASM);
import opengl, opengl::gl, emath, ecolor, epaint, std::io, std::collections::list, std::collections::maybe, std::math @norecurse;

<* The scissor rectangle of a clip rect: nothing of it is visible, so the primitive is skipped. *>
excuse NOTHING_VISIBLE;
<*
 Faults of the glow painter (Rust: `egui_glow::PainterError`, a message string; the details are printed on stderr).
 GL_LOAD_FAILED: no current context, OpenGL older than 2.0 ("egui_glow requires opengl 2.0+") or missing entry points.
*>
excuse GL_LOAD_FAILED, SHADER_COMPILE_FAILED, PROGRAM_LINK_FAILED, BUFFER_CREATION_FAILED, TEXTURE_NOT_FOUND, INVALID_TEXTURE_UPDATE, TEXTURE_TOO_LARGE;
<* The type of the painter's faults above (Rust: `egui_glow::PainterError`), e.g. `PainterError err = @catch(painter.init(...));`. *>
alias PainterError = fault;
<* `Painter.intermediate_fbo`: egui paints straight into the bound (screen) framebuffer (Rust: `None`). *>
excuse NO_INTERMEDIATE_FBO;
<* The viewport id of the root viewport (`(ulong)egui::viewport_id::ROOT`): the context current at `Painter.init`. *>
const ulong ROOT_VIEWPORT = 0;

<* Looks up an OpenGL function by name (e.g. `glfwGetProcAddress`). *>
alias GetProcAddressFn = fn void*(ZString name);

<*
 Helper for parsing and interpreting the OpenGL shader version (Rust: `egui_glow::ShaderVersion`).
 GL330 is C3-only: GLSL 3.30+ desktop contexts (Rust uses Gl140 for them).
*>
enum ShaderVersion : char
{
	GL120,   // OpenGL 2.1 / 3.0: attribute/varying
	GL140,   // OpenGL 1.4 or later (GLSL 1.40: OpenGL 3.1 / 3.2)
	GL330,   // OpenGL 3.3+ (core profile)
	ES100,   // e.g. WebGL1 (OpenGL ES 2.0)
	ES300,   // e.g. WebGL2 (OpenGL ES 3.0)
}

<* The `#version` line for this dialect: goes on top of the shader (Rust: `ShaderVersion::version_declaration`). *>
fn String ShaderVersion.version_declaration(self)
{
	switch (self)
	{
		case GL120: return "#version 120\n";
		case GL140: return "#version 140\n";
		case GL330: return "#version 330 core\n";
		case ES100: return "#version 100\n";
		case ES300: return "#version 300 es\n";
	}
}

<*
 If true, use `in`/`out`. If false, use `attribute`/`varying` and `gl_FragColor`
 (Rust: `ShaderVersion::is_new_shader_interface`).
*>
fn bool ShaderVersion.is_new_shader_interface(self) => self != GL120 && self != ES100;

<* True for OpenGL ES / WebGL dialects (Rust: `ShaderVersion::is_embedded`). *>
fn bool ShaderVersion.is_embedded(self) => self == ES100 || self == ES300;

fn bool is_digit(char c) @local => c >= '0' && c <= '9';

<*
 Pick the shader dialect from a GL_VERSION string, like egui_glow's ShaderVersion::get:
 "4.6.0 NVIDIA 555.85" -> GL330, "3.1 Mesa" -> GL140, "2.1 ..." -> GL120,
 "OpenGL ES 3.2 ..." / "WebGL 2.0" -> ES300, "OpenGL ES 2.0" / "WebGL 1.0" -> ES100.
*>
fn ShaderVersion shader_version_from_gl_version(String version)
{
	bool es = version.starts_with("OpenGL ES") || version.starts_with("WebGL");
	int[2] v = gl_version_numbers(version);
	int major = v[0];
	int minor = v[1];
	if (version.starts_with("WebGL")) return major >= 2 ? ES300 : ES100; // WebGL2 = GLES 3.0
	if (es) return major >= 3 ? ES300 : ES100;
	if (major > 3 || (major == 3 && minor >= 3)) return GL330;
	if (major == 3 && minor >= 1) return GL140;
	return GL120;
}

<* The first "major.minor" of a GL_VERSION string: "4.6.0 NVIDIA" -> { 4, 6 }, "OpenGL ES 3.2" -> { 3, 2 }, "" -> { 0, 0 }. *>
fn int[2] gl_version_numbers(String version)
{
	int major = 0;
	int minor = 0;
	for (usz i = 0; i < version.len; i++)
	{
		if (!is_digit(version[i])) continue;
		usz j = i;
		while (j < version.len && is_digit(version[j])) major = major * 10 + (version[j++] - '0');
		if (j < version.len && version[j] == '.')
		{
			j++;
			while (j < version.len && is_digit(version[j])) minor = minor * 10 + (version[j++] - '0');
		}
		break;
	}
	return { major, minor };
}

<*
 Load the vendor `opengl` function pointers with `loader` (a context must be current).
 `opengl::init` reads GL_MAJOR_VERSION, which GL 2.1 lacks: then the version is parsed from
 GL_VERSION instead.
 @return? GL_LOAD_FAILED
*>
fn void? load_gl(GetProcAddressFn loader)
{
	gl::GLLoadFn load = (gl::GLLoadFn)loader;
	if (catch opengl::init(load))
	{
		gl::getString = (gl::PFNglGetStringPROC)load("glGetString");
		gl::getError = (gl::PFNglGetErrorPROC)load("glGetError");
		if (!gl::getString) return GL_LOAD_FAILED~;
		int[2] v = gl_version_numbers(gl_string(GL_VERSION));
		if (v[0] < 2) return GL_LOAD_FAILED~;
		gl::load_all_gl(load, v[0] * 10 + v[1]);
		if (gl::getError) gl::getError();  // drop the INVALID_ENUM of the GL_MAJOR_VERSION query
	}
	if (!gl::getString || !gl::getIntegerv || !gl::createShader || !gl::linkProgram || !gl::bufferData
		|| !gl::drawElements || !gl::vertexAttribPointer || !gl::texImage2D || !gl::blendFuncSeparate) return GL_LOAD_FAILED~;
}

<* glGetString as a String view (empty if the driver returned null or GL is not loaded). *>
fn String gl_string(gl::GLenum name)
{
	if (!gl::getString) return "";
	ZString s = (ZString)gl::getString(name);
	return s ? s.str_view() : "";
}

<* glGetIntegerv for a single value. *>
fn gl::GLint gl_integer(gl::GLenum pname)
{
	gl::GLint v;
	gl::getIntegerv(pname, &v);
	return v;
}

<* True if vertex array objects were loaded (GL 3.0+, required by core profiles). *>
fn bool supports_vertex_arrays() => gl::genVertexArrays && gl::bindVertexArray && gl::deleteVertexArrays;

<* How texture pixels are passed to glTexImage2D. *>
struct TexFormat
{
	gl::GLint internal_format;
	gl::GLenum format;
	gl::GLenum type;
}

<* The texture format for a dialect: RGBA8 everywhere except GLES2/WebGL1, which needs an unsized RGBA. *>
fn TexFormat texture_format(ShaderVersion version)
{
	return { version == ES100 ? (gl::GLint)GL_RGBA : (gl::GLint)GL_RGBA8, GL_RGBA, GL_UNSIGNED_BYTE };
}

<* GL filter for an epaint filter. *>
fn gl::GLint gl_filter(TextureFilter f) => f == NEAREST ? (gl::GLint)GL_NEAREST : (gl::GLint)GL_LINEAR;

<* GL minification filter, with the mipmap filter when the options ask for mipmaps (Rust: `TextureFilterExt::glow_code`). *>
fn gl::GLint gl_min_filter(TextureOptions options)
{
	if (!options.has_mipmap_mode) return gl_filter(options.minification);
	bool linear = options.minification == LINEAR;
	if (options.mipmap_mode == LINEAR) return linear ? (gl::GLint)GL_LINEAR_MIPMAP_LINEAR : (gl::GLint)GL_NEAREST_MIPMAP_LINEAR;
	return linear ? (gl::GLint)GL_LINEAR_MIPMAP_NEAREST : (gl::GLint)GL_NEAREST_MIPMAP_NEAREST;
}

<*
 True if the context lists an extension whose name ends with `suffix` (e.g. "ARB_framebuffer_sRGB" matches
 GL_ARB_, GLX_ARB_ and WGL_ARB_framebuffer_sRGB).
*>
fn bool has_extension(String suffix)
{
	if (gl::getStringi && gl::getIntegerv)
	{
		gl::GLint n = gl_integer(GL_NUM_EXTENSIONS);
		if (gl::getError) gl::getError(); // GL 2.1 has no GL_NUM_EXTENSIONS
		for (gl::GLint i = 0; i < n; i++)
		{
			ZString e = (ZString)gl::getStringi(GL_EXTENSIONS, (gl::GLuint)i);
			if (e && e.str_view().ends_with(suffix)) return true;
		}
	}
	foreach (e : gl_string(GL_EXTENSIONS).tsplit(" "))
	{
		if (e.ends_with(suffix)) return true;
	}
	return false;
}

<* GL wrap mode for an epaint wrap mode. *>
fn gl::GLint gl_wrap(TextureWrapMode w)
{
	switch (w)
	{
		case CLAMP_TO_EDGE: return (gl::GLint)GL_CLAMP_TO_EDGE;
		case REPEAT: return (gl::GLint)GL_REPEAT;
		case MIRRORED_REPEAT: return (gl::GLint)GL_MIRRORED_REPEAT;
	}
}

<* A scissor box in GL window coordinates (origin bottom-left), physical pixels. *>
struct ScissorRect
{
	int x;
	int y;
	int width;
	int height;
}

<*
 Compute the GL scissor box for a clip rect in points: scaled, rounded outward, clamped to the
 framebuffer and flipped vertically (GL's origin is the bottom-left corner).

 @return? NOTHING_VISIBLE
*>
fn ScissorRect? clip_rect_to_scissor(Rect clip, float pixels_per_point, sz[<2>] size_px)
{
	float w = (float)size_px[0];
	float h = (float)size_px[1];
	float x0 = math::clamp(math::floor(clip.min.x * pixels_per_point), 0.0f, w);
	float y0 = math::clamp(math::floor(clip.min.y * pixels_per_point), 0.0f, h);
	float x1 = math::clamp(math::ceil(clip.max.x * pixels_per_point), x0, w);
	float y1 = math::clamp(math::ceil(clip.max.y * pixels_per_point), y0, h);
	if (x1 - x0 < 1.0f || y1 - y0 < 1.0f) return NOTHING_VISIBLE~;
	return (ScissorRect){ (int)x0, (int)(h - y1), (int)(x1 - x0), (int)(y1 - y0) };
}

<* Where a point (in points) lands in normalized device coordinates: what the vertex shader computes. *>
fn Vec2 point_to_ndc(Pos2 p, Vec2 screen_size_points)
{
	return { 2.0f * p.x / screen_size_points.x - 1.0f, 1.0f - 2.0f * p.y / screen_size_points.y };
}

<* Byte offsets of the vertex attributes inside epaint's Vertex (the GL vertex layout; checked by the tests). *>
const usz VERTEX_POS_OFFSET = 0;
const usz VERTEX_UV_OFFSET = 8;
const usz VERTEX_COLOR_OFFSET = 16;

<* A Color32 (premultiplied sRGBA bytes) as normalized gamma-space floats, for `Painter.clear`. *>
fn Rgba color32_to_gamma_rgba(Color32 c) => { c[0] / 255.0f, c[1] / 255.0f, c[2] / 255.0f, c[3] / 255.0f };

<* GLSL source of the vertex shader (egui_glow's vertex.glsl). *>
const String VERTEX_SHADER_SRC = `
#if NEW_SHADER_INTERFACE
#define I in
#define O out
#else
#define I attribute
#define O varying
#endif
#ifdef GL_ES
#if defined(GL_FRAGMENT_PRECISION_HIGH) && GL_FRAGMENT_PRECISION_HIGH == 1
precision highp float;
#else
precision mediump float;
#endif
#endif
uniform vec2 u_screen_size;
I vec2 a_pos;
I vec2 a_tc;
I vec4 a_srgba; // premultiplied sRGBA, normalized from bytes
O vec4 v_rgba_in_gamma;
O vec2 v_tc;
void main() {
    gl_Position = vec4(2.0 * a_pos.x / u_screen_size.x - 1.0, 1.0 - 2.0 * a_pos.y / u_screen_size.y, 0.0, 1.0);
    v_rgba_in_gamma = a_srgba;
    v_tc = a_tc;
}
`;

<* GLSL source of the fragment shader (egui_glow's fragment.glsl). *>
const String FRAGMENT_SHADER_SRC = `
#ifdef GL_ES
#if defined(GL_FRAGMENT_PRECISION_HIGH) && GL_FRAGMENT_PRECISION_HIGH == 1
precision highp float;
#else
precision mediump float;
#endif
#endif
uniform sampler2D u_sampler;
#if NEW_SHADER_INTERFACE
in vec4 v_rgba_in_gamma;
in vec2 v_tc;
out vec4 f_color;
#define gl_FragColor f_color
#define texture2D texture
#else
varying vec4 v_rgba_in_gamma;
varying vec2 v_tc;
#endif
// Interleaved gradient noise (Jimenez 2014, "Next Generation Post-Processing in Call of Duty").
float interleaved_gradient_noise(vec2 n) {
    float f = 0.06711056 * n.x + 0.00583715 * n.y;
    return fract(52.9829189 * fract(f));
}
vec3 dither_interleaved(vec3 rgb, float levels) {
    float noise = interleaved_gradient_noise(gl_FragCoord.xy);
    noise = (noise - 0.5) * 0.95; // flat colors stay flat
    return rgb + noise / (levels - 1.0);
}
void main() {
    // Multiply in gamma space: the only way to get text to look right.
    vec4 frag_color_gamma = v_rgba_in_gamma * texture2D(u_sampler, v_tc);
#if DITHERING
    // Dither the float color down to eight bits to reduce banding.
    frag_color_gamma.rgb = dither_interleaved(frag_color_gamma.rgb, 256.);
#endif
    gl_FragColor = frag_color_gamma;
}
`;

<* Vertex attribute locations. *>
const gl::GLuint ATTRIB_POS = 0;
const gl::GLuint ATTRIB_TC = 1;
const gl::GLuint ATTRIB_SRGBA = 2;

<* One egui texture on the GPU. *>
struct GlTexture
{
	TextureId id;
	gl::GLuint name;
	sz[<2>] size;
	TextureOptions options;
	bool native;            // registered with register_native_texture: never deleted by the painter
}

<*
 The GL objects of one viewport that OpenGL does not share between contexts (container objects): its vertex
 array object. Textures, buffers and the program are shared, so they live once in the `Painter`.
 Created lazily the first time the viewport is painted, in the context that is current then (that viewport's).
*>
struct ViewportGl
{
	ulong viewport_id;      // `(ulong)egui::ViewportId`; 0 = ROOT
	gl::GLuint vao;         // 0 when VAOs are unavailable (GL 2.1 / GLES2)
}

<*
 The custom GL painting of a `CallbackFn` (Rust: the `Fn(PaintCallbackInfo, &Painter)` closure). It runs with
 egui's framebuffer bound (see `Painter.intermediate_fbo`), glViewport set to `info.viewport_in_pixels()` and
 the scissor set to `info.clip_rect_in_pixels()`; egui's GL state is restored afterwards.
*>
alias CallbackFnFn = fn void(PaintCallbackInfo info, Painter* painter, void* user);

<*
 A callback function that can be used to compose an `epaint::PaintCallback` for custom rendering with OpenGL
 (Rust: `egui_glow::CallbackFn`): put a pointer to it in an `epaint::PaintCallback`
 (`ui.painter().add(shape::paint_callback(rect, &my_callback))`). The callback is passed the
 `PaintCallbackInfo` and the `Painter`, which can be used to access the OpenGL context (plus the `user` pointer).
 The painter runs it when it meets the callback; callbacks of other types are skipped with a warning. The
 CallbackFn (and `user`) must stay alive until the frame is painted. See egui's `custom3d_glow` demo for a
 detailed usage example.
*>
struct CallbackFn
{
	CallbackFnFn f;
	void* user;
}

<*
 An OpenGL painter (Rust: `egui_glow::Painter`, using glow). This is responsible for painting egui and managing
 egui textures. You can access the GL function loader with `Painter.gl` (the GL functions themselves are the
 global `opengl::gl` pointers).

 It must be destroyed with `Painter.destroy` before it goes away, to ensure the OpenGL objects have been properly
 deleted and are not leaked.

 NOTE: all egui viewports share the same painter. Each viewport's window has its own GL context sharing objects
 with the root's (e.g. GLFW `WindowOptions.share`), or they all use one context (e.g. SDL3
 `WindowOptions.share_gl_context`); paint a viewport with `paint_viewport` while its context is current. The
 objects GL does not share (VAOs) are kept per viewport id (`ViewportGl`); id 0 is the root, the context
 current at `init`, which `paint_and_update_textures` / `paint_primitives` paint.
*>
struct Painter
{
	GetProcAddressFn loader;  // what `gl()` returns
	ShaderVersion shader_version;
	bool supports_srgb_framebuffer; // GL_FRAMEBUFFER_SRGB exists: it is disabled while painting
	bool warned_unsupported_callback;
	List{gl::GLuint} textures_to_destroy; // Stores outdated OpenGL textures that are yet to be deleted (replaced by replace_native_texture, deleted by destroy).
	String gl_version;
	gl::GLuint program;
	List{ViewportGl} viewports; // per-context objects of each painted viewport (the root's is made by init)
	gl::GLuint vao;          // the VAO of the viewport being painted (0 when VAOs are unavailable: GL 2.1 / GLES2)
	gl::GLuint vbo;
	gl::GLuint ebo;
	gl::GLint u_screen_size;
	gl::GLint u_sampler;
	sz max_texture_dim;
	List{GlTexture} textures;
	ulong next_native_id;
	bool initialized;
	bool destroyed;          // Used to make sure we are destroyed correctly.
}

<*
 Compile one shader: `#version`, NEW_SHADER_INTERFACE (and DITHERING for fragment shaders), `prefix`, `body`.
 @return? SHADER_COMPILE_FAILED
*>
fn gl::GLuint? Painter.compile_shader(&self, gl::GLenum kind, String prefix, String body, bool dithering = false)
{
	gl::GLuint shader = gl::createShader(kind);
	if (!shader) return SHADER_COMPILE_FAILED~;
	defer catch gl::deleteShader(shader);
	@pool()
	{
		String header = string::tformat("%s#define NEW_SHADER_INTERFACE %d\n#define DITHERING %d\n%s\n",
		                                self.shader_version.version_declaration(),
		                                self.shader_version.is_new_shader_interface() ? 1 : 0,
		                                kind == GL_FRAGMENT_SHADER && dithering ? 1 : 0, prefix);
		ZString[2] parts = { header.zstr_tcopy(), body.zstr_tcopy() };
		gl::shaderSource(shader, 2, (gl::GLchar**)&parts, null);
	};
	gl::compileShader(shader);
	gl::GLint ok;
	gl::getShaderiv(shader, GL_COMPILE_STATUS, &ok);
	if (!ok)
	{
		char[1024] log;
		gl::GLsizei len;
		gl::getShaderInfoLog(shader, log.len, &len, (gl::GLchar*)&log);
		io::eprintfn("egui_glow: %s shader failed to compile: %s", kind == GL_VERTEX_SHADER ? "vertex" : "fragment", (String)log[:math::clamp(len, 0, 1023)]);
		return SHADER_COMPILE_FAILED~;
	}
	return shader;
}

<*
 Create the painter in place: load GL through `loader` (the context must be current), compile the shaders and
 create the buffers (Rust: `Painter::new`; see also `painter::new`).

 Set `shader_prefix` if you want to turn on a shader workaround, e.g. "#define APPLY_BRIGHTENING_GAMMA\n"
 (see https://github.com/emilk/egui/issues/794); it is inserted after the `#version`/#define lines of both
 shaders. Empty `shader_version` = detect with `shader_version::get()`.
 `dithering` dithers the 8-bit output to reduce banding.

 The painter's lists (textures, viewports) are allocated with `allocator` and remember it.

 Fails if GL cannot be loaded, a shader fails to compile or link, or a buffer cannot be created.
 @return? GL_LOAD_FAILED, SHADER_COMPILE_FAILED, PROGRAM_LINK_FAILED, BUFFER_CREATION_FAILED
 @require loader != null : "pass a GL function loader, e.g. egui_glfw::get_proc_address"
*>
fn void? Painter.init(&self, GetProcAddressFn loader, String shader_prefix = "", Maybe{ShaderVersion} shader_version = {}, bool dithering = true,
	Allocator allocator = mem)
{
	*self = {};
	load_gl(loader)!;
	@check_for_gl_error_even_in_release("before Painter::new");
	self.loader = loader;
	self.textures.init(allocator);
	defer catch self.textures.free();
	self.textures_to_destroy.init(allocator);
	defer catch self.textures_to_destroy.free();
	self.viewports.init(allocator);
	defer catch self.viewports.free();
	self.gl_version = gl_string(GL_VERSION);
	self.shader_version = shader_version.get() ?? shader_version::get();
	@pool()
	{
		self.supports_srgb_framebuffer = has_extension("ARB_framebuffer_sRGB")
			|| (!self.shader_version.is_embedded() && gl_version_numbers(self.gl_version)[0] >= 3);
	};
	if (gl::getError) gl::getError();
	self.max_texture_dim = (sz)math::max(gl_integer(GL_MAX_TEXTURE_SIZE), 64);

	gl::GLuint vs = self.compile_shader(GL_VERTEX_SHADER, shader_prefix, VERTEX_SHADER_SRC)!;
	defer gl::deleteShader(vs);
	gl::GLuint fs = self.compile_shader(GL_FRAGMENT_SHADER, shader_prefix, FRAGMENT_SHADER_SRC, dithering)!;
	defer gl::deleteShader(fs);

	self.program = gl::createProgram();
	if (!self.program) return PROGRAM_LINK_FAILED~;
	defer catch
	{
		gl::deleteProgram(self.program);
		self.program = 0;
	}
	gl::attachShader(self.program, vs);
	gl::attachShader(self.program, fs);
	gl::bindAttribLocation(self.program, ATTRIB_POS, "a_pos");
	gl::bindAttribLocation(self.program, ATTRIB_TC, "a_tc");
	gl::bindAttribLocation(self.program, ATTRIB_SRGBA, "a_srgba");
	gl::linkProgram(self.program);
	gl::GLint ok;
	gl::getProgramiv(self.program, GL_LINK_STATUS, &ok);
	if (!ok)
	{
		char[1024] log;
		gl::GLsizei len;
		gl::getProgramInfoLog(self.program, log.len, &len, (gl::GLchar*)&log);
		io::eprintfn("egui_glow: shader program failed to link: %s", (String)log[:math::clamp(len, 0, 1023)]);
		return PROGRAM_LINK_FAILED~;
	}
	self.u_screen_size = gl::getUniformLocation(self.program, "u_screen_size");
	self.u_sampler = gl::getUniformLocation(self.program, "u_sampler");

	if (supports_vertex_arrays()) gl::genVertexArrays(1, &self.vao);
	gl::genBuffers(1, &self.vbo);
	gl::genBuffers(1, &self.ebo);
	if (!self.vbo || !self.ebo)
	{
		if (self.vao) gl::deleteVertexArrays(1, &self.vao);
		if (self.vbo) gl::deleteBuffers(1, &self.vbo);
		if (self.ebo) gl::deleteBuffers(1, &self.ebo);
		self.vao = self.vbo = self.ebo = 0;
		return BUFFER_CREATION_FAILED~;
	}
	self.viewports.push({ ROOT_VIEWPORT, self.vao });   // the root's VAO lives in the context current now
	@check_for_gl_error_even_in_release("after Painter::new");
	self.initialized = true;
}

<*
 Access the shared GL context: the function that loaded the GL entry points (Rust: `Painter::gl`, the shared
 `glow::Context`; in C3 the GL functions are the global `opengl::gl` pointers).
*>
fn GetProcAddressFn Painter.gl(&self) => self.loader;

<*
 The framebuffer we use as an intermediate render target, or none (the NO_INTERMEDIATE_FBO fault) if we are
 painting to the screen framebuffer directly (Rust: `Painter::intermediate_fbo`).

 This is the framebuffer that is bound when a paint callback is called, and is where any callbacks should
 ultimately render onto. So if a callback needs to use an offscreen FBO, it should restore this afterwards with
 `gl::bindFramebuffer(GL_FRAMEBUFFER, painter.intermediate_fbo() ?? 0)`.
 @return? NO_INTERMEDIATE_FBO : "always: egui paints straight into the bound framebuffer"
*>
fn gl::GLuint? Painter.intermediate_fbo(&self) => NO_INTERMEDIATE_FBO~;

<*
 Delete every GL object the painter created (the context must be current) (Rust: `Painter::destroy`). Idempotent.
 This must be called before the `Painter` goes away, as it has OpenGL objects that should be deleted.
*>
fn void Painter.destroy(&self)
{
	if (self.destroyed || !self.initialized) return;
	self.destroyed = true;
	foreach (&t : self.textures)
	{
		if (!t.native) gl::deleteTextures(1, &t.name);
	}
	self.textures.free();
	foreach (&name : self.textures_to_destroy) gl::deleteTextures(1, name);
	self.textures_to_destroy.free();
	if (self.program) gl::deleteProgram(self.program);
	// Only the root's VAO belongs to the context current now; the other viewports' VAOs must have been deleted
	// with `remove_viewport` in their own contexts (or died with them), so they are only forgotten here.
	foreach (&v : self.viewports)
	{
		if (v.viewport_id == ROOT_VIEWPORT && v.vao) gl::deleteVertexArrays(1, &v.vao);
	}
	self.viewports.free();
	if (self.vbo) gl::deleteBuffers(1, &self.vbo);
	if (self.ebo) gl::deleteBuffers(1, &self.ebo);
	self.program = self.vao = self.vbo = self.ebo = 0;
}

<*
 The VAO of `viewport_id` in the current context (which must be that viewport's), created on first use
 (0 when VAOs are unavailable).
*>
fn gl::GLuint Painter.viewport_vao(&self, ulong viewport_id) @private
{
	foreach (&v : self.viewports)
	{
		if (v.viewport_id == viewport_id) return v.vao;
	}
	gl::GLuint vao;
	if (supports_vertex_arrays()) gl::genVertexArrays(1, &vao);
	self.viewports.push({ viewport_id, vao });
	return vao;
}

<* True if the painter holds per-context objects of `viewport_id` (it was painted and not removed since). *>
fn bool Painter.has_viewport(&self, ulong viewport_id)
{
	foreach (&v : self.viewports)
	{
		if (v.viewport_id == viewport_id) return true;
	}
	return false;
}

<*
 Forget a viewport whose window is closed (Rust: the glow integration dropping the viewport's GL surface): delete
 its per-context objects (VAO). The caller makes that viewport's context current first if it still exists;
 if the context is already gone (its objects died with it) or not current, pass `delete_gl_objects = false`,
 so a same-named object of another context is not deleted. Unknown ids are ignored. Shared objects (textures)
 are kept. Removing the root (0) is allowed: its objects are recreated if it is painted again.
*>
fn void Painter.remove_viewport(&self, ulong viewport_id, bool delete_gl_objects = true)
{
	foreach (i, &v : self.viewports)
	{
		if (v.viewport_id != viewport_id) continue;
		if (delete_gl_objects && v.vao && self.initialized && !self.destroyed) gl::deleteVertexArrays(1, &v.vao);
		self.viewports.remove_at(i);
		return;
	}
}

<* GL_RENDERER of the context (a view into driver memory; empty before `init`). *>
fn String Painter.renderer_name(&self) => self.initialized ? gl_string(GL_RENDERER) : "";

<* The largest texture width/height (GL_MAX_TEXTURE_SIZE): give this to egui. *>
fn sz Painter.max_texture_side(&self) => self.max_texture_dim;

<*
 Clear the whole framebuffer with `color` (normalized, gamma space, premultiplied, e.g. from
 `color32_to_gamma_rgba`), like egui_glow::painter::clear.
*>
fn void Painter.clear(&self, sz[<2>] size, Rgba color) => egui_glow::clear(size, color);

<*
 Clear the whole framebuffer of the current context with `clear_color` (normalized, gamma space, premultiplied)
 (Rust: `egui_glow::painter::clear`).
*>
fn void clear(sz[<2>] size, Rgba color)
{
	gl::disable(GL_SCISSOR_TEST);
	gl::viewport(0, 0, (gl::GLsizei)size[0], (gl::GLsizei)size[1]);
	gl::clearColor(color[0], color[1], color[2], color[3]);
	gl::clear(GL_COLOR_BUFFER_BIT);
}

<*
 Upload `textures_delta.set`, paint the primitives, then free `textures_delta.free` (egui_glow's
 paint_and_update_textures) into the root viewport (see `paint_viewport`). Does not clear: you are expected to
 have cleared the color buffer (e.g. with `clear`) before calling this.
 @return? TEXTURE_NOT_FOUND, INVALID_TEXTURE_UPDATE, TEXTURE_TOO_LARGE
*>
fn void? Painter.paint_and_update_textures(&self, sz[<2>] screen_size_px, float pixels_per_point, ClippedPrimitive[] primitives, TexturesDelta* textures_delta)
{
	return self.paint_viewport(ROOT_VIEWPORT, (sz[2])screen_size_px, pixels_per_point, primitives, textures_delta);
}

<*
 Paint one viewport (Rust: `Painter::paint_and_update_textures`, called by eframe's glow integration for every
 viewport with its window's context current): upload `textures_delta.set`, paint `primitives` into the bound
 framebuffer of `size_px` pixels using `viewport_id`'s per-context objects (created on first use), then free
 `textures_delta.free`. The caller has made `viewport_id`'s window/context current. Textures are shared by all
 viewports: a delta may be applied in whichever viewport's paint its FullOutput belongs to (the uploads are
 flushed so the other shared contexts see them). A zero size only updates textures. Does not clear nor swap.
 @return? TEXTURE_NOT_FOUND, INVALID_TEXTURE_UPDATE, TEXTURE_TOO_LARGE
*>
fn void? Painter.paint_viewport(&self, ulong viewport_id, sz[2] size_px, float pixels_per_point, ClippedPrimitive[] primitives, TexturesDelta* textures_delta)
{
	if (textures_delta)
	{
		foreach (&s : textures_delta.set) self.set_texture(s.id, &s.delta)!;
		// Shared contexts only see another context's changes once its commands were submitted.
		if (textures_delta.set.len()) gl::flush();
	}
	self.paint_viewport_primitives(viewport_id, size_px, pixels_per_point, primitives);
	if (textures_delta)
	{
		foreach (id : textures_delta.free) self.free_texture(id);
	}
}

<* Set the GL state (blending, scissor, viewport, program, buffers) for painting egui. *>
fn void Painter.prepare_painting(&self, sz[<2>] size_px, float pixels_per_point)
{
	gl::enable(GL_SCISSOR_TEST);
	gl::disable(GL_CULL_FACE);
	gl::disable(GL_DEPTH_TEST);
	gl::disable(GL_STENCIL_TEST);
	gl::colorMask(1, 1, 1, 1);
	gl::enable(GL_BLEND);
	gl::blendEquationSeparate(GL_FUNC_ADD, GL_FUNC_ADD);
	// Premultiplied alpha in gamma space.
	gl::blendFuncSeparate(GL_ONE, GL_ONE_MINUS_SRC_ALPHA, GL_ONE_MINUS_DST_ALPHA, GL_ONE);
	if (self.supports_srgb_framebuffer) gl::disable(GL_FRAMEBUFFER_SRGB);
	gl::viewport(0, 0, (gl::GLsizei)size_px[0], (gl::GLsizei)size_px[1]);
	gl::useProgram(self.program);
	Vec2 screen_size_points = (Vec2)size_px / pixels_per_point;
	gl::uniform2f(self.u_screen_size, screen_size_points.x, screen_size_points.y);
	gl::uniform1i(self.u_sampler, 0);
	gl::activeTexture(GL_TEXTURE0);
	if (self.vao) gl::bindVertexArray(self.vao);
	gl::bindBuffer(GL_ARRAY_BUFFER, self.vbo);
	gl::bindBuffer(GL_ELEMENT_ARRAY_BUFFER, self.ebo);
	gl::GLsizei stride = (gl::GLsizei)Vertex::size;
	gl::vertexAttribPointer(ATTRIB_POS, 2, GL_FLOAT, 0, stride, (void*)VERTEX_POS_OFFSET);
	gl::enableVertexAttribArray(ATTRIB_POS);
	gl::vertexAttribPointer(ATTRIB_TC, 2, GL_FLOAT, 0, stride, (void*)VERTEX_UV_OFFSET);
	gl::enableVertexAttribArray(ATTRIB_TC);
	gl::vertexAttribPointer(ATTRIB_SRGBA, 4, GL_UNSIGNED_BYTE, 1, stride, (void*)VERTEX_COLOR_OFFSET);
	gl::enableVertexAttribArray(ATTRIB_SRGBA);
}

<* Set the scissor box to `clip` (points); an invisible clip rect gets an empty box. *>
fn void set_clip_rect(sz[<2>] screen_size_px, float pixels_per_point, Rect clip) @local
{
	if (try sc = clip_rect_to_scissor(clip, pixels_per_point, screen_size_px))
	{
		gl::scissor(sc.x, sc.y, sc.width, sc.height);
	}
	else
	{
		gl::scissor(0, 0, 0, 0);
	}
}

<*
 Run a `Primitive` CALLBACK (Rust: the `Primitive::Callback` arm of `paint_primitives`): set the viewport and
 scissor, call the `CallbackFn` (others are skipped with a warning) and restore egui's GL state.
*>
fn void Painter.paint_callback(&self, sz[<2>] screen_size_px, float pixels_per_point, Rect clip_rect, PaintCallback* callback) @private
{
	if (!callback.rect.is_positive()) return;
	PaintCallbackInfo info = { callback.rect, clip_rect, pixels_per_point, (uint[<2>])screen_size_px };
	set_clip_rect(screen_size_px, pixels_per_point, clip_rect);
	ViewportInPixels vp = info.viewport_in_pixels();
	gl::viewport(vp.left_px, vp.from_bottom_px, vp.width_px, vp.height_px);
	if (callback.callback.type == CallbackFn::typeid && callback.callback.ptr)
	{
		CallbackFn* cb = (CallbackFn*)callback.callback.ptr;
		if (cb.f) cb.f(info, self, cb.user);
	}
	else if (!self.warned_unsupported_callback)
	{
		self.warned_unsupported_callback = true;
		io::eprintn("egui_glow: unsupported render callback, expected egui_glow::CallbackFn");
	}
	@check_for_gl_error("callback");
	self.prepare_painting(screen_size_px, pixels_per_point);  // restore state
}

<*
 Main entry-point for painting a frame: draw `primitives` into the currently bound framebuffer of
 `screen_size_px` pixels (Rust: `Painter::paint_primitives`): meshes (those with an unknown texture are
 skipped), clear rects and `CallbackFn` paint callbacks. You should call `clear` before and swap buffers
 after this.

 The following OpenGL state will be changed: cull face, depth and stencil tests are disabled, blending is
 enabled (blend parameters changed), the viewport, program and active texture (unit 0) are set, and the
 scissor test is used (and left disabled). The vertex array, vertex buffer and element buffer are unbound.
 Please be mindful of these effects when integrating into your program, and also be mindful of the effects
 your program might have on this code. Look at the source if in doubt.

 This paints the root viewport (the context current at `init`); see `paint_viewport_primitives` for the others.
*>
fn void Painter.paint_primitives(&self, sz[<2>] screen_size_px, float pixels_per_point, ClippedPrimitive[] primitives)
{
	self.paint_viewport_primitives(ROOT_VIEWPORT, screen_size_px, pixels_per_point, primitives);
}

<*
 `paint_primitives` for the viewport `viewport_id`, whose context the caller made current: uses (and creates on
 first use) that viewport's VAO, since vertex array objects are not shared between GL contexts.
*>
fn void Painter.paint_viewport_primitives(&self, ulong viewport_id, sz[<2>] screen_size_px, float pixels_per_point, ClippedPrimitive[] primitives)
{
	if (screen_size_px[0] == 0 || screen_size_px[1] == 0 || pixels_per_point <= 0.0f || !self.program) return;
	self.vao = self.viewport_vao(viewport_id);
	self.prepare_painting(screen_size_px, pixels_per_point);
	foreach (&p : primitives)
	{
		switch (p.primitive.kind)
		{
			case MESH:
				break;
			case CLEAR:
				// glClear has no rect argument: clear inside the scissor box.
				set_clip_rect(screen_size_px, pixels_per_point, p.clip_rect.intersect(p.primitive.clear));
				gl::clearColor(0, 0, 0, 0);
				gl::clear(GL_COLOR_BUFFER_BIT);
				continue;
			case CALLBACK:
				self.paint_callback(screen_size_px, pixels_per_point, p.clip_rect, &p.primitive.callback);
				continue;
		}
		sz nv = p.primitive.mesh.vertices.len();
		sz ni = p.primitive.mesh.indices.len();
		if (!nv || !ni) continue;
		ScissorRect sc;
		ScissorRect? sc_opt = clip_rect_to_scissor(p.clip_rect, pixels_per_point, screen_size_px);
		if (catch sc_opt) continue;
		sc = sc_opt;
		GlTexture*? texture = self.texture(p.primitive.mesh.texture_id);
		if (catch texture) continue;
		gl::scissor(sc.x, sc.y, sc.width, sc.height);
		gl::bindTexture(GL_TEXTURE_2D, texture.name);
		gl::bufferData(GL_ARRAY_BUFFER, (gl::GLsizeiptr)(nv * Vertex::size), p.primitive.mesh.vertices.entries, GL_STREAM_DRAW);
		gl::bufferData(GL_ELEMENT_ARRAY_BUFFER, (gl::GLsizeiptr)(ni * uint::size), p.primitive.mesh.indices.entries, GL_STREAM_DRAW);
		gl::drawElements(GL_TRIANGLES, (gl::GLsizei)ni, GL_UNSIGNED_INT, null);
	}
	if (self.vao) gl::bindVertexArray(0);
	gl::bindBuffer(GL_ARRAY_BUFFER, 0);
	gl::bindBuffer(GL_ELEMENT_ARRAY_BUFFER, 0);
	gl::disable(GL_SCISSOR_TEST);
	@check_for_gl_error("painting");
}

<*
 The texture with this id.
 @return? TEXTURE_NOT_FOUND
*>
fn GlTexture*? Painter.texture(&self, TextureId id)
{
	foreach (&t : self.textures)
	{
		if (t.id.eq(id)) return t;
	}
	return TEXTURE_NOT_FOUND~;
}

<*
 Get the GL texture (name) bound to a `TextureId` (Rust: `Painter::texture`).
 @return? TEXTURE_NOT_FOUND
*>
fn gl::GLuint? Painter.gl_texture(&self, TextureId id) => self.texture(id)!.name;

<* Set the filtering and wrap mode of the bound texture. *>
fn void Painter.apply_options(&self, TextureOptions options)
{
	gl::texParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, gl_filter(options.magnification));
	gl::texParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, gl_min_filter(options));
	gl::texParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_S, gl_wrap(options.wrap_mode));
	gl::texParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_T, gl_wrap(options.wrap_mode));
}

<*
 Create, replace or patch the texture `id` with `delta` (egui_glow's set_texture). A delta with
 a position patches a sub-rectangle of an existing texture.
 @return? TEXTURE_NOT_FOUND, INVALID_TEXTURE_UPDATE, TEXTURE_TOO_LARGE
*>
fn void? Painter.set_texture(&self, TextureId id, ImageDelta* delta)
{
	ColorImage* image = &delta.image;
	sz w = image.size[0];
	sz h = image.size[1];
	if (w == 0 || h == 0) return;
	if (image.pixels.len != (usz)(w * h)) return INVALID_TEXTURE_UPDATE~;
	if (w > self.max_texture_dim || h > self.max_texture_dim) return TEXTURE_TOO_LARGE~;
	TexFormat fmt = texture_format(self.shader_version);
	gl::pixelStorei(GL_UNPACK_ALIGNMENT, 4);
	if (delta.has_pos)
	{
		GlTexture* t = self.texture(id)!;
		if (t.native || delta.pos[0] + w > t.size[0] || delta.pos[1] + h > t.size[1]) return INVALID_TEXTURE_UPDATE~;
		gl::bindTexture(GL_TEXTURE_2D, t.name);
		self.apply_options(delta.options);
		t.options = delta.options;
		gl::texSubImage2D(GL_TEXTURE_2D, 0, (gl::GLint)delta.pos[0], (gl::GLint)delta.pos[1], (gl::GLsizei)w, (gl::GLsizei)h,
		                         fmt.format, fmt.type, image.pixels.ptr);
		if (delta.options.has_mipmap_mode && gl::generateMipmap) gl::generateMipmap(GL_TEXTURE_2D);
		return;
	}
	GlTexture* t;
	if (try existing = self.texture(id))
	{
		t = existing;
		if (t.native)
		{
			// Replacing a native texture with an egui-managed one: forget the native name.
			t.native = false;
			gl::genTextures(1, &t.name);
		}
	}
	else
	{
		self.textures.push({ .id = id });
		t = &self.textures[^1];
		gl::genTextures(1, &t.name);
	}
	t.size = { w, h };
	t.options = delta.options;
	gl::bindTexture(GL_TEXTURE_2D, t.name);
	self.apply_options(delta.options);
	gl::texImage2D(GL_TEXTURE_2D, 0, fmt.internal_format, (gl::GLsizei)w, (gl::GLsizei)h, 0, fmt.format, fmt.type, image.pixels.ptr);
	if (delta.options.has_mipmap_mode && gl::generateMipmap) gl::generateMipmap(GL_TEXTURE_2D);
	@check_for_gl_error("tex_image_2d");
}

<* Delete a texture (native ones are only forgotten). Unknown ids are ignored. *>
fn void Painter.free_texture(&self, TextureId id)
{
	foreach (i, &t : self.textures)
	{
		if (t.id.eq(id))
		{
			if (!t.native) gl::deleteTextures(1, &t.name);
			self.textures.remove_at(i);
			return;
		}
	}
}

<*
 Make an existing GL texture usable in egui (`ui.image(id, ...)`), like egui_glow's
 register_native_texture. The painter never deletes it; free the id with free_texture.
*>
fn TextureId Painter.register_native_texture(&self, gl::GLuint native, sz[<2>] size = { 0, 0 }, TextureOptions options = epaint::TEXTURE_LINEAR)
{
	TextureId id = { USER, self.next_native_id++ };
	self.textures.push({ .id = id, .name = native, .size = size, .options = options, .native = true });
	return id;
}

<*
 Point `id` at another GL texture (Rust: `Painter::replace_native_texture`). An egui-managed texture it replaces
 is deleted by `destroy`; a native one is only forgotten. An unknown id is registered as a native texture.
*>
fn void Painter.replace_native_texture(&self, TextureId id, gl::GLuint replacing)
{
	if (try t = self.texture(id))
	{
		if (!t.native && t.name != replacing) self.textures_to_destroy.push(t.name);
		t.name = replacing;
		return;
	}
	self.textures.push({ .id = id, .name = replacing, .options = epaint::TEXTURE_LINEAR, .native = true });
}

<*
 Read back the framebuffer (top row first) as a ColorImage allocated with `allocator`,
 like egui_glow's read_screen_rgba. Useful for screenshots and tests.
*>
fn ColorImage Painter.read_screen_rgba(&self, Allocator allocator, sz[<2>] size)
{
	ColorImage img = color_image::filled(allocator, size);
	if (!size[0] || !size[1]) return img;
	gl::pixelStorei(GL_PACK_ALIGNMENT, 4);
	gl::readPixels(0, 0, (gl::GLsizei)size[0], (gl::GLsizei)size[1], GL_RGBA, GL_UNSIGNED_BYTE, img.pixels.ptr);
	// GL rows are bottom-up: flip.
	for (sz y = 0; y < size[1] / 2; y++)
	{
		Color32* a = img.pixels.ptr + y * size[0];
		Color32* b = img.pixels.ptr + (size[1] - 1 - y) * size[0];
		for (sz x = 0; x < size[0]; x++) @swap(a[x], b[x]);
	}
	return img;
}

<*
 Read back the framebuffer as tightly packed RGB bytes, bottom row first as GL returns it (Rust:
 `Painter::read_screen_rgb`), allocated with `allocator`.
*>
fn char[] Painter.read_screen_rgb(&self, Allocator allocator, sz[<2>] size)
{
	char[] pixels = alloc::new_array(allocator, char, size[0] * size[1] * 3);
	if (!pixels.len) return pixels;
	gl::pixelStorei(GL_PACK_ALIGNMENT, 1);
	gl::readPixels(0, 0, (gl::GLsizei)size[0], (gl::GLsizei)size[1], GL_RGB, GL_UNSIGNED_BYTE, pixels.ptr);
	gl::pixelStorei(GL_PACK_ALIGNMENT, 4);
	return pixels;
}

<* Constructors of `Painter` (Rust: `Painter::new`). *>
module egui_glow::painter @feat(EGUI_GLOW & !WASM);
import egui_glow, std::collections::maybe;

<*
 Create a painter in the current GL context (Rust: `Painter::new`); see `Painter.init` for the arguments.
 @return? egui_glow::GL_LOAD_FAILED, egui_glow::SHADER_COMPILE_FAILED, egui_glow::PROGRAM_LINK_FAILED, egui_glow::BUFFER_CREATION_FAILED
 @require loader != null : "pass a GL function loader, e.g. egui_glfw::get_proc_address"
*>
fn Painter? new(GetProcAddressFn loader, String shader_prefix = "", Maybe{ShaderVersion} shader_version = {}, bool dithering = true,
	Allocator allocator = mem)
{
	Painter painter;
	painter.init(loader, shader_prefix, shader_version, dithering, allocator)!;
	return painter;
}

<* Constructors of `CallbackFn` (Rust: `CallbackFn::new`). *>
module egui_glow::callback_fn @feat(EGUI_GLOW & !WASM);
import egui_glow;

<* A paint callback that calls `callback(info, painter, user)` (Rust: `CallbackFn::new`). *>
fn CallbackFn new(CallbackFnFn callback, void* user = null) => { callback, user };

<* `ShaderVersion` detection (Rust: `ShaderVersion::get` / `parse`). *>
module egui_glow::shader_version @feat(EGUI_GLOW & !WASM);
import egui_glow, opengl::gl;

<* The dialect of the current context, from GL_SHADING_LANGUAGE_VERSION (Rust: `ShaderVersion::get`). *>
fn ShaderVersion get()
{
	String glsl = egui_glow::gl_string(GL_SHADING_LANGUAGE_VERSION);
	if (!glsl.len) return egui_glow::shader_version_from_gl_version(egui_glow::gl_string(GL_VERSION));
	return parse(glsl);
}

<*
 Parse a GL_SHADING_LANGUAGE_VERSION string (Rust: `ShaderVersion::parse`): "1.20 ..." -> GL120,
 "1.40"/"3.0" -> GL140, "3.30"+ -> GL330, "OpenGL ES GLSL ES 3.00" -> ES300, "... ES 1.00" -> ES100.
*>
fn ShaderVersion parse(String glsl_ver)
{
	usz start = 0;
	while (start < glsl_ver.len && !(glsl_ver[start] >= '0' && glsl_ver[start] <= '9')) start++;
	bool es = glsl_ver[:start].contains(" ES ");
	int[2] v = egui_glow::gl_version_numbers(glsl_ver[start..]);
	int maj = v[0];
	int min = v[1];
	if (es) return maj >= 3 ? ES300 : ES100;
	if (maj > 3 || (maj == 3 && min >= 30)) return GL330;
	if (maj > 1 || (maj == 1 && min >= 40)) return GL140;
	return GL120;
}

<* Declares the EGUI_GLOW feature (`-D EGUI_GLOW` or `"features": ["EGUI_GLOW"]` enables egui_glow). *>
module egui_glow_feature;
$featdef EGUI_GLOW;
