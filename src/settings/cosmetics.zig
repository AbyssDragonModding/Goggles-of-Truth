//! Cosmetics: how things look in the game, never where items are.
//!
//! Why cosmetics are not settings (settings.zig): every setting goes into the settings string, and the settings
//! string goes into the seed's random stream (generator.zig: "<placement version>|<seed>|<settings string>"). A
//! cosmetic there would move items whenever a color changed. So cosmetics live apart:
//! - They never enter the settings string, the seed's random stream or `placement_version`: the same seed number
//!   and settings string place every item the same way whatever the colors are.
//! - The window keeps the player's choices in user_settings.toml's [cosmetics] table (usersettings.zig), so they
//!   carry over from seed to seed like a preference.
//! - Each seed folder gets cosmetics.toml (`file_name_in_seed_folder`): a record of the colors that seed was built
//!   with. To change an existing seed's colors, change them in the window and use Rebuild Seed: a rebuild makes the
//!   same items again (its placement version is checked) with the window's current cosmetics.
//! - Randomize picks a color in the window (the window's own random source, not the seed's): what you see in the
//!   swatch is what the seed gets, and the seed's items can't depend on it.
//!
//! Adding a cosmetic color: a `ColorOptionKey`, its `color_option_specs` entry (label, tip, the game's own color)
//! and a row in src/ui/pages/cosmetics.xml using the CosmeticColorOption widget (src/ui/widgets.xml); then the patch
//! that writes it (Navi's colors: generator/navi_colors.zig; the tunics: generator/tunic_colors.zig).

const std = @import("std");
const toml = @import("../formats/toml.zig");
const fsmod = @import("../core/fs.zig");
const FixedString = @import("string").FixedString;
const Allocator = std.mem.Allocator;

/// The file in a seed folder that records the seed's cosmetics.
pub const file_name_in_seed_folder = "cosmetics.toml";

/// The text that stands for "the game's own color" in the TOML files.
pub const game_default_text = "default";

/// "#RRGGBB": a color's code as the window and the TOML files write it.
pub const HexCodeText = FixedString(7);

/// A color as the window shows it: red, green and blue from 0 to 255.
pub const Rgb = struct {
    red: u8,
    green: u8,
    blue: u8,

    /// Reads "#RRGGBB" (the '#' may be left out, letters in either case). Null for anything else.
    pub fn parseHexCode(text: []const u8) ?Rgb {
        const digits = if (std.mem.startsWith(u8, text, "#")) text[1..] else text;
        if (digits.len != 6) return null;
        return Rgb{
            .red = std.fmt.parseInt(u8, digits[0..2], 16) catch return null,
            .green = std.fmt.parseInt(u8, digits[2..4], 16) catch return null,
            .blue = std.fmt.parseInt(u8, digits[4..6], 16) catch return null,
        };
    }

    /// "#RRGGBB" in capitals.
    pub fn hexCode(color: Rgb) HexCodeText {
        // why the catch can't happen: '#' and three two-digit hex numbers are always exactly 7 bytes
        return HexCodeText.fmt("#{X:0>2}{X:0>2}{X:0>2}", .{ color.red, color.green, color.blue }) catch unreachable;
    }

    /// The color as the game's files keep it: red, green and blue from 0 to 1.
    pub fn toUnitFloats(color: Rgb) [3]f32 {
        return .{
            @as(f32, @floatFromInt(color.red)) / 255.0,
            @as(f32, @floatFromInt(color.green)) / 255.0,
            @as(f32, @floatFromInt(color.blue)) / 255.0,
        };
    }

    pub fn eql(first: Rgb, second: Rgb) bool {
        return first.red == second.red and first.green == second.green and first.blue == second.blue;
    }
};

/// Every cosmetic color option. The order is the order of `color_option_specs` (checked below) and of the
/// Cosmetics tab.
pub const ColorOptionKey = enum {
    navi_glow,
    navi_red_glow,
    kokiri_tunic,
    kokiri_tunic_cloth,
    kokiri_tunic_threading,
    kokiri_tunic_linens,
    goron_tunic,
    goron_tunic_cloth,
    goron_tunic_threading,
    goron_tunic_linens,
    zora_tunic,
    zora_tunic_cloth,
    zora_tunic_threading,
    zora_tunic_linens,
    hearts,
    magic_meter,
};

