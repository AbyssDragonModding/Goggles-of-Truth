//! The tunic preview of the Cosmetics section (widgets.xml's TunicPreviewPopup): the texture a tunic color changes,
//! with the chosen colors blended in by the Blend Mode. Shown under a tunic swatch the cursor has rested on
//! (`openUnderSwatch`), and beside that color's picker while the color is being chosen (`openBesidePicker`), where
//! the tab shows it again on every change of the color (CosmeticsTab decides when it opens and closes;
//! generator/tunic_preview.zig makes the pictures).
//!
//! The game's textures are read and decoded once, on a thread of its own (`Loader`, about a second), the first time
//! a tunic swatch is hovered; the window's timer (`pollLoader`) picks the result up. They are kept until the game
//! the window points at changes. Until they are ready the popup says it is loading; when the game can't be read it
//! says why, and still shows the swatch's tip.

const std = @import("std");
const r = @import("raven");
const engine = @import("engine");
const App = @import("App.zig");
const tunic_preview = engine.tunic_preview;
const cosmetics_mod = engine.cosmetics;
const Allocator = std.mem.Allocator;

const TunicPreviewPopup = @This();

/// Reads and decodes the game's textures on its own thread.
const Loader = struct {
    thread: std.Thread = undefined,
    finished: std.atomic.Value(bool) = .init(false),
    /// the game path it reads (owned)
    game_path: []u8,
    fs: engine.fs.Fs,
    result: tunic_preview.LoadError!tunic_preview.PreviewPictures = error.NoGame,

    fn run(self: *Loader) void {
        // why smp_allocator: thread-safe, and the pictures outlive this thread
        self.result = tunic_preview.PreviewPictures.load(std.heap.smp_allocator, self.fs, self.game_path);
        self.finished.store(true, .release);
    }
};

/// What the popup shows: the texture color option `option` changes (tile `tile_index` of tunic preview
/// `preview_index`).
pub const Shown = struct {
    preview_index: usize,
    tile_index: usize,
    option: cosmetics_mod.ColorOptionKey,

    /// The preview of a tunic color option; null for a color that isn't a tunic's.
    pub fn ofOption(option: cosmetics_mod.ColorOptionKey) ?Shown {
        const preview_index = tunic_preview.previewIndexOfOption(option) orelse return null;
        const tile_index = tunic_preview.tileIndexOfOption(preview_index, option) orelse return null;
        return .{ .preview_index = preview_index, .tile_index = tile_index, .option = option };
    }
};

gpa: Allocator,
window: r.Window,
content: r.Widget,
title: r.Label,
tip: r.Label,
status: r.Label,
image: r.Image,
/// the texture the image shows now (destroyed when replaced or closed)
texture: ?r.Texture = null,
/// the open preview; null when the popup is closed
shown: ?Shown = null,
/// the loaded pictures and the game path they came from (owned)
pictures: ?tunic_preview.PreviewPictures = null,
pictures_game_path: []u8 = &.{},
/// why the last load failed (shown in the status line until the game path changes)
load_failure: ?tunic_preview.LoadError = null,
loader: ?*Loader = null,
/// keeps the popup closed until the cursor leaves the swatch: set when Raven closed it itself (a click elsewhere,
/// Escape) or another popup opened (the swatch's color picker)
stays_closed_while_hovered: bool = false,

/// Makes the popup's widgets from widgets.xml's TunicPreviewPopup (registered before the window's layout).
pub fn init(gpa: Allocator, window: r.Window) error{PopupNotMade}!TunicPreviewPopup {
    const content = r.Widget.createFromXml("<TunicPreviewPopup/>") catch return error.PopupNotMade;
    return .{
        .gpa = gpa,
        .window = window,
        .content = content,
        .title = try findAs(content, r.Label, "tunic_preview_title"),
        .tip = try findAs(content, r.Label, "tunic_preview_tip"),
        .status = try findAs(content, r.Label, "tunic_preview_status"),
        .image = try findAs(content, r.Image, "tunic_preview_image"),
    };
}

/// Waits for a load still running and frees the pictures (the window is closing).
pub fn deinit(self: *TunicPreviewPopup) void {
    if (self.loader) |loader| {
        loader.thread.join();
        if (loader.result) |*pictures| pictures.deinit() else |_| {}
        self.gpa.free(loader.game_path);
        self.gpa.destroy(loader);
        self.loader = null;
    }
    self.destroyTexture();
    self.dropPictures();
}

fn findAs(content: r.Widget, comptime T: type, name: [:0]const u8) error{PopupNotMade}!T {
    return (content.find(name) orelse return error.PopupNotMade).as(T) orelse error.PopupNotMade;
}

