<*
 epaint::text (Rust: `epaint/src/text/mod.rs`): TextOptions and PASSWORD_REPLACEMENT_CHAR.
*>
module epaint;
import emath, ecolor;

<* Suggested character to use to replace those in password text fields (Rust: `PASSWORD_REPLACEMENT_CHAR`, '•'). *>
const uint PASSWORD_REPLACEMENT_CHAR = 0x2022;

<* Controls how we render text (Rust: `TextOptions`). *>
struct TextOptions
{
	<* Maximum size of the font texture. *>
	sz max_texture_side;
	<* Controls how to convert glyph colors when writing to the font atlas. *>
	FontColorTransferFunction color_transfer_function;
	<*
	 Whether to enable font hinting (round some font coordinates to pixels for sharper text).

	 Default is `true`.
	 C3: stored and compared, but the rasterizer (`epaint::ttf`) does not hint outlines.
	*>
	bool font_hinting;
	<*
	 Enable sub-pixel binning for glyphs.

	 Sub-pixel binning renders each glyph at up to four fractional horizontal offsets,
	 giving more even kerning at the cost of more atlas space.

	 It also leads to text looking more blurry.

	 This is always disabled for CJK characters (which have too many unique glyphs).

	 Can be overridden per font with `FontTweak.subpixel_binning`.

	 Default: `true`.
	 C3: stored only; glyphs are always rendered at sub-pixel bin 0.
	*>
	bool subpixel_binning;
}

<* Rust: `TextOptions::default()`. *>
const TextOptions TEXT_OPTIONS_DEFAULT = { .max_texture_side = 2048, .font_hinting = true, .subpixel_binning = true };

<* Equality (Rust: `==`). *>
fn bool TextOptions.eq(self, TextOptions o)
	=> self.max_texture_side == o.max_texture_side && self.color_transfer_function.eq(o.color_transfer_function)
	&& self.font_hinting == o.font_hinting && self.subpixel_binning == o.subpixel_binning;

<* Constructors of `TextOptions` (Rust: `TextOptions::...`). *>
module epaint::text_options;
import epaint;

<* Rust: `TextOptions::default()` (`default` is a keyword in C3). *>
fn TextOptions default_() => epaint::TEXT_OPTIONS_DEFAULT;
