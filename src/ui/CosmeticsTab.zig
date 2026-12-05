//! The Cosmetics section of the window's QOL/Cosmetics tab (src/ui/pages/cosmetics.xml): how things look in the game, never where items are.
//!
//! Model, update, view (AGENTS.md's ELM pattern):
//! - Model: `cosmetics` (settings/cosmetics.zig: each color option's chosen color, null for the game's own). Loaded
//!   from user_settings.toml's [cosmetics] table and saved back there (App.save writes it with the other window
//!   options), so the colors carry over from seed to seed. Generate and Rebuild Seed give it to the generator.
//! - Update: `update` takes a `Message` (a picker's color changed, a Randomize or Default button, Randomize All,
//!   Reset All, the window's timer), changes the model and shows it. A picker sends a change on every move of a
//!   drag, so the file is saved once the colors have stayed still for half a second (the timer), not on every move.
//! - View: `showAll` / `showColorOption` write the model into each color's widgets (widgets.xml): the picker's
//!   swatch, and for a CosmeticColorOption row the color's code ("(game color)" when it is the game's own). A
//!   CosmeticColorSwatch (several in a CosmeticColorRow) has only its swatch; its row's buttons randomize or reset
//!   every color of the row.
//! - Randomize uses the window's own random source (io.random), never the seed's: the seed's items can't depend on
//!   a color, and what the swatch shows is what the seed gets.

const std = @import("std");
const r = @import("raven");
const engine = @import("engine");
const App = @import("App.zig");
const cosmetics_mod = engine.cosmetics;
const Cosmetics = cosmetics_mod.Cosmetics;
const ColorOptionKey = cosmetics_mod.ColorOptionKey;
const color_option_specs = cosmetics_mod.color_option_specs;
const color_option_count = cosmetics_mod.color_option_count;

const CosmeticsTab = @This();

/// What can happen on the tab.
pub const Message = union(enum) {
    /// the player chose a color in an option's picker
    color_picked: struct { key: ColorOptionKey, color: cosmetics_mod.Rgb },
    /// an option's Randomize button
    randomize_requested: ColorOptionKey,
    /// an option's Default button: back to the game's own color
    game_color_requested: ColorOptionKey,
    /// a row's Randomize button (the `color_row_specs` index of the row)
    randomize_row_requested: usize,
    /// a row's Default button
    game_colors_of_row_requested: usize,
    /// Randomize All
    randomize_all_requested,
    /// Reset All
    reset_all_requested,
    /// the window's timer (every 0.1 s): saves changed colors once they have stayed still
    timer_ticked,
};

/// The action names of cosmetics.xml (each option's two buttons add ".<ColorOptionKey>").
const randomize_action_prefix = "cosmetic.randomize.";
const game_color_action_prefix = "cosmetic.default.";
/// The action names of a CosmeticColorRow's two buttons (they add ".<row id>").
const randomize_row_action_prefix = "cosmetic.randomize_row.";
const game_colors_of_row_action_prefix = "cosmetic.default_row.";
const randomize_all_action = "cosmetic.randomize_all";
const reset_all_action = "cosmetic.reset_all";

/// Timer ticks (0.1 s each) the colors must stay still before user_settings.toml is written.
const save_delay_ticks: u32 = 5;

/// One option's widgets: its CosmeticColorOption row, or its CosmeticColorSwatch (no code label).
const ColorOptionRow = struct {
    picker: r.ColorPicker,
    code_label: ?r.Label,
};

// widgets (cosmetics.xml), index for index with color_option_specs
rows: [color_option_count]ColorOptionRow,

// the model
cosmetics: Cosmetics = .{},
/// the colors changed and user_settings.toml wasn't written yet; `quiet_ticks` counts timer ticks since the change
colors_unsaved: bool = false,
quiet_ticks: u32 = 0,

pub fn init(root: r.Widget) App.AppError!CosmeticsTab {
    var rows: [color_option_count]ColorOptionRow = undefined;
    inline for (color_option_specs, 0..) |spec, option_index| {
        const key_name = @tagName(spec.key);
        rows[option_index] = .{
            .picker = try App.find(root, r.ColorPicker, "cosmetic_picker_" ++ key_name),
            // a swatch in a row shows no code
            .code_label = if (spec.row_id == null) try App.find(root, r.Label, "cosmetic_code_" ++ key_name) else null,
        };
    }
    return .{ .rows = rows };
}

