<*
 Images in RAM (Rust: `epaint/src/image.rs`): `ImageData`, `ColorImage`, `FontColorTransferFunction`, `ImageDelta`.
*>
module epaint;
import emath, ecolor, std::math @norecurse;

<* The pixel data does not match the given image resolution (Rust panics instead). *>
excuse IMAGE_SIZE_MISMATCH;

// ----------------------------------------------------------------------------

<* The variant tag of `ImageData`. *>
enum ImageDataKind : char
{
	<*
	 RGBA image (Rust: `ImageData::Color`).
	*>
	COLOR,
}

<*
 An image stored in RAM (Rust: `enum ImageData { Color(Arc<ColorImage>) }`).

 To load an image file, see `color_image::from_rgba_unmultiplied`.

 This is currently an enum with only one variant, but more image types may be added in the future.
 The variant `COLOR` is stored in the inline `color` member: an `ImageData`
 converts implicitly to a `ColorImage` and exposes its fields (`size`, `pixels`, ...).
 Rust shares the image with an `Arc`; here the pixel buffer is borrowed (owned by whoever made the `ColorImage`).

 See also: `ColorImage`.
*>
struct ImageData
{
	inline ColorImage color;
	ImageDataKind kind;
}

<* Image resolution in texels (Rust: `ImageData::resolution`). *>
fn sz[<2>] ImageData.resolution(&self) @inline => self.color.size;
<* Image width in texels (Rust: `ImageData::width`). *>
fn sz ImageData.width(&self) @inline => self.color.size[0];
<* Image height in texels (Rust: `ImageData::height`). *>
fn sz ImageData.height(&self) @inline => self.color.size[1];
<* Bytes per texel: 4 for `COLOR` (Rust: `ImageData::bytes_per_pixel`). *>
fn sz ImageData.bytes_per_pixel(&self)
{
	switch (self.kind)
	{
		case COLOR: return 4;
	}
}

<* Constructors of `ImageData` (Rust: `ImageData::Color(..)` / `From<ColorImage>`). *>
module epaint::image_data;
import epaint;

<* Wrap a color image (Rust: `ImageData::Color(Arc::new(image))` / `ImageData::from(image)`). *>
fn ImageData color(ColorImage image) @inline => { image, COLOR };

// ----------------------------------------------------------------------------

module epaint;
import emath, ecolor, std::math @norecurse;

<*
 A 2D RGBA color image in RAM: sRGBA with premultiplied alpha (Rust: `ColorImage`).

 Rust keeps the fields private; `size` is Rust's `resolution` field (the `resolution()` method returns it).
 The pixels are owned by the allocator that created them: release with `free(allocator)`.
*>
struct ColorImage
{
	<*
	 width, height in texels (Rust: `resolution`).
	*>
	sz[<2>] size;
	<*
	 The pixels, row by row, from top to bottom.
	*>
	Color32[] pixels;
	<*
	 Size of the original SVG image (if any), or just the texel resolution of the image.
	*>
	Vec2 source_size;
}

<* Image resolution in texels (Rust: `ColorImage::resolution`). *>
fn sz[<2>] ColorImage.resolution(&self) @inline => self.size;
<* Image width in texels (Rust: `ColorImage::width`). *>
fn sz ColorImage.width(&self) @inline => self.size[0];
<* Image height in texels (Rust: `ColorImage::height`). *>
fn sz ColorImage.height(&self) @inline => self.size[1];
<*
 The pixels in the image, row-major, mutable (Rust: `ColorImage::pixels_mut`). Rust's `pixels()` is the
 `pixels` field (C3 forbids a method named like a field), and Rust's `source_size()` is the `source_size` field.
*>
fn Color32[] ColorImage.pixels_mut(&self) @inline => self.pixels;
<*
 A view of the underlying data as bytes, 4 per texel (Rust: `ColorImage::as_raw`, `&[u8]`).
*>
fn char[] ColorImage.as_raw(&self) @inline => ((char*)self.pixels.ptr)[:self.pixels.len * 4];
<*
 A mutable view of the underlying data as bytes, 4 per texel (Rust: `ColorImage::as_raw_mut`, `&mut [u8]`).
