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
//! - The tunics' Blend Mode box (Multiply, Overlay, Hue: settings/cosmetics.zig TunicBlendMode) is kept in the same
//!   [cosmetics] table. Reset All leaves it (it isn't a color).
//! - Tunic previews (TunicPreviewPopup: the texture a tunic color changes, with the chosen colors and Blend Mode).
//!   Resting the cursor on a tunic's swatch for 0.4 s (`preview_delay_ticks`) opens it under the swatch, in place
//!   of the swatch's tooltip; leaving the swatch closes it. Clicking the swatch opens its color picker: the preview
//!   moves beside the picker (`live_preview_option`) and is shown again on every change of the color, until the
//!   picker closes. The window's timer follows the hover and the picker.
//! - Randomize uses the window's own random source (io.random), never the seed's: the seed's items can't depend on
//!   a color, and what the swatch shows is what the seed gets.

const std = @import("std");
const r = @import("raven");
const engine = @import("engine");
const App = @import("App.zig");
const TunicPreviewPopup = @import("TunicPreviewPopup.zig");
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
    /// Reset All (the tunic blend mode stays: it isn't a color)
    reset_all_requested,
    /// the tunics' Blend Mode box chose a mode
    tunic_blend_mode_chosen: cosmetics_mod.TunicBlendMode,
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
const tunic_blend_mode_action = "cosmetic.tunic_blend_mode";

/// Timer ticks (0.1 s each) the colors must stay still before user_settings.toml is written.
const save_delay_ticks: u32 = 5;
/// Timer ticks the cursor must rest on a tunic swatch before its preview opens (0.4 s: about a tooltip's delay, so
/// it feels quick yet doesn't open while the cursor only passes over the swatches).
const preview_delay_ticks: u32 = 4;

/// One option's widgets: its CosmeticColorOption row, or its CosmeticColorSwatch (no code label).
const ColorOptionRow = struct {
    picker: r.ColorPicker,
    code_label: ?r.Label,
};

// widgets (cosmetics.xml), index for index with color_option_specs
rows: [color_option_count]ColorOptionRow,
/// the tunics' Blend Mode box: its items are cosmetics_mod.tunic_blend_mode_labels, index for index with TunicBlendMode
tunic_blend_mode_box: r.ComboBox,
/// the tunic preview under a hovered tunic swatch
preview_popup: TunicPreviewPopup,
/// the window's tabs and the QOL/Cosmetics tab's page: the preview's textures load as soon as that tab is open
tabs: r.TabView,
cosmetics_page: r.Widget,

// the model
cosmetics: Cosmetics = .{},
/// the colors changed and user_settings.toml wasn't written yet; `quiet_ticks` counts timer ticks since the change
colors_unsaved: bool = false,
quiet_ticks: u32 = 0,
/// the tunic option whose swatch the cursor is on (null: none), and for how many timer ticks
hovered_tunic_option: ?ColorOptionKey = null,
hover_ticks: u32 = 0,
/// the tunic option whose color picker is open, with its preview beside it (null: none)
live_preview_option: ?ColorOptionKey = null,

pub fn init(gpa: std.mem.Allocator, window: r.Window, root: r.Widget) App.AppError!CosmeticsTab {
    var rows: [color_option_count]ColorOptionRow = undefined;
    inline for (color_option_specs, 0..) |spec, option_index| {
        const key_name = @tagName(spec.key);
        rows[option_index] = .{
            .picker = try App.find(root, r.ColorPicker, "cosmetic_picker_" ++ key_name),
            // a swatch in a row shows no code
            .code_label = if (spec.row_id == null) try App.find(root, r.Label, "cosmetic_code_" ++ key_name) else null,
        };
    }
    return .{
        .rows = rows,
        .tunic_blend_mode_box = try App.find(root, r.ComboBox, "cosmetic_tunic_blend_mode"),
        .tabs = try App.find(root, r.TabView, "tabs"),
        .cosmetics_page = root.find("qol_cosmetics_page") orelse return App.fail("the window has no qol_cosmetics_page", .{}),
        .preview_popup = TunicPreviewPopup.init(gpa, window) catch return App.fail("widgets.xml's TunicPreviewPopup couldn't be made", .{}),
    };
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
    r.actionBind(tunic_blend_mode_action, app, onTunicBlendModeChosen);
    for (&self.rows, color_option_specs) |row, spec| {
        // a swatch that opens the full picker in a popup; game colors are opaque, so no opacity strip
        row.picker.setPopup(1);
        row.picker.setAlphaEnabled(false);
        row.picker.addSwatch(unitColor(spec.game_color));
        row.picker.setChangedCallback(app, onPickerChanged);
        // a tunic swatch's tip is in its preview instead (the two would cover each other)
        if (engine.tunic_preview.previewIndexOfOption(spec.key) != null) row.picker.widget().setTooltip(null);
    }
    self.showAll(app);
}

