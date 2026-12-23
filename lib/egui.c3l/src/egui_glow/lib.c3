<*
 egui_glow crate root (Rust `egui_glow/src/lib.rs`): GL error checks, `HardwareAcceleration`
 and `GlowConfiguration`.
*>
module egui_glow @feat(EGUI_GLOW & !WASM);
import opengl::gl, std::io, std::collections::maybe;

<* The name of a glGetError code, e.g. "GL_INVALID_ENUM" ("<unknown>" for others). *>
fn String gl_error_name(gl::GLenum error_code)
{
	switch (error_code)
	{
		case GL_INVALID_ENUM: return "GL_INVALID_ENUM";
		case GL_INVALID_VALUE: return "GL_INVALID_VALUE";
		case GL_INVALID_OPERATION: return "GL_INVALID_OPERATION";
		case GL_STACK_OVERFLOW: return "GL_STACK_OVERFLOW";
		case GL_STACK_UNDERFLOW: return "GL_STACK_UNDERFLOW";
		case GL_OUT_OF_MEMORY: return "GL_OUT_OF_MEMORY";
		case GL_INVALID_FRAMEBUFFER_OPERATION: return "GL_INVALID_FRAMEBUFFER_OPERATION";
		case GL_CONTEXT_LOST: return "GL_CONTEXT_LOST";
		case 0x8031: return "GL_TABLE_TOO_LARGE1";
		case 0x9242: return "CONTEXT_LOST_WEBGL";
		default: return "<unknown>";
	}
}

<*
 Check for an OpenGL error and report it on stderr (Rust: `egui_glow::check_for_gl_error_impl`, used by the
 `check_for_gl_error!` macros). Returns the error code (GL_NO_ERROR = 0 if there was none, or if GL is not loaded).
*>
fn gl::GLenum check_for_gl_error_impl(String file, uint line, String context)
{
	if (!gl::getError) return GL_NO_ERROR;
	gl::GLenum error_code = gl::getError();
	if (error_code == GL_NO_ERROR) return error_code;
	if (context.len)
	{
		io::eprintfn("GL error, at %s:%d (%s): %s (0x%X). Please file a bug at https://github.com/emilk/egui/issues",
		             file, line, context, gl_error_name(error_code), error_code);
	}
	else
	{
		io::eprintfn("GL error, at %s:%d: %s (0x%X). Please file a bug at https://github.com/emilk/egui/issues",
		             file, line, gl_error_name(error_code), error_code);
	}
	return error_code;
}

<*
 Check for an OpenGL error and report it on stderr (Rust: `check_for_gl_error!`, which uses `log::error`).
 Only active in safe (debug) builds! Returns the error code, GL_NO_ERROR in release builds.
 ```
 egui_glow::@check_for_gl_error();
 egui_glow::@check_for_gl_error("during painting");
 ```
*>
macro gl::GLenum @check_for_gl_error(String $context = "")
{
	$if env::COMPILER_SAFE_MODE:
		return check_for_gl_error_impl($$FILE, $$LINE, $context);
	$else
		return GL_NO_ERROR;
	$endif
}

<*
 Check for an OpenGL error and report it on stderr, in every build (Rust: `check_for_gl_error_even_in_release!`).
 WARNING: slow! Only use during setup!
*>
macro gl::GLenum @check_for_gl_error_even_in_release(String $context = "")
{
	return check_for_gl_error_impl($$FILE, $$LINE, $context);
}

<* Selects the level of hardware graphics acceleration (Rust: `egui_glow::HardwareAcceleration`). *>
enum HardwareAcceleration : char
{
	REQUIRED,   // Require graphics acceleration.
	PREFERRED,  // Prefer graphics acceleration, but fall back to software.
	OFF,        // Do NOT use graphics acceleration. On some platforms (macOS) this is ignored and treated the same as PREFERRED.
}

<* Configuration for using glow with eframe or the `EguiGlow` integration (Rust: `egui_glow::GlowConfiguration`). *>
struct GlowConfiguration
{
	<*
	 Turn on vertical syncing, limiting the FPS to the display refresh rate.
	 On Wayland, eframe always paces frames by the compositor's frame callbacks instead, so this has no effect there.
	 The default is true.
	*>
	bool vsync;
	<* Specify whether or not hardware acceleration is preferred, required, or not. Default: PREFERRED. *>
	HardwareAcceleration hardware_acceleration;
	<*
	 Needed for cross compiling for VirtualBox VMSVGA driver with OpenGL ES 2.0 and OpenGL 2.1 which doesn't support
	 sRGB texture (see https://github.com/emilk/egui/pull/1993). For OpenGL ES 2.0: set this to ES100 to solve the
	 blank texture problem (by using the "fallback shader"). Empty = detect.
	*>
	Maybe{ShaderVersion} shader_version;
}

<* Constructors of `GlowConfiguration` (Rust: `impl Default for GlowConfiguration`). *>
module egui_glow::glow_configuration @feat(EGUI_GLOW & !WASM);
import egui_glow;

<* vsync on, hardware acceleration preferred, shader version detected (Rust: `GlowConfiguration::default`). *>
fn GlowConfiguration default_() => { .vsync = true, .hardware_acceleration = PREFERRED };