*>
fn char[] ColorImage.as_raw_mut(&self) @inline => ((char*)self.pixels.ptr)[:self.pixels.len * 4];

<*
 Set the source size of e.g. the original SVG image (Rust: `ColorImage::with_source_size`).
*>
fn ColorImage ColorImage.with_source_size(self, Vec2 source_size)
{
	self.source_size = source_size;
	return self;
}

<*
 The pixel at (x, y) (Rust: `image[(x, y)]`).
 @require x < self.size[0] && y < self.size[1] : "pixel out of bounds"
*>
fn Color32 ColorImage.get(&self, sz x, sz y) => self.pixels[y * self.size[0] + x];
<*
 Write the pixel at (x, y) (Rust: `image[(x, y)] = c`).
 @require x < self.size[0] && y < self.size[1] : "pixel out of bounds"
*>
fn void ColorImage.set(&self, sz x, sz y, Color32 c) { self.pixels[y * self.size[0] + x] = c; }

<*
 The pixel at `xy = { x, y }` (Rust: `Index<(usize, usize)>`): `image[{ x, y }]`.
 @require xy[0] < self.size[0] && xy[1] < self.size[1] : "pixel out of bounds"
*>
fn Color32 ColorImage.index(&self, sz[<2>] xy) @operator([]) => self.pixels[xy[1] * self.size[0] + xy[0]];
<*
 A pointer to the pixel at `xy = { x, y }` (Rust: `IndexMut<(usize, usize)>`): `&image[{ x, y }]`.
 @require xy[0] < self.size[0] && xy[1] < self.size[1] : "pixel out of bounds"
*>
fn Color32* ColorImage.index_ref(&self, sz[<2>] xy) @operator(&[]) => &self.pixels[xy[1] * self.size[0] + xy[0]];
<*
 Write the pixel at `xy = { x, y }` (Rust: `IndexMut<(usize, usize)>`): `image[{ x, y }] = c`.
 @require xy[0] < self.size[0] && xy[1] < self.size[1] : "pixel out of bounds"
*>
fn void ColorImage.index_set(&self, sz[<2>] xy, Color32 c) @operator([]=) { self.pixels[xy[1] * self.size[0] + xy[0]] = c; }

<* Equality of resolution, source size and pixels (Rust: `PartialEq`). *>
fn bool ColorImage.eq(&self, ColorImage other)
{
	if (self.size != other.size || self.source_size != other.source_size) return false;
	if (self.pixels.len != other.pixels.len) return false;
	foreach (i, p : self.pixels) if (p != other.pixels[i]) return false;
	return true;
}

<* Release the pixels with the allocator that created them. *>
fn void ColorImage.free(&self, Allocator allocator)
{
	alloc::free(allocator, self.pixels);
	self.pixels = {};
}

<*
 A deep copy, with the pixels allocated with `allocator` (Rust: `Clone`).
*>
fn ColorImage ColorImage.clone(&self, Allocator allocator)
{
	ColorImage out = *self;
	out.pixels = alloc::clone_slice(allocator, self.pixels);
	return out;
}

<*
 Double the height until it is larger than `required_height`, filling new rows with transparent pixels.
 The pixels must have been allocated with `allocator`. Returns true if the image grew.
 (Rust: `ColorImage::grow_to_min_height`, crate-private.)
*>
fn bool ColorImage.grow_to_min_height(&self, Allocator allocator, sz required_height)
{
	while (required_height >= self.size[1]) self.size[1] *= 2;
	sz num_pixels = self.size[0] * self.size[1];
	if (self.pixels.len >= num_pixels) return false;
	Color32[] bigger = alloc::new_array(allocator, Color32, num_pixels);
	bigger[:self.pixels.len] = self.pixels[..];
	foreach (&p : bigger[self.pixels.len..]) *p = { 0, 0, 0, 0 };
	alloc::free(allocator, self.pixels);
	self.pixels = bigger;
	return true;
}

