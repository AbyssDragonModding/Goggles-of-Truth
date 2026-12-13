// The tunic preview of the Cosmetics section (widgets.xml's TunicPreviewPopup): the texture a tunic color changes,
// with the chosen colors blended in by the Blend Mode. Shown under a tunic swatch the cursor has rested on
// (`open_under_swatch`), and beside that color's picker while the color is being chosen (`open_beside_picker`), where
// the tab shows it again on every change of the color (CosmeticsTab decides when it opens and closes;
// generator/tunic_preview.c3 makes the pictures). Zig: src/ui/TunicPreviewPopup.zig.
//
// The game's textures are read and decoded once, on a thread of its own (a Loader, about a second), the first time
// a tunic swatch is hovered; the window's timer (`poll_loader`) picks the result up. They are kept until the game
// the window points at changes. Until they are ready the popup says it is loading; when the game can't be read it
// says why, and still shows the swatch's tip.
//
// The decisions (where the popup goes, what its title and status line say) are pure functions below, tested without
// a window (test/ui/tunic_preview_popup_test.c3); the rest moves Raven's widgets.
module goggles::ui::tunic_preview_popup;
import raven, goggles::ui::app;
import goggles::generator::tunic_preview, goggles::settings::cosmetics;
import std::thread, std::atomic::types;