/// Binds the page's actions and pickers and shows `saved_cosmetics` (user_settings.toml's [cosmetics] table).
pub fn bindActions(app: *App, saved_cosmetics: Cosmetics) void {
    const self = &app.cosmetics_tab;
    self.cosmetics = saved_cosmetics;
    inline for (color_option_specs) |spec| {
        const key_name = @tagName(spec.key);
        r.actionBind(randomize_action_prefix ++ key_name, app, onRandomizeOption);
        r.actionBind(game_color_action_prefix ++ key_name, app, onGameColorOption);
    }
    inline for (cosmetics_mod.color_row_specs) |row| {
        r.actionBind(randomize_row_action_prefix ++ row.id, app, onRandomizeRow);
        r.actionBind(game_colors_of_row_action_prefix ++ row.id, app, onGameColorsOfRow);
    }
    r.actionBind(randomize_all_action, app, onRandomizeAll);
    r.actionBind(reset_all_action, app, onResetAll);
    for (&self.rows, color_option_specs) |row, spec| {
        // a swatch that opens the full picker in a popup; game colors are opaque, so no opacity strip
        row.picker.setPopup(1);
        row.picker.setAlphaEnabled(false);
        row.picker.addSwatch(unitColor(spec.game_color));
        row.picker.setChangedCallback(app, onPickerChanged);
    }
    self.showAll(app);
}

/// Saves colors still waiting for their pause (the window is closing).
pub fn saveBeforeClosing(app: *App) void {
    const self = &app.cosmetics_tab;
    if (!self.colors_unsaved) return;
    self.colors_unsaved = false;
    _ = app.save();
}

// ----------------------------------------------------------------------------------------------------- update

/// Changes the model by `message` and shows it.
pub fn update(app: *App, message: Message) void {
    const self = &app.cosmetics_tab;
    switch (message) {
        .color_picked => |picked| {
            if (self.cosmetics.shownColor(picked.key).eql(picked.color)) return;
            self.cosmetics.chooseColor(picked.key, picked.color);
            // the picker already shows the color: only the code changes
            self.showColorCode(app, picked.key);
            self.markColorsChanged();
        },
        .randomize_requested => |key| {
            var random_source = windowRandomSource(app);
            self.cosmetics.randomizeColor(key, random_source.random());
            self.showColorOption(app, key);
            self.markColorsChanged();
        },
        .game_color_requested => |key| {
            self.cosmetics.resetToGameColor(key);
            self.showColorOption(app, key);
            self.markColorsChanged();
        },
        .randomize_row_requested => |row_index| {
            var random_source = windowRandomSource(app);
            for (std.enums.values(ColorOptionKey)) |key| {
                if (!cosmetics_mod.isInRow(key, row_index)) continue;
                self.cosmetics.randomizeColor(key, random_source.random());
                self.showColorOption(app, key);
            }
            self.markColorsChanged();
        },
        .game_colors_of_row_requested => |row_index| {
            for (std.enums.values(ColorOptionKey)) |key| {
                if (!cosmetics_mod.isInRow(key, row_index)) continue;
                self.cosmetics.resetToGameColor(key);
                self.showColorOption(app, key);
            }
            self.markColorsChanged();
        },
        .randomize_all_requested => {
            var random_source = windowRandomSource(app);
            for (std.enums.values(ColorOptionKey)) |key| self.cosmetics.randomizeColor(key, random_source.random());
            self.showAll(app);
            self.markColorsChanged();
        },
        .reset_all_requested => {
            self.cosmetics = .{};
            self.showAll(app);
            self.markColorsChanged();
        },
        .timer_ticked => {
            if (!self.colors_unsaved) return;
            self.quiet_ticks += 1;
            if (self.quiet_ticks < save_delay_ticks) return;
            self.colors_unsaved = false;
            _ = app.save();
        },
    }
}

fn markColorsChanged(self: *CosmeticsTab) void {
    self.colors_unsaved = true;
    self.quiet_ticks = 0;
}