<*
 Create a new image from a patch of the current image, allocated with `allocator` (Rust: `ColorImage::region`).

 This method is especially convenient for screenshotting a part of the app
 since `region` can be interpreted as screen coordinates of the entire screenshot if `pixels_per_point`
 is provided for the native application (Rust: `Option<f32>`, `None` = 1.0).
 The floats of the `Rect` are cast to integers, rounding them down in order to interpret them as indices
 to the image data.

 @require region.min.x <= region.max.x && region.min.y <= region.max.y : "Screenshot region is invalid"
 @require (sz)(region.max.x * pixels_per_point) <= self.size[0] && (sz)(region.max.y * pixels_per_point) <= self.size[1] : "Screenshot region is outside the image"
*>
fn ColorImage ColorImage.region(&self, Allocator allocator, Rect region, float pixels_per_point = 1.0f)
{
	sz min_x = (sz)(region.min.x * pixels_per_point);
	sz max_x = (sz)(region.max.x * pixels_per_point);
	sz min_y = (sz)(region.min.y * pixels_per_point);
	sz max_y = (sz)(region.max.y * pixels_per_point);
	return self.region_by_pixels(allocator, { min_x, min_y }, { max_x - min_x, max_y - min_y });
}

<*
 Clone a sub-region as a new image, allocated with `allocator` (Rust: `ColorImage::region_by_pixels`).

 @require pos[0] + size[0] <= self.size[0] : "x + w should be <= self.width()"
 @require pos[1] + size[1] <= self.size[1] : "y + h should be <= self.height()"
*>
fn ColorImage ColorImage.region_by_pixels(&self, Allocator allocator, sz[<2>] pos, sz[<2>] size)
{
	Color32[] px = alloc::new_array(allocator, Color32, size[0] * size[1]);
	for (sz y = 0; y < size[1]; y++)
	{
		sz offset = (pos[1] + y) * self.size[0] + pos[0];
		px[y * size[0] : size[0]] = self.pixels[offset : size[0]];
	}
	return color_image::new(size, px);
}

<* Constructors of `ColorImage` (Rust: `ColorImage::...`). *>
module epaint::color_image;
import epaint, emath, ecolor, std::math @norecurse;

<*
 Create an image from the given pixels, row by row, from top to bottom; takes ownership of `pixels`
 (Rust: `ColorImage::new`). `resolution[0] * resolution[1]` must equal `pixels.len`.

 @require resolution[0] * resolution[1] == pixels.len : "resolution does not match pixels.len"
*>
fn ColorImage new(sz[<2>] resolution, Color32[] pixels)
	=> { resolution, pixels, (Vec2)resolution };

<*
 Create an image filled with the given color, allocated with `allocator` (Rust: `ColorImage::filled`).
*>
fn ColorImage filled(Allocator allocator, sz[<2>] resolution, Color32 color = { 0, 0, 0, 0 })
{
	Color32[] px = alloc::new_array(allocator, Color32, resolution[0] * resolution[1]);
	foreach (&p : px) *p = color;
	return new(resolution, px);
}

<*
 Create a `ColorImage` from flat un-multiplied RGBA data (4 bytes per texel)
 (Rust: `ColorImage::from_rgba_unmultiplied`, which panics on a size mismatch).

 This is usually what you want to use after having loaded an image file.
 Fails if `resolution[0] * resolution[1] * 4 != rgba.len`.
 ```
 // `rgba` holds the decoded RGBA8 pixels of a `w` x `h` image.
 ColorImage image = color_image::from_rgba_unmultiplied(mem, { w, h }, rgba)!;
 ```

 @return? epaint::IMAGE_SIZE_MISMATCH
*>
fn ColorImage? from_rgba_unmultiplied(Allocator allocator, sz[<2>] resolution, char[] rgba)
{
	if (rgba.len != resolution[0] * resolution[1] * 4) return epaint::IMAGE_SIZE_MISMATCH~;
	Color32[] px = alloc::new_array(allocator, Color32, resolution[0] * resolution[1]);
	foreach (i, &p : px) *p = color32::from_rgba_unmultiplied(rgba[i * 4], rgba[i * 4 + 1], rgba[i * 4 + 2], rgba[i * 4 + 3]);
	return new(resolution, px);
}

