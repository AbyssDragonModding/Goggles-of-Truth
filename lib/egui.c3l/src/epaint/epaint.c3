<*
 epaint: a simple 2D graphics library for turning simple 2D shapes and text into textured triangles,
 made for egui (Rust: `epaint/src/lib.rs`).

 Create some `Shape`s and pass them to `Tessellator.tessellate_shapes` to generate `Mesh`es
 (as `ClippedPrimitive`s) that you can then paint using some graphics API of your choice (e.g. OpenGL).
 Here the backends are egui_glow, egui_vulkan, egui_wgpu and egui_web.

 Coordinate system: the left-top corner of the screen is `(0.0, 0.0)`,
 with X increasing to the right and Y increasing downwards.

 `epaint` uses logical _points_ as its coordinate system.
 Those relate to physical _pixels_ by the `pixels_per_point` scale factor.
 For example, a high-dpi screen can have `pixels_per_point = 2.0`,
 meaning there are two physical screen pixels for each logical point.

 Angles are in radians, and are measured clockwise from the X-axis, which has angle=0.

 Memory convention used across the library: anything produced for a single frame
 (shapes, meshes, primitives, texture deltas, platform output) is allocated with the
 allocator passed in, normally `tmem` inside an `@pool()` that spans the frame.
 Long-lived state (fonts, atlases, memory) uses the heap.
*>
module epaint;
import emath, ecolor, std::collections::list;

<* Was epaint compiled with the `rayon` feature? Never: the C3 port is single-threaded (Rust: `HAS_RAYON`). *>
const bool HAS_RAYON = false;

<*
 The UV coordinate of a white region of the texture mesh.

 The default egui texture has the top-left corner pixel fully white.
 You need to use a clamping texture sampler for this to work
 (so it doesn't do bilinear blending with the bottom right corner).
*>
const Pos2 WHITE_UV = { 0, 0 };

<* The variant tag of `TextureId`. *>
enum TextureKind : char
{
	<*
	 Textures allocated using `TextureManager` (Rust: `TextureId::Managed`).

	 The first texture (`Managed(0)`) is used for the font data.
	*>
	MANAGED,
	<*
	 Your own texture, defined in any which way you want (Rust: `TextureId::User`).
	 The backend renderer will presumably use this to look up what texture to use.
	*>
	USER,
}

<*
 What texture to use in a `Mesh` (Rust: `enum TextureId { Managed(u64), User(u64) }`).

 If you don't want to use a texture, use `TEXTURE_DEFAULT` (`Managed(0)`) and `WHITE_UV` for the uv-coordinates.
*>
struct TextureId
{
	TextureKind kind;
	ulong id;
}

<*
 The epaint font texture, `Managed(0)` (Rust: `TextureId::default()`).
*>
const TextureId TEXTURE_DEFAULT = { MANAGED, 0 };

<* Equality (Rust: `==`). *>
fn bool TextureId.eq(self, TextureId other) => self.kind == other.kind && self.id == other.id;
<* Hash, so ids can key a HashMap (Rust: `Hash`). *>
fn uint TextureId.hash(self) => (uint)(self.id ^ (self.id >> 32)) * 31 + (uint)self.kind;
<* Equality, as required by HashMap. *>
fn bool TextureId.equals(self, TextureId other) => self.eq(other);
<* Ordering: all `MANAGED` before `USER`, then by id (Rust: `Ord`). *>
fn int TextureId.compare_to(self, TextureId other)
{
	if (self.kind != other.kind) return self.kind.ordinal < other.kind.ordinal ? -1 : 1;
	return self.id < other.id ? -1 : self.id > other.id ? 1 : 0;
}

<* Constructors of `TextureId` (Rust: the `TextureId::Managed` / `TextureId::User` variants). *>
module epaint::texture_id;
import epaint;

<* A texture allocated by the TextureManager (Rust: `TextureId::Managed(id)`). *>
fn TextureId managed(ulong id) @inline => { MANAGED, id };
<* A texture of your own (Rust: `TextureId::User(id)`). *>
fn TextureId user(ulong id) @inline => { USER, id };

module epaint;
import emath, ecolor, std::collections::list;

<* The variant tag of `Primitive`. *>
enum PrimitiveKind : char
{
	MESH,     // Rust: `Primitive::Mesh`
	CALLBACK, // Rust: `Primitive::Callback`
	<*
	 Sets the pixels of a rect (in points) to transparent black, without blending (Rust: `Primitive::Clear`).

	 Only the part inside `ClippedPrimitive.clip_rect` is cleared. See `ShapeKind.CLEAR`.
	*>
	CLEAR,
}

<*
 A rendering primitive (Rust: `enum Primitive { Mesh(Mesh), Callback(PaintCallback), Clear(Rect) }`):
 a `mesh`, a paint `callback`, or `clear`, a rect (in points) whose pixels are set to transparent black without
 blending (only the part inside the clip rect). The zero value is an empty `MESH`.
*>
struct Primitive
{
	PrimitiveKind kind;
	union
	{
		Mesh mesh;
		PaintCallback callback;
		Rect clear;
	}
}

<*
 A `Mesh` or `PaintCallback` (or a rect to clear) within a clip rectangle (Rust: `ClippedPrimitive`).

 Everything is using logical points.
*>
struct ClippedPrimitive
{
	<*
	 Clip / scissor rectangle.
	 Only show the part of the `Mesh` that falls within this.
	*>
	Rect clip_rect;
	<*
	 What to paint: either a `Mesh` or a `PaintCallback` (or a rect to clear).
	*>
	Primitive primitive;
}

<* A list of clipped primitives: a frame's paint output. *>
alias ClippedPrimitiveList = List{ClippedPrimitive};

<* Constructors of `Primitive` (Rust: the `Primitive::*` variants). *>
module epaint::primitive;
import emath;
import epaint;

<* A mesh primitive; takes ownership of `mesh` (Rust: `Primitive::Mesh`). *>
fn Primitive mesh(Mesh mesh) @inline => { .kind = MESH, .mesh = mesh };
<* A paint-callback primitive (Rust: `Primitive::Callback`). *>
fn Primitive callback(PaintCallback callback) @inline => { .kind = CALLBACK, .callback = callback };
<* Clear `rect` (points) to transparent black (Rust: `Primitive::Clear`). *>
fn Primitive clear(Rect rect) @inline => { .kind = CLEAR, .clear = rect };
