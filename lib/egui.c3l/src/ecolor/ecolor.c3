<*
 ecolor: egui's color crate. Color conversions and types.

 This crate is built for the wants and needs of egui (<https://github.com/emilk/egui/>).
 If you want an actual good color crate, use `color` (<https://crates.io/crates/color>) instead.

 If you want a compact color representation, use `Color32`.
 If you want to manipulate RGBA colors in linear space use `Rgba`.
 If you want to manipulate colors in a way closer to how humans think about colors, use `HsvaGamma`.

 Conventions: the word "gamma" or "srgb" is used to refer to values in the non-linear space defined by
 the sRGB transfer function (<https://en.wikipedia.org/wiki/SRGB>).
 We use `char` (u8) for anything in the "gamma" space.
 We use `float` in 0-1 range for anything in the linear space.

 - `Color32` is an alias of `char[<4>]`: sRGBA bytes with premultiplied alpha (what the GPU gets).
 - `Rgba` is an alias of `float[<4>]`: linear RGBA with premultiplied alpha (for math).
 - `Hsva` / `HsvaGamma` are distinct typedefs of `float[<4>]` holding hue, saturation, value and alpha
   in `x`, `y`, `z`, `w` (read them with `.h()`, `.s()`, `.v()`, `.a`), used by the color picker.

 Constructors and constants mirror Rust: `color32::from_rgb(..)`, `color32::RED`, `rgba::from_gray(..)`.

 Rust getters that are native vector members here: `Color32::r()/g()/b()/a()` and `Rgba::r()/g()/b()/a()` are
 the swizzles `.r` `.g` `.b` `.a` (C3 does not allow a vector method named like a swizzle); indexing `c[0]`,
 `==`, `+`, `*` are builtin too.

 As in Rust, `Color32` is premultiplied in gamma space: the sRGB bytes themselves are multiplied by alpha.
*>
module ecolor;
import std::math @norecurse, std::io;

<*
 This format is used for space-efficient color representation (32 bits) (Rust: `Color32`).

 Instead of manipulating this directly it is often better
 to first convert it to either `Rgba` or `Hsva`.

 Internally this uses 0-255 gamma space `sRGBA` color with premultiplied alpha.

 It's the non-linear ("gamma") values that are multiplied with the alpha.

 Premultiplied alpha means that the color values have been pre-multiplied with the alpha (opacity).
 This is in contrast with "normal" RGBA, where the alpha is separate (or "unmultiplied").
 Using premultiplied alpha has some advantages:
 * It allows encoding additive colors
 * It is the better way to blend colors, e.g. when filtering texture colors
 * Because of the above, it is the better way to encode colors in a GPU texture

 The color space is assumed to be sRGB (<https://en.wikipedia.org/wiki/SRGB>).

 All operations on `Color32` are done in "gamma space".
 This is not physically correct, but it is fast and sometimes more perceptually even than linear space.
 If you instead want to perform these operations in linear-space color, use `Rgba`.

 An `alpha=0` means the color is to be treated as an additive color.

 C3: an alias of `char[<4>]`; the components (`.r` `.g` `.b` multiplied by alpha, `.a` the opacity) are swizzles.
*>
alias Color32 = char[<4>];
<*
 0-1 linear space `RGBA` color with premultiplied alpha (Rust: `Rgba`).

 See `Color32` for explanation of what "premultiplied alpha" means.
*>
alias Rgba = float[<4>];

<*
 Errors of hex parsing (Rust: `ParseHexColorError::{MissingHash, InvalidLength, InvalidInt}`).
 `hex_color::from_str` requires the leading `#` (MISSING_HASH); `color32::from_hex` accepts it without.
*>
excuse MISSING_HASH, INVALID_HEX_LENGTH, INVALID_HEX_DIGIT;
<* The fault type of hex parsing: one of `MISSING_HASH`, `INVALID_HEX_LENGTH`, `INVALID_HEX_DIGIT` (Rust: `ParseHexColorError`). *>
alias ParseHexColorError = fault;

// ---- gamma <-> linear

<* gamma [0, 255] -> linear [0, 1]. *>
fn float linear_f32_from_gamma_u8(char s)
{
	if (s <= 10) return (float)s / 3294.6f;
	return math::pow(((float)s + 14.025f) / 269.025f, 2.4f);
}

<*
 linear [0, 255] -> linear [0, 1].
 Useful for alpha-channel.
*>
fn float linear_f32_from_linear_u8(char a) => (float)a / 255.0f;

<*
 linear [0, 1] -> gamma [0, 255] (clamped).
 Values outside this range will be clamped to the range.
*>
fn char gamma_u8_from_linear_f32(float l)
{
	if (l <= 0.0f) return 0;
	if (l <= 0.0031308f) return fast_round(3294.6f * l);
	if (l <= 1.0f) return fast_round(269.025f * math::pow(l, 1.0f / 2.4f) - 14.025f);
	return 255;
}

<*
 linear [0, 1] -> linear [0, 255] (clamped).
 Useful for alpha-channel.
*>
fn char linear_u8_from_linear_f32(float a) => fast_round(a * 255.0f);

<*
 gamma [0, 1] -> linear [0, 1] (not clamped).
 Works for numbers outside this range (e.g. negative numbers).
*>
fn float linear_from_gamma(float gamma)
{
	if (gamma < 0.0f) return -linear_from_gamma(-gamma);
	if (gamma <= 0.04045f) return gamma / 12.92f;
	return math::pow((gamma + 0.055f) / 1.055f, 2.4f);
}

<*
 linear [0, 1] -> gamma [0, 1] (not clamped).
 Works for numbers outside this range (e.g. negative numbers).
*>
fn float gamma_from_linear(float linear)
{
	if (linear < 0.0f) return -gamma_from_linear(-linear);
	if (linear <= 0.0031308f) return 12.92f * linear;
	return 1.055f * math::pow(linear, 1.0f / 2.4f) - 0.055f;
}

<* Compute `val * (frac / 255)`, rounded, with no floating point or divisions (Rust: the crate-private `mul_frac_round`). *>
fn char mul_frac_round(char val, char frac) @inline
{
	uint p = (uint)val * (uint)frac + 128;
	return (char)((p + (p >> 8)) >> 8);
}

<* Round a float to a byte, saturating at 0 and 255. *>
fn char fast_round(float r) @inline
{
	float v = r + 0.5f;
	if (v <= 0) return 0;
	if (v >= 255) return 255;
	return (char)v;
}

// ---- Color32 methods (on char[<4>])

<* True if alpha is 255. *>
fn bool Color32.is_opaque(self) => self[3] == 255;
<* Is the alpha=0? Then the color only adds light. *>
fn bool Color32.is_additive(self) => self[3] == 0;
<* Component-wise equality (Rust: `==`). *>
fn bool Color32.same_as(self, Color32 other) => self == other;
<* Premultiplied RGBA, as `[r, g, b, a]`. *>
fn char[<4>] Color32.to_array(self) => self;
<* Premultiplied RGBA, as `[r, g, b, a]` (Rust: `Color32::to_tuple`; C3 has no tuples). *>
fn char[<4>] Color32.to_tuple(self) => self.to_array();
<*
 Multiply with 127 to make color half as opaque, perceptually: every channel (alpha too) is multiplied
 by `factor / 255`, rounded (Rust: `Color32::gamma_multiply_u8`).

 Fast multiplication in gamma-space.

 This is perceptually even, and faster than `linear_multiply`.
*>
fn Color32 Color32.gamma_multiply_u8(self, char factor)
{
	uint f = factor;
	return {
		(char)(((uint)self[0] * f + 127) / 255),
		(char)(((uint)self[1] * f + 127) / 255),
		(char)(((uint)self[2] * f + 127) / 255),
		(char)(((uint)self[3] * f + 127) / 255),
	};
}
<*
 Converts to floating point values in the range 0-1 without any gamma space conversion
 (still premultiplied) (Rust: `Color32::to_normalized_gamma_f32`).

 Use this with great care! In almost all cases, you want to convert to `Rgba` instead
 in order to obtain linear space color values.
*>
fn float[<4>] Color32.to_normalized_gamma_f32(self) => (float[<4>])self / 255.0f;
<*
 Intensity of the color, from the gamma bytes (Rust: `Color32::intensity`).

 Returns a value in the range 0-1.
 The brighter the color, the closer to 1.
*>
fn float Color32.intensity(self) => ((float)self[0] * 0.299f + (float)self[1] * 0.587f + (float)self[2] * 0.114f) / 255.0f;

<* Returns an additive version of self (alpha = 0). *>
fn Color32 Color32.additive(self) => { self[0], self[1], self[2], 0 };

<* Returns an opaque version of self. *>
fn Color32 Color32.to_opaque(self) => self.to_rgba().to_opaque().to_color32();

<*
 Convert to a normal "unmultiplied" RGBA color (i.e. with separate alpha).

 This will unmultiply the alpha.

 This is the inverse of `color32::from_rgba_unmultiplied`,
 but due to precision problems it may return slightly different values for transparent colors.
*>
fn char[<4>] Color32.to_srgba_unmultiplied(self)
{
	char a = self[3];
	if (a == 255 || a == 0) return self;
	float factor = 255.0f / (float)a;
	return {
		fast_round(factor * (float)self[0]),
		fast_round(factor * (float)self[1]),
		fast_round(factor * (float)self[2]),
		a,
	};
}

<*
 Multiply with 0.5 to make color half as opaque, perceptually.

 Fast multiplication in gamma-space.

 This is perceptually even, and faster than `linear_multiply`.
*>
fn Color32 Color32.gamma_multiply(self, float factor)
{
	if (factor == 1.0f) return self;
	return {
		fast_round((float)self[0] * factor),
		fast_round((float)self[1] * factor),
		fast_round((float)self[2] * factor),
		fast_round((float)self[3] * factor),
	};
}

<*
 Multiply with 0.5 to make color half as opaque in linear space.

 This is using linear space, which is not perceptually even.
 You likely want to use `gamma_multiply` instead.
*>
fn Color32 Color32.linear_multiply(self, float factor) => (self.to_rgba() * factor).to_color32();

<* Lerp this color towards `other` by `t` in gamma space (fast, what egui uses for widget animations). *>
fn Color32 Color32.lerp_to_gamma(self, Color32 other, float t)
{
	Color32 out;
	for (int i = 0; i < 4; i++) out[i] = fast_round((float)self[i] + ((float)other[i] - (float)self[i]) * t);
	return out;
}

<* Blend two colors in gamma space, so that `self` is behind the argument (Rust: `Color32::blend`). *>
fn Color32 Color32.blend(self, Color32 on_top) => self.gamma_multiply_u8(255 - on_top[3]).add(on_top);

<* Saturating per-channel addition (Rust: `Color32 + Color32`; the native `+` on `char[<4>]` wraps around). *>
fn Color32 Color32.add(self, Color32 other)
{
	Color32 out;
	for (int i = 0; i < 4; i++) out[i] = self[i].sat_add(other[i]);
	return out;
}
<* Fast gamma-space multiplication, `a * b / 255` per channel (Rust: `Color32 * Color32`; the native `*` does not divide). *>
fn Color32 Color32.mul(self, Color32 other)
{
	Color32 out;
	for (int i = 0; i < 4; i++) out[i] = fast_round((float)self[i] * (float)other[i] / 255.0f);
	return out;
}

<* Convert to linear Rgba (premultiplied). *>
fn Rgba Color32.to_rgba(self)
{
	if (self[3] == 0)
	{
		// Additive, or completely transparent
		return {
			linear_f32_from_gamma_u8(self[0]),
			linear_f32_from_gamma_u8(self[1]),
			linear_f32_from_gamma_u8(self[2]),
			0.0f,
		};
	}
	float a = linear_f32_from_linear_u8(self[3]);
	return {
		linear_from_gamma((float)self[0] / (255.0f * a)) * a,
		linear_from_gamma((float)self[1] / (255.0f * a)) * a,
		linear_from_gamma((float)self[2] / (255.0f * a)) * a,
		a,
	};
}

<*
 Formats the color as a hex string `#rrggbbaa` (unmultiplied), allocated with `allocator`
 (Rust: `Color32::to_hex`).

 ```
 color32::RED.to_hex(mem)         // "#ff0000ff"
 color32::TRANSPARENT.to_hex(mem) // "#00000000"
 ```

 Uses the 8-digit format described in <https://drafts.csswg.org/css-color-4/#hex-color>,
 as that is the only format that is lossless.
 For other formats, see `HexColor`.
*>
fn String Color32.to_hex(self, Allocator allocator)
{
	char[<4>] c = self.to_srgba_unmultiplied();
	return string::format(allocator, "#%02x%02x%02x%02x", c[0], c[1], c[2], c[3]);
}

// ---- Rgba methods (on float[<4>])

<* How perceptually intense (bright) is the color? *>
fn float Rgba.intensity(self) => 0.3f * self[0] + 0.59f * self[1] + 0.11f * self[2];
<* Returns an opaque version of self: the unmultiplied color with alpha 1. *>
fn Rgba Rgba.to_opaque(self)
{
	float a = self[3];
	if (a == 0.0f) return { self[0], self[1], self[2], 1.0f };
	return { self[0] / a, self[1] / a, self[2] / a, 1.0f };
}
<* Return an additive version of this color (alpha = 0). *>
fn Rgba Rgba.additive(self) => { self[0], self[1], self[2], 0.0f };
<* Is the alpha=0? Then the color only adds light (Rust: `Rgba::is_additive`). *>
fn bool Rgba.is_additive(self) => self[3] == 0.0f;
<* Multiply with e.g. 0.5 to make us half transparent: every channel, alpha too (Rust: `Rgba::multiply`). *>
fn Rgba Rgba.multiply(self, float alpha) => self * alpha;
<* Premultiplied RGBA, as `[r, g, b, a]` (Rust: `Rgba::to_array`). *>
fn float[<4>] Rgba.to_array(self) => self;
<* Premultiplied RGBA, as `[r, g, b, a]` (Rust: `Rgba::to_tuple`; C3 has no tuples). *>
fn float[<4>] Rgba.to_tuple(self) => self.to_array();
<*
 Unmultiply the alpha: linear RGBA with separate alpha. Additive colors are returned as-is (Rust: `Rgba::to_rgba_unmultiplied`).
*>
fn float[<4>] Rgba.to_rgba_unmultiplied(self)
{
	float a = self[3];
	if (a == 0.0f) return self;
	return { ...self.rgb / a, a };
}
<* Blend two colors in linear space, so that `self` is behind the argument (Rust: `Rgba::blend`). *>
fn Rgba Rgba.blend(self, Rgba on_top) => self.multiply(1.0f - on_top[3]) + on_top;
<* Convert to sRGB bytes (Rust: `Color32::from(rgba)`). *>
fn Color32 Rgba.to_color32(self)
{
	float a = self[3];
	if (a == 0.0f)
	{
		// Additive, or completely transparent
		return {
			gamma_u8_from_linear_f32(self[0]),
			gamma_u8_from_linear_f32(self[1]),
			gamma_u8_from_linear_f32(self[2]),
			0,
		};
	}
	return {
		fast_round((float)gamma_u8_from_linear_f32(self[0] / a) * a),
		fast_round((float)gamma_u8_from_linear_f32(self[1] / a) * a),
		fast_round((float)gamma_u8_from_linear_f32(self[2] / a) * a),
		linear_u8_from_linear_f32(a),
	};
}
<* Unmultiply the alpha: sRGBA bytes, not premultiplied. *>
fn char[<4>] Rgba.to_srgba_unmultiplied(self) => self.to_color32().to_srgba_unmultiplied();

// ---- Hsva

<*
 Hue, saturation, value, alpha, as `{ h, s, v, a }` (Rust: `Hsva`). All in the range [0, 1].
 No premultiplied alpha.

 `h`: hue 0-1. `s`: saturation 0-1. `v`: value 0-1. `a`: alpha 0-1; a negative value signifies an
 additive color (and alpha is ignored).

 A distinct type over `float[<4>]`, so vector math and swizzles work (`hsva.y = 0.5f` sets the saturation,
 `hsva.a` is the alpha) while its methods don't clash with `Rgba`'s.
*>
typedef Hsva = float[<4>];

<*
 Like `Hsva` but with the `v` value (brightness) being gamma corrected
 so that it is somewhat perceptually even (Rust: `HsvaGamma`).

 `h`: hue 0-1. `s`: saturation 0-1. `v`: value 0-1, in gamma-space (~perceptually even). `a`: alpha 0-1;
 a negative value signifies an additive color (and alpha is ignored).
*>
typedef HsvaGamma = float[<4>];

<* Hue 0-1 (`x`). *>
fn float Hsva.h(self) => self.x;
<* Saturation 0-1 (`y`). *>
fn float Hsva.s(self) => self.y;
<* Value 0-1, linear (`z`). *>
fn float Hsva.v(self) => self.z;
<* Hue 0-1 (`x`). *>
fn float HsvaGamma.h(self) => self.x;
<* Saturation 0-1 (`y`). *>
fn float HsvaGamma.s(self) => self.y;
<* Value 0-1, in gamma-space (~perceptually even) (`z`). *>
fn float HsvaGamma.v(self) => self.z;

<* All ranges in 0-1, rgb is linear (and unmultiplied). Returns `{ h, s, v }`. *>
fn float[<3>] hsv_from_rgb(float[<3>] rgb)
{
	float r = rgb[0];
	float g = rgb[1];
	float b = rgb[2];
	float min = math::min(r, math::min(g, b));
	float max = math::max(r, math::max(g, b));
	float range = max - min;
	float h;
	if (max == min)
	{
		h = 0.0f;
	}
	else if (max == r)
	{
		h = (g - b) / (6.0f * range);
	}
	else if (max == g)
	{
		h = (b - r) / (6.0f * range) + 1.0f / 3.0f;
	}
	else
	{
		h = (r - g) / (6.0f * range) + 2.0f / 3.0f;
	}
	h += 1.0f; // wrap
	h -= math::trunc(h);
	float s = max == 0.0f ? 0.0f : 1.0f - min / max;
	return { h, s, max };
}

<* All ranges in 0-1, rgb is linear (and unmultiplied). `hsv` is `{ h, s, v }`. *>
fn float[<3>] rgb_from_hsv(float[<3>] hsv)
{
	float h = hsv[0] - math::trunc(hsv[0]) + 1.0f; // wrap
	h -= math::trunc(h);
	float s = math::clamp(hsv[1], 0.0f, 1.0f);
	float v = hsv[2];
	float h6 = h * 6.0f;
	int i = (int)math::floor(h6);
	float f = h6 - (float)i;
	float p = v * (1.0f - s);
	float q = v * (1.0f - f * s);
	float t = v * (1.0f - (1.0f - f) * s);
	switch (i % 6)
	{
		case 0: return { v, t, p };
		case 1: return { q, v, p };
		case 2: return { p, v, t };
		case 3: return { p, q, v };
		case 4: return { t, p, v };
		default: return { v, p, q };
	}
}

<* Linear premultiplied RGBA; negative alpha means additive. *>
fn Rgba Hsva.to_rgba_premultiplied(self)
{
	float[<3>] rgb = rgb_from_hsv(self.xyz);
	float a = self.w;
	if (a < 0.0f) return { ...rgb, 0.0f }; // additive
	return { ...rgb * a, a };
}
<*
 To linear space rgba in 0-1 range.

 Represents additive colors using a negative alpha.
*>
fn Rgba Hsva.to_rgba_unmultiplied(self)
{
	return { ...rgb_from_hsv(self.xyz), self.w };
}
<* Convert to sRGB bytes (Rust: `Color32::from(hsva)`). *>
fn Color32 Hsva.to_color32(self) => self.to_rgba_premultiplied().to_color32();
<* Put `v` into gamma space (Rust: `HsvaGamma::from(hsva)`). *>
fn HsvaGamma Hsva.to_gamma(self) => { self.x, self.y, gamma_from_linear(self.z), self.w };
<* Back to linear `v` (Rust: `Hsva::from(hsva_gamma)`). *>
fn Hsva HsvaGamma.to_hsva(self) => { self.x, self.y, linear_from_gamma(self.z), self.w };
<* Convert to sRGB bytes. *>
fn Color32 HsvaGamma.to_color32(self) => self.to_hsva().to_color32();

<* Rgba (premultiplied) -> Hsva. *>
fn Hsva Rgba.to_hsva(self) => hsva::from_rgba_premultiplied(self[0], self[1], self[2], self[3]);
<* Convert to `Hsva` (Rust: `Hsva::from(color32)`). *>
fn Hsva Color32.to_hsva(self) => self.to_rgba().to_hsva();

<* The same color with alpha 1 (Rust: `Hsva::to_opaque`). *>
fn Hsva Hsva.to_opaque(self) => { self.x, self.y, self.z, 1.0f };
<* Linear RGB, ignoring alpha (Rust: `Hsva::to_rgb`). *>
fn float[<3>] Hsva.to_rgb(self) => rgb_from_hsv(self.xyz);
<* sRGB bytes, ignoring alpha (Rust: `Hsva::to_srgb`). *>
fn char[<3>] Hsva.to_srgb(self)
{
	float[<3>] rgb = self.to_rgb();
	return { gamma_u8_from_linear_f32(rgb[0]), gamma_u8_from_linear_f32(rgb[1]), gamma_u8_from_linear_f32(rgb[2]) };
}
<* Premultiplied sRGBA bytes (Rust: `Hsva::to_srgba_premultiplied`). *>
fn char[<4>] Hsva.to_srgba_premultiplied(self) => self.to_color32().to_array();
<*
 To gamma-space 0-255: sRGBA bytes with separate alpha; additive colors get alpha |a| (Rust: `Hsva::to_srgba_unmultiplied`).
*>
fn char[<4>] Hsva.to_srgba_unmultiplied(self)
{
	Rgba c = self.to_rgba_unmultiplied();
	return {
		gamma_u8_from_linear_f32(c[0]),
		gamma_u8_from_linear_f32(c[1]),
		gamma_u8_from_linear_f32(c[2]),
		linear_u8_from_linear_f32(math::abs(c[3])),
	};
}

<*
 Cheap and ugly.
 Made for graying out disabled `Ui`s (Rust: `tint_color_towards`).

 Tints `color` towards `target`: halves it and adds half of the target, keeping the (premultiplied) alpha
 sensible.
*>
fn Color32 tint_color_towards(Color32 color, Color32 target)
{
	char r = color[0];
	char g = color[1];
	char b = color[2];
	char a = color[3];
	if (a == 0)
	{
		r /= 2;
		g /= 2;
		b /= 2;
	}
	else if (a < 170)
	{
		char div = (char)(2 * 255 / (int)a);
		r = r / 2 + target[0] / div;
		g = g / 2 + target[1] / div;
		b = b / 2 + target[2] / div;
		a /= 2;
	}
	else
	{
		r = r / 2 + target[0] / 2;
		g = g / 2 + target[1] / 2;
		b = b / 2 + target[2] / 2;
	}
	return { r, g, b, a };
}

// ---- Color32 constructors and constants: `color32::from_rgb(..)`, `color32::RED`, ...
<* Constructors and constants of `Color32`: `color32::from_rgb(..)`, `color32::RED`, ... *>
module ecolor::color32;
import ecolor, std::core::string;

<* Named colors (Rust: `Color32::TRANSPARENT`, `Color32::BLACK`, ...). *>
const Color32 TRANSPARENT = { 0, 0, 0, 0 };
const Color32 BLACK = { 0, 0, 0, 255 };
const Color32 DARK_GRAY = { 96, 96, 96, 255 };
const Color32 GRAY = { 160, 160, 160, 255 };
const Color32 LIGHT_GRAY = { 220, 220, 220, 255 };
const Color32 WHITE = { 255, 255, 255, 255 };
const Color32 BROWN = { 165, 42, 42, 255 };
const Color32 DARK_RED = { 0x8B, 0, 0, 255 };
const Color32 RED = { 255, 0, 0, 255 };
const Color32 LIGHT_RED = { 255, 128, 128, 255 };
const Color32 CYAN = { 0, 255, 255, 255 };
const Color32 MAGENTA = { 255, 0, 255, 255 };
const Color32 YELLOW = { 255, 255, 0, 255 };
const Color32 ORANGE = { 255, 165, 0, 255 };
const Color32 LIGHT_YELLOW = { 255, 255, 0xE0, 255 };
const Color32 KHAKI = { 240, 230, 140, 255 };
const Color32 DARK_GREEN = { 0, 0x64, 0, 255 };
const Color32 GREEN = { 0, 255, 0, 255 };
const Color32 LIGHT_GREEN = { 0x90, 0xEE, 0x90, 255 };
const Color32 DARK_BLUE = { 0, 0, 0x8B, 255 };
const Color32 BLUE = { 0, 0, 255, 255 };
const Color32 LIGHT_BLUE = { 0xAD, 0xD8, 0xE6, 255 };
const Color32 PURPLE = { 0x80, 0, 0x80, 255 };
const Color32 GOLD = { 255, 215, 0, 255 };
<* Semi-transparent green used for debug painting. *>
const Color32 DEBUG_COLOR = { 0, 200, 0, 128 };
<*
 An ugly color that is planned to be replaced before making it to the screen.

 This is an invalid color, in that it does not correspond to a valid multiplied color,
 nor to an additive color.

 This is used as a special color key,
 i.e. often taken to mean "no color".
*>
const Color32 PLACEHOLDER = { 64, 254, 0, 128 };

<* From RGB with alpha of 255 (opaque) (Rust: `Color32::from_rgb`). *>
fn Color32 from_rgb(char r, char g, char b) => { r, g, b, 255 };
<* From RGB into an additive color (will make everything it blends with brighter). *>
fn Color32 from_rgb_additive(char r, char g, char b) => { r, g, b, 0 };
<*
 From `sRGBA` with premultiplied alpha.

 You likely want to use `color32::from_rgba_unmultiplied` instead.
*>
fn Color32 from_rgba_premultiplied(char r, char g, char b, char a) => { r, g, b, a };
<* Opaque gray. *>
fn Color32 from_gray(char l) => { l, l, l, 255 };
<* Black with the given opacity. *>
fn Color32 from_black_alpha(char a) => { 0, 0, 0, a };
<* White with the given opacity (Rust: `Color32::from_white_alpha`). *>
fn Color32 from_white_alpha(char a) => { a, a, a, a };
<* Additive white with the given luminance. *>
fn Color32 from_additive_luminance(char l) => { l, l, l, 0 };

<*
 From `sRGBA` with separate alpha.

 This is a "normal" RGBA value that you would find in a color picker or a table somewhere.

 You can use `Color32.to_srgba_unmultiplied` to get back these values,
 but for transparent colors what you get back might be slightly different (rounding errors).
*>
fn Color32 from_rgba_unmultiplied(char r, char g, char b, char a)
{
	if (a == 255) return { r, g, b, 255 };
	if (a == 0) return TRANSPARENT;
	return { ecolor::mul_frac_round(r, a), ecolor::mul_frac_round(g, a), ecolor::mul_frac_round(b, a), a };
}

<*
 This is the same as `from_rgba_unmultiplied`, but (in Rust) for const contexts
 (Rust: `Color32::from_rgba_unmultiplied_const`, a `const fn`; C3 cannot evaluate it at compile time,
 so this is an ordinary function).
*>
fn Color32 from_rgba_unmultiplied_const(char r, char g, char b, char a) => from_rgba_unmultiplied(r, g, b, a);

<*
 Parses a color from a hex string: `#rgb`, `#rgba`, `#rrggbb` or `#rrggbbaa` (Rust: `Color32::from_hex`),
 according to the specification in <https://drafts.csswg.org/css-color-4/#hex-color>. Alpha is unmultiplied.

 Unlike Rust the leading `#` is optional here; `hex_color::from_str` is the strict form.

 ```
 color32::from_hex("#ff0000")!! == color32::RED
 color32::from_hex("#00ff00ff")!! == color32::GREEN
 color32::from_hex("#00f")!! == color32::BLUE
 color32::from_hex("#0000")!! == color32::TRANSPARENT
 ```

 @return? ecolor::INVALID_HEX_LENGTH, ecolor::INVALID_HEX_DIGIT
*>
fn Color32? from_hex(String hex)
{
	if (hex.len > 0 && hex[0] == '#') hex = hex[1..];
	char[4] c = { 0, 0, 0, 255 };
	switch (hex.len)
	{
		case 3:
		case 4:
			for (sz i = 0; i < hex.len; i++)
			{
				char d = hex_digit(hex[i])!;
				c[i] = d * 17;
			}
		case 6:
		case 8:
			for (sz i = 0; i < hex.len / 2; i++)
			{
				c[i] = hex_digit(hex[2 * i])! * 16 + hex_digit(hex[2 * i + 1])!;
			}
		default:
			return ecolor::INVALID_HEX_LENGTH~;
	}
	return from_rgba_unmultiplied(c[0], c[1], c[2], c[3]);
}

<* Value of one hex digit. *>
fn char? hex_digit(char ch) @private
{
	switch (ch)
	{
		case '0'..'9': return ch - '0';
		case 'a'..'f': return ch - 'a' + 10;
		case 'A'..'F': return ch - 'A' + 10;
		default: return ecolor::INVALID_HEX_DIGIT~;
	}
}

// ---- Rgba constructors: `rgba::from_gray(..)`, ...
<* Constructors and constants of `Rgba`: `rgba::from_gray(..)`, ... *>
module ecolor::rgba;
import ecolor, ecolor::color32;

<* Named colors (Rust: `Rgba::TRANSPARENT`, ...). *>
const Rgba TRANSPARENT = { 0, 0, 0, 0 };
const Rgba BLACK = { 0, 0, 0, 1 };
const Rgba WHITE = { 1, 1, 1, 1 };
const Rgba RED = { 1, 0, 0, 1 };
const Rgba GREEN = { 0, 1, 0, 1 };
const Rgba BLUE = { 0, 0, 1, 1 };

<* From linear values with premultiplied alpha. *>
fn Rgba from_rgba_premultiplied(float r, float g, float b, float a) => { r, g, b, a };
<* From linear values with separate alpha. *>
fn Rgba from_rgba_unmultiplied(float r, float g, float b, float a) => { r * a, g * a, b * a, a };
<* From sRGB bytes with premultiplied alpha. *>
fn Rgba from_srgba_premultiplied(char r, char g, char b, char a)
	=> color32::from_rgba_premultiplied(r, g, b, a).to_rgba();
<* From sRGB bytes with separate alpha. *>
fn Rgba from_srgba_unmultiplied(char r, char g, char b, char a)
	=> color32::from_rgba_unmultiplied(r, g, b, a).to_rgba();
<* Opaque color from linear values. *>
fn Rgba from_rgb(float r, float g, float b) => { r, g, b, 1.0f };
<* Opaque linear gray. *>
fn Rgba from_gray(float l) => { l, l, l, 1.0f };
<* Gray from separate luminance and alpha. *>
fn Rgba from_luminance_alpha(float l, float a) => { l * a, l * a, l * a, a };
<* Transparent black: black with the given opacity. *>
fn Rgba from_black_alpha(float a) => { 0, 0, 0, a };

// ---- Hsva constructors
<* Constructors of `Hsva`: `hsva::new(..)`, `hsva::from_rgb(..)`. *>
module ecolor::hsva;
import ecolor, ecolor::color32;

<* From its four components (Rust: `Hsva::new`). *>
fn Hsva new(float h, float s, float v, float a) => { h, s, v, a };
<* From opaque linear RGB (Rust: `Hsva::from_rgb`). *>
fn Hsva from_rgb(float[<3>] rgb) => { ...ecolor::hsv_from_rgb(rgb), 1.0f };
<* From opaque sRGB bytes (Rust: `Hsva::from_srgb`). *>
fn Hsva from_srgb(char[<3>] srgb)
{
	return from_rgb({ ecolor::linear_f32_from_gamma_u8(srgb[0]), ecolor::linear_f32_from_gamma_u8(srgb[1]), ecolor::linear_f32_from_gamma_u8(srgb[2]) });
}
<* From `sRGBA` with premultiplied alpha (Rust: `Hsva::from_srgba_premultiplied`). *>
fn Hsva from_srgba_premultiplied(char[<4>] srgba) => srgba.to_hsva();
<* From `sRGBA` without premultiplied alpha (Rust: `Hsva::from_srgba_unmultiplied`). *>
fn Hsva from_srgba_unmultiplied(char[<4>] srgba) => color32::from_rgba_unmultiplied(srgba[0], srgba[1], srgba[2], srgba[3]).to_hsva();
<*
 From linear RGBA with premultiplied alpha; zero alpha with color gives an additive Hsva (Rust: `Hsva::from_rgba_premultiplied`).
*>
fn Hsva from_rgba_premultiplied(float r, float g, float b, float a)
{
	if (a <= 0.0f)
	{
		if (r == 0.0f && b == 0.0f && a == 0.0f) return { 0, 0, 0, 0 };
		return from_additive_rgb({ r, g, b });
	}
	return { ...ecolor::hsv_from_rgb((float[<3>]){ r, g, b } / a), a };
}
<* From linear RGBA without premultiplied alpha (Rust: `Hsva::from_rgba_unmultiplied`). *>
fn Hsva from_rgba_unmultiplied(float r, float g, float b, float a)
{
	return { ...ecolor::hsv_from_rgb({ r, g, b }), a };
}
<* An additive color (alpha -0.5, i.e. negative) from linear RGB (Rust: `Hsva::from_additive_rgb`). *>
fn Hsva from_additive_rgb(float[<3>] rgb) => { ...ecolor::hsv_from_rgb(rgb), -0.5f };
<* An additive color from sRGB bytes (Rust: `Hsva::from_additive_srgb`). *>
fn Hsva from_additive_srgb(char[<3>] srgb)
{
	return from_additive_rgb({ ecolor::linear_f32_from_gamma_u8(srgb[0]), ecolor::linear_f32_from_gamma_u8(srgb[1]), ecolor::linear_f32_from_gamma_u8(srgb[2]) });
}

<* Constructors of `Rgba` (Rust: `Rgba::...`). *>
module ecolor::rgba;
import ecolor, std::math @norecurse, std::io;

<* Transparent white: white with the given opacity. *>
fn Rgba from_white_alpha(float a) => { a, a, a, a };

<*
 A color together with the hex notation it was written in (Rust: `HexColor`, an enum with one `Color32` payload
 per variant). Parse with `hex_color::from_str("#ff8800")`, print with `to_string` or `%s`.
*>
module ecolor;
import std::io, std::core::string;

<* Which hex notation (Rust: the variants `Hex3`, `Hex4`, `Hex6`, `Hex8` of `HexColor`). *>
enum HexColorKind : char
{
	<* 3 hexadecimal digits, one for each of the r, g, b channels (`#rgb`). *>
	HEX3, // #rgb
	<* 4 hexadecimal digits, one for each of the r, g, b, a channels (`#rgba`). *>
	HEX4, // #rgba
	<* 6 hexadecimal digits, two for each of the r, g, b channels (`#rrggbb`). *>
	HEX6, // #rrggbb
	<* 8 hexadecimal digits, two for each of the r, g, b, a channels (`#rrggbbaa`). *>
	HEX8, // #rrggbbaa
}

<*
 A wrapper around `Color32` that converts to and from a hex-color string (Rust: `HexColor`).

 Parse with `hex_color::from_str("#ff8800")`, print with `to_string` or `%s`.
*>
struct HexColor
{
	HexColorKind kind;
	Color32 value;
}

<* Retrieves the inner `Color32` (Rust: `HexColor::color`). *>
fn Color32 HexColor.color(&self) => self.value;

<* Formats as `#rgb`, `#rgba`, `#rrggbb` or `#rrggbbaa` (unmultiplied), per `kind` (Rust: `Display`). *>
fn sz? HexColor.to_format(&self, Formatter* f) @dynamic
{
	char[<4>] c = self.value.to_srgba_unmultiplied();
	switch (self.kind)
	{
		case HEX3: return f.printf("#%x%x%x", c[0] >> 4, c[1] >> 4, c[2] >> 4);
		case HEX4: return f.printf("#%x%x%x%x", c[0] >> 4, c[1] >> 4, c[2] >> 4, c[3] >> 4);
		case HEX6: return f.printf("#%02x%02x%02x", c[0], c[1], c[2]);
		case HEX8: return f.printf("#%02x%02x%02x%02x", c[0], c[1], c[2], c[3]);
	}
}

<* The hex string, allocated with `allocator` (Rust: `HexColor::to_string`). *>
fn String HexColor.to_string(&self, Allocator allocator) => string::format(allocator, "%s", *self);

<*
 Convert colors to and from the hex-color string format at runtime.

 Supports the 3, 4, 6, and 8-digit formats, according to the specification in
 <https://drafts.csswg.org/css-color-4/#hex-color>.

 Constructors of `HexColor` (Rust: `HexColor::Hex3(c)`, ..., `HexColor::from_str`).
*>
module ecolor::hex_color;
import ecolor, ecolor::color32;

<* `#rgb` notation (Rust: `HexColor::Hex3`). *>
fn HexColor hex3(Color32 c) => { HEX3, c };
<* `#rgba` notation (Rust: `HexColor::Hex4`). *>
fn HexColor hex4(Color32 c) => { HEX4, c };
<* `#rrggbb` notation (Rust: `HexColor::Hex6`). *>
fn HexColor hex6(Color32 c) => { HEX6, c };
<* `#rrggbbaa` notation (Rust: `HexColor::Hex8`). *>
fn HexColor hex8(Color32 c) => { HEX8, c };

<*
 Parses a hex color string: the 3, 4, 6 or 8-digit format `#rgb`, `#rgba`, `#rrggbb`, `#rrggbbaa`;
 the `#` is required (Rust: `HexColor::from_str`).

 @return? ecolor::MISSING_HASH, ecolor::INVALID_HEX_LENGTH, ecolor::INVALID_HEX_DIGIT
*>
fn HexColor? from_str(String s)
{
	if (s.len == 0 || s[0] != '#') return ecolor::MISSING_HASH~;
	return from_str_without_hash(s[1..]);
}

<*
 Parses a string as a hex color without the leading `#` character
 (Rust: `HexColor::from_str_without_hash`). Alpha is unmultiplied.

 Returns an error if the length of the string does not correspond to one of the standard
 formats (3, 4, 6, or 8), or if it contains non-hex characters.

 @return? ecolor::INVALID_HEX_LENGTH, ecolor::INVALID_HEX_DIGIT
*>
fn HexColor? from_str_without_hash(String s)
{
	char[4] c = { 0, 0, 0, 255 };
	switch (s.len)
	{
		case 3:
		case 4:
			for (sz i = 0; i < s.len; i++) c[i] = digit(s[i])! * 17;
		case 6:
		case 8:
			for (sz i = 0; i < s.len / 2; i++) c[i] = digit(s[2 * i])! * 16 + digit(s[2 * i + 1])!;
		default:
			return ecolor::INVALID_HEX_LENGTH~;
	}
	switch (s.len)
	{
		case 3: return { HEX3, color32::from_rgb(c[0], c[1], c[2]) };
		case 4: return { HEX4, color32::from_rgba_unmultiplied(c[0], c[1], c[2], c[3]) };
		case 6: return { HEX6, color32::from_rgb(c[0], c[1], c[2]) };
		default: return { HEX8, color32::from_rgba_unmultiplied(c[0], c[1], c[2], c[3]) };
	}
}

<* Value of one hex digit. *>
fn char? digit(char ch) @private
{
	switch (ch)
	{
		case '0'..'9': return ch - '0';
		case 'a'..'f': return ch - 'a' + 10;
		case 'A'..'F': return ch - 'A' + 10;
		default: return ecolor::INVALID_HEX_DIGIT~;
	}
}