<*
 Build from flat premultiplied sRGBA bytes (4 per texel) (Rust: `ColorImage::from_rgba_premultiplied`).
 @return? epaint::IMAGE_SIZE_MISMATCH
*>
fn ColorImage? from_rgba_premultiplied(Allocator allocator, sz[<2>] resolution, char[] rgba)
{
	if (rgba.len != resolution[0] * resolution[1] * 4) return epaint::IMAGE_SIZE_MISMATCH~;
	Color32[] px = alloc::new_array(allocator, Color32, resolution[0] * resolution[1]);
	foreach (i, &p : px) *p = color32::from_rgba_premultiplied(rgba[i * 4], rgba[i * 4 + 1], rgba[i * 4 + 2], rgba[i * 4 + 3]);
	return new(resolution, px);
}

<*
 Create a `ColorImage` from flat opaque gray data, one byte per texel (Rust: `ColorImage::from_gray`).
 Fails if `resolution[0] * resolution[1] != gray.len`.

 @return? epaint::IMAGE_SIZE_MISMATCH
*>
fn ColorImage? from_gray(Allocator allocator, sz[<2>] resolution, char[] gray)
{
	if (gray.len != resolution[0] * resolution[1]) return epaint::IMAGE_SIZE_MISMATCH~;
	Color32[] px = alloc::new_array(allocator, Color32, gray.len);
	foreach (i, &p : px) *p = color32::from_gray(gray[i]);
	return new(resolution, px);
}

