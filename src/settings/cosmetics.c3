// goggles::settings::cosmetics (from src/settings/cosmetics.zig, Zig 0.8.9).
//
// Cosmetics: how things look in the game, never where items are.
//
// Why cosmetics are not settings (settings.c3): every setting goes into the settings string, and the settings string
// goes into the seed's random stream ("<logic version>|<seed>|<settings string>"). A cosmetic there would move items
// whenever a color changed. So cosmetics live apart:
// - They never enter the settings string, the seed's random stream or `logic_version`: the same seed number and
//   settings string place every item the same way whatever the colors are.
// - The window keeps the player's choices in user_settings.toml's [cosmetics] table (usersettings), so they carry over
//   from seed to seed like a preference.
// - Each seed folder gets cosmetics.toml (FILE_NAME_IN_SEED_FOLDER): a record of the colors that seed was built with.
//   To change an existing seed's colors, change them in the window and use Rebuild Seed: a rebuild makes the same
//   items again (its logic version is checked) with the window's current cosmetics.
// - Randomize picks a color in the window (the window's own random source, not the seed's): what you see in the
//   swatch is what the seed gets, and the seed's items can't depend on it.
//
// Adding a cosmetic color: a ColorOptionKey (with its TOML key), its COLOR_OPTION_SPECS entry (label, tip, the game's
// own color) and a row in the Cosmetics page's XML using the CosmeticColorOption widget; then the patch that writes it
// (Navi's colors: generator/navi_colors; the tunics: generator/tunic_colors).
//
// Differences from Zig, all in form only (the written text and the colors read back are the same):
// - Zig's optional colors (`?Rgb`) are a ChosenColor { is_chosen, color } here, and "none" for a row id is "".
// - C3 structs have no field defaults: start from `cosmetics::GAME_DEFAULTS` (every game color, tunic blend mode Hue),
//   not from a zeroed Cosmetics (whose blend mode would be Multiply).
// - Enum values are UPPER_CASE in C3, so each key keeps its Zig tag name as `toml_key` (what the TOML files say).
module goggles::settings::cosmetics;
import goggles::formats::toml;
import goggles::core::fs;
import goggles::core::rng;
import std::collections::list;
import std::math;

<* Not "#RRGGBB" (Zig: parseHexCode returned null). *>
excuse NOT_A_HEX_CODE;
<* No row of COLOR_OPTION_SPECS has that id (Zig: colorRowIndex returned null). *>
excuse NO_SUCH_ROW;
<* The option keeps the game's own color (Zig: chosenColor returned null). *>
excuse KEEPS_GAME_COLOR;
<* Not the TOML key of a color option or a blend mode (Zig: std.meta.stringToEnum returned null). *>
excuse UNKNOWN_KEY;

<* The file in a seed folder that records the seed's cosmetics. *>
const String FILE_NAME_IN_SEED_FOLDER = "cosmetics.toml";

<* The text that stands for "the game's own color" in the TOML files. *>
const String GAME_DEFAULT_TEXT = "default";

<* "#RRGGBB": a color's code as the window and the TOML files write it (Zig: FixedString(7)). *>
struct HexCodeText
{
	char[7] bytes;
}

<* The code as text; it points into `self`, so keep the HexCodeText alive while the text is used. *>
fn String HexCodeText.text(&self) => (String)self.bytes[..];

<* A color as the window shows it: red, green and blue from 0 to 255. *>
struct Rgb
{
	char red;
	char green;
	char blue;
}

<*
 Reads "#RRGGBB" (the '#' may be left out, letters in either case).

 Each pair is read the way Zig's std.fmt.parseInt(u8, pair, 16) reads it, so the odd cases it accepted are accepted
 here too: a leading '+' ("+F" is 0x0F) and "-0" (0).
 @return? NOT_A_HEX_CODE
*>
fn Rgb? parse_hex_code(String text)
{
	String digits = text.starts_with("#") ? text[1..] : text;
	if (digits.len != 6) return NOT_A_HEX_CODE~;
	return {
		.red = parse_hex_pair_like_zig(digits[0:2])!,
		.green = parse_hex_pair_like_zig(digits[2:2])!,
		.blue = parse_hex_pair_like_zig(digits[4:2])!,
	};
}

<*
 Zig's std.fmt.parseInt(u8, pair, 16) for a two-byte `pair`: a sign is taken off first ('+' keeps the one digit
 after it, '-' allows only "-0"), and '_' may not start or end the digits (two bytes leave no room inside).
 @return? NOT_A_HEX_CODE
*>
fn char? parse_hex_pair_like_zig(String pair) @local
{
	switch (pair[0])
	{
		case '+':
			return hex_digit_value(pair[1]);
		case '-':
			// A negative number's first digit is negated; only 0 still fits in a u8.
			if (hex_digit_value(pair[1])! != 0) return NOT_A_HEX_CODE~;
			return 0;
		default:
			return hex_digit_value(pair[0])! * 16 + hex_digit_value(pair[1])!;
	}
}