/// Saves colors still waiting for their pause and lets the preview's texture loading finish (the window is closing).
pub fn saveBeforeClosing(app: *App) void {
    const self = &app.cosmetics_tab;
    self.preview_popup.deinit();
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
            self.showLivePreviewOfChange(app, picked.key);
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
            self.cosmetics.resetAllColors();
            self.showAll(app);
            self.markColorsChanged();
        },
        .tunic_blend_mode_chosen => |blend_mode| {
            // setSelected (showTunicBlendMode) may report the mode already shown: nothing to do then
            if (self.cosmetics.tunic_blend_mode == blend_mode) return;
            self.cosmetics.tunic_blend_mode = blend_mode;
            self.markColorsChanged();
        },
        .timer_ticked => {
            self.loadPreviewTexturesWhenTabOpens(app);
            self.followTunicSwatchHover(app);
            if (!self.colors_unsaved) return;
            self.quiet_ticks += 1;
            if (self.quiet_ticks < save_delay_ticks) return;
            self.colors_unsaved = false;
            _ = app.save();
        },
    }
}

/// Starts loading the tunic previews' textures (in the background, about half a second) once the QOL/Cosmetics tab
/// is open, so the first preview shows its picture at once rather than "Loading". Nothing happens when they are
/// loaded (or loading) already for this game.
fn loadPreviewTexturesWhenTabOpens(self: *CosmeticsTab, app: *App) void {
    if (self.tabs.getActive() != self.tabs.findTab(self.cosmetics_page)) return;
    self.preview_popup.ensureLoading(app.env.fs, app.game_path);
}

/// Opens a tunic's preview once the cursor has rested on one of its swatches for `preview_delay_ticks`, and closes
/// it when the cursor leaves. The textures start loading as soon as a tunic swatch is hovered. When a click on the
/// swatch opens its color picker, the preview moves beside the picker (`followTunicColorPicker`).
fn followTunicSwatchHover(self: *CosmeticsTab, app: *App) void {
    const just_loaded = self.preview_popup.pollLoader();
    const hovered = self.hoveredTunicOption();
    const previously_hovered = self.hovered_tunic_option;
    const hover_changed = hovered != previously_hovered;
    if (hover_changed) {
        self.hovered_tunic_option = hovered;
        self.hover_ticks = 0;
    }
    if (self.followTunicColorPicker(app, just_loaded)) return;
    if (self.preview_popup.anotherPopupIsOpen()) {
        // a popup opened since the last tick. Opened from a tunic swatch (the cursor is on it, or was until the
        // picker's popup covered it): that color's picker, and its preview goes beside it. Else (a combo's list)
        // the preview gives way to it, and stays closed until the cursor leaves the swatch.
        const picked_option = hovered orelse previously_hovered;
        if (picked_option) |option| {
            self.startLivePreview(app, option);
            return;
        }
        self.preview_popup.close();
        self.preview_popup.stays_closed_while_hovered = hovered != null;
        return;
    }
    if (hover_changed) {
        self.preview_popup.close();
        self.preview_popup.stays_closed_while_hovered = false;
    }
    const option = hovered orelse return;
    self.hover_ticks +|= 1;
    if (self.hover_ticks == 1) self.preview_popup.ensureLoading(app.env.fs, app.game_path);
    if (self.preview_popup.stays_closed_while_hovered) return;
    if (self.preview_popup.shown != null) {
        if (just_loaded) self.preview_popup.showContent(app, &self.cosmetics);
        return;
    }
    if (self.hover_ticks < preview_delay_ticks) return;
    const shown = TunicPreviewPopup.Shown.ofOption(option) orelse return;
    const swatch = self.rows[@intFromEnum(option)].picker.widget();
    self.preview_popup.openUnderSwatch(app, shown, swatch, &self.cosmetics);
}