<*
 Produces the next gray value, or returns a fault (any, e.g. `io::EOF`) when the sequence ends
 (Rust's `Iterator<Item = u8>` for `from_gray_iter`).
*>
alias GrayIterFn = fn char?(void* user);

<*
 Alternative method to `from_gray`.
 Create a `ColorImage` from a sequence of opaque gray values (Rust: `ColorImage::from_gray_iter`): `next` is
 called until it returns a fault. Fails if the number of values is not `resolution[0] * resolution[1]`.

 @return? epaint::IMAGE_SIZE_MISMATCH
*>
fn ColorImage? from_gray_iter(Allocator allocator, sz[<2>] resolution, GrayIterFn next, void* user)
{
	sz n = resolution[0] * resolution[1];
	Color32[] px = alloc::new_array(allocator, Color32, n);
	defer catch alloc::free(allocator, px);
	sz count = 0;
	while (true)
	{
		char? g = next(user);
		if (catch g) break;
		if (count >= n) return epaint::IMAGE_SIZE_MISMATCH~;
		px[count++] = color32::from_gray(g);
	}
	if (count != n) return epaint::IMAGE_SIZE_MISMATCH~;
	return new(resolution, px);
}

<*
 Create a `ColorImage` from flat RGB data (3 bytes per texel) (Rust: `ColorImage::from_rgb`).

 This is what you want to use after having loaded an image file (and if
 you are ignoring the alpha channel, considering it to always be 0xff).
 Fails if `resolution[0] * resolution[1] * 3 != rgb.len`.

 @return? epaint::IMAGE_SIZE_MISMATCH
*>
fn ColorImage? from_rgb(Allocator allocator, sz[<2>] resolution, char[] rgb)
{
	if (rgb.len != resolution[0] * resolution[1] * 3) return epaint::IMAGE_SIZE_MISMATCH~;
	Color32[] px = alloc::new_array(allocator, Color32, resolution[0] * resolution[1]);
	foreach (i, &p : px) *p = color32::from_rgb(rgb[i * 3], rgb[i * 3 + 1], rgb[i * 3 + 2]);
	return new(resolution, px);
}

<*
 An example color image (128x64, hue across, alpha down), useful for tests (Rust: `ColorImage::example`).
*>
fn ColorImage example(Allocator allocator)
{
	sz width = 128;
	sz height = 64;
	ColorImage img = filled(allocator, { width, height }, color32::TRANSPARENT);
	for (sz y = 0; y < height; y++)
	{
		for (sz x = 0; x < width; x++)
		{
			Hsva hsva = { (float)x / (float)width, 1.0f, 1.0f, (float)y / (float)height };
			img.set(x, y, hsva.to_color32());
		}
	}
	return img;
}

// ----------------------------------------------------------------------------

module epaint;
import emath, ecolor, std::math @norecurse;

<* The variant tag of `FontColorTransferFunction`. The zero value is the Rust default. *>
enum FontColorTransferFunctionKind : char
{
	<*
	 `alpha = 2 * coverage - coverage^2`; the default.

	 This looks good for white-on-black text, i.e. dark mode.

	 Very similar to a gamma of 0.5, but produces sharper text.
	 See https://www.desmos.com/calculator/w0ndf5blmn for a comparison to gamma=0.5.
	*>
	TWO_COVERAGE_MINUS_COVERAGE_SQ,
	<*
	 Use the raw RGBA values from the font rasterizer, without any conversion.

	 This is the required mode for colored emojis etc.

	 This mode looks good for black-on-white text, i.e. light mode.
	*>
	OFF,
	<*
	 `alpha = coverage^gamma`.

	 Gamma=1 looks good for black-on-white text, i.e. light mode.
	*>
	GAMMA,
}

<*
 How to convert font coverage values into alpha and color values
 (Rust: `enum FontColorTransferFunction { Off, Gamma(f32), TwoCoverageMinusCoverageSq }`).

 epaint stores all glyphs in the font atlas as white (with varying opacity),
 so that egui can reuse the same glyph for different text colors
 (with a simple color multiplication in the shader).

 Because of this simplification, we need to apply a non-linear
 ramp to the glyph colors before writing them into the font atlas,
 as a way to compensate.

 This whole thing is less than rigorous.

 It would be better to either render all text colors into the font atlas
 (which would require more atlas space, but would allow for more accurate rendering of colored text and emojis),
 or do the color compensation in the shader, based on the active text color.

 When experimenting, use https://fonts.google.com/specimen/Ubuntu to compare to a ground truth.

 See https://hikogui.org/2022/10/24/the-trouble-with-anti-aliasing.html for related analysis.

 `gamma` is only used by the `GAMMA` variant. The zero value `{}` is the Rust default (`TWO_COVERAGE_MINUS_COVERAGE_SQ`).
*>
struct FontColorTransferFunction
{
	FontColorTransferFunctionKind kind;
	float gamma;
}

<* Equality (Rust: `PartialEq`). *>
fn bool FontColorTransferFunction.eq(self, FontColorTransferFunction other)
	=> self.kind == other.kind && (self.kind != GAMMA || self.gamma == other.gamma);

<* True for `OFF` and `GAMMA(1.0)`: values pass through unchanged. *>
fn bool FontColorTransferFunction.is_identity(self)
	=> self.kind == OFF || (self.kind == GAMMA && self.gamma == 1.0f);

<*
 How to convert a white color written by the font rasterizer
 into a color to be written into the font atlas (Rust: `FontColorTransferFunction::to_atlas_color`).
*>
fn Color32 FontColorTransferFunction.to_atlas_color(self, Color32 input_color)
{
	if (self.is_identity()) return input_color;
	float coverage = ecolor::linear_f32_from_linear_u8(input_color.a);
	float alpha = self.kind == GAMMA ? math::pow(coverage, self.gamma) : 2.0f * coverage - coverage * coverage;
	return color32::from_white_alpha(ecolor::linear_u8_from_linear_f32(alpha));
}

<* Convert coverage (clamped to 0..1) to alpha (Rust: `FontColorTransferFunction::alpha_from_coverage`). *>
fn float FontColorTransferFunction.alpha_from_coverage(self, float coverage)
{
	coverage = math::clamp(coverage, 0.0f, 1.0f);
	if (self.is_identity()) return coverage;
	if (self.kind == GAMMA) return math::pow(coverage, self.gamma);
	return 2.0f * coverage - coverage * coverage;
}

<* Convert coverage to a premultiplied white color (Rust: `FontColorTransferFunction::color_from_coverage`). *>
fn Color32 FontColorTransferFunction.color_from_coverage(self, float coverage)
	=> color32::from_white_alpha(ecolor::linear_u8_from_linear_f32(self.alpha_from_coverage(coverage)));

<*
 The closest gamma exponent (Rust: `FontColorTransferFunction::to_gamma`): 1 for `OFF`, `gamma` for `GAMMA`,
 0.5 for `TWO_COVERAGE_MINUS_COVERAGE_SQ`.
*>
fn float FontColorTransferFunction.to_gamma(self)
{
	switch (self.kind)
	{
		case OFF: return 1.0f;
		case GAMMA: return self.gamma;
		case TWO_COVERAGE_MINUS_COVERAGE_SQ: return 0.5f;
	}
}

<* Constructors and constants of `FontColorTransferFunction` (Rust: `FontColorTransferFunction::...`). *>
module epaint::font_color_transfer_function;
import epaint;

<*
 Use the raw RGBA values from the rasterizer, without any conversion (Rust: `FontColorTransferFunction::Off`).

 This is the required mode for colored emojis etc. It looks good for black-on-white text, i.e. light mode.
*>
const FontColorTransferFunction OFF = { .kind = OFF };
<*
 `alpha = 2 * coverage - coverage^2` (Rust: `FontColorTransferFunction::TwoCoverageMinusCoverageSq`, the default).

 This looks good for white-on-black text, i.e. dark mode.
 Very similar to a gamma of 0.5, but produces sharper text.
*>
const FontColorTransferFunction TWO_COVERAGE_MINUS_COVERAGE_SQ = { .kind = TWO_COVERAGE_MINUS_COVERAGE_SQ };
<* A good-looking default for light mode, black-on-white text (Rust: `FontColorTransferFunction::LIGHT_MODE_DEFAULT`). *>
const FontColorTransferFunction LIGHT_MODE_DEFAULT = OFF;
<* A good-looking default for dark mode, white-on-black text (Rust: `FontColorTransferFunction::DARK_MODE_DEFAULT`). *>
const FontColorTransferFunction DARK_MODE_DEFAULT = TWO_COVERAGE_MINUS_COVERAGE_SQ;

<*
 `alpha = coverage^gamma` (Rust: `FontColorTransferFunction::Gamma(gamma)`).

 Gamma=1 looks good for black-on-white text, i.e. light mode.
*>
fn FontColorTransferFunction gamma(float gamma) @inline => { GAMMA, gamma };

// ----------------------------------------------------------------------------

module epaint;
import emath, ecolor, std::math @norecurse;

<*
 A change to an image (Rust: `ImageDelta`).

 Either a whole new image, or an update to a rectangular region of it.
 Rust's `pos: Option<[usize; 2]>` is `has_pos` + `pos` here. The pixels are premultiplied sRGBA.
*>
struct ImageDelta
{
	<*
	 What to set the texture to.

	 If `has_pos` is false, this describes the whole texture.

	 If `has_pos` is true, this describes a patch of the whole image starting at `pos`.
	*>
	ImageData image;
	TextureOptions options;
	<*
	 If false, set the whole texture to `image`.

	 If true, update a sub-region of an already allocated texture with the patch in `image`
	 (Rust: `pos.is_some()`).
	*>
	bool has_pos;
	<*
	 Where the patch goes, when `has_pos`.
	*>
	sz[<2>] pos;
}

<* Is this affecting the whole texture? If false, this is a partial (sub-region) update (Rust: `ImageDelta::is_whole`). *>
fn bool ImageDelta.is_whole(&self) @inline => !self.has_pos;

<* Constructors of `ImageDelta` (Rust: `ImageDelta::full` / `ImageDelta::partial`). *>
module epaint::image_delta;
import epaint;

<* Update the whole texture; `image` is borrowed, not copied (Rust: `ImageDelta::full`). *>
fn ImageDelta full(ColorImage image, TextureOptions options) => { image_data::color(image), options, false, {} };

<* Update a sub-region of an existing texture; `image` is borrowed, not copied (Rust: `ImageDelta::partial`). *>
fn ImageDelta partial(sz[<2>] pos, ColorImage image, TextureOptions options) => { image_data::color(image), options, true, pos };