<* @return? NOT_A_HEX_CODE *>
fn char? hex_digit_value(char c) @local
{
	switch
	{
		case c >= '0' && c <= '9': return c - '0';
		case c >= 'a' && c <= 'f': return c - 'a' + 10;
		case c >= 'A' && c <= 'F': return c - 'A' + 10;
		default: return NOT_A_HEX_CODE~;
	}
}

const String HEX_DIGITS_UPPER @local = "0123456789ABCDEF";

<* "#RRGGBB" in capitals. *>
fn HexCodeText Rgb.hex_code(self)
{
	HexCodeText code;
	code.bytes[0] = '#';
	char[3] channels = { self.red, self.green, self.blue };
	foreach (usz index, channel : channels)
	{
		code.bytes[1 + index * 2] = HEX_DIGITS_UPPER[channel >> 4];
		code.bytes[2 + index * 2] = HEX_DIGITS_UPPER[channel & 0xF];
	}
	return code;
}

<* The color as the game's files keep it: red, green and blue from 0 to 1. *>
fn float[3] Rgb.to_unit_floats(self)
{
	return { (float)self.red / 255.0f, (float)self.green / 255.0f, (float)self.blue / 255.0f };
}

fn bool Rgb.equals(self, Rgb other)
{
	return self.red == other.red && self.green == other.green && self.blue == other.blue;
}