/// Keys of options that no longer exist, skipped without a warning when a [cosmetics] table still has them. Before
/// 0.8.8 shipped, Navi's colors were four glow-effect options; the game turned out to take her color from her
/// model's material animation instead (generator/navi_colors.zig), so they were replaced by the two above. The
/// tunic_*_tint keys were Debug builds' testing switches for the tunic blend, replaced by `tunic_blend_mode_key`.
const retired_option_keys = [_][]const u8{
    "navi_idle_inner",    "navi_idle_outer",     "navi_target_inner", "navi_target_outer",
    "tunic_overlay_tint", "tunic_multiply_tint", "tunic_hue_tint",
};

/// Keys renamed before they shipped, read as their new option: "linens" (adult Link's undershirt with the Kokiri
/// Tunic) became kokiri_tunic_linens when the Goron and Zora Tunics got linens of their own.
const renamed_option_keys = [_]struct { old_key: []const u8, key: ColorOptionKey }{
    .{ .old_key = "linens", .key = .kokiri_tunic_linens },
};

pub const color_option_count = std.enums.values(ColorOptionKey).len;

/// A row of several color swatches on the Cosmetics tab (a CosmeticColorRow of src/ui/widgets.xml), with a
/// Randomize and a Default button for the whole row.
pub const ColorRowSpec = struct {
    /// the row's action names end in it: cosmetic.randomize_row.<id>, cosmetic.default_row.<id>
    id: []const u8,
    label: []const u8,
    tip: []const u8,
};

pub const color_row_specs = [_]ColorRowSpec{
    .{ .id = "navi", .label = "Navi", .tip = "Navi's glow, and her glow at enemies. Her wings keep their own shine." },
    .{ .id = "kokiri_tunic", .label = "Kokiri Tunic", .tip = "The parts of Link's Kokiri Tunic, and what adult Link wears under it." },
    .{ .id = "goron_tunic", .label = "Goron Tunic", .tip = "The parts of the Goron Tunic, and what Link wears under it." },
    .{ .id = "zora_tunic", .label = "Zora Tunic", .tip = "The parts of the Zora Tunic, and what Link wears under it." },
    .{ .id = "hud", .label = "Hearts and Magic", .tip = "The life hearts and the magic meter on the screen." },
};

pub const ColorOptionSpec = struct {
    key: ColorOptionKey,
    /// the card on the Cosmetics tab it is in
    group: []const u8,
    label: []const u8,
    tip: []const u8,
    /// the `color_row_specs` id of the row its swatch is in, or null for a row of its own (a CosmeticColorOption:
    /// label, swatch, code, Randomize and Default)
    row_id: ?[]const u8 = null,
    /// its swatch's name in its row (shorter than `label`, which names it alone)
    swatch_label: []const u8 = "",
    /// the game's own color (what "Default" goes back to and the swatch shows before a change); read from the
    /// game's files and rounded to 0-255
    game_color: Rgb,
};