<* widgets.xml's TunicPreviewPopup couldn't be made (Zig: error.PopupNotMade) *>
excuse POPUP_NOT_MADE;
<* the color option isn't a tunic's, or no tile shows it (Zig: Shown.ofOption's null) *>
excuse NOT_A_TUNIC_COLOR;

<* Reads and decodes the game's textures on its own thread. Zig: Loader. *>
struct Loader
{
	Thread thread;
	Atomic{bool} finished;
	<* the game path it reads (owned by the popup's allocator) *>
	String game_path;
	<* where the pictures are loaded (on the heap: `mem`, thread-safe, and the pictures outlive the thread) *>
	PreviewPictures* pictures;
	<* set by the thread before `finished`: the load worked (`pictures` holds them), else `failure` says why *>
	bool loaded;
	fault failure;
}

<* The loader's thread: loads, then says it is done. *>
fn int run_loader(void* argument) @local
{
	Loader* loader = argument;
	// why: C3 makes scratch memory (tmem) only on the main thread, and reading the game uses it
	@pool_init(mem, 64 * 1024)
	{
		// why `mem`: thread-safe, and the pictures outlive this thread (Zig: smp_allocator)
		if (catch failure = loader.pictures.load(mem, loader.game_path))
		{
			loader.failure = failure;
		}
		else
		{
			loader.loaded = true;
		}
	};
	loader.finished.store(true);
	return 0;
}

<*
 What the popup shows: the texture color option `option` changes (tile `tile_index` of tunic preview
 `preview_index`). Zig: Shown.
*>
struct Shown
{
	usz preview_index;
	usz tile_index;
	ColorOptionKey option;
}

<* The preview of a tunic color option; NOT_A_TUNIC_COLOR for a color that isn't a tunic's. Zig: Shown.ofOption. *>
fn Shown? shown_of_option(ColorOptionKey option)
{
	usz? preview_index = tunic_preview::preview_index_of_option(option);
	if (catch preview_index) return NOT_A_TUNIC_COLOR~;
	usz? tile_index = tunic_preview::tile_index_of_option(preview_index, option);
	if (catch tile_index) return NOT_A_TUNIC_COLOR~;
	return { .preview_index = preview_index, .tile_index = tile_index, .option = option };
}

<* Space between the swatch or picker and the popup. Zig: popup_gap. *>
const float POPUP_GAP = 8;
<*
 The popup's usual size (its tallest: the longest tip): the 256-unit picture with its padding, and the title, tip and
 status lines above and under it. Zig: popup_usual_width / popup_usual_height.
*>
const float POPUP_USUAL_WIDTH = 282;
const float POPUP_USUAL_HEIGHT = 460;

struct TunicPreviewPopup
{
	alloc::Allocator allocator;
	Window window;
	Widget content;
	Label title;
	Label tip;
	Label status;
	Image image;
	<* the texture the image shows now (destroyed when replaced or closed); INVALID_ID: none *>
	Texture texture;
	<* the open preview (`is_shown`); false when the popup is closed (Zig: shown == null) *>
	bool is_shown;
	Shown shown;
	<* the loaded pictures (null: none) and the game path they came from (owned) *>
	PreviewPictures* pictures;
	String pictures_game_path;
	<* why the last load failed (`has_load_failure`; shown in the status line until the game path changes) *>
	bool has_load_failure;
	fault load_failure;
	<* the load running now (null: none) *>
	Loader* loader;
	<*
	 keeps the popup closed until the cursor leaves the swatch: set when Raven closed it itself (a click elsewhere,
	 Escape) or another popup opened (the swatch's color picker)
	*>
	bool stays_closed_while_hovered;
}

<* Makes the popup's widgets from widgets.xml's TunicPreviewPopup (registered before the window's layout). *>
fn void? TunicPreviewPopup.init(&self, alloc::Allocator allocator, Window window)
{
	const ZString POPUP_XML = "<TunicPreviewPopup/>";
	Widget content = raven::widget_create_from_xml(POPUP_XML, (usz)POPUP_XML.len()) ?? POPUP_NOT_MADE~!;
	*self = {
		.allocator = allocator,
		.window = window,
		.content = content,
		.title = (Label)find_as(content, "tunic_preview_title", LABEL)!,
		.tip = (Label)find_as(content, "tunic_preview_tip", LABEL)!,
		.status = (Label)find_as(content, "tunic_preview_status", LABEL)!,
		.image = (Image)find_as(content, "tunic_preview_image", IMAGE)!,
		.texture = (Texture)raven::INVALID_ID,
	};
}

<* Waits for a load still running and frees the pictures (the window is closing). Zig: deinit. Safe to call twice. *>
fn void TunicPreviewPopup.free(&self)
{
	if (self.loader)
	{
		Loader* loader = self.loader;
		(void)loader.thread.join();
		if (loader.loaded) loader.pictures.free();
		alloc::free(mem, loader.pictures);
		loader.game_path.free(self.allocator);
		alloc::free(self.allocator, loader);
		self.loader = null;
	}
	self.destroy_texture();
	self.drop_pictures();
}

fn Widget? find_as(Widget content, ZString name, WidgetType kind) @local
{
	Widget found = content.find(name);
	if (!found.is_valid() || found.get_type() != kind) return POPUP_NOT_MADE~;
	return found;
}

<* Starts reading the game's textures if they aren't loaded (or loading) for the game at `game_path` yet. *>
fn void TunicPreviewPopup.ensure_loading(&self, String game_path)
{
	if (self.loader) return;
	if (self.pictures_game_path == game_path && (self.pictures || self.has_load_failure)) return;
	// another game (or none loaded yet): the old pictures no longer apply
	self.drop_pictures();
	Loader* loader = alloc::new(self.allocator, Loader, {
		.game_path = game_path.copy(self.allocator),
		.pictures = alloc::new(mem, PreviewPictures),
	});
	if (catch loader.thread.create(&run_loader, loader))
	{
		alloc::free(mem, loader.pictures);
		loader.game_path.free(self.allocator);
		alloc::free(self.allocator, loader);
		return;
	}
	self.loader = loader;
}

<*
 Takes a finished load's result (the window's timer). True when it just finished (an open popup is then shown again
 with the pictures).
*>
fn bool TunicPreviewPopup.poll_loader(&self)
{
	Loader* loader = self.loader;
	if (!loader) return false;
	if (!loader.finished.load()) return false;
	(void)loader.thread.join();
	self.loader = null;
	self.pictures_game_path = loader.game_path;
	if (loader.loaded)
	{
		self.pictures = loader.pictures;
		self.has_load_failure = false;
	}
	else
	{
		alloc::free(mem, loader.pictures);
		self.has_load_failure = true;
		self.load_failure = loader.failure;
	}
	alloc::free(self.allocator, loader);
	return true;
}

fn void TunicPreviewPopup.drop_pictures(&self)
{
	if (self.pictures)
	{
		self.pictures.free();
		alloc::free(mem, self.pictures);
	}
	self.pictures = null;
	self.has_load_failure = false;
	// why the null check and the null String (not ""): a drop after a drop (free runs twice at closing, as Zig's
	// saveBeforeClosing and deinit; or another game after one that failed) must not free a literal
	if (self.pictures_game_path.ptr) self.pictures_game_path.free(self.allocator);
	self.pictures_game_path = {};
}

<* Opens the popup under `swatch` showing `shown` with `chosen_cosmetics`' colors (or above it when it doesn't fit below). *>
fn void TunicPreviewPopup.open_under_swatch(&self, App* app, Shown shown, Widget swatch, Cosmetics* chosen_cosmetics)
{
	self.is_shown = true;
	self.shown = shown;
	self.show_content(app, chosen_cosmetics);
	if (raven::popup_is_open(self.content)) return;
	float swatch_x, swatch_y, swatch_width, swatch_height;
	swatch.get_rect(&swatch_x, &swatch_y, &swatch_width, &swatch_height);
	float[2] popup_size = self.popup_size();
	float[2] window_size = self.window_size();
	float popup_y = popup_y_under_swatch(swatch_y, swatch_height, popup_size[1], window_size[1]);
	self.stays_closed_while_hovered = false;
	raven::popup_open(self.window, self.content, swatch_x, popup_y, &on_closed, self);
}

<*
 Opens the popup beside the color picker's popup (`picker_popup`, the window's popup holding it) showing `shown`:
 to its right when it fits there, else to its left, so it never covers the picker.
*>
fn void TunicPreviewPopup.open_beside_picker(&self, App* app, Shown shown, Widget picker_popup, Cosmetics* chosen_cosmetics)
{
	self.is_shown = true;
	self.shown = shown;
	self.show_content(app, chosen_cosmetics);
	if (raven::popup_is_open(self.content)) return;
	float picker_x, picker_y, picker_width, picker_height;
	picker_popup.get_rect(&picker_x, &picker_y, &picker_width, &picker_height);
	float[2] popup_size = self.popup_size();
	float[2] window_size = self.window_size();
	float popup_x = popup_x_beside_picker(picker_x, picker_width, popup_size[0], window_size[0]);
	self.stays_closed_while_hovered = false;
	raven::popup_open(self.window, self.content, popup_x, picker_y, &on_closed, self);
}

<*
 Under the swatch when it fits there, else above it: never over the swatch (Raven moves a popup that runs past the
 window's edge back inside, which would put it under the cursor and close it, the swatch no longer hovered). A
 window height of 0 or less (no content yet) fits everywhere. Pure (Zig: openUnderSwatch's placement).
*>
fn float popup_y_under_swatch(float swatch_y, float swatch_height, float popup_height, float window_height)
{
	float below_y = swatch_y + swatch_height + POPUP_GAP;
	float above_y = swatch_y - POPUP_GAP - popup_height;
	bool fits_below = window_height <= 0 || below_y + popup_height <= window_height;
	return fits_below || above_y < 0 ? below_y : above_y;
}

<* To the right of the picker when it fits there, else to its left (pure; Zig: openBesidePicker's placement). *>
fn float popup_x_beside_picker(float picker_x, float picker_width, float popup_width, float window_width)
{
	float right_x = picker_x + picker_width + POPUP_GAP;
	float left_x = picker_x - POPUP_GAP - popup_width;
	bool fits_right = window_width <= 0 || right_x + popup_width <= window_width;
	return fits_right || left_x < 0 ? right_x : left_x;
}

<*
 The popup's size for placing it: as last laid out, but never under the usual size (a layout from before it was
 first shown, or while it was loading without a picture, is smaller than what it will show). Pure (Zig: popupSize).
*>
fn float[2] placing_size(float desired_width, float desired_height)
{
	return { max(desired_width, POPUP_USUAL_WIDTH), max(desired_height, POPUP_USUAL_HEIGHT) };
}

fn float[2] TunicPreviewPopup.popup_size(&self)
{
	float desired_width, desired_height;
	self.content.get_desired_size(&desired_width, &desired_height);
	return placing_size(desired_width, desired_height);
}

<* The window's content size (0 by 0 when it has none yet: every place then fits). Zig: windowSize. *>
fn float[2] TunicPreviewPopup.window_size(&self)
{
	Widget root = self.window.get_content();
	if (!root.is_valid()) return { 0, 0 };
	float root_x, root_y, root_width, root_height;
	root.get_rect(&root_x, &root_y, &root_width, &root_height);
	return { root_width, root_height };
}

<* Closes the popup (the cursor left the swatch). *>
fn void TunicPreviewPopup.close(&self)
{
	if (!self.is_shown) return;
	self.is_shown = false;
	if (raven::popup_is_open(self.content)) raven::popup_close(self.content, 0);
	self.destroy_texture();
}

<* The window's topmost popup other than this one (the swatch's color picker, a combo's list), or INVALID_ID. *>
fn Widget TunicPreviewPopup.other_popup(&self)
{
	if (!self.another_popup_is_open()) return (Widget)raven::INVALID_ID;
	// why the one under the top when this popup is open: it is opened after the picker's, so it is on top
	CInt top_index = self.window.get_popup_count() - 1;
	return (Widget)self.window.get_popup(raven::popup_is_open(self.content) ? top_index - 1 : top_index);
}

<* True while a popup other than this one is open in the window (the swatch's color picker, a combo's list). *>
fn bool TunicPreviewPopup.another_popup_is_open(&self)
{
	// counted rather than compared by widget: a popup's root may be a wrapper around the content Raven was given
	CInt own_popups = raven::popup_is_open(self.content) ? 1 : 0;
	return self.window.get_popup_count() > own_popups;
}

<* The popup's title line: "<tunic>: <tile> (<blend mode>)". Pure (Zig: showContent's title). *>
fn String title_text(alloc::Allocator allocator, Shown shown, TunicBlendMode blend_mode)
{
	TunicPreview* preview = &tunic_preview::TUNIC_PREVIEWS[shown.preview_index];
	String mode_label = cosmetics::TUNIC_BLEND_MODE_LABELS[blend_mode.ordinal];
	return string::format(allocator, "%s: %s (%s)", preview.title, preview.tiles[shown.tile_index].label, mode_label);
}

<* The popup's title, tip, picture and status line for `self.shown` (again after a color or the Blend Mode changed). *>
fn void TunicPreviewPopup.show_content(&self, App* app, Cosmetics* chosen_cosmetics)
{
	if (!self.is_shown) return;
	Shown shown = self.shown;
	self.title.set_text(app.z(title_text(app.frame_allocator(), shown, chosen_cosmetics.tunic_blend_mode)));
	self.tip.set_text(app.z(cosmetics::color_option_spec(shown.option).tip));
	// the new texture is set before the old one is destroyed, so the image never holds a destroyed one
	Texture old_texture = self.texture;
	self.texture = self.blended_texture(app, shown, chosen_cosmetics);
	bool shows_picture = self.texture != (Texture)raven::INVALID_ID;
	if (shows_picture)
	{
		self.image.set_texture(self.texture);
		self.image.set_visibility(VISIBLE);
	}
	else
	{
		self.image.set_visibility(COLLAPSED);
	}
	if (old_texture != (Texture)raven::INVALID_ID) old_texture.destroy();
	self.status.set_text(app.z(status_text(self.loader != null, self.has_load_failure, self.load_failure, shows_picture)));
}

<*
 The shown texture blended, as a texture; INVALID_ID while loading, when the game can't be read, or when that texture
 couldn't be. Zig: blendedTile.
*>
fn Texture TunicPreviewPopup.blended_texture(&self, App* app, Shown shown, Cosmetics* chosen_cosmetics)
{
	if (!self.pictures) return (Texture)raven::INVALID_ID;
	RgbaTile? tile = self.pictures.blended_tile(app.frame_allocator(), shown.preview_index, shown.tile_index, chosen_cosmetics);
	if (catch tile) return (Texture)raven::INVALID_ID;
	return raven::texture_create_from_pixels(tile.pixels.ptr, (CInt)tile.width, (CInt)tile.height) ?? (Texture)raven::INVALID_ID;
}

<*
 The status line under the picture: loading, why the game can't be read, a texture the game doesn't have, or what
 the picture is. Pure (Zig: statusText). `load_failure` counts only with `has_load_failure`.
*>
fn String status_text(bool is_loading, bool has_load_failure, fault load_failure, bool shows_picture)
{
	if (is_loading) return "Loading the tunic's textures from your game...";
	if (has_load_failure)
	{
		if (load_failure == tunic_preview::NO_GAME)
		{
			return "Choose your game (romfs or .nup) on the General Settings tab to see a preview here.";
		}
		// Unreadable and OutOfMemory
		return "Your game's textures couldn't be read, so there's no preview.";
	}
	if (!shows_picture) return "This texture wasn't found in your game.";
	return "As the seed gets it: the texture laid out flat, before the game's lighting brightens it.";
}

fn void TunicPreviewPopup.destroy_texture(&self)
{
	if (self.texture != (Texture)raven::INVALID_ID) self.texture.destroy();
	self.texture = (Texture)raven::INVALID_ID;
}

fn void on_closed(Id content, CInt result, void* user_data) @local
{
	TunicPreviewPopup* self = user_data;
	// closed by Raven (a click elsewhere, Escape) rather than by `close`: the tab keeps it closed until the cursor
	// leaves the swatch
	if (self.is_shown) self.stays_closed_while_hovered = true;
	self.is_shown = false;
	self.destroy_texture();
}
