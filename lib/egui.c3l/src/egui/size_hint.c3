<*
 SizeHint: at what resolution an image should be rasterized (egui/src/load.rs).
*>
module egui;
import emath, std::math @norecurse;

<* Which `SizeHint` variant this is. *>
enum SizeHintKind : char
{
	<*
	 Scale original size by some factor, keeping the original aspect ratio. Rust: `SizeHint::Scale`.

	 The original size of the image is usually its texel resolution, but for an SVG it's the point size of the SVG.

	 For instance, setting a scale of 2.0 will rasterize SVGs to twice their original size, which is useful for
	 high-DPI displays.
	*>
	SCALE,
	<* Scale to exactly this pixel width, keeping the original aspect ratio. Rust: `SizeHint::Width`. *>
	WIDTH,
	<* Scale to exactly this pixel height, keeping the original aspect ratio. Rust: `SizeHint::Height`. *>
	HEIGHT,
	<* Scale to this pixel size. Rust: `SizeHint::Size`. *>
	SIZE,
}

<*
 Given as a hint for image loading requests: the size an image should be rasterized at, used by loaders of scalable
 images (e.g. SVG).

 Used mostly for rendering SVGs to a good size. The SizeHint determines at what resolution the image should be
 rasterized.

 The default is `SCALE` 1. Rust: `egui::load::SizeHint`.
*>
struct SizeHint
{
	SizeHintKind kind; // which variant
	float scale; // SCALE: factor of the original size
	uint width; // WIDTH and SIZE: width in pixels
	uint height; // HEIGHT and SIZE: height in pixels
	<* SIZE: if true, the image will be as large as possible while still fitting within the given width/height. *>
	bool maintain_aspect_ratio;
}

<* Multiply the size hint by a factor. Rust: `SizeHint::scale_by`. *>
fn SizeHint SizeHint.scale_by(self, float factor)
{
	switch (self.kind)
	{
		case SCALE: self.scale *= factor;
		case WIDTH: self.width = (uint)math::round(factor * (float)self.width);
		case HEIGHT: self.height = (uint)math::round(factor * (float)self.height);
		case SIZE:
			self.width = (uint)math::round(factor * (float)self.width);
			self.height = (uint)math::round(factor * (float)self.height);
	}
	return self;
}

<* Constructors of `SizeHint` (Rust: `SizeHint::...`). *>
module egui::size_hint;
import egui;

<* Rust: `SizeHint::default()` (`default` is a C3 keyword), i.e. `Scale(1.0)`. *>
fn SizeHint default_() => { .kind = SCALE, .scale = 1.0f };
<* Rust: `SizeHint::Scale`. *>
fn SizeHint scale(float scale) => { .kind = SCALE, .scale = scale };
<* Rust: `SizeHint::Width`. *>
fn SizeHint width(uint width) => { .kind = WIDTH, .width = width };
<* Rust: `SizeHint::Height`. *>
fn SizeHint height(uint height) => { .kind = HEIGHT, .height = height };
<* Rust: `SizeHint::Size`. *>
fn SizeHint size(uint width, uint height, bool maintain_aspect_ratio) => { .kind = SIZE, .width = width, .height = height, .maintain_aspect_ratio = maintain_aspect_ratio };