pub const color_option_specs = [_]ColorOptionSpec{
    .{
        .key = .navi_glow,
        .group = "Navi",
        .row_id = "navi",
        .swatch_label = "Glow",
        .label = "Glow",
        .tip = "The color Navi glows with most of the time: beside Link, her trail, talking, and pointing out people and things.",
        // Model/Npc_Navi.anim.bfres, Npc_Navi_Color / Status_Default: (0.73, 0.68, 0.60). Also her usual glow
        // effects' Red/Green/Blue multipliers (generator/navi_colors.zig).
        .game_color = .{ .red = 0xBA, .green = 0xAD, .blue = 0x99 },
    },
    .{
        .key = .navi_red_glow,
        .group = "Navi",
        .row_id = "navi",
        .swatch_label = "Enemy Glow",
        .label = "Enemy Glow",
        .tip = "Navi's glow when she points out an enemy or Link targets one. It mixes with the game's own warning color, so bright colors show best.",
        // Model/Npc_Navi.anim.bfres, Npc_Navi_Color / Status_Red: (1.0, 0.028, 0.028). Also her enemy glow
        // effects' Red/Green/Blue multipliers (generator/navi_colors.zig).
        .game_color = .{ .red = 0xFF, .green = 0x07, .blue = 0x07 },
    },
    // The tunics' game colors are each texture's typical fabric color (Tex/Mt_Vest_*_Alb, Mt_Cloth_Parts_*_Alb)
    // shown twice as bright, as it looks in play: the textures hold unlit colors, which the game's lighting
    // brightens. They are only what the swatch shows before a change: a chosen color is blended over the texture
    // (`TunicBlendMode`, generator/tunic_colors.zig).
    .{
        .key = .kokiri_tunic,
        .group = "Tunics",
        .row_id = "kokiri_tunic",
        .swatch_label = "Leather",
        // why "Leather": in the game it is the vest over the cloth (the key stays kokiri_tunic so saved colors
        // still work)
        .label = "Kokiri Tunic Leather",
        .tip = "Link's green leather vest and his cap. As an adult, his whole Kokiri Tunic.",
        // typical fabric color #343E2E
        .game_color = .{ .red = 0x68, .green = 0x7C, .blue = 0x5C },
    },
    .{
        .key = .kokiri_tunic_cloth,
        .group = "Tunics",
        .row_id = "kokiri_tunic",
        .swatch_label = "Cloth",
        .label = "Kokiri Tunic Cloth",
        .tip = "The plain green cloth of Link's Kokiri Tunic: his sleeves, his skirt and his cap, under the threading. Only Link's: Mido, Saria and the Kokiri beds keep theirs.",
        // typical fabric color #3F522A (Tex/Angin_Tile_A_Alb, tiled over material Mt_Cloth)
        .game_color = .{ .red = 0x7F, .green = 0xA4, .blue = 0x55 },
    },
    .{
        .key = .kokiri_tunic_threading,
        .group = "Tunics",
        .row_id = "kokiri_tunic",
        .swatch_label = "Threading",
        .label = "Kokiri Tunic Threading",
        .tip = "The knit threading of Link's Kokiri Tunic: on his sleeves, the hem of his skirt and his cap.",
        // typical fabric color #4B592C (Tex/Mt_Cloth_Parts_Player_Child_Alb; the adult's, Mt_Angin_Acs, is #49512B)
        .game_color = .{ .red = 0x96, .green = 0xB2, .blue = 0x57 },
    },
    .{
        .key = .kokiri_tunic_linens,
        .group = "Tunics",
        .row_id = "kokiri_tunic",
        .swatch_label = "Linens",
        .label = "Kokiri Tunic Linens",
        .tip = "Adult Link's undershirt and leggings with the Kokiri Tunic: the pale cloth on his arms and legs.",
        // typical fabric color #978B76 (Tex/Mt_Inner_Player_Adult_Alb), shown 1.5 times as bright (twice would
        // pass white)
        .game_color = .{ .red = 0xE3, .green = 0xD1, .blue = 0xB1 },
    },
    .{
        .key = .goron_tunic,
        .group = "Tunics",
        .row_id = "goron_tunic",
        .swatch_label = "Leather",
        // the key stays goron_tunic so saved colors still work
        .label = "Goron Tunic Leather",
        .tip = "The Goron Tunic's vest and cap. Its gold trim keeps its color.",
        // typical fabric color #38292C
        .game_color = .{ .red = 0x70, .green = 0x52, .blue = 0x58 },
    },
    .{
        .key = .goron_tunic_cloth,
        .group = "Tunics",
        .row_id = "goron_tunic",
        .swatch_label = "Cloth",
        .label = "Goron Tunic Cloth",
        .tip = "The Goron Tunic's red cloth: its sleeves and skirt.",
        // typical fabric color #5E161A (Tex/Mt_Angin_Armor_Adult_Goron_Alb)
        .game_color = .{ .red = 0xBC, .green = 0x2D, .blue = 0x34 },
    },
    .{
        .key = .goron_tunic_threading,
        .group = "Tunics",
        .row_id = "goron_tunic",
        .swatch_label = "Threading",
        .label = "Goron Tunic Threading",
        .tip = "The Goron Tunic's gold trim and patterns on its cloth.",
        // typical trim color #8A7047 (the same texture as the cloth), shown 1.5 times as bright
        .game_color = .{ .red = 0xCF, .green = 0xA8, .blue = 0x6A },
    },
    .{
        .key = .goron_tunic_linens,
        .group = "Tunics",
        .row_id = "goron_tunic",
        .swatch_label = "Linens",
        .label = "Goron Tunic Linens",
        .tip = "The dark undershirt and leggings Link wears with the Goron Tunic.",
        // typical color #412F35 (Tex/Mt_Inner_Armor_Adult_Goron_Alb)
        .game_color = .{ .red = 0x82, .green = 0x5E, .blue = 0x6A },
    },
    .{
        .key = .zora_tunic,
        .group = "Tunics",
        .row_id = "zora_tunic",
        .swatch_label = "Leather",
        // the key stays zora_tunic so saved colors still work
        .label = "Zora Tunic Leather",
        .tip = "The Zora Tunic's vest and cap.",
        // typical fabric color #27324C
        .game_color = .{ .red = 0x4E, .green = 0x64, .blue = 0x98 },
    },
    .{
        .key = .zora_tunic_cloth,
        .group = "Tunics",
        .row_id = "zora_tunic",
        .swatch_label = "Cloth",
        .label = "Zora Tunic Cloth",
        .tip = "The Zora Tunic's blue cloth: its sleeves and skirt.",
        // typical fabric color #3E5C92 (Tex/Mt_Angin_Armor_Adult_Zora_Alb), shown 1.5 times as bright
        .game_color = .{ .red = 0x5D, .green = 0x8A, .blue = 0xDB },
    },
    .{
        .key = .zora_tunic_threading,
        .group = "Tunics",
        .row_id = "zora_tunic",
        .swatch_label = "Threading",
        .label = "Zora Tunic Threading",
        .tip = "The Zora Tunic's darker blue cords and knit.",
        // typical fabric color #2D355A (Tex/Mt_Angin_Acs_Armor_Adult_Zora_Alb)
        .game_color = .{ .red = 0x59, .green = 0x6A, .blue = 0xB4 },
    },
    .{
        .key = .zora_tunic_linens,
        .group = "Tunics",
        .row_id = "zora_tunic",
        .swatch_label = "Linens",
        .label = "Zora Tunic Linens",
        .tip = "The grey undershirt and leggings Link wears with the Zora Tunic.",
        // typical color #8E8E8E (Tex/Mt_Inner_Armor_Adult_Zora_Alb), shown 1.5 times as bright
        .game_color = .{ .red = 0xD5, .green = 0xD5, .blue = 0xD5 },
    },
    // The screen's hearts and magic meter: pictures drawn as they are (no lighting), so their game colors are each
    // main picture's typical color (UI/Layout2Archive/Common...bntx: HeartW_00_ASTC4x4, MpGaugeCenter_00). A chosen
    // color is laid over the pictures as an Overlay tint (generator/hud_colors.zig).
    .{
        .key = .hearts,
        .group = "HUD",
        .row_id = "hud",
        .swatch_label = "Hearts",
        .label = "Hearts",
        .tip = "Link's life hearts on the screen, with their glow and sparkles. The gold rim of Double Defense keeps its color.",
        .game_color = .{ .red = 0xE6, .green = 0x57, .blue = 0x2C },
    },
    .{
        .key = .magic_meter,
        .group = "HUD",
        .row_id = "hud",
        .swatch_label = "Magic",
        .label = "Magic Meter",
        .tip = "The magic meter on the screen, with its glow and sparkles.",
        .game_color = .{ .red = 0x2B, .green = 0xA1, .blue = 0x58 },
    },
};