<*
 Every cosmetic color option, with its key in the TOML files (Zig: the enum's tag name). The order is the order of
 COLOR_OPTION_SPECS (checked by a test) and of the Cosmetics tab.
*>
enum ColorOptionKey : char (String toml_key)
{
	NAVI_GLOW { "navi_glow" },
	NAVI_RED_GLOW { "navi_red_glow" },
	KOKIRI_TUNIC { "kokiri_tunic" },
	KOKIRI_TUNIC_CLOTH { "kokiri_tunic_cloth" },
	KOKIRI_TUNIC_THREADING { "kokiri_tunic_threading" },
	KOKIRI_TUNIC_LINENS { "kokiri_tunic_linens" },
	GORON_TUNIC { "goron_tunic" },
	GORON_TUNIC_CLOTH { "goron_tunic_cloth" },
	GORON_TUNIC_THREADING { "goron_tunic_threading" },
	GORON_TUNIC_LINENS { "goron_tunic_linens" },
	ZORA_TUNIC { "zora_tunic" },
	ZORA_TUNIC_CLOTH { "zora_tunic_cloth" },
	ZORA_TUNIC_THREADING { "zora_tunic_threading" },
	ZORA_TUNIC_LINENS { "zora_tunic_linens" },
	HEARTS { "hearts" },
	MAGIC_METER { "magic_meter" },
}

const usz COLOR_OPTION_COUNT = ColorOptionKey::len;

<* The option whose TOML key is exactly `key` (Zig: std.meta.stringToEnum).
   @return? UNKNOWN_KEY *>
fn ColorOptionKey? color_option_key_named(String key)
{
	foreach (option : ColorOptionKey::values)
	{
		if (option.toml_key == key) return option;
	}
	return UNKNOWN_KEY~;
}

<*
 Keys of options that no longer exist, skipped without a warning when a [cosmetics] table still has them. Before 0.8.8
 shipped, Navi's colors were four glow-effect options; the game turned out to take her color from her model's material
 animation instead (generator/navi_colors), so they were replaced by the two above. The tunic_*_tint keys were Debug
 builds' testing switches for the tunic blend, replaced by TUNIC_BLEND_MODE_KEY.
*>
const String[*] RETIRED_OPTION_KEYS @local = {
	"navi_idle_inner", "navi_idle_outer", "navi_target_inner", "navi_target_outer",
	"tunic_overlay_tint", "tunic_multiply_tint", "tunic_hue_tint",
};

struct RenamedOptionKey @local
{
	String old_key;
	ColorOptionKey key;
}

<* Keys renamed before they shipped, read as their new option: "linens" (adult Link's undershirt with the Kokiri Tunic)
   became kokiri_tunic_linens when the Goron and Zora Tunics got linens of their own. *>
const RenamedOptionKey[*] RENAMED_OPTION_KEYS @local = {
	{ .old_key = "linens", .key = KOKIRI_TUNIC_LINENS },
};

<* A row of several color swatches on the Cosmetics tab (a CosmeticColorRow widget), with a Randomize and a Default
   button for the whole row. *>
struct ColorRowSpec
{
	<* the row's action names end in it: cosmetic.randomize_row.<id>, cosmetic.default_row.<id> *>
	String id;
	String label;
	String tip;
}

const ColorRowSpec[*] COLOR_ROW_SPECS = {
	{ .id = "navi", .label = "Navi", .tip = "Navi's glow, and her glow at enemies. Her wings keep their own shine." },
	{ .id = "kokiri_tunic", .label = "Kokiri Tunic", .tip = "The parts of Link's Kokiri Tunic, and what adult Link wears under it." },
	{ .id = "goron_tunic", .label = "Goron Tunic", .tip = "The parts of the Goron Tunic, and what Link wears under it." },
	{ .id = "zora_tunic", .label = "Zora Tunic", .tip = "The parts of the Zora Tunic, and what Link wears under it." },
	{ .id = "hud", .label = "Hearts and Magic", .tip = "The life hearts and the magic meter on the screen." },
};

struct ColorOptionSpec
{
	ColorOptionKey key;
	<* the card on the Cosmetics tab it is in *>
	String group;
	String label;
	String tip;
	<* the COLOR_ROW_SPECS id of the row its swatch is in, or "" for a row of its own (a CosmeticColorOption: label,
	   swatch, code, Randomize and Default). Zig: null for none. *>
	String row_id;
	<* its swatch's name in its row (shorter than `label`, which names it alone) *>
	String swatch_label;
	<* the game's own color (what "Default" goes back to and the swatch shows before a change); read from the game's
	   files and rounded to 0-255 *>
	Rgb game_color;
}

const ColorOptionSpec[*] COLOR_OPTION_SPECS = {
	{
		.key = NAVI_GLOW,
		.group = "Navi",
		.row_id = "navi",
		.swatch_label = "Glow",
		.label = "Glow",
		.tip = "The color Navi glows with most of the time: beside Link, her trail, talking, and pointing out people and things.",
		// Model/Npc_Navi.anim.bfres, Npc_Navi_Color / Status_Default: (0.73, 0.68, 0.60). Also her usual glow effects'
		// Red/Green/Blue multipliers (generator/navi_colors).
		.game_color = { .red = 0xBA, .green = 0xAD, .blue = 0x99 },
	},
	{
		.key = NAVI_RED_GLOW,
		.group = "Navi",
		.row_id = "navi",
		.swatch_label = "Enemy Glow",
		.label = "Enemy Glow",
		.tip = "Navi's glow when she points out an enemy or Link targets one. It mixes with the game's own warning color, so bright colors show best.",
		// Model/Npc_Navi.anim.bfres, Npc_Navi_Color / Status_Red: (1.0, 0.028, 0.028). Also her enemy glow effects'
		// Red/Green/Blue multipliers (generator/navi_colors).
		.game_color = { .red = 0xFF, .green = 0x07, .blue = 0x07 },
	},
	// The tunics' game colors are each texture's typical fabric color (Tex/Mt_Vest_*_Alb, Mt_Cloth_Parts_*_Alb) shown
	// twice as bright, as it looks in play: the textures hold unlit colors, which the game's lighting brightens. They
	// are only what the swatch shows before a change: a chosen color is blended over the texture (TunicBlendMode,
	// generator/tunic_colors).
	{
		.key = KOKIRI_TUNIC,
		.group = "Tunics",
		.row_id = "kokiri_tunic",
		.swatch_label = "Leather",
		// why "Leather": in the game it is the vest over the cloth (the key stays kokiri_tunic so saved colors still
		// work)
		.label = "Kokiri Tunic Leather",
		.tip = "Link's green leather vest and his cap. As an adult, his whole Kokiri Tunic.",
		// typical fabric color #343E2E
		.game_color = { .red = 0x68, .green = 0x7C, .blue = 0x5C },
	},
	{
		.key = KOKIRI_TUNIC_CLOTH,
		.group = "Tunics",
		.row_id = "kokiri_tunic",
		.swatch_label = "Cloth",
		.label = "Kokiri Tunic Cloth",
		.tip = "The plain green cloth of Link's Kokiri Tunic: his sleeves, his skirt and his cap, under the threading. Only Link's: Mido, Saria and the Kokiri beds keep theirs.",
		// typical fabric color #3F522A (Tex/Angin_Tile_A_Alb, tiled over material Mt_Cloth)
		.game_color = { .red = 0x7F, .green = 0xA4, .blue = 0x55 },
	},
	{
		.key = KOKIRI_TUNIC_THREADING,
		.group = "Tunics",
		.row_id = "kokiri_tunic",
		.swatch_label = "Threading",
		.label = "Kokiri Tunic Threading",
		.tip = "The knit threading of Link's Kokiri Tunic: on his sleeves, the hem of his skirt and his cap.",
		// typical fabric color #4B592C (Tex/Mt_Cloth_Parts_Player_Child_Alb; the adult's, Mt_Angin_Acs, is #49512B)
		.game_color = { .red = 0x96, .green = 0xB2, .blue = 0x57 },
	},
	{
		.key = KOKIRI_TUNIC_LINENS,
		.group = "Tunics",
		.row_id = "kokiri_tunic",
		.swatch_label = "Linens",
		.label = "Kokiri Tunic Linens",
		.tip = "Adult Link's undershirt and leggings with the Kokiri Tunic: the pale cloth on his arms and legs.",
		// typical fabric color #978B76 (Tex/Mt_Inner_Player_Adult_Alb), shown 1.5 times as bright (twice would pass
		// white)
		.game_color = { .red = 0xE3, .green = 0xD1, .blue = 0xB1 },
	},
	{
		.key = GORON_TUNIC,
		.group = "Tunics",
		.row_id = "goron_tunic",
		.swatch_label = "Leather",
		// the key stays goron_tunic so saved colors still work
		.label = "Goron Tunic Leather",
		.tip = "The Goron Tunic's vest and cap. Its gold trim keeps its color.",
		// typical fabric color #38292C
		.game_color = { .red = 0x70, .green = 0x52, .blue = 0x58 },
	},
	{
		.key = GORON_TUNIC_CLOTH,
		.group = "Tunics",
		.row_id = "goron_tunic",
		.swatch_label = "Cloth",
		.label = "Goron Tunic Cloth",
		.tip = "The Goron Tunic's red cloth: its sleeves and skirt.",
		// typical fabric color #5E161A (Tex/Mt_Angin_Armor_Adult_Goron_Alb)
		.game_color = { .red = 0xBC, .green = 0x2D, .blue = 0x34 },
	},
	{
		.key = GORON_TUNIC_THREADING,
		.group = "Tunics",
		.row_id = "goron_tunic",
		.swatch_label = "Threading",
		.label = "Goron Tunic Threading",
		.tip = "The Goron Tunic's gold trim and patterns on its cloth.",
		// typical trim color #8A7047 (the same texture as the cloth), shown 1.5 times as bright
		.game_color = { .red = 0xCF, .green = 0xA8, .blue = 0x6A },
	},
	{
		.key = GORON_TUNIC_LINENS,
		.group = "Tunics",
		.row_id = "goron_tunic",
		.swatch_label = "Linens",
		.label = "Goron Tunic Linens",
		.tip = "The dark undershirt and leggings Link wears with the Goron Tunic.",
		// typical color #412F35 (Tex/Mt_Inner_Armor_Adult_Goron_Alb)
		.game_color = { .red = 0x82, .green = 0x5E, .blue = 0x6A },
	},
	{
		.key = ZORA_TUNIC,
		.group = "Tunics",
		.row_id = "zora_tunic",
		.swatch_label = "Leather",
		// the key stays zora_tunic so saved colors still work
		.label = "Zora Tunic Leather",
		.tip = "The Zora Tunic's vest and cap.",
		// typical fabric color #27324C
		.game_color = { .red = 0x4E, .green = 0x64, .blue = 0x98 },
	},
	{
		.key = ZORA_TUNIC_CLOTH,
		.group = "Tunics",
		.row_id = "zora_tunic",
		.swatch_label = "Cloth",
		.label = "Zora Tunic Cloth",
		.tip = "The Zora Tunic's blue cloth: its sleeves and skirt.",
		// typical fabric color #3E5C92 (Tex/Mt_Angin_Armor_Adult_Zora_Alb), shown 1.5 times as bright
		.game_color = { .red = 0x5D, .green = 0x8A, .blue = 0xDB },
	},
	{
		.key = ZORA_TUNIC_THREADING,
		.group = "Tunics",
		.row_id = "zora_tunic",
		.swatch_label = "Threading",
		.label = "Zora Tunic Threading",
		.tip = "The Zora Tunic's darker blue cords and knit.",
		// typical fabric color #2D355A (Tex/Mt_Angin_Acs_Armor_Adult_Zora_Alb)
		.game_color = { .red = 0x59, .green = 0x6A, .blue = 0xB4 },
	},
	{
		.key = ZORA_TUNIC_LINENS,
		.group = "Tunics",
		.row_id = "zora_tunic",
		.swatch_label = "Linens",
		.label = "Zora Tunic Linens",
		.tip = "The grey undershirt and leggings Link wears with the Zora Tunic.",
		// typical color #8E8E8E (Tex/Mt_Inner_Armor_Adult_Zora_Alb), shown 1.5 times as bright
		.game_color = { .red = 0xD5, .green = 0xD5, .blue = 0xD5 },
	},
	// The screen's hearts and magic meter: pictures drawn as they are (no lighting), so their game colors are each main
	// picture's typical color (UI/Layout2Archive/Common...bntx: HeartW_00_ASTC4x4, MpGaugeCenter_00). A chosen color
	// is laid over the pictures as an Overlay tint (generator/hud_colors).
	{
		.key = HEARTS,
		.group = "HUD",
		.row_id = "hud",
		.swatch_label = "Hearts",
		.label = "Hearts",
		.tip = "Link's life hearts on the screen, with their glow and sparkles. The gold rim of Double Defense keeps its color.",
		.game_color = { .red = 0xE6, .green = 0x57, .blue = 0x2C },
	},
	{
		.key = MAGIC_METER,
		.group = "HUD",
		.row_id = "hud",
		.swatch_label = "Magic",
		.label = "Magic Meter",
		.tip = "The magic meter on the screen, with its glow and sparkles.",
		.game_color = { .red = 0x2B, .green = 0xA1, .blue = 0x58 },
	},
};

// Zig checked the table's order and rows at compile time; the length is checked here, the order, row ids and swatch
// labels by test/settings/cosmetics_test.c3 (every_spec_is_in_key_order_and_names_a_row).
$assert COLOR_OPTION_SPECS.len == COLOR_OPTION_COUNT : "every ColorOptionKey needs a COLOR_OPTION_SPECS entry";

<* The COLOR_ROW_SPECS index of row `row_id`.
   @return? NO_SUCH_ROW *>
fn usz? color_row_index(String row_id)
{
	foreach (usz row_index, row : COLOR_ROW_SPECS)
	{
		if (row.id == row_id) return row_index;
	}
	return NO_SUCH_ROW~;
}

<* True when option `key`'s swatch is in row `row_index` of COLOR_ROW_SPECS.
   @require row_index < COLOR_ROW_SPECS.len *>
fn bool is_in_row(ColorOptionKey key, usz row_index)
{
	String row_id = color_option_spec(key).row_id;
	if (row_id.len == 0) return false;
	return row_id == COLOR_ROW_SPECS[row_index].id;
}

fn ColorOptionSpec* color_option_spec(ColorOptionKey key)
{
	return &COLOR_OPTION_SPECS[key.ordinal];
}

<*
 How the tunics take their chosen colors (generator/tunic_colors): an image editor's blend mode, the chosen color as a
 solid layer over the tunic's texture. The Cosmetics page's Blend Mode box lists them in this order
 (TUNIC_BLEND_MODE_LABELS; the window's page check checks it). One mode for every tunic. `toml_key` is the value in
 the TOML files (Zig: the tag name).
*>
enum TunicBlendMode : char (String toml_key)
{
	<* texture x color: always darker than both, keeps the texture's shading most *>
	MULTIPLY { "multiply" },
	<* Overlay: dark texels multiplied, light ones screened; some of the texture's own hue shows through *>
	OVERLAY { "overlay" },
	<* Hue (the default): the color's hue with the texture's own saturation and luminosity (soft colors; grey parts
	   stay grey) *>
	HUE { "hue" },
}

<* The blend mode whose TOML name is exactly `name`.
   @return? UNKNOWN_KEY *>
fn TunicBlendMode? tunic_blend_mode_named(String name)
{
	foreach (mode : TunicBlendMode::values)
	{
		if (mode.toml_key == name) return mode;
	}
	return UNKNOWN_KEY~;
}

<* The Blend Mode box's items, index for index with TunicBlendMode. *>
const String[*] TUNIC_BLEND_MODE_LABELS = { "Multiply", "Overlay", "Hue" };

$assert TUNIC_BLEND_MODE_LABELS.len == TunicBlendMode::len : "every TunicBlendMode needs a label";

<* The [cosmetics] key of the tunic blend mode; its value is the mode's name ("multiply", "overlay", "hue"). *>
const String TUNIC_BLEND_MODE_KEY = "tunic_blend_mode";

<* One option's choice: a chosen color, or the game's own (Zig: ?Rgb, null = the game's own). `color` is all zero when
   `is_chosen` is false. *>
struct ChosenColor
{
	bool is_chosen;
	Rgb color;
}

<* The cosmetic choices: for each color option, a chosen color or the game's own. Start from GAME_DEFAULTS. *>
struct Cosmetics
{
	ChosenColor[COLOR_OPTION_COUNT] chosen_colors;
	<* how the tunics take their chosen colors *>
	TunicBlendMode tunic_blend_mode;
}

<* Every color the game's own and the tunic blend mode Hue (Zig: `Cosmetics{}`). *>
const Cosmetics GAME_DEFAULTS = { .tunic_blend_mode = HUE };

<* Every color back to the game's own; the tunic blend mode stays as it is (it isn't a color). *>
fn void Cosmetics.reset_all_colors(&self)
{
	self.chosen_colors = {};
}

<* The chosen color.
   @return? KEEPS_GAME_COLOR : "when the option keeps the game's own color" *>
fn Rgb? Cosmetics.chosen_color(&self, ColorOptionKey key)
{
	ChosenColor choice = self.chosen_colors[key.ordinal];
	if (!choice.is_chosen) return KEEPS_GAME_COLOR~;
	return choice.color;
}

<* The color the game will show: the chosen one or the game's own. *>
fn Rgb Cosmetics.shown_color(&self, ColorOptionKey key)
{
	return self.chosen_color(key) ?? color_option_spec(key).game_color;
}

<* Chooses a color. Choosing exactly the game's own color is the same as going back to the default (so a seed whose
   colors all match the game's leaves the game's files alone). *>
fn void Cosmetics.choose_color(&self, ColorOptionKey key, Rgb color)
{
	if (color.equals(color_option_spec(key).game_color))
	{
		self.reset_to_game_color(key);
		return;
	}
	self.chosen_colors[key.ordinal] = { .is_chosen = true, .color = color };
}

fn void Cosmetics.reset_to_game_color(&self, ColorOptionKey key)
{
	self.chosen_colors[key.ordinal] = {};
}

<*
 A random color for one option: any hue, fairly saturated and bright, so a randomized glow is clearly visible. Takes
 three float32 draws, as Zig's three random.float(f32) calls did.
*>
fn void Cosmetics.randomize_color(&self, ColorOptionKey key, Xoshiro256* random)
{
	float hue_degrees = random.float32() * 360.0f;
	float saturation = 0.55f + random.float32() * 0.45f;
	float brightness = 0.75f + random.float32() * 0.25f;
	self.choose_color(key, rgb_from_hsv(hue_degrees, saturation, brightness));
}

<*
 New random colors for Navi and every part of the three tunics (randomize_color, in ColorOptionKey order); the
 hearts and magic meter keep theirs. What the Cosmetics section's "New Navi and tunic colors for every seed" does
 before each new seed: `random` is the window's own random source, never the seed's.
*>
fn void Cosmetics.randomize_navi_and_tunic_colors(&self, Xoshiro256* random)
{
	foreach (spec : COLOR_OPTION_SPECS)
	{
		if (spec.group == "Navi" || spec.group == "Tunics") self.randomize_color(spec.key, random);
	}
}

<* True when no option has a chosen color (the seed changes nothing about how things look). *>
fn bool Cosmetics.keeps_every_game_color(&self)
{
	foreach (choice : self.chosen_colors)
	{
		if (choice.is_chosen) return false;
	}
	return true;
}

<* True when one of Navi's colors is chosen (generator/navi_colors then patches her color animation). *>
fn bool Cosmetics.changes_navi_colors(&self) => changes_group(self, "Navi");

<* True when the hearts' or magic meter's color is chosen (generator/hud_colors). *>
fn bool Cosmetics.changes_hud_colors(&self) => changes_group(self, "HUD");

<* True when a tunic color is chosen (generator/tunic_colors then recolors that tunic's texture). *>
fn bool Cosmetics.changes_tunic_colors(&self) => changes_group(self, "Tunics");

fn bool changes_group(Cosmetics* cosmetics, String group) @local
{
	foreach (spec : COLOR_OPTION_SPECS)
	{
		if (spec.group == group && cosmetics.chosen_colors[spec.key.ordinal].is_chosen) return true;
	}
	return false;
}

<* Same choices (Zig: std.meta.eql on two Cosmetics). *>
fn bool Cosmetics.equals(&self, Cosmetics* other)
{
	if (self.tunic_blend_mode != other.tunic_blend_mode) return false;
	foreach (usz index, choice : self.chosen_colors)
	{
		ChosenColor other_choice = other.chosen_colors[index];
		if (choice.is_chosen != other_choice.is_chosen) return false;
		if (choice.is_chosen && !choice.color.equals(other_choice.color)) return false;
	}
	return true;
}

// ---------------------------------------------------------------------------------------------------------------------
// Colors: hue, saturation and brightness. All math is in f32 (`float`) like Zig's; every literal carries `f`, since a
// bare `360.0` would turn the expression into a double.

<* A color from hue (0-360 degrees), saturation and brightness (0-1). *>
fn Rgb rgb_from_hsv(float hue_degrees, float saturation, float brightness)
{
	float[3] unit = unit_rgb_from_hsv(hue_degrees, saturation, brightness);
	return { .red = unit_to_byte(unit[0]), .green = unit_to_byte(unit[1]), .blue = unit_to_byte(unit[2]) };
}

<* Rounds half away from zero, as Zig's @round. *>
fn char unit_to_byte(float value) @local
{
	return (char)math::round(math::clamp(value, 0.0f, 1.0f) * 255.0f);
}

<*
 Zig's @mod for floats with a positive `divisor` (what its LLVM backend emits): the remainder of a truncating division,
 moved into [0, divisor) when the dividend is negative by adding the divisor and taking the remainder again (so a tiny
 negative dividend gives 0, never `divisor`).
*>
fn float float_mod_like_zig(float dividend, float divisor) @local
{
	float remainder = dividend % divisor;
	if (dividend < 0.0f) return (remainder + divisor) % divisor;
	return remainder;
}

<* Red, green and blue (each 0 to `brightness`, which may be above 1) from hue, saturation and brightness. *>
fn float[3] unit_rgb_from_hsv(float hue_degrees, float saturation, float brightness)
{
	float wrapped_hue = float_mod_like_zig(hue_degrees, 360.0f);
	float chroma = brightness * saturation;
	float sector = wrapped_hue / 60.0f;
	float second_largest = chroma * (1.0f - math::abs(float_mod_like_zig(sector, 2.0f) - 1.0f));
	float lightest_added = brightness - chroma;
	float[3] base;
	switch ((uint)math::floor(sector))
	{
		case 0: base = { chroma, second_largest, 0.0f };
		case 1: base = { second_largest, chroma, 0.0f };
		case 2: base = { 0.0f, chroma, second_largest };
		case 3: base = { 0.0f, second_largest, chroma };
		case 4: base = { second_largest, 0.0f, chroma };
		default: base = { chroma, 0.0f, second_largest };
	}
	return { base[0] + lightest_added, base[1] + lightest_added, base[2] + lightest_added };
}

<* Hue (0-360 degrees), saturation (0-1) and brightness (the largest channel, may be above 1) of a color. *>
struct Hsv
{
	float hue_degrees;
	float saturation;
	float brightness;
}

fn Hsv hsv_from_unit_rgb(float red, float green, float blue)
{
	float largest = math::max(red, math::max(green, blue));
	float smallest = math::min(red, math::min(green, blue));
	float chroma = largest - smallest;
	float hue_degrees = 0.0f;
	if (chroma > 0.0f)
	{
		if (largest == red)
		{
			hue_degrees = 60.0f * float_mod_like_zig((green - blue) / chroma, 6.0f);
		}
		else if (largest == green)
		{
			hue_degrees = 60.0f * ((blue - red) / chroma + 2.0f);
		}
		else
		{
			hue_degrees = 60.0f * ((red - green) / chroma + 4.0f);
		}
	}
	return {
		.hue_degrees = hue_degrees,
		.saturation = largest > 0.0f ? chroma / largest : 0.0f,
		.brightness = largest,
	};
}

// ---------------------------------------------------------------------------------------------------------------------
// TOML

<* The [cosmetics] table's lines (user_settings.toml and a seed's cosmetics.toml): one key per option, with a comment
   saying what it is and its default. Appended to `out` (with its own allocator). *>
fn void write_toml_table(DString* out, Cosmetics* cosmetics)
{
	out.append("[cosmetics]\n");
	out.append("# How things look in the game. Cosmetics never change where items are.\n");
	out.appendf("# Each color is \"#RRGGBB\" or \"%s\" (the game's own color).\n", GAME_DEFAULT_TEXT);
	foreach (spec : COLOR_OPTION_SPECS)
	{
		HexCodeText game_color_code = spec.game_color.hex_code();
		out.appendf("# %s: %s (game color %s)\n", spec.group, spec.label, game_color_code.text());
		out.appendf("%s = \"", spec.key.toml_key);
		if (try chosen = cosmetics.chosen_color(spec.key))
		{
			HexCodeText chosen_code = chosen.hex_code();
			out.append(chosen_code.text());
		}
		else
		{
			out.append(GAME_DEFAULT_TEXT);
		}
		out.append("\"\n");
	}
	out.append("# How the tunics take their colors, as an image editor's blend mode: \"multiply\", \"overlay\" or \"hue\" (default).\n");
	out.appendf("%s = \"%s\"\n", TUNIC_BLEND_MODE_KEY, cosmetics.tunic_blend_mode.toml_key);
}

<*
 The cosmetics of a [cosmetics] table's entries. An unknown key or a value that isn't a color is skipped (that option
 keeps the game's color) and a line for the window's log is added to `warnings`, starting with `prefix`. The warning
 text is allocated with `allocator`; the list grows with its own allocator.
*>
fn Cosmetics read_toml_entries(Allocator allocator, toml::Entry[] entries, List{String}* warnings, String prefix)
{
	Cosmetics cosmetics = GAME_DEFAULTS;
	foreach (entry : entries)
	{
		if (entry.key == TUNIC_BLEND_MODE_KEY)
		{
			String mode_name = entry.value.kind == STRING ? entry.value.string : "";
			if (try mode = tunic_blend_mode_named(mode_name))
			{
				cosmetics.tunic_blend_mode = mode;
			}
			else
			{
				warnings.push(string::format(allocator,
					"%s[cosmetics] %s must be \"multiply\", \"overlay\" or \"hue\"; \"hue\" is used.", prefix, entry.key));
			}
			continue;
		}
		ColorOptionKey? found_key = color_option_key_named(entry.key) ?? renamed_option_key(entry.key);
		if (catch found_key)
		{
			if (is_retired_option_key(entry.key)) continue;
			warnings.push(string::format(allocator, "%s[cosmetics] %s is not a cosmetic option; ignored.", prefix, entry.key));
			continue;
		}
		ColorOptionKey key = found_key;
		String text = entry.value.kind == STRING ? entry.value.string : "";
		if (equals_ignoring_ascii_case(text, GAME_DEFAULT_TEXT))
		{
			cosmetics.reset_to_game_color(key);
			continue;
		}
		Rgb? color = parse_hex_code(text);
		if (catch color)
		{
			warnings.push(string::format(allocator, "%s[cosmetics] %s must be \"#RRGGBB\" or \"%s\"; the game's color is used.",
				prefix, entry.key, GAME_DEFAULT_TEXT));
			continue;
		}
		cosmetics.choose_color(key, color);
	}
	return cosmetics;
}

<* Zig's std.ascii.eqlIgnoreCase: same length, bytes equal after folding ASCII capitals. *>
fn bool equals_ignoring_ascii_case(String first, String second) @local
{
	if (first.len != second.len) return false;
	foreach (usz index, c : first)
	{
		if (ascii_lower(c) != ascii_lower(second[index])) return false;
	}
	return true;
}

fn char ascii_lower(char c) @local => c >= 'A' && c <= 'Z' ? c + ('a' - 'A') : c;

<* @return? UNKNOWN_KEY *>
fn ColorOptionKey? renamed_option_key(String old_key) @local
{
	foreach (renamed : RENAMED_OPTION_KEYS)
	{
		if (renamed.old_key == old_key) return renamed.key;
	}
	return UNKNOWN_KEY~;
}

fn bool is_retired_option_key(String key) @local
{
	foreach (retired_key : RETIRED_OPTION_KEYS)
	{
		if (retired_key == key) return true;
	}
	return false;
}

const String SEED_FOLDER_FILE_HEADER @local =
	"# The cosmetics this seed was built with (a record: the window's Cosmetics tab decides what a rebuild uses).\n";

<* The text of a seed folder's cosmetics.toml, allocated with `allocator`. *>
fn String seed_folder_file_text(Allocator allocator, Cosmetics* cosmetics)
{
	DString out;
	out.init(allocator);
	out.append(SEED_FOLDER_FILE_HEADER);
	write_toml_table(&out, cosmetics);
	return out.str_view();
}

<*
 The cosmetics recorded in a seed folder's cosmetics.toml; the game's colors when it has none (a seed made before
 cosmetics existed) or it can't be read (the reason goes to `warnings`). Like Zig, everything it reads (the path, the
 file, the parsed document) and the warning text is allocated with `allocator` and never freed piecewise: pass `tmem`
 inside your own @pool, or an arena.
*>
fn Cosmetics read_seed_folder_file(Allocator allocator, String seed_folder, List{String}* warnings)
{
	String file = fs::join(allocator, seed_folder, FILE_NAME_IN_SEED_FOLDER);
	if (!fs::is_file(file)) return GAME_DEFAULTS;
	char[]? text = fs::read_all(allocator, file);
	if (catch failure = text)
	{
		warnings.push(string::format(allocator, "%s couldn't be read (%s); the game's colors are used",
			FILE_NAME_IN_SEED_FOLDER, zig_error_name(failure)));
		return GAME_DEFAULTS;
	}
	sz bad_line = 0;
	toml::Document? document = toml::parse(allocator, (String)text, &bad_line);
	if (catch document)
	{
		// toml::parse fails only with SYNTAX (C3 allocators don't fail; Zig passed OutOfMemory on).
		warnings.push(string::format(allocator, "%s: line %d is not valid TOML; the game's colors are used",
			FILE_NAME_IN_SEED_FOLDER, bad_line));
		return GAME_DEFAULTS;
	}
	toml::Table*? table = document.table("cosmetics");
	if (catch table) return GAME_DEFAULTS;
	return read_toml_entries(allocator, table.entries.array_view(), warnings, FILE_NAME_IN_SEED_FOLDER +++ ": ");
}

<* The Zig error name `@errorName` gave for a fs fault (the warning text keeps Zig's words). *>
fn String zig_error_name(fault failure) @local
{
	switch (failure)
	{
		case fs::NOT_FOUND: return "NotFound";
		case fs::ACCESS_DENIED: return "AccessDenied";
		case fs::ALREADY_EXISTS: return "AlreadyExists";
		case fs::OUT_OF_MEMORY: return "OutOfMemory";
		default: return "IoFailed";
	}
}