/// A random source seeded from the system (io.random), for the window's Randomize buttons only.
fn windowRandomSource(app: *App) std.Random.DefaultPrng {
    var seed_bytes: [8]u8 = undefined;
    app.io.random(&seed_bytes);
    return std.Random.DefaultPrng.init(std.mem.readInt(u64, &seed_bytes, .little));
}

// ------------------------------------------------------------------------------------------------------- view

fn showAll(self: *CosmeticsTab, app: *App) void {
    for (std.enums.values(ColorOptionKey)) |key| self.showColorOption(app, key);
}

fn showColorOption(self: *CosmeticsTab, app: *App, key: ColorOptionKey) void {
    const row = self.rows[@intFromEnum(key)];
    const shown_color = self.cosmetics.shownColor(key);
    row.picker.setColor(unitColor(shown_color));
    // why: a popup picker compares with its previous color; the game's own color is the one worth going back to
    row.picker.setPreviousColor(unitColor(cosmetics_mod.colorOptionSpec(key).game_color));
    self.showColorCode(app, key);
}

/// The code beside the swatch: "#RRGGBB", with "(game color)" when it is the game's own.
fn showColorCode(self: *CosmeticsTab, app: *App, key: ColorOptionKey) void {
    const code_label = self.rows[@intFromEnum(key)].code_label orelse return;
    const hex_code = self.cosmetics.shownColor(key).hexCode();
    const code_text = if (self.cosmetics.chosenColor(key) == null)
        app.fmtZ("{s} (game color)", .{hex_code.slice()})
    else
        app.z(hex_code.slice());
    code_label.setText(code_text);
}

fn unitColor(color: cosmetics_mod.Rgb) r.Color {
    const unit = color.toUnitFloats();
    return .{ .r = unit[0], .g = unit[1], .b = unit[2], .a = 1 };
}

/// The picker's color (0..1 each) as 8-bit red, green and blue.
fn rgbFromUnitColor(red: f32, green: f32, blue: f32) cosmetics_mod.Rgb {
    return .{ .red = unitToByte(red), .green = unitToByte(green), .blue = unitToByte(blue) };
}

fn unitToByte(unit: f32) u8 {
    return @intFromFloat(@round(std.math.clamp(unit, 0, 1) * 255));
}

// ----------------------------------------------------------------------------------------------- the widgets

fn onPickerChanged(app: *App, picker: r.ColorPicker, red: f32, green: f32, blue: f32, _: f32) void {
    for (app.cosmetics_tab.rows, color_option_specs) |row, spec| {
        if (row.picker != picker) continue;
        update(app, .{ .color_picked = .{ .key = spec.key, .color = rgbFromUnitColor(red, green, blue) } });
        return;
    }
}

fn onRandomizeOption(app: *App, _: ?r.Widget, action: [:0]const u8) void {
    const key = std.meta.stringToEnum(ColorOptionKey, action[randomize_action_prefix.len..]) orelse return;
    update(app, .{ .randomize_requested = key });
}

fn onGameColorOption(app: *App, _: ?r.Widget, action: [:0]const u8) void {
    const key = std.meta.stringToEnum(ColorOptionKey, action[game_color_action_prefix.len..]) orelse return;
    update(app, .{ .game_color_requested = key });
}

fn onRandomizeRow(app: *App, _: ?r.Widget, action: [:0]const u8) void {
    const row_index = cosmetics_mod.colorRowIndex(action[randomize_row_action_prefix.len..]) orelse return;
    update(app, .{ .randomize_row_requested = row_index });
}

fn onGameColorsOfRow(app: *App, _: ?r.Widget, action: [:0]const u8) void {
    const row_index = cosmetics_mod.colorRowIndex(action[game_colors_of_row_action_prefix.len..]) orelse return;
    update(app, .{ .game_colors_of_row_requested = row_index });
}

fn onRandomizeAll(app: *App, _: ?r.Widget, _: [:0]const u8) void {
    update(app, .randomize_all_requested);
}

fn onResetAll(app: *App, _: ?r.Widget, _: [:0]const u8) void {
    update(app, .reset_all_requested);
}