comptime {
    for (color_option_specs, 0..) |spec, index| {
        if (@backingInt(spec.key) != index) @compileError("color_option_specs must be in ColorOptionKey order");
    }
    if (color_option_specs.len != color_option_count) @compileError("every ColorOptionKey needs a color_option_specs entry");
}

comptime {
    for (color_option_specs) |spec| {
        const row_id = spec.row_id orelse continue;
        for (color_row_specs) |row| {
            if (std.mem.eql(u8, row.id, row_id)) break;
        } else @compileError("color option " ++ @tagName(spec.key) ++ " names a row that color_row_specs lacks");
        if (spec.swatch_label.len == 0) @compileError("color option " ++ @tagName(spec.key) ++ " needs a swatch_label");
    }
}

/// The `color_row_specs` index of row `row_id`, or null for none.
pub fn colorRowIndex(row_id: []const u8) ?usize {
    for (color_row_specs, 0..) |row, row_index| {
        if (std.mem.eql(u8, row.id, row_id)) return row_index;
    }
    return null;
}

/// True when option `key`'s swatch is in row `row_index` of `color_row_specs`.
pub fn isInRow(key: ColorOptionKey, row_index: usize) bool {
    const row_id = colorOptionSpec(key).row_id orelse return false;
    return std.mem.eql(u8, row_id, color_row_specs[row_index].id);
}

