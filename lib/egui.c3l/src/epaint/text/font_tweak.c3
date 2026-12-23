<*
 epaint::text::font_tweak (Rust: `epaint/src/text/font_tweak.rs`): FontTweak, HintingTarget, SmoothHinting.
*>
module epaint;
import emath, ecolor;

<* An `Option<bool>` setting: `NONE` means "use the global setting". *>
enum OptionBool : char
{
	<* Rust `None`: inherit the global setting. *>
	NONE,
	<* Rust `Some(false)`. *>
	NO,
	<* Rust `Some(true)`. *>
	YES,
}

<* The value, or `global` for `NONE` (Rust: `Option::unwrap_or`). *>
fn bool OptionBool.unwrap_or(self, bool global) => self == NONE ? global : self == YES;

<*
 Tweaks to how one font face is laid out and rendered (Rust: `FontTweak`).

 A tweak belongs to a single font face (`FontData`), not to a font family. Glyphs that come from another
 face of the same family (e.g. a fallback font for emojis) use the tweak of that face.
 Like the descriptors of a CSS `@font-face` rule. The zero value is NOT the default: use `font_tweak::default_()`.
*>
struct FontTweak
{
	<*
	 Scale the whole font face by this much.

	 The face is used as if the font size was multiplied by this factor. So this scales the glyphs, their advance
	 widths, and the ascent, descent, and line gap of the face.

	 This affects the text layout:
	 * Text of this face gets wider or narrower.
	 * If this is the first font of its family, then the default row height of the family scales too.
	   Set `TextFormat.line_height` to control the row height separately.

	 Use this to make fonts look the same size next to each other, e.g. to shrink a fallback emoji font,
	 or a monospace font that looks larger than the proportional font at the same font size.

	 This is the same as the CSS `@font-face` descriptor `size-adjust`.

	 Default: `1.0` (no scaling).
	*>
	float scale;
	<*
	 Shift font's glyphs downwards by this fraction of the font size (in points).

	 This is only a visual effect and does not affect the text layout:
	 the row height and the baseline of other fonts stay the same.
	 It is like the CSS `position: relative; top: 0.2em`.

	 The font size here includes `scale`, so this affects larger font sizes more.

	 A positive value shifts the text downwards. A negative value shifts it upwards.

	 Example value: `-0.2`.
	*>
	float y_offset_factor;
	<*
	 Shift font's glyphs downwards by this amount of logical points.

	 This is only a visual effect and does not affect the text layout:
	 the row height and the baseline of other fonts stay the same.
	 It is like the CSS `position: relative; top: 2px`.

	 Affects all font sizes equally.

	 Example value: `2.0`.
	*>
	float y_offset;
	<*
	 Override the global font hinting setting (`TextOptions.font_hinting`) for this font. NONE = use the global one.
	 The C3 rasterizer does not hint, so this is stored but has no visual effect.
	*>
	OptionBool hinting;
	<*
	 How to grid-fit the glyph outlines when hinting is enabled.

	 Has no effect when hinting is disabled (see `hinting`).
	 C3: stored only; the rasterizer does not hint.
	*>
	HintingTarget hinting_target;
	<* Override the global sub-pixel binning setting (`TextOptions.subpixel_binning`). NONE = use the global one. *>
	OptionBool subpixel_binning;
	<*
	 Override the font's default variation coordinates for its axes ("wght", etc.).

	 The coordinates of a `TextFormat` take precedence over these.

	 This is like the CSS property `font-variation-settings`.
	 C3: stored only; the rasterizer does not apply variations (no `gvar` support).
	*>
	VariationCoords coords;
	<*
	 Width of a thin space (U+2009) and narrow no-break space (U+202F),
	 as a fraction of the normal space width.

	 Thin space is often used as a thousands separator: `1 234 567`.

	 Default: `0.5` (half a normal space).
	*>
	float thin_space_width;
	<*
	 Width of a tab character (`\t`), measured in number of space widths.

	 This is like the CSS property `tab-size`, except that every tab has this width: there are no tab stops.

	 Default: `4.0`.
	*>
	float tab_size;
}

<* Equality (Rust: `==`). *>
fn bool FontTweak.eq(&self, FontTweak* o)
	=> self.scale == o.scale && self.y_offset_factor == o.y_offset_factor && self.y_offset == o.y_offset
	&& self.hinting == o.hinting && self.hinting_target.eq(o.hinting_target) && self.subpixel_binning == o.subpixel_binning
	&& self.coords.eq(&o.coords) && self.thin_space_width == o.thin_space_width && self.tab_size == o.tab_size;

