<*
 The overlay's view: the egui windows drawn into the game (the bar, Checks, Items, Notes, Map, Archipelago, Settings
 and the notice). vulkan_layer.c3 calls `prepare` and `build_frame` on the game's render thread, once per presented
 frame, while holding overlay_platform::lock.

 It reads and changes the model through overlay_library's goggles_overlay_* functions (the C API the C++ view used,
 called here as C3 functions), between goggles_overlay_view_begin and _end (the model's lock).

 Sizes: egui works in points. The game window is `ui_scale` pixels per point, so the text grows with the window as
 the ImGui overlay's did (18 px at 1080 lines, 14 to 30 px); the picture the game draws may be another size than its
 window, so the painter draws `pixels_per_point` = ui_scale x picture / window.

 Ported from overlay_view.cpp (Dear ImGui). The tracker windows are egui_dock tabs (overlay_view_dock.c3): they tab
 and split into each other and dock to the game's edges. With "Windows can leave the game" (Windows; X11 and Wayland on Linux) a
 tracker window dragged past the game window's edge becomes a desktop window of its own: an egui viewport, whose pass
 runs inside the game window's (`render_own_window`) and which the layer draws into a swapchain of its own.
*>
module goggles::overlay::overlay_view @feat(GOGGLES_OVERLAY_LAYER);

import goggles::overlay::overlay_library;
import goggles::overlay::overlay_platform;
import goggles::overlay::egui_painter;
import goggles::overlay::vulkan_layer;
import goggles::platform::overlay_settings;
import egui, epaint, emath, ecolor;
alias Settings = overlay_library::Settings;
alias Area = overlay_library::Area;
alias Check = overlay_library::Check;
alias TrackerEntry = overlay_library::TrackerEntry;
alias MapSpot = overlay_library::MapSpot;
alias MapPlayer = overlay_library::MapPlayer;
alias ArchipelagoClientView = overlay_library::ArchipelagoClientView;
import std::collections::list;
import std::core::dstring;
import std::core::mem::allocators;
import std::io;
import std::math @norecurse;
import std::time;
import std::hash::fnv64a;
import std::sort;

<* What the layer paints for one frame (frame allocated: valid until the layer's @pool ends) *>
struct PaintJob
{
	TexturesDelta* textures_delta;
	ClippedPrimitive[] primitives;
	float pixels_per_point;
}

// ------------------------------------------------------------------------------------------------- the state

Context egui_context @local;
bool context_made @local;
bool model_ready @local;
bool model_start_tried @local;
<* the painter was made anew (another device): egui is started again so it sends every texture again *>
bool textures_forgotten @local;
<* the Checks, Items, Notes and Map windows (the trackers' key) *>
bool trackers_visible @local;
<* the Goggles of Truth bar and the Settings window (the menu's key) *>
bool menu_visible @local;
bool settings_window_open @local;
<* the overlay showed in the last frame (the trackers, the bar, or the equipment radial menu) *>
bool overlay_visible_last_frame @local;
Clock start_clock @local;
<* the size of a point in the game window's pixels (the text grows with the window) *>
float ui_scale @local = 1.0f;
float window_points_width;
float window_points_height;
<* egui wanted the keyboard for the map's keys this frame (the pointer is over the map) *>
bool map_wants_keyboard @local;
<* the settings of this frame, and whether a window changed them *>
Settings frame_settings @private;
bool frame_settings_changed @private;
DString area_filter @local;
DString notes_being_typed @local;
bool notes_box_active @local;
DString archipelago_server @local;
DString archipelago_password @local;
String archipelago_server_filled_from @local;
<* the newest Archipelago log line shown last frame: a new newest line, not the count, says lines came *>
String archipelago_newest_line_shown @local;
bool archipelago_shows_items @local = true;
bool archipelago_shows_other_players_items @local = true;
bool archipelago_shows_chat @local = true;
bool archipelago_shows_server @local = true;
<* the window layout (egui's memory: where the windows are, what is folded), in the overlay folder *>
String layout_file_path @local;
String layout_saved @local;
double layout_saved_at @local;

struct IconTexture
{
	String name;
	bool gray;
	bool has_texture;
	TextureHandle texture;
	uint width;
	uint height;
}
List{IconTexture} icon_textures @local;

// the overlay's own text colours, from the theme (its `$overlay-*` variables, `use_overlay_theme`)
macro Color32 heading_color() => overlay_colors.heading;
macro Color32 done_color() => overlay_colors.done;
// a shop shelf seen and not bought yet: orange
macro Color32 seen_color() => overlay_colors.seen;
macro Color32 muted_color() => overlay_colors.muted;
// another player's item in an Archipelago seed, and the log's colours
macro Color32 other_player_color() => overlay_colors.other_player;
macro Color32 error_color() => overlay_colors.error;
macro Color32 hint_color() => overlay_colors.hint;
macro Color32 server_color() => overlay_colors.server;
macro Color32 text_color() => overlay_colors.text;

<* RGBA from 0..255 values and an alpha of 0..1 (the palette reads easier that way) *>
fn Color32 rgba(int red, int green, int blue, float alpha = 1.0f)
{
	return color32::from_rgba_unmultiplied((char)red, (char)green, (char)blue, (char)(math::clamp(alpha, 0.0f, 1.0f) * 255.0f + 0.5f));
}

const CInt AP_UNAVAILABLE @local = 0;
const CInt AP_NOT_A_SLOT_SEED @local = 1;
const CInt AP_NO_ROOM @local = 2;
const CInt LOG_INFO @local = 0;
const CInt LOG_ERROR @local = 1;
const CInt LOG_CLIENT @local = 2;
const CInt LOG_SERVER @local = 3;
const CInt LOG_CHAT @local = 4;
const CInt LOG_ITEM_SENT @local = 5;
const CInt LOG_ITEM_RECEIVED @local = 6;
const CInt LOG_ITEM_OWN @local = 7;
const CInt LOG_ITEM_OTHER @local = 8;
const CInt LOG_HINT @local = 9;
const CInt TRACKER_EQUIPMENT @local = 0;
const CInt TRACKER_TRADE @local = 1;
const CInt TRACKER_SONGS @local = 2;
const CInt TRACKER_STONES_AND_MEDALLIONS @local = 3;
const CInt TRACKER_DUNGEON_ITEMS @local = 4;

/* The base size of the text in points (the points grow with the window): ImGui's 18 px font, as egui sizes it */
const float BODY_TEXT_POINTS = 17.0f;
const float LAYOUT_SAVE_INTERVAL_SECONDS @local = 5.0;

fn void log_view_line(String line) @private
{
	@pool()
	{
		overlay_library::goggles_overlay_log(line.zstr_tcopy());
	};
}

fn bool contains_ignoring_case(String text, String part) @local
{
	if (part.len == 0) return true;
	if (part.len > text.len) return false;
	for (usz start = 0; start + part.len <= text.len; start++)
	{
		bool same = true;
		for (usz index = 0; index < part.len; index++)
		{
			if (text[start + index].to_lower() != part[index].to_lower())
			{
				same = false;
				break;
			}
		}
		if (same) return true;
	}
	return false;
}

<*
 Frees a text this view copied into `mem` and leaves it empty with no pointer. Not String.free: that leaves the
 literal "" behind, which a second free would hand to the heap (the game crashed on the Archipelago window's reset,
 run every frame).
*>
fn void free_owned_text(String* text) @private
{
	if (text.ptr) alloc::free(mem, text.ptr);
	*text = {};
}

<* A key's name for texts ("Home"). *>
fn String hotkey_name(usz hotkey_index) @private => overlay_library::goggles_overlay_hotkey_name(hotkey_index).str_view();

// ------------------------------------------------------------------------------------------------- the look

<*
 The overlay's sizes: text that grows with the game window (BODY_TEXT_POINTS), roomier padding than egui's own, and
 solid scroll bars. The colours are the theme's (themes/*.css, `use_overlay_theme`): egui's stylesheets set
 colours, not sizes.
*>
fn void apply_overlay_layout(Style* style, void* user) @local
{
	style.text_styles[TextStyle.SMALL.ordinal] = font_id::proportional(BODY_TEXT_POINTS * 0.8f);
	style.text_styles[TextStyle.BODY.ordinal] = font_id::proportional(BODY_TEXT_POINTS);
	style.text_styles[TextStyle.BUTTON.ordinal] = font_id::proportional(BODY_TEXT_POINTS);
	style.text_styles[TextStyle.HEADING.ordinal] = font_id::proportional(BODY_TEXT_POINTS * 1.3f);
	style.text_styles[TextStyle.MONOSPACE.ordinal] = font_id::monospace(BODY_TEXT_POINTS * 0.9f);
	Spacing* spacing = &style.spacing;
	spacing.window_margin = margin::symmetric(14, 12);
	spacing.button_padding = { 10.0f, 6.0f };
	spacing.item_spacing = { 10.0f, 8.0f };
	spacing.indent = 20.0f;
	spacing.interact_size.y = BODY_TEXT_POINTS + 10.0f;
	// solid scroll bars, always shown when a list is longer than its window (as ImGui's); egui's default floating
	// ones are thin and hidden until the pointer is on them
	spacing.scroll = scroll_style::solid();
	spacing.scroll.bar_width = 12.0f;
	// always shown at full strength: egui's solid style hides them (opacity 0) until the pointer is over the list, and
	// even then shows them at 40-60%, so in the game there seemed to be none
	spacing.scroll.dormant_background_opacity = 1.0f;
	spacing.scroll.dormant_handle_opacity = 1.0f;
	spacing.scroll.active_background_opacity = 1.0f;
	spacing.scroll.active_handle_opacity = 1.0f;
	spacing.scroll.interact_background_opacity = 1.0f;
	spacing.scroll.interact_handle_opacity = 1.0f;
	spacing.slider_width = 160.0f;
}

// ------------------------------------------------------------------------------------------------- the theme

<* A theme as shipped (src/overlay/themes): its file in the overlay folder's `themes` folder, and its text, written
   there when the file is missing and used when the file can't be read. In overlay_settings::OVERLAY_THEMES' order. *>
struct ShippedTheme @local
{
	String file_name;
	String text;
}

const ShippedTheme[*] SHIPPED_THEMES @local = {
	{ "hyrulian.css", $embed("themes/hyrulian.css") },
	{ "raven_dark.css", $embed("themes/raven_dark.css") },
	{ "raven_light.css", $embed("themes/raven_light.css") },
	{ "raven_glass_dark.css", $embed("themes/raven_glass_dark.css") },
	{ "raven_glass_light.css", $embed("themes/raven_glass_light.css") },
};
$assert SHIPPED_THEMES.len == overlay_settings::OVERLAY_THEMES.len;
const String THEMES_FOLDER_NAME @local = "themes";

<*
 The overlay's one theme file before there were several: overlay_theme.css in the overlay folder. One that is still a
 version shipped before (these fnv64a hashes, with LF and CRLF line ends) is removed; an edited one becomes
 themes/hyrulian.css when there is none yet, so the edits are kept.
*>
const String EARLIER_THEME_FILE_NAME @local = "overlay_theme.css";
const ulong[*] EARLIER_THEME_FILE_HASHES @local = {
	0x49ef15b084985824, 0x82b96d0ddffbeee1, // dev-egui c4d313e: no scroll bar or tab rules
	0x8b1b8ebe5c8ca0cf, 0xae89e1dc81391555, // the first scroll bar and tab rules (faint scroll bars)
	0x02bb0e2a878e05a9, 0x146c69503fa7d699, // solid scroll bars, tab sizes as $dock-tab-* variables
	0x6da7b3cfec22deff, 0xe15e211b6e8ec6e8, // the dock_tab rules
};

ThemeLibrary overlay_themes @local;
bool overlay_themes_made @local;
<* the index (overlay_settings::OVERLAY_THEMES) of the theme on egui's context, -1 before the first *>
long applied_theme_index @local = -1;
<* the last reload of a theme file failed (logged once until one reads again) *>
bool theme_error_logged @local;
<* the theme's window and panel backgrounds, unmultiplied: the Window opacity setting scales only their alpha *>
char[<4>] theme_window_fill @local;
char[<4>] theme_panel_fill @local;

<*
 The overlay's own text colours (headings, done checks...): the theme's `$overlay-*` variables, these when it has
 none. Every text colour keeps a contrast of 7:1 or more on its theme's background.
*>
struct OverlayColors @local
{
	Color32 text;
	Color32 heading;
	Color32 done;
	Color32 seen;
	Color32 muted;
	Color32 other_player;
	Color32 error;
	Color32 hint;
	Color32 server;
}
<* a shop shelf seen: the orange of a theme with no `$overlay-seen` (one written by an overlay before 0.9.2), by its base *>
const Color32 SEEN_ON_DARK @local = { 255, 166, 77, 255 };
const Color32 SEEN_ON_LIGHT @local = { 154, 74, 0, 255 };
OverlayColors overlay_colors @local = {
	.text = { 240, 238, 226, 255 },
	.heading = { 245, 204, 92, 255 },
	.done = { 128, 224, 133, 255 },
	.seen = SEEN_ON_DARK,
	.muted = { 184, 191, 179, 255 },
	.other_player = { 148, 204, 255, 255 },
	.error = { 255, 133, 122, 255 },
	.hint = { 209, 184, 255, 255 },
	.server = { 158, 214, 209, 255 },
};

<* The shipped themes, each from its file in the overlay folder (written from the built-in text when missing), else
   the built-in text. Always one entry per theme, in OVERLAY_THEMES' order. *>
fn void load_overlay_themes() @local
{
	overlay_themes.init(mem);
	overlay_themes_made = true;
	String folder = overlay_platform::overlay_folder().str_view();
	@pool()
	{
		String themes_folder = folder.len > 0 ? string::tformat("%s/%s", folder, THEMES_FOLDER_NAME) : "";
		if (themes_folder.len > 0)
		{
			(void)path::mkdir(themes_folder, recursive: true);
			move_earlier_theme_file(folder, themes_folder);
		}
		foreach (index, shipped : SHIPPED_THEMES)
		{
			String label = overlay_settings::OVERLAY_THEMES[index].label.str_view();
			if (themes_folder.len > 0)
			{
				String theme_path = string::tformat("%s/%s", themes_folder, shipped.file_name);
				if (!file::exists(theme_path))
				{
					if (catch file::save(theme_path, shipped.text)) log_view_line(string::tformat("couldn't write %s: the built-in %s theme is used", theme_path, label));
				}
				StyleParseError error;
				if (try overlay_themes.add_file(theme_path, &error)) continue;
				if (file::exists(theme_path))
				{
					log_view_line(string::tformat("%s/%s: %s (the built-in %s theme is used)", THEMES_FOLDER_NAME, shipped.file_name, error, label));
				}
			}
			StyleParseError error;
			if (catch overlay_themes.add_text(shipped.text, label, &error))
			{
				// shouldn't happen (each shipped theme is checked to parse before it ships); an empty theme keeps the
				// indices in step with OVERLAY_THEMES
				log_view_line(string::tformat("the built-in %s theme: %s", label, error));
				(void)overlay_themes.add_text("", label);
			}
		}
	};
}

<* overlay_theme.css (one theme file, before there were several): removed when it was never edited, else it becomes
   themes/hyrulian.css when that isn't there yet. *>
fn void move_earlier_theme_file(String folder, String themes_folder) @local
{
	String earlier_path = string::tformat("%s/%s", folder, EARLIER_THEME_FILE_NAME);
	char[]? earlier_text = file::load_temp(earlier_path);
	if (catch earlier_text) return;
	ulong text_hash = fnv64a::hash(earlier_text);
	bool never_edited = false;
	foreach (earlier : EARLIER_THEME_FILE_HASHES) if (earlier == text_hash) never_edited = true;
	String hyrulian_path = string::tformat("%s/%s", themes_folder, SHIPPED_THEMES[0].file_name);
	if (!never_edited)
	{
		if (file::exists(hyrulian_path))
		{
			log_view_line("overlay_theme.css isn't read any more: the themes are in the themes folder");
			return;
		}
		if (catch file::save(hyrulian_path, earlier_text)) return;
		log_view_line("your overlay_theme.css is themes/hyrulian.css now");
	}
	(void)file::delete(earlier_path);
}

<* Puts the theme the settings name on egui's context (its colours, its stylesheet for each widget, and the
   overlay's own text colours). *>
fn void use_overlay_theme(uint theme_index) @local
{
	if (!overlay_themes_made) load_overlay_themes();
	if (theme_index >= overlay_themes.len()) theme_index = overlay_settings::DEFAULT_THEME_INDEX;
	overlay_themes.select(&egui_context, theme_index);
	applied_theme_index = theme_index;
	theme_window_fill = egui::unpremultiply(egui_context.style.visuals.window_fill);
	theme_panel_fill = egui::unpremultiply(egui_context.style.visuals.panel_fill);
	StyleSheet* sheet = overlay_themes.get(theme_index);
	overlay_colors = {
		.text = theme_color(sheet, "overlay-text", { 240, 238, 226, 255 }),
		.heading = theme_color(sheet, "overlay-heading", { 245, 204, 92, 255 }),
		.done = theme_color(sheet, "overlay-done", { 128, 224, 133, 255 }),
		.seen = theme_color(sheet, "overlay-seen", egui_context.style.visuals.dark_mode ? SEEN_ON_DARK : SEEN_ON_LIGHT),
		.muted = theme_color(sheet, "overlay-muted", { 184, 191, 179, 255 }),
		.other_player = theme_color(sheet, "overlay-other-player", { 148, 204, 255, 255 }),
		.error = theme_color(sheet, "overlay-error", { 255, 133, 122, 255 }),
		.hint = theme_color(sheet, "overlay-hint", { 209, 184, 255, 255 }),
		.server = theme_color(sheet, "overlay-server", { 158, 214, 209, 255 }),
	};
}

<* The colour (#rrggbb) of the theme's variable `name`, `fallback` when it has none or another form. *>
fn Color32 theme_color(StyleSheet* sheet, String name, Color32 fallback) @local
{
	String? value = sheet.get_var(name);
	if (catch value) return fallback;
	String hex = value.trim();
	if (hex.len != 7 || hex[0] != '#') return fallback;
	char[3] channels;
	for (int channel = 0; channel < 3; channel++)
	{
		int? high = hex_digit(hex[1 + channel * 2]);
		int? low = hex_digit(hex[2 + channel * 2]);
		if (catch high, low) return fallback;
		channels[channel] = (char)(high * 16 + low);
	}
	return color32::from_rgb(channels[0], channels[1], channels[2]);
}

fn int? hex_digit(char c) @local
{
	switch
	{
		case c >= '0' && c <= '9': return c - '0';
		case c >= 'a' && c <= 'f': return c - 'a' + 10;
		case c >= 'A' && c <= 'F': return c - 'A' + 10;
		default: return NOT_FOUND~;
	}
}

<* Each frame: the theme the settings name (when they changed it), and a theme file again when it changed (a file that
   can't be read keeps the theme it had). *>
fn void update_overlay_theme(uint theme_index) @local
{
	if (!overlay_themes_made) return;
	if (applied_theme_index != (long)theme_index) use_overlay_theme(theme_index);
	if (overlay_themes.poll_reload(&egui_context))
	{
		use_overlay_theme(theme_index);
		theme_error_logged = false;
		log_view_line("a theme file changed: the overlay uses it now");
	}
	else if (overlay_themes.has_error && !theme_error_logged)
	{
		theme_error_logged = true;
		@pool()
		{
			log_view_line(string::tformat("a theme file: %s (the theme it had is kept)", overlay_themes.last_error));
		};
	}
}

<* The Window opacity setting on the theme's window and panel backgrounds. *>
fn void apply_window_opacity(Style* style, void* user) @local
{
	// the setting multiplies the theme's own alpha (a glass theme's windows are see-through already)
	float opacity = math::clamp(*(float*)user, 0.0f, 1.0f);
	char window_alpha = (char)(theme_window_fill[3] * opacity + 0.5f);
	char panel_alpha = (char)(theme_panel_fill[3] * opacity + 0.5f);
	style.visuals.window_fill = color32::from_rgba_unmultiplied(theme_window_fill[0], theme_window_fill[1], theme_window_fill[2], window_alpha);
	style.visuals.panel_fill = color32::from_rgba_unmultiplied(theme_panel_fill[0], theme_panel_fill[1], theme_panel_fill[2], panel_alpha);
}

<* The system's UI font (Segoe UI, with Segoe UI Symbol for ✓ ▸ ▾ →), before egui's own fonts as fallbacks. *>
fn void use_system_fonts() @local
{
	FontDefinitions fonts = font_definitions::default_(mem);
	foreach (index, String path : { overlay_platform::ui_font_path(), overlay_platform::symbol_font_path() })
	{
		if (path.len == 0) continue;
		char[]? bytes = file::load(mem, path);
		if (catch bytes) continue;
		String name = index == 0 ? "system-ui" : "system-symbols";
		fonts.font_data.insert(name, font_data::from_owned(bytes, mem));
		fonts.families.insert_font(font_family::PROPORTIONAL, index, name);
	}
	egui_context.set_fonts(fonts);
}

<* egui's context, its look, the fonts and the window layout last saved. *>
fn void make_context() @local
{
	egui_context.init(mem);
	use_system_fonts();
	egui_context.global_style_mut(&apply_overlay_layout);
	use_overlay_theme(frame_settings.theme_index);
	if (layout_file_path.len > 0)
	{
		@pool()
		{
			if (try char[] saved = file::load_temp(layout_file_path)) egui_context.memory().load((String)saved);
		};
	}
	context_made = true;
}

<*
 Starts egui anew after the painter was made on another device (it has none of egui's textures): the windows' places
 are kept.
*>
fn void remake_context() @local
{
	// why scratch memory: save_to_string returns a view into a DString (or "" when nothing is saved), which `free`
	// can't release; the scratch memory goes when the @pool ends
	@pool()
	{
		String memory_text = egui_context.memory().save_to_string(tmem);
		foreach (&icon : icon_textures) free_owned_text(&icon.name);
		icon_textures.clear();
		overlay_view::forget_map_texture();
		egui_context.free();
		make_context();
		egui_context.memory().load(memory_text);
	};
}

<* The painter forgot every texture (it moved to another device): the next frame starts egui anew. *>
fn void forget_textures()
{
	if (context_made) textures_forgotten = true;
}

<* Writes the window layout when it changed, at most every few seconds. *>
fn void save_layout_now_and_then(double now) @local
{
	if (layout_file_path.len == 0 || now - layout_saved_at < LAYOUT_SAVE_INTERVAL_SECONDS) return;
	layout_saved_at = now;
	@pool()
	{
		String memory_text = egui_context.memory().save_to_string(tmem);
		if (memory_text == layout_saved) return;
		if (catch file::save(layout_file_path, memory_text)) return;
		free_owned_text(&layout_saved);
		layout_saved = memory_text.copy(mem);
	};
}

// ------------------------------------------------------------------------------------------------- textures

<* The texture of item icon `name` (gray copy or not), or null when the randomizer has no such file. *>
fn IconTexture* icon_texture(ZString name, bool gray) @private
{
	String icon_name = name.str_view();
	if (icon_name.len == 0) return null;
	foreach (&icon : icon_textures) if (icon.gray == gray && icon.name == icon_name) return icon.has_texture ? icon : null;
	IconTexture icon = { .name = icon_name.copy(mem), .gray = gray };
	char* pixels;
	uint width;
	uint height;
	if (overlay_library::goggles_overlay_icon_pixels(name, gray, &pixels, &width, &height))
	{
		@pool()
		{
			if (try image = color_image::from_rgba_unmultiplied(tmem, { width, height }, pixels[:(usz)width * height * 4]))
			{
				icon.texture = egui_context.load_texture(icon_name, image);
				icon.has_texture = true;
				icon.width = width;
				icon.height = height;
			}
		};
	}
	icon_textures.push(icon);
	return icon.has_texture ? &icon_textures[^1] : null;
}

// ------------------------------------------------------------------------------------------------- widgets

<* Text in `color`, wrapped at the window's edge. *>
fn void wrapped_text(Ui* ui, String text, Color32 color) @local
{
	ui.colored_label(color, text);
}

<* `text` in `color` (a check row, a heading): the row's own colour for egui's own text. *>
macro void @with_text_color(Ui* ui, Color32 color; @body)
{
	Visuals* visuals = ui.visuals_mut();
	Color32 before = visuals.override_text_color;
	visuals.override_text_color = color;
	@body();
	visuals.override_text_color = before;
}

<* A drop-down of the keys; `other_key_index` (the other key's) isn't offered, so the two keys stay apart. *>
struct HotkeyChoice
{
	usz* hotkey_index;
	usz other_key_index;
	bool changed;
}

<*
 How wide a picker in the Settings form's right column is: the column's width, at least `minimum` (and `minimum` while
 the column has no finite width yet, as when the form is first measured). The sliders fill it with `fill_width`
 (rail and value box together exactly the column's width): sizing the rail as the column less a guessed value box
 made each slider a little wider than the column, and the resizable window grew every frame.
*>
fn float form_control_width(Ui* cell, float minimum) @private
{
	float room = cell.available_width();
	return math::is_finite(room) ? math::max(minimum, room) : minimum;
}

fn bool hotkey_combo(Ui* ui, String id_salt, usz* hotkey_index, usz other_key_index) @local
{
	HotkeyChoice choice = { hotkey_index, other_key_index, false };
	combo_box::from_id_salt(id_salt).selected_text(hotkey_name(*hotkey_index)).width(form_control_width(ui, 160.0f)).show_ui(ui, fn (Ui* list, void* user) {
		HotkeyChoice* choice = user;
		for (usz candidate = 0; candidate < overlay_library::goggles_overlay_hotkey_count(); candidate++)
		{
			if (candidate == choice.other_key_index) continue;
			if (list.selectable_label(candidate == *choice.hotkey_index, hotkey_name(candidate)).clicked())
			{
				*choice.hotkey_index = candidate;
				choice.changed = true;
			}
		}
	}, &choice);
	return choice.changed;
}

<* The Settings window's theme picker: the overlay's looks (overlay_settings::OVERLAY_THEMES). True when one was
   chosen. *>
fn bool theme_combo(Ui* ui, uint* theme_index) @local
{
	ThemeChoice choice = { theme_index, false };
	uint shown_index = *theme_index < overlay_settings::OVERLAY_THEMES.len ? *theme_index : overlay_settings::DEFAULT_THEME_INDEX;
	combo_box::from_id_salt("Theme").selected_text(overlay_settings::OVERLAY_THEMES[shown_index].label.str_view()).width(form_control_width(ui, 160.0f))
		.show_ui(ui, fn (Ui* list, void* user) {
			ThemeChoice* choice = user;
			foreach (index, theme : overlay_settings::OVERLAY_THEMES)
			{
				if (list.selectable_label(*choice.theme_index == (uint)index, theme.label.str_view()).clicked())
				{
					*choice.theme_index = (uint)index;
					choice.changed = true;
				}
			}
		}, &choice);
	return choice.changed;
}

struct ThemeChoice @local
{
	uint* theme_index;
	bool changed;
}

// ------------------------------------------------------------------------------------------------- the windows

<* Where a window first shows: `x`, `y` points from the game window's top-left. *>
macro Pos2 in_game_window(float x, float y) => pos2::new(x, y);

fn void draw_archipelago_connection(Ui* ui, ArchipelagoClientView* client) @local
{
	String room = client.server.str_view();
	String slot = client.slot_name.str_view();
	ui.separator();
	ui.colored_label(heading_color(), "Archipelago");
	ui.label(client.status_text.str_view());
	if (client.state == AP_NO_ROOM) return;
	// the address box: filled with the remembered room's address, and again whenever that changes (the window joined
	// somewhere else); what the player types stays until then
	if (room != archipelago_server_filled_from)
	{
		archipelago_server.clear();
		archipelago_server.append(room);
		free_owned_text(&archipelago_server_filled_from);
		archipelago_server_filled_from = room.copy(mem);
	}
	if (client.can_connect)
	{
		ui.@horizontal(; Ui* row)
		{
			text_edit::singleline(&archipelago_server).hint_text("archipelago.gg:38281").desired_width(BODY_TEXT_POINTS * 12.0f).show(row)
				.response.on_hover_text("The room's address and port. A room on archipelago.gg gets a new port when it is opened\n"
				"again: type the new one here. Connect saves it for next time (the window uses it too).");
			row.label("Server");
		};
		@pool()
		{
			ui.colored_label(muted_color(), string::tformat("Slot: %s", slot));
		};
		bool connect;
		ui.@horizontal(; Ui* row)
		{
			TextEditOutput password = text_edit::singleline(&archipelago_password).hint_text("room password (if any)").password(true)
				.desired_width(BODY_TEXT_POINTS * 12.0f).show(row);
			password.response.on_hover_text("The room's password. It is never saved: type it each time you join.");
			bool pressed_enter = password.response.lost_focus() && row.input().key_pressed(ENTER);
			@pool()
			{
				connect = row.button("Connect").on_hover_text(string::tformat("Join the room at the address above as %s from the game.", slot)).clicked()
					|| pressed_enter;
			};
		};
		if (connect)
		{
			@pool()
			{
				overlay_library::goggles_overlay_archipelago_connect(archipelago_server.str_view().zstr_tcopy(),
					archipelago_password.str_view().zstr_tcopy());
			};
			// the password is handed over: wiped, never kept
			mem::clear(archipelago_password.str_view().ptr, archipelago_password.len());
			archipelago_password.clear();
		}
	}
	if (client.can_disconnect)
	{
		if (ui.button("Disconnect").on_hover_text("Leave the room. The randomizer window can then join as this slot.").clicked())
		{
			overlay_library::goggles_overlay_archipelago_disconnect();
		}
	}
}

<*
 A toggle switch with its name after it, for a row (the bar, the Archipelago tab): clicking either flips `*value`. The switch's response
 comes back, marked changed when the name was clicked; `help` ("" for none) shows over both, enabled or not.
*>
fn Response labeled_switch(Ui* row, bool* value, String text, bool enabled = true, String help = "") @local
{
	Response switch_response = row.add_enabled(enabled, &&egui::toggle(value));
	Response name = row.add_enabled(enabled, &&label::new(text).sense(egui::SENSE_CLICK));
	if (name.clicked())
	{
		*value = !*value;
		switch_response.mark_changed();
	}
	if (help.len > 0)
	{
		switch_response.on_hover_text(help).on_disabled_hover_text(help);
		name.on_hover_text(help).on_disabled_hover_text(help);
	}
	// a little room before the next switch, so each name reads as its own switch's
	row.add_space(6.0f);
	return switch_response;
}

fn void draw_control_bar(Context* ctx) @local
{
	window::new("Goggles of Truth")
		.default_pos(in_game_window(window_points_width * 0.5f, 10.0f))
		.pivot(emath::CENTER_TOP)
		.default_size({ math::min(720.0f, window_points_width - 20.0f), 0.0f })
		.collapsible(false)
		.show(ctx, fn (Ui* ui, void* user) {
			ui.label(overlay_library::goggles_overlay_status_text().str_view());
			String save_status = overlay_library::goggles_overlay_save_status_text().str_view();
			if (save_status.len > 0) ui.colored_label(muted_color(), save_status);
			ui.horizontal_wrapped(fn (Ui* row, void* user) {
				bool track_save = overlay_library::goggles_overlay_track_save();
				String track_help = "Follow the game's own save: each time the game saves, the checks it shows done are marked\n"
					"and the tracker shows what you own. Nothing you marked is ever unmarked.";
				if (labeled_switch(row, &track_save, "Track save", overlay_library::goggles_overlay_has_checklist(), track_help).changed())
				{
					overlay_library::goggles_overlay_send(overlay_library::MESSAGE_SET_TRACK_SAVE, 0, track_save);
				}
				if (labeled_switch(row, &frame_settings.show_checks_window, "Checks").changed()) frame_settings_changed = true;
				if (labeled_switch(row, &frame_settings.show_items_window, "Items").changed()) frame_settings_changed = true;
				if (labeled_switch(row, &frame_settings.show_notes_window, "Notes").changed()) frame_settings_changed = true;
				if (labeled_switch(row, &frame_settings.show_map_window, "Map", help: "The game's maps with an icon on each check for its original item, and a checkmark once it's done.").changed())
				{
					frame_settings_changed = true;
				}
				if (row.button("Settings").clicked()) settings_window_open = !settings_window_open;
				if (row.button("Reload").on_hover_text("Read the seed's spoiler log and checklist.toml again.").clicked())
				{
					overlay_library::goggles_overlay_send(overlay_library::MESSAGE_RELOAD, 0, false);
				}
			});
			@pool()
			{
				ui.colored_label(muted_color(), string::tformat("%s shows and hides Checks, Items, Notes and Map.   %s shows and hides this bar and Settings.",
					hotkey_name(frame_settings.hotkey_index), hotkey_name(frame_settings.menu_hotkey_index)));
				if (radial_menu_in_use(&frame_settings))
				{
					ui.colored_label(muted_color(), string::tformat("Equipment radial menu: %s. Let go or press A to choose, B to go back.",
						radial_binding_text(&frame_settings)));
				}
			};
			ArchipelagoClientView client;
			overlay_library::goggles_overlay_archipelago_client(&client);
			if (client.state != AP_UNAVAILABLE && client.state != AP_NOT_A_SLOT_SEED) draw_archipelago_connection(ui, &client);
		});
}

<* One row of the Checks list: an area's heading or one of its checks. *>
struct CheckListRow
{
	bool is_heading;
	usz index;
}

<* The rows the Checks list shows this frame, and the areas they were made from (frame allocated) *>
struct CheckRows
{
	List{CheckListRow} rows;
	Area[] areas;
}

fn void draw_check_row(Ui* ui, CheckRows* list, CheckListRow row, usz row_index) @local
{
	DString label;
	label.init(tmem);
	if (row.is_heading)
	{
		Area* area = &list.areas[row.index];
		bool all_done = area.done_count == area.check_count;
		label.appendf("%s %s%s   %d / %d", area.collapsed ? "▸" : "▾", all_done ? "✓ " : "", area.name.str_view(), area.done_count, area.check_count);
		Response response;
		@with_text_color(ui, all_done ? done_color() : heading_color())
		{
			response = ui.add(&&button::selectable(false, label.str_view()).frame_when_inactive(false));
		};
		if (response.double_clicked()) overlay_library::goggles_overlay_send(overlay_library::MESSAGE_TOGGLE_AREA, row.index, false);
		return;
	}
	Check check;
	overlay_library::goggles_overlay_check(row.index, &check);
	Color32 color = text_color();
	if (check.done && check.owner_name.len() > 0)
	{
		// an Archipelago seed: another player's item, in their colour, with their name
		label.appendf("      ✓  %s   →   %s (for %s)", check.location_name.str_view(), check.item_name.str_view(), check.owner_name.str_view());
		color = other_player_color();
	}
	else if (check.done)
	{
		label.appendf("      ✓  %s   →   %s", check.location_name.str_view(), check.item_name.str_view());
		color = done_color();
	}
	else if (check.seen)
	{
		// a shop shelf seen in the game and not bought yet: its item and price (core/seedchecklist_shops.c3)
		label.appendf("      ·  %s   →   %s", check.location_name.str_view(), check.item_name.str_view());
		if (check.price > 0) label.appendf(", %d rupees", check.price);
		color = seen_color();
	}
	else
	{
		// the item stays hidden until the check is done (or, a shop shelf, seen)
		label.appendf("            %s", check.location_name.str_view());
	}
	Response response;
	@with_text_color(ui, color)
	{
		response = ui.add(&&button::selectable(false, label.str_view()).frame_when_inactive(false));
	};
	if (response.double_clicked()) overlay_library::goggles_overlay_send(overlay_library::MESSAGE_TOGGLE_CHECK, row.index, false);
}

fn void draw_checks_contents(Ui* ui, void* user) @local
{
	if (!overlay_library::goggles_overlay_has_checklist())
	{
		wrapped_text(ui, overlay_library::goggles_overlay_status_text().str_view(), muted_color());
		return;
	}
	// Reachable only, on its own line above the seed name: the list (and each area's count) holds only the checks the
	// tracker's items reach
	bool reachable_only = overlay_library::goggles_overlay_reachable_only();
	String reachable_only_hint = "Show only the checks you can reach with the items on the tracker, by this seed's logic\n"
		"(each area counts only the checks shown, and the done ones among them). Dungeon checks\n"
		"show only once you can finish the whole dungeon. Needs a game scan in the randomizer.";
	bool reachable_only_flipped;
	ui.@horizontal(; Ui* row)
	{
		reachable_only_flipped = row.toggle(&reachable_only).on_hover_text(reachable_only_hint).changed();
		// the words flip the switch too
		if (row.add(&&label::new("Reachable only").sense(sense::click())).on_hover_text(reachable_only_hint).clicked())
		{
			reachable_only = !reachable_only;
			reachable_only_flipped = true;
		}
	};
	if (reachable_only_flipped) overlay_library::goggles_overlay_send(overlay_library::MESSAGE_SET_REACHABLE_ONLY, 0, reachable_only);
	// the seed and how far it is: "GoT_ABC123   12 / 544 checks done"
	usz check_count = overlay_library::goggles_overlay_check_count();
	usz done_count = overlay_library::goggles_overlay_done_count();
	ui.@horizontal(; Ui* row)
	{
		row.colored_label(heading_color(), overlay_library::goggles_overlay_seed_name().str_view());
		row.colored_label(done_count == check_count ? done_color() : text_color(), string::tformat("  %d / %d checks done", done_count, check_count))
			.on_hover_text(string::tformat("This seed has %d checks; %d are left.", check_count, check_count - done_count));
	};
	// a flex row: the filter box grows into the width the two buttons leave (at least 80 points), the buttons keep
	// their size
	flex::row().id_salt("checks_filter_row").gap(ui.spacing().item_spacing.x).align_items(CENTER).show(ui, fn (FlexUi* row, void* user) {
		row.add_ui(flex_item::grow(1).min_width(80.0f), fn (Ui* cell, void* user) {
			text_edit::singleline(&area_filter).hint_text("Filter areas (part of a name, such as Kokiri or Temple)")
				.desired_width(cell.available_width()).show(cell);
		});
		if (row.add(flex_item::none(), &&button::new("Collapse All").small()).clicked())
		{
			overlay_library::goggles_overlay_send(overlay_library::MESSAGE_COLLAPSE_ALL, 0, false);
		}
		if (row.add(flex_item::none(), &&button::new("Expand All").small()).clicked())
		{
			overlay_library::goggles_overlay_send(overlay_library::MESSAGE_EXPAND_ALL, 0, false);
		}
	});
	ui.colored_label(muted_color(), string::tformat("Double-click a check when done (it leaves the list; unmark it on the Map to bring it back), a heading to collapse it. %s: the bar and Settings.",
		hotkey_name(frame_settings.menu_hotkey_index)));

	// the rows shown: each area the filter lets through, and its checks unless it is collapsed (Reachable only leaves out
	// the checks the tracker's items don't reach, and the areas left without any). Done checks leave the list but
	// still count in their area's heading and stay on the Map, where a double-click unmarks one and brings it back.
	CheckRows list;
	list.rows.init(tmem);
	list.areas = alloc::new_array(tmem, Area, (sz)overlay_library::goggles_overlay_area_count());
	foreach (usz area_index, &area : list.areas)
	{
		overlay_library::goggles_overlay_area(area_index, area);
		if (area.hidden || !contains_ignoring_case(area.name.str_view(), area_filter.str_view())) continue;
		list.rows.push({ true, area_index });
		// with Reachable only the heading counts the checks shown: "done / shown" (done checks always count)
		usz shown_count;
		usz shown_done_count;
		for (usz check_index = area.check_start; check_index < area.check_start + area.check_count; check_index++)
		{
			Check check;
			overlay_library::goggles_overlay_check(check_index, &check);
			if (check.hidden) continue;
			shown_count++;
			if (check.done) shown_done_count++;
			if (!area.collapsed && !check.done) list.rows.push({ false, check_index });
		}
		area.check_count = shown_count;
		area.done_count = shown_done_count;
	}
	frame::group(&ui.style).show(ui, fn (Ui* framed, void* user) {
		CheckRows* list = user;
		float row_height = framed.spacing_mut().interact_size.y;
		scroll_area::vertical().auto_shrink(false, false).id_salt("check_rows").show_rows(framed, row_height, (usz)list.rows.len(),
			fn (Ui* rows, usz row_start, usz row_end, void* user) {
				CheckRows* list = user;
				for (usz row_index = row_start; row_index < row_end; row_index++)
				{
					@pool()
					{
						draw_check_row(rows, list, list.rows[(sz)row_index], row_index);
					};
				}
			}, list);
	}, &list);
}

<* The Checks tab's contents (a dock tab: overlay_view_dock.c3). *>
fn void draw_checks_tab(Ui* ui) @private => draw_checks_contents(ui, null);
<* The Items window's entries (frame allocated) *>
struct TrackerList
{
	TrackerEntry[] entries;
	List{usz} shown;
	float icon_size;
}

<* One tracker button: the game's icon (gray while not found), or the entry's name; a count in its corner. *>
fn void draw_tracker_button(Ui* ui, usz entry_index, TrackerEntry* entry, float icon_size) @local
{
	Vec2 size = { icon_size, icon_size };
	IconTexture* icon = icon_texture(entry.icon_name, entry.icon_gray);
	Response response;
	Rect rect;
	if (icon)
	{
		response = ui.allocate_exact_size(size, sense::click(), &rect);
		Color32 tint = entry.level == 0 ? color32::from_white_alpha(140) : color32::from_rgb(255, 255, 255);
		ui.painter.image(icon.texture.id, rect, { { 0, 0 }, { 1, 1 } }, tint);
		if (response.hovered()) ui.painter.rect_stroke(rect, corner_radius::same(4), stroke::new(1.0f, heading_color()));
	}
	else
	{
		// no icon file (the game wasn't scanned in the randomizer): the name in a box, filled once found
		String label = entry.label.str_view();
		// the theme's colours: its selection colour once found, its resting button colour before
		Color32 fill = entry.level > 0 ? ui.visuals().selection.bg_fill : ui.visuals().widgets.inactive.bg_fill;
		response = ui.add(&&button::new(label[:math::min(label.len, (sz)3)]).fill(fill).min_size(size));
		rect = response.rect;
	}
	if (response.clicked()) overlay_library::goggles_overlay_send(overlay_library::MESSAGE_TRACKER_STEP_UP, entry_index, false);
	if (response.secondary_clicked()) overlay_library::goggles_overlay_send(overlay_library::MESSAGE_TRACKER_STEP_BACK, entry_index, false);
	@pool()
	{
		String tooltip = entry.dungeon_name.len() > 0
			? string::tformat("%s, %s: %s\n(left-click: one up, right-click: one back)", entry.dungeon_name.str_view(), entry.label.str_view(), entry.state_text.str_view())
			: string::tformat("%s: %s\n(left-click: one up, right-click: one back)", entry.label.str_view(), entry.state_text.str_view());
		response.on_hover_text(tooltip);
		if (entry.corner_count > 0)
		{
			String count_text = string::tformat("%d", entry.corner_count);
			FontId font = font_id::proportional(BODY_TEXT_POINTS * 0.8f);
			Galley* galley = ui.painter.layout_no_wrap(count_text, font, color32::from_rgb(255, 255, 255));
			Vec2 text_size = galley.size();
			Rect badge = rect::from_min_max({ rect.max.x - text_size.x - 6.0f, rect.max.y - text_size.y }, rect.max);
			ui.painter.rect_filled(badge, corner_radius::same(4), color32::from_black_alpha(180));
			ui.painter.galley({ badge.min.x + 3.0f, badge.min.y }, galley, color32::from_rgb(255, 255, 255));
		}
	};
}

<* The entries of one tracker section in even columns: as many icon-wide columns as the window has room for (they
   follow the window's width as it is resized). `id_salt` keeps each section's measured sizes apart. *>
fn void draw_tracker_button_grid(Ui* ui, TrackerList* list, String id_salt) @local
{
	Track[1] columns = { track::auto_fill(track::px(list.icon_size)) };
	css_grid::new().id_salt(id_salt).columns(&columns).gap2(ui.spacing().item_spacing).show(ui, fn (GridUi* grid, void* user) {
		TrackerList* list = user;
		foreach (entry_index : list.shown)
		{
			TrackerCell cell = { list, entry_index };
			grid.add_ui(grid_item::new(), fn (Ui* cell_ui, void* user) {
				TrackerCell* cell = user;
				draw_tracker_button(cell_ui, cell.entry_index, &cell.list.entries[cell.entry_index], cell.list.icon_size);
			}, &cell);
		}
	}, list);
}

struct TrackerCell @local
{
	TrackerList* list;
	usz entry_index;
}

<* The entries of one dungeon's row (in the Maps, Compasses and Keys table), wrapped onto as many lines as it needs. *>
fn void draw_wrapped_tracker_buttons(Ui* ui, TrackerList* list) @local
{
	ui.horizontal_wrapped(fn (Ui* row, void* user) {
		TrackerList* list = user;
		foreach (entry_index : list.shown) draw_tracker_button(row, entry_index, &list.entries[entry_index], list.icon_size);
	}, list);
}

struct DungeonRows
{
	TrackerEntry[] entries;
	List{int} ranks;
	float icon_size;
}

<* Maps, compasses and keys: one row per dungeon, in the game's order (its name, then its map, compass, keys and boss
   key). *>
fn void draw_dungeon_items(Ui* ui, TrackerEntry[] entries, float icon_size) @local
{
	DungeonRows rows = { .entries = entries, .icon_size = icon_size };
	rows.ranks.init(tmem);
	foreach (&entry : entries)
	{
		if (entry.group != TRACKER_DUNGEON_ITEMS || entry.dungeon_rank < 0) continue;
		if (!rows.ranks.contains(entry.dungeon_rank)) rows.ranks.push(entry.dungeon_rank);
	}
	quicksort(rows.ranks.array_view());
	grid::new("dungeon_items").num_columns(2).striped(true).show(ui, fn (Ui* grid_ui, void* user) {
		DungeonRows* rows = user;
		foreach (rank : rows.ranks)
		{
			TrackerList dungeon = { .entries = rows.entries, .icon_size = rows.icon_size };
			dungeon.shown.init(tmem);
			String dungeon_name;
			// maps and compasses come after the keys in the tracker's list: shown first, as in the window
			for (int pass = 0; pass < 2; pass++)
			{
				foreach (usz entry_index, &entry : rows.entries)
				{
					if (entry.group != TRACKER_DUNGEON_ITEMS || entry.dungeon_rank != rank) continue;
					String label = entry.label.str_view();
					bool is_map_or_compass = entry.corner_count < 0 && entry.max == 1 && (label == "Map" || label == "Compass");
					if ((pass == 0) != is_map_or_compass) continue;
					dungeon.shown.push(entry_index);
					dungeon_name = entry.dungeon_name.str_view();
				}
			}
			grid_ui.colored_label(heading_color(), dungeon_name);
			draw_wrapped_tracker_buttons(grid_ui, &dungeon);
			grid_ui.end_row();
		}
	}, &rows);
}

struct ItemSection
{
	CInt group;
	String title;
	TrackerEntry[] entries;
	float icon_size;
}

fn void draw_items_contents(Ui* ui, void* user) @local
{
	usz entry_count = overlay_library::goggles_overlay_tracker_entry_count();
	TrackerEntry[] entries = alloc::new_array(tmem, TrackerEntry, (sz)entry_count);
	foreach (usz entry_index, &entry : entries) overlay_library::goggles_overlay_tracker_entry(entry_index, entry);
	ItemSection[*] sections = {
		{ TRACKER_EQUIPMENT, "Items", entries, frame_settings.icon_size },
		{ TRACKER_TRADE, "Trade Items", entries, frame_settings.icon_size },
		{ TRACKER_SONGS, "Songs", entries, frame_settings.icon_size },
		{ TRACKER_STONES_AND_MEDALLIONS, "Spiritual Stones and Medallions", entries, frame_settings.icon_size },
		{ TRACKER_DUNGEON_ITEMS, "Maps, Compasses and Keys", entries, frame_settings.icon_size },
	};
	scroll_area::vertical().auto_shrink(false, false).show(ui, fn (Ui* scrolled, void* user) {
		ItemSection[] sections = ((ItemSection*)user)[:5];
		scrolled.add_enabled_ui(overlay_library::goggles_overlay_has_checklist(), fn (Ui* enabled, void* user) {
			ItemSection[] sections = ((ItemSection*)user)[:5];
			foreach (&section : sections)
			{
				collapsing_header::new(section.title).default_open(true).show(enabled, fn (Ui* body, void* user) {
					ItemSection* section = user;
					if (section.group == TRACKER_DUNGEON_ITEMS)
					{
						draw_dungeon_items(body, section.entries, section.icon_size);
						return;
					}
					TrackerList list = { .entries = section.entries, .icon_size = section.icon_size };
					list.shown.init(tmem);
					foreach (usz entry_index, &entry : section.entries) if (entry.group == section.group) list.shown.push(entry_index);
					draw_tracker_button_grid(body, &list, section.title);
				}, section);
			}
		}, sections.ptr);
	}, &sections);
}

<* The Items tab's contents. *>
fn void draw_items_tab(Ui* ui) @private => draw_items_contents(ui, null);
<* The Notes tab: the seed's notes, typed in a box that fills the tab (saved with the seed's checklist.toml).
   Only for a seed with a checklist, as the other trackers. *>
fn void draw_notes_tab(Ui* ui) @private
{
	// the model's notes, unless they are being typed in now (then the box keeps what is typed)
	if (!notes_box_active)
	{
		notes_being_typed.clear();
		notes_being_typed.append(overlay_library::goggles_overlay_notes().str_view());
	}
	bool shows_hint = notes_being_typed.len() == 0 && !notes_box_active;
	float hint_height = shows_hint ? ui.text_style_height(BODY) + ui.spacing_mut().item_spacing.y : 0.0f;
	float rows_height = math::max(ui.text_style_height(BODY) * 3.0f, ui.available_height() - hint_height);
	sz rows = (sz)math::max(3.0f, rows_height / ui.text_style_height(BODY));
	TextEditOutput output = text_edit::multiline(&notes_being_typed).desired_width(ui.available_width()).desired_rows(rows).show(ui);
	if (output.response.changed())
	{
		@pool()
		{
			overlay_library::goggles_overlay_set_notes(notes_being_typed.str_view().zstr_tcopy());
		};
	}
	notes_box_active = output.response.has_focus();
	if (shows_hint) ui.colored_label(muted_color(), "Hints, barren areas, Rainbow Bridge requirements...");
}

<* A log line's colour by its kind. *>
fn Color32 archipelago_line_color(CInt kind) @local
{
	switch (kind)
	{
		case LOG_ERROR: return error_color();
		case LOG_CLIENT:
		case LOG_ITEM_OTHER: return muted_color();
		case LOG_SERVER: return server_color();
		case LOG_ITEM_SENT: return other_player_color();
		case LOG_ITEM_RECEIVED: return heading_color();
		case LOG_ITEM_OWN: return done_color();
		case LOG_HINT: return hint_color();
		default: return text_color();
	}
}

<* Does the Archipelago window show lines of `kind` now (its switches)? Errors always show. *>
fn bool archipelago_shows_kind(CInt kind) @local
{
	switch (kind)
	{
		case LOG_ITEM_SENT:
		case LOG_ITEM_RECEIVED:
		case LOG_ITEM_OWN:
		case LOG_HINT: return archipelago_shows_items;
		case LOG_ITEM_OTHER: return archipelago_shows_items && archipelago_shows_other_players_items;
		case LOG_CHAT: return archipelago_shows_chat;
		case LOG_SERVER:
		case LOG_CLIENT:
		case LOG_INFO: return archipelago_shows_server;
		default: return true;
	}
}

<* Whether the room's log has lines (the Archipelago tab shows only then); without, it forgets the newest one. *>
fn bool archipelago_has_lines() @private
{
	if (overlay_library::goggles_overlay_archipelago_line_count() > 0) return true;
	free_owned_text(&archipelago_newest_line_shown);
	return false;
}

<* The Archipelago tab: the multiworld room's log (what was found and sent, chat), shown with the Checks and Items
   tabs while the seed has one. Joining the room from the game is on the bar (draw_archipelago_connection). *>
fn void draw_archipelago_tab(Ui* ui) @private
{
	usz line_count = overlay_library::goggles_overlay_archipelago_line_count();
	ui.horizontal_wrapped(fn (Ui* row, void* user) {
		labeled_switch(row, &archipelago_shows_items, "Items",
			help: "Items you found and were sent (gold: yours from others, blue: yours for others), and hints.");
		labeled_switch(row, &archipelago_shows_other_players_items, "Others' items", archipelago_shows_items,
			"Items other players found for each other.");
		labeled_switch(row, &archipelago_shows_chat, "Chat");
		labeled_switch(row, &archipelago_shows_server, "Server",
			help: "Players joining and leaving, the connection, and what the randomizer did. Errors always show.");
	});
	// new lines scroll to the newest one, unless the player scrolled up to read older ones (egui's stick to
	// the bottom)
	String newest_line = overlay_library::goggles_overlay_archipelago_line(line_count - 1).str_view();
	if (newest_line != archipelago_newest_line_shown)
	{
		free_owned_text(&archipelago_newest_line_shown);
		archipelago_newest_line_shown = newest_line.copy(mem);
	}
	frame::group(&ui.style).show(ui, fn (Ui* framed, void* user) {
		scroll_area::vertical().auto_shrink(false, false).stick_to_bottom(true).id_salt("archipelago_lines").show(framed, fn (Ui* lines, void* user) {
			usz line_count = overlay_library::goggles_overlay_archipelago_line_count();
			for (usz line_index = 0; line_index < line_count; line_index++)
			{
				CInt kind = overlay_library::goggles_overlay_archipelago_line_kind(line_index);
				if (!archipelago_shows_kind(kind)) continue;
				wrapped_text(lines, overlay_library::goggles_overlay_archipelago_line(line_index).str_view(), archipelago_line_color(kind));
			}
		});
	});
}

fn void draw_settings_window(Context* ctx) @local
{
	window::new("Overlay Settings")
		.open(&settings_window_open)
		.default_pos(in_game_window(window_points_width * 0.5f, window_points_height * 0.3f))
		.pivot(emath::CENTER_TOP)
		// resizable: the controls column takes the width the window gives it, and the form scrolls when the window
		// is shorter than it (egui keeps the size the player chose with the window layout)
		.resizable(true)
		.vscroll(true)
		.default_width(BODY_TEXT_POINTS * 30.0f)
		// tall enough for the whole form when it first opens (it scrolls only when made shorter)
		// taller under Longshot, for the radial menu's keys and buttons
		.default_height(BODY_TEXT_POINTS * (radial_menu_available() ? 27.0f : 21.0f))
		.min_width(BODY_TEXT_POINTS * 20.0f)
		.min_height(BODY_TEXT_POINTS * 6.0f)
		.show(ctx, fn (Ui* ui, void* user) {
			// a two-column form: the names on the left, their controls lined up on the right
			Track[2] columns = { track::auto(), track::fr(1) };
			css_grid::new().id_salt("settings_form").columns(&columns).gap2({ 14.0f, 8.0f }).align_items(CENTER)
				.show(ui, &draw_settings_form);
			ui.add_space(4.0f);
			// the on/off settings two by two, to keep the window short: name, switch, name, switch, each kind lined up
			// in its column; the switch columns share the width the window gives, so the second pair starts mid-way
			Track[4] switch_columns = { track::auto(), track::fr(1), track::auto(), track::fr(1) };
			css_grid::new().id_salt("settings_switches").columns(&switch_columns).gap2({ 14.0f, 8.0f }).align_items(CENTER)
				.show(ui, &draw_settings_switches);
			// the radial menu's keys and controller combo (Longshot only), always in sight there (greyed out while the
			// menu is off, so the player sees where they are before turning it on)
			if (radial_menu_available())
			{
				ui.add_space(6.0f);
				ui.colored_label(heading_color(), "Equipment radial menu: key and buttons");
				if (!frame_settings.radial_menu_enabled)
				{
					ui.colored_label(muted_color(), "Turn on Equipment radial menu above to use these.");
				}
				ui.add_enabled_ui(frame_settings.radial_menu_enabled, fn (Ui* bindings, void* user) {
					Track[2] binding_columns = { track::auto(), track::fr(1) };
					css_grid::new().id_salt("settings_radial_bindings").columns(&binding_columns).gap2({ 14.0f, 8.0f }).align_items(CENTER)
						.show(bindings, &draw_radial_menu_bindings);
				});
			}
			// Debug builds only, under Longshot (the companion mod does it): tools for testing
			if (OVERLAY_DEBUG_BUILD && radial_menu_available()) draw_developer_tools(ui);
			ui.add_space(4.0f);
			ui.colored_label(muted_color(), "Saved in overlay_settings.toml in the randomizer's folder.");
		});
}

<* A Debug / Safe build of the overlay (`overlay-debug`), never released: the Settings window shows its Developer tools. *>
const bool OVERLAY_DEBUG_BUILD @local = env::COMPILER_SAFE_MODE && env::COMPILER_OPT_LEVEL == O0;

<* What became of the last Reset area press (equip_bridge::EquipRequestOutcome's number; -1: not pressed yet). *>
CInt last_area_reset_outcome @local = -1;

<*
 The Settings window's Developer tools (Debug builds only): Reset area, which loads the area Link is in again, as
 through its first entrance (Longshot's world.travel, through the companion mod), so what comes back on a reload (a
 pot whose item wasn't taken) can be tested without walking out and back. The game takes one every 8 seconds.
*>
fn void draw_developer_tools(Ui* ui) @local
{
	ui.add_space(6.0f);
	ui.colored_label(heading_color(), "Developer (Debug build only)");
	if (ui.button("Reset area").clicked()) last_area_reset_outcome = overlay_library::goggles_overlay_request_area_reset();
	String status;
	switch (last_area_reset_outcome)
	{
		case 0: status = "Sent: the area loads again once the game can (one every 8 seconds).";
		case 1: status = "Not sent: the companion mod isn't installed (press Install to game in the randomizer).";
		case 2: status = "Not sent: the request couldn't be written into the companion mod's folder.";
		default: status = "Loads the area Link is in again, as through its first entrance.";
	}
	ui.colored_label(muted_color(), status);
}

<* One name in the Settings form's left column. *>
fn Response form_label(GridUi* form, String text) @private => form.add(grid_item::new().justify_self(START), &&label::new(text));

<*
 One on/off setting of the Settings form: its name on the left, a toggle switch lined up with the other controls on the
 right, both with `help` when hovered ("" for none). True when it was flipped.
*>
fn bool form_switch(GridUi* form, bool* value, String text, String help = "") @local
{
	Response name = form_label(form, text);
	Response switch_response = form.add(grid_item::new().justify_self(START), &&egui::toggle(value));
	if (help.len > 0)
	{
		name.on_hover_text(help);
		switch_response.on_hover_text(help);
	}
	return switch_response.changed();
}

fn void draw_settings_form(GridUi* form, void* user) @local
{
	form_label(form, "Theme").on_hover_text("The overlay's look. Each is a file in the themes folder next to goggles_overlay.dll, "
		"which you can edit while the game runs.");
	form.add_ui(grid_item::new(), fn (Ui* cell, void* user) {
		if (theme_combo(cell, &frame_settings.theme_index)) frame_settings_changed = true;
	});
	form_label(form, "Checks, Items, Notes and Map key");
	form.add_ui(grid_item::new(), fn (Ui* cell, void* user) {
		if (hotkey_combo(cell, "trackers_key", &frame_settings.hotkey_index, frame_settings.menu_hotkey_index)) frame_settings_changed = true;
	});
	form_label(form, "Bar and Settings key");
	form.add_ui(grid_item::new(), fn (Ui* cell, void* user) {
		if (hotkey_combo(cell, "menu_key", &frame_settings.menu_hotkey_index, frame_settings.hotkey_index)) frame_settings_changed = true;
	});
	form_label(form, "Icon size").on_hover_text("The Items window's icons.");
	form.add_ui(grid_item::new(), fn (Ui* cell, void* user) {
		if (cell.add(&&slider::new(&frame_settings.icon_size, 16.0f, 96.0f).fixed_decimals(0).suffix(" px").fill_width())
			.on_hover_text("The Items window's icons.").changed())
		{
			frame_settings_changed = true;
		}
	});
	form_label(form, "Map icon size").on_hover_text("The Map window's check icons: 1x fits the map, larger reads more easily over the game.");
	form.add_ui(grid_item::new(), fn (Ui* cell, void* user) {
		if (cell.add(&&slider::new(&frame_settings.map_icon_scale, 1.0f, 6.0f).fixed_decimals(1).suffix("x").fill_width())
			.on_hover_text("The Map window's check icons: 1x fits the map, larger reads more easily over the game.").changed())
		{
			frame_settings_changed = true;
		}
	});
	form_label(form, "Window opacity").on_hover_text("How solid the windows' backgrounds are: lower lets more of the game show through.");
	form.add_ui(grid_item::new(), fn (Ui* cell, void* user) {
		float opacity_percent = frame_settings.window_opacity * 100.0f;
		if (cell.add(&&slider::new(&opacity_percent, 20.0f, 100.0f).fixed_decimals(0).suffix("%").fill_width())
			.on_hover_text("How solid the windows' backgrounds are: lower lets more of the game show through.").changed())
		{
			frame_settings.window_opacity = opacity_percent / 100.0f;
			frame_settings_changed = true;
		}
	});
}

<* The Settings window's on/off settings, filling the switch grid two to a row. *>
fn void draw_settings_switches(GridUi* form, void* user) @local
{
	Settings* settings = &frame_settings;
	if (form_switch(form, &settings.show_checks_window, "Checks window")) frame_settings_changed = true;
	if (form_switch(form, &settings.show_items_window, "Items window")) frame_settings_changed = true;
	if (form_switch(form, &settings.show_notes_window, "Notes window")) frame_settings_changed = true;
	if (form_switch(form, &settings.show_map_window, "Map window",
		"The game's maps with an icon on each check for its original item, and a checkmark once it's done.\n"
		"Not every check has a spot yet. Shows and hides with Checks, Items and Notes (their key, and when the game starts)."))
	{
		frame_settings_changed = true;
	}
	if (form_switch(form, &settings.visible_at_start, "Show at game start", "Checks, Items, Notes and Map show when the game starts."))
	{
		frame_settings_changed = true;
	}
	if (form_switch(form, &settings.hide_window_headers, "Hide window headers",
		"The Checks, Items, Notes and Map windows lose the strip with their name at the top, so only what they show "
		"covers the game. Windows tabbed together keep theirs, to switch between them."))
	{
		frame_settings_changed = true;
	}
	bool own_windows_supported = overlay_platform::supports_own_windows();
	String own_windows_help = own_windows_supported
		? "A window dragged past the game window's edge becomes a window of its own on the desktop."
		: "Not on this system yet: the windows stay inside the game window.";
	form_label(form, "Windows can leave the game").on_hover_text(own_windows_help);
	form.add_ui(grid_item::new().justify_self(START), fn (Ui* cell, void* user) {
		String help = *(String*)user;
		if (cell.add_enabled(overlay_platform::supports_own_windows(), &&egui::toggle(&frame_settings.windows_leave_game))
			.on_hover_text(help).on_disabled_hover_text(help).changed())
		{
			frame_settings_changed = true;
		}
	}, &own_windows_help);
	if (form_switch(form, &settings.lock_windows, "Lock windows",
		"The Checks, Items, Notes and Map windows stay where they are: a click can't pull one out, dock it or move it "
		"by accident. They can still be resized. Turn it off to move, dock or undock them."))
	{
		frame_settings_changed = true;
	}
	// Longshot only (equipping goes through its ModAPI): elsewhere the switch isn't there
	if (radial_menu_available() && form_switch(form, &settings.radial_menu_enabled, "Equipment radial menu",
		"Experimental. Hold a button combo (or press a key) to open a ring with Equipment and Items, each holding what "
		"Link has and can use at his age, and choose one to equip it (choose what he wears again to take it off). An "
		"item joins the ring once your save has it. Needs the radial menu's Longshot mod, which Install to game adds. "
		"Its key and buttons are below, under \"Equipment radial menu: key and buttons\"."))
	{
		frame_settings_changed = true;
	}
}

// ------------------------------------------------------------------------------------------------- windows of their own

<* the time of the game window's frame (the passes of the windows of their own share it) *>
double frame_time @private;
<* the game window's wheel notches this frame: a window of its own's pass sets its own and gives these back *>
float root_wheel_notches_saved @local;
<* The texture changes of the passes of windows not made yet: they go up with the game window's frame (frame
   allocated, emptied as each frame starts). *>
TexturesDelta textures_for_game_window @local;

<* May tracker windows leave the game window this frame (the setting, where the system can make windows)? *>
fn bool own_windows_wanted() @local => frame_settings.windows_leave_game && overlay_platform::supports_own_windows();

<*
 egui's immediate viewport renderer: a tracker window shown in a desktop window of its own (egui_dock's
 `windows_leave_bounds`). Places the window where egui wants it (desktop points: pixels / ui_scale, as in the game
 window), runs the viewport's pass with that window's input, nested in the game window's pass, and hands the
 meshes to the layer, which draws and presents them in that window.
*>
fn void render_own_window(Context* ctx, ImmediateViewport* viewport, void* user) @local
{
	ulong id = (ulong)viewport.ids.this;
	ViewportBuilder* builder = &viewport.builder;
	Pos2 position = builder.has_position ? builder.position : { 0.0f, 0.0f };
	Vec2 size = builder.has_inner_size ? builder.inner_size : { 320.0f, 240.0f };
	int x = (int)math::round(position.x * ui_scale);
	int y = (int)math::round(position.y * ui_scale);
	int width = (int)math::max(math::round(size.x * ui_scale), 1.0f);
	int height = (int)math::max(math::round(size.y * ui_scale), 1.0f);
	String title = builder.has_title ? builder.title : "Goggles of Truth";
	// The window is made on a thread of its own and is there from a later frame on (null until then). Its pass runs
	// anyway (egui wants it to); what it draws is then lost and its texture changes go up with the game window's.
	void* window = overlay_platform::place_own_window(id, x, y, width, height, title);
	// where it really is (the system may have kept it elsewhere)
	if (window) (void)overlay_platform::own_window_client_rect(id, &x, &y, &width, &height);

	RawInput raw;
	raw.init(tmem);
	raw.viewport_id = viewport.ids.this;
	Vec2 size_points = { width / ui_scale, height / ui_scale };
	raw.screen_rect = rect::from_min_size({ 0.0f, 0.0f }, size_points);
	// where it is, unless the system keeps that to itself (Wayland: egui_dock then only knows its size, from screen_rect)
	if (!overlay_platform::own_windows_placed_by_system())
	{
		raw.viewport.has_inner_rect = true;
		raw.viewport.inner_rect = rect::from_min_size({ x / ui_scale, y / ui_scale }, size_points);
		raw.viewport.has_outer_rect = true;
		raw.viewport.outer_rect = raw.viewport.inner_rect;
	}
	raw.viewport.focused = overlay_platform::own_window_focused(id);
	raw.focused = raw.viewport.focused;
	raw.pixels_per_point = 1.0f;
	raw.max_texture_side = egui_painter::MAX_TEXTURE_SIDE;
	raw.time = frame_time;
	if (overlay_platform::take_own_window_close_request(id))
	{
		ViewportEvent[] close = alloc::new_array(tmem, ViewportEvent, 1);
		close[0] = CLOSE;
		raw.viewport.events = close;
	}
	List{InputEvent} events;
	events.init(tmem);
	overlay_platform::take_own_window_events(id, &events);
	// the map in this window zooms with this window's wheel; the game window's notches come back after
	add_input_events(&raw, &events, (float)x, (float)y);
	defer wheel_notches_this_frame = root_wheel_notches_saved;

	FullOutput output = ctx.run_ui(&raw, viewport.viewport_ui_cb, viewport.user, tmem);
	// the pointer egui wants over it (a resize arrow over an edge: the grips there resize it)
	overlay_platform::set_own_window_cursor(id, output.platform_output.cursor_icon);
	if (!window)
	{
		textures_for_game_window.append(&output.textures_delta);
		return;
	}
	ClippedPrimitiveList primitives = ctx.tessellate(output.shapes.array_view(), 1.0f);
	// the window's own background: where egui paints nothing (the frame's rounded corners)
	Color32 fill = ctx.style.visuals.window_fill;
	float[4] clear_color = { fill.r / 255.0f, fill.g / 255.0f, fill.b / 255.0f, fill.a / 255.0f };
	vulkan_layer::paint_own_window(id, window, width, height, ui_scale, clear_color, &output.textures_delta, primitives.array_view());
}

<*
 Where the system places the windows of their own (own_windows_placed_by_system: Wayland), egui_dock asks it to move
 one (START_DRAG) or resize it from an edge (BEGIN_RESIZE). The commands of every viewport come out of the game
 window's pass, the outermost one.
*>
fn void hand_window_moves_to_system(FullOutput* output) @local
{
	if (!overlay_platform::own_windows_placed_by_system() || !output.viewport_outputs.is_initialized()) return;
	output.viewport_outputs.@each(; ViewportId id, ViewportOutput viewport_output)
	{
		// (the game window's own commands: none it can follow)
		if (id != viewport_id::ROOT) foreach (command : viewport_output.commands)
		{
			switch (command.kind)
			{
				case START_DRAG: overlay_platform::start_own_window_move((ulong)id);
				case BEGIN_RESIZE: overlay_platform::start_own_window_resize((ulong)id, command.resize_direction);
				default: break;
			}
		}
	};
}

<* The model's notice (Hardcore's Death Erases the Save), at the top middle of the game for a few seconds. It takes no
   clicks. *>
fn void draw_notice(Context* ctx) @local
{
	String notice = overlay_library::goggles_overlay_notice_text().str_view();
	if (notice.len == 0) return;
	area::new(id::new("goggles_notice"))
		.fixed_pos({ window_points_width * 0.5f, window_points_height * 0.06f })
		.pivot(emath::CENTER_TOP)
		.order(FOREGROUND)
		.interactable(false)
		.show(ctx, fn (Ui* ui, void* user) {
			frame::popup(&ui.style).fill(rgba(14, 20, 16, 0.85f)).show(ui, fn (Ui* framed, void* user) {
				framed.label(*(String*)user);
			}, user);
		}, &notice);
}

<*
 Was a controller used (a button down or a stick tilted) after the mouse last moved? Then the overlay draws no pointer:
 the player plays with the controller, and a mouse arrow resting over the game only gets in the way.
*>
bool controller_used_since_mouse_moved @local;
<* a stick counts as tilted past this (of 1), so a worn stick resting off-center doesn't count *>
const float POINTER_HIDING_STICK_DEAD_ZONE @local = 0.35f;

<* Is a controller being used this frame: a button down, or a stick tilted past the dead zone? *>
fn bool controller_in_use(PadState* pad) @local
{
	if (!pad.connected) return false;
	if (pad.buttons != 0) return true;
	float dead_zone_squared = POINTER_HIDING_STICK_DEAD_ZONE * POINTER_HIDING_STICK_DEAD_ZONE;
	return pad.left_stick_x * pad.left_stick_x + pad.left_stick_y * pad.left_stick_y > dead_zone_squared
		|| pad.right_stick_x * pad.right_stick_x + pad.right_stick_y * pad.right_stick_y > dead_zone_squared;
}

<*
 The overlay's own pointer over the game (the game may hide the system's): an arrow, on top of everything. It shows
 only where the mouse is of use: over an overlay window (or dragging one), and over the radial menu opened with its
 key. Never while a controller is in use (it opened the radial menu, or was used after the mouse last moved).
*>
fn void draw_pointer(Context* ctx) @local
{
	// a controller has the ring open: the stick points, so a mouse arrow over it would only get in the way
	if (radial_menu_held_by_controller()) return;
	// the controller is in use: no arrow until the mouse moves again
	if (controller_used_since_mouse_moved) return;
	// the ring opened with its key is pointed at with the mouse, but during play the game hides the system pointer
	// (Linux, where the overlay otherwise leaves the pointer to the game: the ring showed none until an Alt+Tab,
	// 0.9.2 in-game test on Wayland)
	if (!radial_menu_showing())
	{
		if (!overlay_platform::draws_own_pointer()) return;
		// over the game itself the mouse does nothing for the overlay: no arrow there (it showed all the time while
		// the overlay was up, 0.9.2 in-game test on Windows)
		if (!ctx.wants_pointer_input()) return;
	}
	Pos2? pointer = ctx.input().pointer.latest_pos();
	if (catch pointer) return;
	egui::Painter painter = ctx.debug_painter();
	float size = BODY_TEXT_POINTS * 1.1f;
	Pos2[*] arrow = {
		pointer,
		pointer + (Vec2){ 0.0f, size },
		pointer + (Vec2){ size * 0.28f, size * 0.74f },
		pointer + (Vec2){ size * 0.68f, size * 0.68f },
	};
	painter.convex_polygon(&arrow, color32::from_rgb(255, 255, 255), stroke::new(1.5f, color32::from_rgb(0, 0, 0)));
}

fn void draw_windows(Context* ctx, void* user) @local
{
	ctx.global_style_mut(&apply_window_opacity, &frame_settings.window_opacity);
	map_wants_keyboard = false;
	if (menu_visible) draw_control_bar(ctx);
	if (trackers_visible) overlay_view::show_tracker_dock(ctx, &frame_settings, &frame_settings_changed, &map_wants_keyboard);
	if (menu_visible && settings_window_open) draw_settings_window(ctx);
	draw_radial_menu(ctx, &frame_settings);
	draw_notice(ctx);
	draw_pointer(ctx);
}

// ------------------------------------------------------------------------------------------------- each frame

<*
 Makes egui's context and starts the model the first time, takes the game window's input, and reads the hotkeys.
 True when the overlay shows this frame (then build_frame makes it).
*>
fn bool prepare(void* native_window)
{
	if (!model_start_tried)
	{
		model_start_tried = true;
		start_clock = clock::now();
		area_filter.init(mem);
		notes_being_typed.init(mem);
		archipelago_server.init(mem);
		archipelago_password.init(mem);
		icon_textures.init(mem);
		String folder = overlay_platform::overlay_folder().str_view();
		if (folder.len > 0) layout_file_path = string::format(mem, "%s/overlay_layout_egui.txt", folder);
		model_ready = folder.len > 0 && overlay_library::goggles_overlay_model_start(overlay_platform::overlay_folder());
		if (model_ready)
		{
			Settings settings;
			overlay_library::goggles_overlay_view_begin();
			overlay_library::goggles_overlay_settings(&settings);
			overlay_library::goggles_overlay_view_end();
			trackers_visible = settings.visible_at_start;
		}
	}
	if (!model_ready) return false;
	if (!context_made) make_context();
	overlay_platform::attach_window(native_window);
	overlay_platform::poll_events(native_window);

	Settings settings;
	overlay_library::goggles_overlay_view_begin();
	overlay_library::goggles_overlay_settings(&settings);
	// where Link is, every frame whether the windows show or not: the Map window's arrow, and a shop he walks into has
	// its shelves seen
	overlay_library::goggles_overlay_map_track_player();
	overlay_library::goggles_overlay_view_end();
	String trackers_key = hotkey_name(settings.hotkey_index);
	String menu_key = hotkey_name(settings.menu_hotkey_index);
	bool was_visible = overlay_visible_last_frame;
	if (overlay_platform::hotkey_pressed(TRACKERS, trackers_key, native_window))
	{
		trackers_visible = !trackers_visible;
		@pool()
		{
			log_view_line(string::tformat("%s pressed: Checks, Items, Notes and Map are %s", trackers_key, trackers_visible ? "shown" : "hidden"));
		};
	}
	if (overlay_platform::hotkey_pressed(MENU, menu_key, native_window))
	{
		menu_visible = !menu_visible;
		@pool()
		{
			log_view_line(string::tformat("%s pressed: the bar and Settings are %s", menu_key, menu_visible ? "shown" : "hidden"));
		};
	}
	// the controllers, read once a frame (the radial menu's buttons, and whether a controller is in use, which hides
	// the overlay's pointer): only while something can show, as reading the controllers isn't free
	PadState pad;
	if (trackers_visible || menu_visible || radial_menu_in_use(&settings)) pad = overlay_platform::pad_state(native_window);
	if (controller_in_use(&pad)) controller_used_since_mouse_moved = true;
	// the equipment radial menu (experimental): it shows the overlay while it is open
	bool radial_menu_showing = step_radial_menu_input(&settings, pad, native_window);
	bool visible = trackers_visible || menu_visible || radial_menu_showing;
	// what happened while it was hidden must not count now (keys held then would be pressed now)
	if (visible && !was_visible) overlay_platform::forget_events();
	overlay_visible_last_frame = visible;
	overlay_platform::set_overlay_visible(visible);
	return visible;
}

<*
 The platform's events as egui's, in points: the game window's (`events` null), or a window of the overlay's own,
 whose pointer positions are desktop pixels and whose client area starts at `origin_x`, `origin_y` on the desktop.
*>
fn void add_input_events(RawInput* raw, List{InputEvent}* own_window_events = null, float origin_x = 0.0f, float origin_y = 0.0f) @local
{
	List{InputEvent} events;
	events.init(tmem);
	if (own_window_events)
	{
		foreach (event : *own_window_events) events.push(event);
	}
	else
	{
		overlay_platform::take_events(&events);
	}
	wheel_notches_this_frame = 0.0f;
	// while a controller holds the radial menu, the game window's mouse is out of it: egui would highlight (and name
	// in the middle) the wedge under the resting pointer as well as the stick's, and a click would choose it
	bool mouse_left_out = !own_window_events && radial_menu_held_by_controller();
	foreach (event : events)
	{
		Pos2 position = { (event.x - origin_x) / ui_scale, (event.y - origin_y) / ui_scale };
		if (mouse_left_out && (event.kind == POINTER_MOVED || event.kind == POINTER_BUTTON || event.kind == WHEEL)) continue;
		// the mouse moved: it is in use again, so the overlay's pointer may show
		if (event.kind == POINTER_MOVED) controller_used_since_mouse_moved = false;
		switch (event.kind)
		{
			case POINTER_MOVED: raw.events.push(event::pointer_moved(position));
			case POINTER_BUTTON: raw.events.push(event::pointer_button(position, event.button, event.pressed, event.modifiers));
			case POINTER_GONE: raw.events.push(event::pointer_gone());
			case WHEEL:
				raw.events.push(event::mouse_wheel(LINE, { event.wheel_x, event.wheel_y }, event.modifiers));
				wheel_notches_this_frame += event.wheel_y;
			case KEY:
				raw.events.push(event::key(event.key, event.pressed, event.repeat, event.modifiers));
				raw.modifiers = event.modifiers;
			case TEXT:
				char[4] utf8;
				sz length = conv::char32_to_utf8(event.codepoint, &utf8) ?? 0;
				if (length > 0) raw.events.push(event::text(((String)utf8[:length]).copy(tmem)));
			case FOCUS: raw.events.push(event::window_focused(event.focused));
		}
	}
	if (mouse_left_out) raw.events.push(event::pointer_gone());
}

<*
 Builds this frame's overlay windows for a `width` x `height` picture into `job` (frame allocated: call inside the
 layer's @pool). False when there is nothing to draw.
*>
fn bool build_frame(void* native_window, uint width, uint height, PaintJob* job)
{
	if (!context_made) return false;
	if (textures_forgotten)
	{
		textures_forgotten = false;
		remake_context();
	}
	// the picture may be another size than the window (the game renders at its own resolution): egui works in the
	// window's coordinates (where the mouse is), drawn scaled to the picture
	float window_width;
	float window_height;
	overlay_platform::window_size(native_window, &window_width, &window_height);
	if (window_width <= 0.0f || window_height <= 0.0f)
	{
		window_width = (float)width;
		window_height = (float)height;
	}
	// text grows with the window: 18 px at 1080 lines (14 to 30 px)
	ui_scale = math::clamp(window_height / 1080.0f, 14.0f / 18.0f, 30.0f / 18.0f);
	window_points_width = window_width / ui_scale;
	window_points_height = window_height / ui_scale;
	double now = (double)start_clock.to_now() / 1_000_000_000.0;

	frame_time = now;

	RawInput raw;
	raw.init(tmem);
	raw.viewport_id = viewport_id::ROOT;
	raw.screen_rect = rect::from_min_size({ 0, 0 }, { window_points_width, window_points_height });
	// where the game window is on the desktop: windows of their own are placed and moved from it
	int origin_x;
	int origin_y;
	if (overlay_platform::window_client_origin(native_window, &origin_x, &origin_y))
	{
		raw.viewport.has_inner_rect = true;
		raw.viewport.inner_rect = raw.screen_rect.translate({ origin_x / ui_scale, origin_y / ui_scale });
		raw.viewport.has_outer_rect = true;
		raw.viewport.outer_rect = raw.viewport.inner_rect;
	}
	raw.pixels_per_point = 1.0f;
	raw.max_texture_side = egui_painter::MAX_TEXTURE_SIDE;
	raw.time = now;
	raw.focused = true;
	raw.viewport.focused = true;
	add_input_events(&raw);
	float root_wheel_notches = wheel_notches_this_frame;

	overlay_library::goggles_overlay_view_begin();
	overlay_library::goggles_overlay_settings(&frame_settings);
	frame_settings_changed = false;
	update_overlay_theme(frame_settings.theme_index);
	// windows of their own: egui shows a viewport through render_own_window, else inside the game window
	bool own_windows = own_windows_wanted();
	egui_context.set_embed_viewports(!own_windows);
	egui_context.set_immediate_viewport_renderer(own_windows ? &render_own_window : null);
	root_wheel_notches_saved = root_wheel_notches;
	textures_for_game_window = {};
	FullOutput output = egui_context.run(&raw, &draw_windows, null, tmem);
	hand_window_moves_to_system(&output);
	if (frame_settings_changed) overlay_library::goggles_overlay_set_settings(&frame_settings);
	overlay_library::goggles_overlay_view_end();

	// what egui wants, for the input thread (the game doesn't get it)
	overlay_platform::set_wants(egui_context.wants_pointer_input(), egui_context.egui_wants_keyboard_input() || map_wants_keyboard);
	save_layout_now_and_then(now);
	save_dock_layout_now_and_then(now);

	ClippedPrimitiveList primitives = egui_context.tessellate(output.shapes.array_view(), 1.0f);
	// the changes of the passes of windows not made yet came first
	textures_for_game_window.append(&output.textures_delta);
	job.textures_delta = alloc::new(tmem, TexturesDelta);
	*job.textures_delta = textures_for_game_window;
	textures_for_game_window = {};
	job.primitives = primitives.array_view();
	job.pixels_per_point = ui_scale * (float)width / window_width;
	return true;
}