/// Starts reading the game's textures if they aren't loaded (or loading) for the game at `game_path` yet.
pub fn ensureLoading(self: *TunicPreviewPopup, fs: engine.fs.Fs, game_path: []const u8) void {
    if (self.loader != null) return;
    if (std.mem.eql(u8, self.pictures_game_path, game_path) and (self.pictures != null or self.load_failure != null)) return;
    // another game (or none loaded yet): the old pictures no longer apply
    self.dropPictures();
    const loader = self.gpa.create(Loader) catch return;
    const owned_path = self.gpa.dupe(u8, game_path) catch {
        self.gpa.destroy(loader);
        return;
    };
    loader.* = .{ .game_path = owned_path, .fs = fs };
    loader.thread = std.Thread.spawn(.{}, Loader.run, .{loader}) catch {
        self.gpa.free(owned_path);
        self.gpa.destroy(loader);
        return;
    };
    self.loader = loader;
}

/// Takes a finished load's result (the window's timer). True when it just finished (an open popup is then shown
/// again with the pictures).
pub fn pollLoader(self: *TunicPreviewPopup) bool {
    const loader = self.loader orelse return false;
    if (!loader.finished.load(.acquire)) return false;
    loader.thread.join();
    self.loader = null;
    self.pictures_game_path = loader.game_path;
    if (loader.result) |pictures| {
        self.pictures = pictures;
        self.load_failure = null;
    } else |failure| {
        self.load_failure = failure;
    }
    self.gpa.destroy(loader);
    return true;
}

fn dropPictures(self: *TunicPreviewPopup) void {
    if (self.pictures) |*pictures| pictures.deinit();
    self.pictures = null;
    self.load_failure = null;
    self.gpa.free(self.pictures_game_path);
    self.pictures_game_path = &.{};
}

/// Opens the popup under `swatch` showing `shown` with `cosmetics`' colors (or above it when it doesn't fit below).
pub fn openUnderSwatch(self: *TunicPreviewPopup, app: *App, shown: Shown, swatch: r.Widget, cosmetics: *const cosmetics_mod.Cosmetics) void {
    self.shown = shown;
    self.showContent(app, cosmetics);
    if (r.popupIsOpen(self.content)) return;
    const rect = swatch.getRect();
    // under the swatch when it fits there, else above it: never over the swatch (Raven moves a popup that runs past
    // the window's edge back inside, which would put it under the cursor and close it, the swatch no longer hovered)
    const popup_size = self.popupSize();
    const window_size = self.windowSize();
    const below_y = rect.y + rect.height + popup_gap;
    const above_y = rect.y - popup_gap - popup_size.height;
    const fits_below = window_size.height <= 0 or below_y + popup_size.height <= window_size.height;
    const popup_y = if (fits_below or above_y < 0) below_y else above_y;
    self.stays_closed_while_hovered = false;
    r.popupOpen(self.window, self.content, rect.x, popup_y, self, onClosed);
}

/// Opens the popup beside the color picker's popup (`picker_popup`, the window's popup holding it) showing `shown`:
/// to its right when it fits there, else to its left, so it never covers the picker.
pub fn openBesidePicker(self: *TunicPreviewPopup, app: *App, shown: Shown, picker_popup: r.Widget, cosmetics: *const cosmetics_mod.Cosmetics) void {
    self.shown = shown;
    self.showContent(app, cosmetics);
    if (r.popupIsOpen(self.content)) return;
    const picker_rect = picker_popup.getRect();
    const popup_size = self.popupSize();
    const window_size = self.windowSize();
    const right_x = picker_rect.x + picker_rect.width + popup_gap;
    const left_x = picker_rect.x - popup_gap - popup_size.width;
    const fits_right = window_size.width <= 0 or right_x + popup_size.width <= window_size.width;
    const popup_x = if (fits_right or left_x < 0) right_x else left_x;
    self.stays_closed_while_hovered = false;
    r.popupOpen(self.window, self.content, popup_x, picker_rect.y, self, onClosed);
}

/// The popup's size, for placing it: as last laid out, but never under the usual size (a layout from before it
/// was first shown, or while it was loading without a picture, is smaller than what it will show).
fn popupSize(self: *const TunicPreviewPopup) struct { width: f32, height: f32 } {
    const desired = self.content.getDesiredSize();
    return .{
        .width = @max(desired.width, popup_usual_width),
        .height = @max(desired.height, popup_usual_height),
    };
}