pub fn colorOptionSpec(key: ColorOptionKey) *const ColorOptionSpec {
    return &color_option_specs[@backingInt(key)];
}

/// How the tunics take their chosen colors (generator/tunic_colors.zig): an image editor's blend mode, the chosen
/// color as a solid layer over the tunic's texture. The Cosmetics page's Blend Mode box lists them in this order
/// (`tunic_blend_mode_labels`; src/ui/pagecheck.zig checks it). One mode for every tunic.
pub const TunicBlendMode = enum {
    /// texture x color: always darker than both, keeps the texture's shading most
    multiply,
    /// Overlay: dark texels multiplied, light ones screened; some of the texture's own hue shows through
    overlay,
    /// Hue (the default): the color's hue with the texture's own saturation and luminosity (soft colors; grey parts
    /// stay grey)
    hue,
};

/// The Blend Mode box's items, index for index with `TunicBlendMode`.
pub const tunic_blend_mode_labels = [_][]const u8{ "Multiply", "Overlay", "Hue" };

comptime {
    if (tunic_blend_mode_labels.len != std.enums.values(TunicBlendMode).len) @compileError("every TunicBlendMode needs a label");
}

/// The [cosmetics] key of the tunic blend mode; its value is the mode's name ("multiply", "overlay", "hue").
pub const tunic_blend_mode_key = "tunic_blend_mode";

/// The cosmetic choices: for each color option, a chosen color or null for the game's own.
pub const Cosmetics = struct {
    chosen_colors: [color_option_count]?Rgb = @splat(null),
    /// how the tunics take their chosen colors
    tunic_blend_mode: TunicBlendMode = .hue,

    /// Every color back to the game's own; the tunic blend mode stays as it is (it isn't a color).
    pub fn resetAllColors(cosmetics: *Cosmetics) void {
        cosmetics.chosen_colors = @splat(null);
    }

    /// The chosen color, or null when the option keeps the game's own color.
    pub fn chosenColor(cosmetics: *const Cosmetics, key: ColorOptionKey) ?Rgb {
        return cosmetics.chosen_colors[@backingInt(key)];
    }

    /// The color the game will show: the chosen one or the game's own.
    pub fn shownColor(cosmetics: *const Cosmetics, key: ColorOptionKey) Rgb {
        return cosmetics.chosenColor(key) orelse colorOptionSpec(key).game_color;
    }

    /// Chooses a color. Choosing exactly the game's own color is the same as going back to the default (so a seed
    /// whose colors all match the game's leaves the game's files alone).
    pub fn chooseColor(cosmetics: *Cosmetics, key: ColorOptionKey, color: Rgb) void {
        cosmetics.chosen_colors[@backingInt(key)] = if (color.eql(colorOptionSpec(key).game_color)) null else color;
    }

    pub fn resetToGameColor(cosmetics: *Cosmetics, key: ColorOptionKey) void {
        cosmetics.chosen_colors[@backingInt(key)] = null;
    }

    /// A random color for one option: any hue, fairly saturated and bright, so a randomized glow is clearly visible.
    pub fn randomizeColor(cosmetics: *Cosmetics, key: ColorOptionKey, random: std.Random) void {
        const hue_degrees = random.float(f32) * 360.0;
        const saturation = 0.55 + random.float(f32) * 0.45;
        const brightness = 0.75 + random.float(f32) * 0.25;
        cosmetics.chooseColor(key, rgbFromHsv(hue_degrees, saturation, brightness));
    }

    /// True when no option has a chosen color (the seed changes nothing about how things look).
    pub fn keepsEveryGameColor(cosmetics: *const Cosmetics) bool {
        for (cosmetics.chosen_colors) |chosen| if (chosen != null) return false;
        return true;
    }

    /// True when one of Navi's colors is chosen (generator/navi_colors.zig then patches her color animation).
    pub fn changesNaviColors(cosmetics: *const Cosmetics) bool {
        return cosmetics.changesGroup("Navi");
    }

    /// True when the hearts' or magic meter's color is chosen (generator/hud_colors.zig).
    pub fn changesHudColors(cosmetics: *const Cosmetics) bool {
        return cosmetics.changesGroup("HUD");
    }

    /// True when a tunic color is chosen (generator/tunic_colors.zig then recolors that tunic's texture).
    pub fn changesTunicColors(cosmetics: *const Cosmetics) bool {
        return cosmetics.changesGroup("Tunics");
    }

    fn changesGroup(cosmetics: *const Cosmetics, group: []const u8) bool {
        for (color_option_specs) |spec| {
            if (std.mem.eql(u8, spec.group, group) and cosmetics.chosenColor(spec.key) != null) return true;
        }
        return false;
    }
};