/// While a tunic color's picker is open: keeps its preview beside it (showing the textures once they load) and
/// closes it with the picker. False when no tunic color's picker is open.
fn followTunicColorPicker(self: *CosmeticsTab, app: *App, just_loaded: bool) bool {
    if (self.live_preview_option == null) return false;
    if (!self.preview_popup.anotherPopupIsOpen()) {
        // the picker closed: so does its preview, which doesn't come back under the swatch until the cursor leaves it
        self.live_preview_option = null;
        self.preview_popup.close();
        self.preview_popup.stays_closed_while_hovered = self.hovered_tunic_option != null;
        return true;
    }
    if (self.preview_popup.shown == null) {
        // Raven closed the preview itself (Escape closes the topmost popup, which is the preview): the player meant
        // to close the picker, so it closes too
        if (self.preview_popup.otherPopup()) |picker_popup| r.popupClose(picker_popup, 0);
        self.live_preview_option = null;
        self.preview_popup.stays_closed_while_hovered = self.hovered_tunic_option != null;
        return true;
    }
    if (just_loaded) self.preview_popup.showContent(app, &self.cosmetics);
    return true;
}

/// Moves `option`'s preview beside its color picker, which has just opened (the window's topmost other popup).
fn startLivePreview(self: *CosmeticsTab, app: *App, option: ColorOptionKey) void {
    const shown = TunicPreviewPopup.Shown.ofOption(option) orelse return;
    const picker_popup = self.preview_popup.otherPopup() orelse return;
    self.preview_popup.close();
    self.preview_popup.ensureLoading(app.env.fs, app.game_path);
    self.live_preview_option = option;
    self.preview_popup.openBesidePicker(app, shown, picker_popup, &self.cosmetics);
}

/// Shows the live preview again after color option `key` changed in its picker, as the player drags (every texture
/// a tunic color is in holds only that tunic's colors, so a change of another tunic's color can't show).
fn showLivePreviewOfChange(self: *CosmeticsTab, app: *App, key: ColorOptionKey) void {
    if (self.live_preview_option == null) {
        // the picker's popup opened and was changed before the timer saw it open (a fast click and drag)
        if (TunicPreviewPopup.Shown.ofOption(key) != null and self.preview_popup.anotherPopupIsOpen()) self.startLivePreview(app, key);
        return;
    }
    const shown = self.preview_popup.shown orelse return;
    const changed = TunicPreviewPopup.Shown.ofOption(key) orelse return;
    if (changed.preview_index != shown.preview_index or changed.tile_index != shown.tile_index) return;
    self.preview_popup.showContent(app, &self.cosmetics);
}

/// The tunic color option whose swatch the cursor is on, or null.
fn hoveredTunicOption(self: *const CosmeticsTab) ?ColorOptionKey {
    for (self.rows, color_option_specs) |row, spec| {
        if (engine.tunic_preview.previewIndexOfOption(spec.key) == null) continue;
        if (row.picker.widget().isHovered()) return spec.key;
    }
    return null;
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
    self.showTunicBlendMode();
}

fn showTunicBlendMode(self: *CosmeticsTab) void {
    self.tunic_blend_mode_box.setSelected(@intCast(@intFromEnum(self.cosmetics.tunic_blend_mode)));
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

fn onTunicBlendModeChosen(app: *App, sender: ?r.Widget, _: [:0]const u8) void {
    const box = (sender orelse return).as(r.ComboBox) orelse return;
    const item_index = box.getSelected();
    const blend_modes = std.enums.values(cosmetics_mod.TunicBlendMode);
    if (item_index < 0 or item_index >= blend_modes.len) return;
    update(app, .{ .tunic_blend_mode_chosen = blend_modes[@intCast(item_index)] });
}