/// The window's content size (0 by 0 when it has none yet: every place then fits).
fn windowSize(self: *const TunicPreviewPopup) struct { width: f32, height: f32 } {
    const root = self.window.getContent() orelse return .{ .width = 0, .height = 0 };
    const rect = root.getRect();
    return .{ .width = rect.width, .height = rect.height };
}

/// Space between the swatch or picker and the popup.
const popup_gap: f32 = 8;
/// The popup's usual size (its tallest: the longest tip): the 256-unit picture with its padding, and the title, tip
/// and status lines above and under it.
const popup_usual_width: f32 = 282;
const popup_usual_height: f32 = 460;

/// Closes the popup (the cursor left the swatch).
pub fn close(self: *TunicPreviewPopup) void {
    if (self.shown == null) return;
    self.shown = null;
    if (r.popupIsOpen(self.content)) r.popupClose(self.content, 0);
    self.destroyTexture();
}

/// The window's topmost popup other than this one (the swatch's color picker, a combo's list), or null.
pub fn otherPopup(self: *const TunicPreviewPopup) ?r.Widget {
    if (!self.anotherPopupIsOpen()) return null;
    // why the one under the top when this popup is open: it is opened after the picker's, so it is on top
    const top_index = self.window.getPopupCount() - 1;
    return self.window.getPopup(if (r.popupIsOpen(self.content)) top_index - 1 else top_index);
}

/// True while a popup other than this one is open in the window (the swatch's color picker, a combo's list).
pub fn anotherPopupIsOpen(self: *const TunicPreviewPopup) bool {
    // counted rather than compared by widget: a popup's root may be a wrapper around the content Raven was given
    const own_popups: i32 = if (r.popupIsOpen(self.content)) 1 else 0;
    return self.window.getPopupCount() > own_popups;
}

/// The popup's title, tip, picture and status line for `self.shown` (again after a color or the Blend Mode changed).
pub fn showContent(self: *TunicPreviewPopup, app: *App, cosmetics: *const cosmetics_mod.Cosmetics) void {
    const shown = self.shown orelse return;
    const preview = tunic_preview.tunic_previews[shown.preview_index];
    const mode_label = cosmetics_mod.tunic_blend_mode_labels[@intFromEnum(cosmetics.tunic_blend_mode)];
    self.title.setText(app.fmtZ("{s}: {s} ({s})", .{ preview.title, preview.tiles[shown.tile_index].label, mode_label }));
    self.tip.setText(app.z(cosmetics_mod.colorOptionSpec(shown.option).tip));
    // the new texture is set before the old one is destroyed, so the image never holds a destroyed one
    const old_texture = self.texture;
    self.texture = self.blendedTexture(app, shown, cosmetics);
    if (self.texture) |texture| {
        self.image.setTexture(texture);
        self.image.widget().setVisibility(.visible);
    } else {
        self.image.widget().setVisibility(.collapsed);
    }
    if (old_texture) |texture| texture.destroy();
    self.status.setText(app.z(self.statusText(self.texture != null)));
}

/// The shown texture blended as a texture; null while loading, when the game can't be read, or when that texture
/// couldn't be.
fn blendedTexture(self: *TunicPreviewPopup, app: *App, shown: Shown, cosmetics: *const cosmetics_mod.Cosmetics) ?r.Texture {
    const pictures = &(self.pictures orelse return null);
    const tile = (pictures.blendedTile(app.frameAllocator(), shown.preview_index, shown.tile_index, cosmetics) catch return null) orelse return null;
    return r.Texture.createFromPixels(tile.pixels, @intCast(tile.width), @intCast(tile.height)) catch null;
}

fn statusText(self: *const TunicPreviewPopup, shows_picture: bool) []const u8 {
    if (self.loader != null) return "Loading the tunic's textures from your game...";
    if (self.load_failure) |failure| return switch (failure) {
        error.NoGame => "Choose your game (romfs or .nup) on the General Settings tab to see a preview here.",
        error.Unreadable, error.OutOfMemory => "Your game's textures couldn't be read, so there's no preview.",
    };
    if (!shows_picture) return "This texture wasn't found in your game.";
    return "As the seed gets it: the texture laid out flat, before the game's lighting brightens it.";
}

fn destroyTexture(self: *TunicPreviewPopup) void {
    if (self.texture) |texture| texture.destroy();
    self.texture = null;
}

fn onClosed(self: *TunicPreviewPopup, _: r.Widget, _: i32) void {
    // closed by Raven (a click elsewhere, Escape) rather than by `close`: the tab keeps it closed until the cursor
    // leaves the swatch
    if (self.shown != null) self.stays_closed_while_hovered = true;
    self.shown = null;
    self.destroyTexture();
}