/// A color from hue (0-360 degrees), saturation and brightness (0-1).
pub fn rgbFromHsv(hue_degrees: f32, saturation: f32, brightness: f32) Rgb {
    const unit = unitRgbFromHsv(hue_degrees, saturation, brightness);
    return Rgb{
        .red = unitToByte(unit[0]),
        .green = unitToByte(unit[1]),
        .blue = unitToByte(unit[2]),
    };
}

fn unitToByte(value: f32) u8 {
    return @intFromFloat(@round(std.math.clamp(value, 0.0, 1.0) * 255.0));
}

/// Red, green and blue (each 0 to `brightness`, which may be above 1) from hue, saturation and brightness.
pub fn unitRgbFromHsv(hue_degrees: f32, saturation: f32, brightness: f32) [3]f32 {
    const wrapped_hue = @mod(hue_degrees, 360.0);
    const chroma = brightness * saturation;
    const sector = wrapped_hue / 60.0;
    const second_largest = chroma * (1.0 - @abs(@mod(sector, 2.0) - 1.0));
    const lightest_added = brightness - chroma;
    const base: [3]f32 = switch (@as(u32, @intFromFloat(@floor(sector)))) {
        0 => .{ chroma, second_largest, 0 },
        1 => .{ second_largest, chroma, 0 },
        2 => .{ 0, chroma, second_largest },
        3 => .{ 0, second_largest, chroma },
        4 => .{ second_largest, 0, chroma },
        else => .{ chroma, 0, second_largest },
    };
    return .{ base[0] + lightest_added, base[1] + lightest_added, base[2] + lightest_added };
}

/// Hue (0-360 degrees), saturation (0-1) and brightness (the largest channel, may be above 1) of a color.
pub const Hsv = struct { hue_degrees: f32, saturation: f32, brightness: f32 };

pub fn hsvFromUnitRgb(red: f32, green: f32, blue: f32) Hsv {
    const largest = @max(red, @max(green, blue));
    const smallest = @min(red, @min(green, blue));
    const chroma = largest - smallest;
    var hue_degrees: f32 = 0;
    if (chroma > 0) {
        if (largest == red) {
            hue_degrees = 60.0 * @mod((green - blue) / chroma, 6.0);
        } else if (largest == green) {
            hue_degrees = 60.0 * ((blue - red) / chroma + 2.0);
        } else {
            hue_degrees = 60.0 * ((red - green) / chroma + 4.0);
        }
    }
    return Hsv{
        .hue_degrees = hue_degrees,
        .saturation = if (largest > 0) chroma / largest else 0,
        .brightness = largest,
    };
}

// ------------------------------------------------------------------------------------------------ TOML

/// The [cosmetics] table's lines (user_settings.toml and a seed's cosmetics.toml): one key per option, with a
/// comment saying what it is and its default.
pub fn writeTomlTable(out: *std.ArrayList(u8), allocator: Allocator, cosmetics: *const Cosmetics) error{OutOfMemory}!void {
    try out.appendSlice(allocator, "[cosmetics]\n");
    try out.appendSlice(allocator, "# How things look in the game. Cosmetics never change where items are.\n");
    try out.print(allocator, "# Each color is \"#RRGGBB\" or \"{s}\" (the game's own color).\n", .{game_default_text});
    for (color_option_specs) |spec| {
        const game_color_code = spec.game_color.hexCode();
        try out.print(allocator, "# {s}: {s} (game color {s})\n", .{ spec.group, spec.label, game_color_code.slice() });
        try out.print(allocator, "{s} = \"", .{@tagName(spec.key)});
        if (cosmetics.chosenColor(spec.key)) |chosen| {
            const chosen_code = chosen.hexCode();
            try out.appendSlice(allocator, chosen_code.slice());
        } else {
            try out.appendSlice(allocator, game_default_text);
        }
        try out.appendSlice(allocator, "\"\n");
    }
    try out.appendSlice(allocator, "# How the tunics take their colors, as an image editor's blend mode: \"multiply\", \"overlay\" or \"hue\" (default).\n");
    try out.print(allocator, "{s} = \"{s}\"\n", .{ tunic_blend_mode_key, @tagName(cosmetics.tunic_blend_mode) });
}