<* The variant of a `HintingTarget`. *>
enum HintingTargetKind : char
{
	<*
	 Strongest hinting, designed for aliased 1-bit (black & white) rendering (Rust: `HintingTarget::Mono`).

	 Snaps stems hard to the pixel grid for maximum sharpness. egui always renders anti-aliased, so in practice this
	 looks much like SMOOTH here; it mostly exists for completeness.
	*>
	MONO,
	<*
	 Hinting tuned for anti-aliased rendering (Rust: `HintingTarget::Smooth`).
	 This is what you normally want, and what egui uses by default.
	*>
	SMOOTH,
}

<*
 How to *hint* glyph outlines, i.e. how aggressively to nudge them onto the pixel grid before rasterizing
 (Rust: `HintingTarget`, mirrors `skrifa::outline::Target`). Used by `FontTweak.hinting_target`.
 Rust's `Smooth(SmoothHinting)` payload is `smooth`.

 Hinting trades shape fidelity for sharpness: snapping stems to whole pixels makes text crisp at small sizes /
 low dpi, at the cost of slightly distorting the designer's outlines. At high dpi it matters little.

 This only has an effect if the font is actually hinted: either it ships TrueType instructions,
 or it was auto-hinted (see `FontTweak.hinting`). The C3 rasterizer does not hint at all.
*>
struct HintingTarget
{
	<* Which variant. *>
	HintingTargetKind kind;
	<* The settings of `SMOOTH`. *>
	SmoothHinting smooth;
}

<* Equality (Rust: `==`). *>
fn bool HintingTarget.eq(self, HintingTarget o)
	=> self.kind == o.kind && (self.kind == MONO || self.smooth.eq(o.smooth));

<* Tuning for `HintingTarget` SMOOTH (Rust: `SmoothHinting`, mirrors skrifa's `Target::Smooth`). *>
struct SmoothHinting
{
	<*
	 Hint only lightly: snap stems vertically but leave horizontal shapes alone (FreeType's "light" mode).
	 Preserves the font's proportions better, at the cost of a little horizontal sharpness.

	 `false` uses the "normal" mode, which also fits horizontally.
	*>
	bool light;
	<*
	 Render a glyph the same way regardless of its sub-pixel position.

	 `true` makes glyphs position-independent (better for caching and animation), but a font's instructions may then
	 widen stems and look slightly blurrier under an analytic rasterizer like egui's.

	 Only affects fonts hinted via the TrueType interpreter (i.e. fonts that ship their own instructions).
	 It has no effect on the auto-hinter.
	*>
	bool symmetric_rendering;
	<*
	 Keep advance widths independent of hinting (don't grid-fit horizontally in a way that
	 changes spacing).

	 `true` keeps inter-glyph spacing identical to the unhinted font, so layout never depends on hinting,
	 but it also prevents horizontal grid-fitting, leaving vertical stems softer on low-dpi screens.

	 `false` lets the (auto)hinter snap horizontally for crisper stems. egui positions glyphs from the shaper's
	 advances, not the hinted outline, so this mainly affects sharpness here, not layout.
	*>
	bool preserve_linear_metrics;
}

<* Equality (Rust: `==`). *>
fn bool SmoothHinting.eq(self, SmoothHinting o)
	=> self.light == o.light && self.symmetric_rendering == o.symmetric_rendering && self.preserve_linear_metrics == o.preserve_linear_metrics;

<* Constructors of `SmoothHinting` (Rust: `SmoothHinting::...`). *>
module epaint::smooth_hinting;
import epaint;

<* Rust: `SmoothHinting::default()`: normal mode, symmetric rendering, linear metrics preserved. *>
fn SmoothHinting default_() => { .light = false, .symmetric_rendering = true, .preserve_linear_metrics = true };

<* Constructors of `HintingTarget` (Rust: `HintingTarget::...`). *>
module epaint::hinting_target;
import epaint;

<* Rust: `HintingTarget::Mono`. *>
const HintingTarget MONO = { .kind = HintingTargetKind.MONO };
<* Rust: `HintingTarget::Smooth(hinting)`. *>
fn HintingTarget smooth(SmoothHinting hinting) => { .kind = SMOOTH, .smooth = hinting };
<* Rust: `HintingTarget::default()` = `Smooth(SmoothHinting::default())`. *>
fn HintingTarget default_() => smooth(smooth_hinting::default_());

<* Constructors of `FontTweak` (Rust: `FontTweak::...`). *>
module epaint::font_tweak;
import epaint;

<* Rust: `FontTweak::default()`. *>
fn FontTweak default_() => {
	.scale = 1.0f,
	.hinting_target = hinting_target::default_(),
	.thin_space_width = 0.5f,
	.tab_size = 4.0f,
};