/// The cosmetics of a [cosmetics] table's entries. An unknown key or a value that isn't a color is skipped (that
/// option keeps the game's color) and a line for the window's log is added to `warnings`, starting with `prefix`.
pub fn readTomlEntries(allocator: Allocator, entries: []const toml.Entry, warnings: *std.ArrayList([]const u8), prefix: []const u8) error{OutOfMemory}!Cosmetics {
    var cosmetics = Cosmetics{};
    for (entries) |entry| {
        if (std.mem.eql(u8, entry.key, tunic_blend_mode_key)) {
            const mode_name = if (entry.value == .string) entry.value.string else "";
            if (std.meta.stringToEnum(TunicBlendMode, mode_name)) |mode| {
                cosmetics.tunic_blend_mode = mode;
            } else {
                try warnings.append(allocator, try std.fmt.allocPrint(allocator, "{s}[cosmetics] {s} must be \"multiply\", \"overlay\" or \"hue\"; \"hue\" is used.", .{ prefix, entry.key }));
            }
            continue;
        }
        const key = std.meta.stringToEnum(ColorOptionKey, entry.key) orelse renamedOptionKey(entry.key) orelse {
            if (isRetiredOptionKey(entry.key)) continue;
            try warnings.append(allocator, try std.fmt.allocPrint(allocator, "{s}[cosmetics] {s} is not a cosmetic option; ignored.", .{ prefix, entry.key }));
            continue;
        };
        const text = if (entry.value == .string) entry.value.string else "";
        if (std.ascii.eqlIgnoreCase(text, game_default_text)) {
            cosmetics.resetToGameColor(key);
            continue;
        }
        const color = Rgb.parseHexCode(text) orelse {
            try warnings.append(allocator, try std.fmt.allocPrint(allocator, "{s}[cosmetics] {s} must be \"#RRGGBB\" or \"{s}\"; the game's color is used.", .{ prefix, entry.key, game_default_text }));
            continue;
        };
        cosmetics.chooseColor(key, color);
    }
    return cosmetics;
}

fn renamedOptionKey(old_key: []const u8) ?ColorOptionKey {
    for (renamed_option_keys) |renamed| if (std.mem.eql(u8, old_key, renamed.old_key)) return renamed.key;
    return null;
}

fn isRetiredOptionKey(key: []const u8) bool {
    for (retired_option_keys) |retired_key| if (std.mem.eql(u8, key, retired_key)) return true;
    return false;
}

/// The text of a seed folder's cosmetics.toml.
pub fn seedFolderFileText(allocator: Allocator, cosmetics: *const Cosmetics) error{OutOfMemory}![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    try out.appendSlice(allocator, "# The cosmetics this seed was built with (a record: the window's Cosmetics tab decides what a rebuild uses).\n");
    try writeTomlTable(&out, allocator, cosmetics);
    return out.items;
}

/// The cosmetics recorded in a seed folder's cosmetics.toml; the game's colors when it has none (a seed made before
/// cosmetics existed) or it can't be read (the reason goes to `warnings`).
pub fn readSeedFolderFile(allocator: Allocator, fs: fsmod.Fs, seed_folder: []const u8, warnings: *std.ArrayList([]const u8)) error{OutOfMemory}!Cosmetics {
    const file = try fsmod.join(allocator, &.{ seed_folder, file_name_in_seed_folder });
    if (!fs.isFile(file)) return Cosmetics{};
    const text = fs.readAll(allocator, file) catch |err| {
        try warnings.append(allocator, try std.fmt.allocPrint(allocator, "{s} couldn't be read ({s}); the game's colors are used", .{ file_name_in_seed_folder, @errorName(err) }));
        return Cosmetics{};
    };
    var bad_line: usize = 0;
    const document = toml.parse(allocator, text, &bad_line) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.Syntax => {
            try warnings.append(allocator, try std.fmt.allocPrint(allocator, "{s}: line {d} is not valid TOML; the game's colors are used", .{ file_name_in_seed_folder, bad_line }));
            return Cosmetics{};
        },
    };
    const table = document.table("cosmetics") orelse return Cosmetics{};
    return readTomlEntries(allocator, table.entries.items, warnings, file_name_in_seed_folder ++ ": ");
}

test "a hex code reads back as written" {
    const color = Rgb.parseHexCode("#1a2B3c").?;
    try std.testing.expectEqual(@as(u8, 0x1A), color.red);
    try std.testing.expectEqual(@as(u8, 0x2B), color.green);
    try std.testing.expectEqual(@as(u8, 0x3C), color.blue);
    const code = color.hexCode();
    try std.testing.expectEqualStrings("#1A2B3C", code.slice());
    try std.testing.expect(Rgb.parseHexCode("12345") == null);
    try std.testing.expect(Rgb.parseHexCode("#GG0000") == null);
}

test "choosing the game's own color is the default" {
    var cosmetics = Cosmetics{};
    try std.testing.expect(cosmetics.keepsEveryGameColor());
    cosmetics.chooseColor(.navi_glow, colorOptionSpec(.navi_glow).game_color);
    try std.testing.expect(cosmetics.keepsEveryGameColor());
    cosmetics.chooseColor(.navi_glow, .{ .red = 0, .green = 255, .blue = 0 });
    try std.testing.expect(cosmetics.changesNaviColors());
    cosmetics.resetToGameColor(.navi_glow);
    try std.testing.expect(!cosmetics.changesNaviColors());
}

test "the [cosmetics] table reads back what was written, and bad values keep the game's color" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    var cosmetics = Cosmetics{};
    cosmetics.chooseColor(.navi_red_glow, .{ .red = 0x12, .green = 0x34, .blue = 0x56 });
    cosmetics.tunic_blend_mode = .overlay;
    var text: std.ArrayList(u8) = .empty;
    try writeTomlTable(&text, allocator, &cosmetics);
    var bad_line: usize = 0;
    const document = try toml.parse(allocator, text.items, &bad_line);
    var warnings: std.ArrayList([]const u8) = .empty;
    const read_back = try readTomlEntries(allocator, document.table("cosmetics").?.entries.items, &warnings, "");
    try std.testing.expectEqual(@as(usize, 0), warnings.items.len);
    try std.testing.expect(std.meta.eql(cosmetics, read_back));

    const bad_entries = [_]toml.Entry{
        .{ .key = "navi_glow", .value = .{ .string = "blue" } },
        .{ .key = "navi_wings", .value = .{ .string = "#000000" } },
        // options of earlier builds: skipped without a warning
        .{ .key = "navi_idle_inner", .value = .{ .string = "#00FF00" } },
        .{ .key = "tunic_hue_tint", .value = .{ .bool = true } },
        .{ .key = "tunic_blend_mode", .value = .{ .string = "screen" } },
    };
    const with_bad = try readTomlEntries(allocator, &bad_entries, &warnings, "");
    try std.testing.expect(with_bad.keepsEveryGameColor());
    try std.testing.expectEqual(TunicBlendMode.hue, with_bad.tunic_blend_mode);
    try std.testing.expectEqual(@as(usize, 3), warnings.items.len);
}

test "randomized colors are bright enough to see" {
    var prng = std.Random.DefaultPrng.init(1234);
    var cosmetics = Cosmetics{};
    for (0..50) |_| {
        cosmetics.randomizeColor(.navi_glow, prng.random());
        const color = cosmetics.shownColor(.navi_glow);
        try std.testing.expect(@max(color.red, @max(color.green, color.blue)) >= 190);
    }
}

test "hue, saturation and brightness convert both ways" {
    const unit = Rgb.toUnitFloats(.{ .red = 255, .green = 89, .blue = 61 });
    const hsv = hsvFromUnitRgb(unit[0], unit[1], unit[2]);
    const back = unitRgbFromHsv(hsv.hue_degrees, hsv.saturation, hsv.brightness);
    for (unit, back) |original, converted| try std.testing.expectApproxEqAbs(original, converted, 0.0001);
}

test "the tunic blend mode isn't a color: the seed keeps every game color, and Reset All leaves it" {
    var cosmetics = Cosmetics{};
    try std.testing.expectEqual(TunicBlendMode.hue, cosmetics.tunic_blend_mode);
    cosmetics.tunic_blend_mode = .overlay;
    try std.testing.expect(cosmetics.keepsEveryGameColor());
    cosmetics.chooseColor(.zora_tunic, .{ .red = 1, .green = 2, .blue = 3 });
    cosmetics.resetAllColors();
    try std.testing.expect(cosmetics.keepsEveryGameColor());
    try std.testing.expectEqual(TunicBlendMode.overlay, cosmetics.tunic_blend_mode);
}
