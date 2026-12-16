// The Cosmetics section of the window's QOL & Cosmetics tab (src/ui/pages/cosmetics.xml): how things look in the game,
// never where items are. Zig: src/ui/CosmeticsTab.zig.
//
// Model, update, view (AGENTS.md's ELM pattern):
// - Model: `cosmetics` (settings/cosmetics.c3: each color option's chosen color, or the game's own). Loaded from
//   user_settings.toml's [cosmetics] table and saved back there (App.save writes it with the other window options),
//   so the colors carry over from seed to seed. Generate and Rebuild Seed give it to the generator.
// - Update: `update` takes a CosmeticsMessage (a picker's color changed, a Randomize or Default button, Randomize
//   All, Reset All, the window's timer), changes the model and shows it. The model's part is pure
//   (`update_colors`, `SaveTimer`), so the tests run it without a window. A picker sends a change on every move of a
//   drag, so the file is saved once the colors have stayed still for half a second (the timer), not on every move.
// - View: `show_all` / `show_color_option` write the model into each color's widgets (widgets.xml): the picker's
//   swatch, and for a CosmeticColorOption row the color's code ("(game color)" when it is the game's own). A
//   CosmeticColorSwatch (several in a CosmeticColorRow) has only its swatch; its row's buttons randomize or reset
//   every color of the row.
// - The tunics' Blend Mode box (Multiply, Overlay, Hue: cosmetics::TunicBlendMode) is kept in the same [cosmetics]
//   table. Reset All leaves it (it isn't a color).
// - Tunic previews (TunicPreviewPopup: the texture a tunic color changes, with the chosen colors and Blend Mode).
//   Resting the cursor on a tunic's swatch for 0.4 s (PREVIEW_DELAY_TICKS) opens it under the swatch, in place of
//   the swatch's tooltip; leaving the swatch closes it. Clicking the swatch opens its color picker: the preview moves
//   beside the picker (`live_preview_option`) and is shown again on every change of the color, until the picker
//   closes. The window's timer follows the hover and the picker.
// - Randomize uses the window's own random source (the system's entropy), never the seed's: the seed's items can't
//   depend on a color, and what the swatch shows is what the seed gets.
// - The "New Navi and tunic colors for every seed" switch (`new_navi_and_tunic_colors_each_seed`, kept in
//   user_settings.toml's [app] table): Generate calls `colors_for_new_seed` first, which rolls new Navi and tunic
//   colors from the same window source and shows them, so the swatches show the newest seed's colors. Rebuild Seed
//   doesn't roll: it is how a seed gets the colors shown. Choosing a built-in preset turns the switch on
//   (settings::Preset.new_navi_and_tunic_colors_each_seed).
module goggles::ui::cosmetics_tab;
import raven, goggles::ui::app, goggles::ui::tunic_preview_popup;
import goggles::settings::cosmetics, goggles::generator::tunic_preview, goggles::core::rng;
import std::math;

<* What can happen on the tab. Zig: CosmeticsTab.Message (a tagged union; the payload fields follow `kind`). *>
enum CosmeticsMessageKind : char
{
	<* the window's timer (every 0.1 s): saves changed colors once they have stayed still *>
	TIMER_TICKED,
	<* the player chose a color in an option's picker (`key`, `color`) *>
	COLOR_PICKED,
	<* an option's Randomize button (`key`) *>
	RANDOMIZE_REQUESTED,
	<* an option's Default button: back to the game's own color (`key`) *>
	GAME_COLOR_REQUESTED,
	<* a row's Randomize button (`row_index`: the COLOR_ROW_SPECS index of the row) *>
	RANDOMIZE_ROW_REQUESTED,
	<* a row's Default button (`row_index`) *>
	GAME_COLORS_OF_ROW_REQUESTED,
	RANDOMIZE_ALL_REQUESTED,
	<* Reset All (the tunic blend mode stays: it isn't a color) *>
	RESET_ALL_REQUESTED,
	<* the tunics' Blend Mode box chose a mode (`blend_mode`) *>
	TUNIC_BLEND_MODE_CHOSEN,
	<* the "New Navi and tunic colors for every seed" switch was turned on or off (`on`) *>
	NEW_COLORS_EACH_SEED_SWITCHED,
}

struct CosmeticsMessage
{
	CosmeticsMessageKind kind;
	ColorOptionKey key;
	Rgb color;
	usz row_index;
	TunicBlendMode blend_mode;
	bool on;
}

<* The action names of cosmetics.xml (each option's two buttons add ".<ColorOptionKey>"). *>
const String RANDOMIZE_ACTION_PREFIX = "cosmetic.randomize.";
const String GAME_COLOR_ACTION_PREFIX = "cosmetic.default.";
<* The action names of a CosmeticColorRow's two buttons (they add ".<row id>"). *>
const String RANDOMIZE_ROW_ACTION_PREFIX = "cosmetic.randomize_row.";
const String GAME_COLORS_OF_ROW_ACTION_PREFIX = "cosmetic.default_row.";
const ZString RANDOMIZE_ALL_ACTION = "cosmetic.randomize_all";
const ZString RESET_ALL_ACTION = "cosmetic.reset_all";
const ZString TUNIC_BLEND_MODE_ACTION = "cosmetic.tunic_blend_mode";
const ZString NEW_COLORS_EACH_SEED_ACTION = "cosmetic.new_colors_each_seed";

<* Timer ticks (0.1 s each) the colors must stay still before user_settings.toml is written. *>
const uint SAVE_DELAY_TICKS = 5;
<*
 Timer ticks the cursor must rest on a tunic swatch before its preview opens (0.4 s: about a tooltip's delay, so it
 feels quick yet doesn't open while the cursor only passes over the swatches).
*>
const uint PREVIEW_DELAY_TICKS = 4;

<* One option's widgets: its CosmeticColorOption row, or its CosmeticColorSwatch (no code label). *>
struct ColorOptionRow
{
	ColorPicker picker;
	<* INVALID_ID for a swatch in a row (Zig: null) *>
	Label code_label;
}

<*
 The model's save timer: the colors changed and user_settings.toml wasn't written yet (`colors_unsaved`), and the
 timer ticks since the change (`quiet_ticks`). Zig: the tab's colors_unsaved / quiet_ticks fields.
*>
struct SaveTimer
{
	bool colors_unsaved;
	uint quiet_ticks;
}

<* The colors changed: wait for them to stay still again. Zig: markColorsChanged. *>
fn void SaveTimer.mark_changed(&self)
{
	self.colors_unsaved = true;
	self.quiet_ticks = 0;
}

<* One timer tick: true when the colors are to be saved now (they have stayed still for SAVE_DELAY_TICKS). *>
fn bool SaveTimer.tick(&self)
{
	if (!self.colors_unsaved) return false;
	self.quiet_ticks += 1;
	if (self.quiet_ticks < SAVE_DELAY_TICKS) return false;
	self.colors_unsaved = false;
	return true;
}

struct CosmeticsTab
{
	// widgets (cosmetics.xml), index for index with cosmetics::COLOR_OPTION_SPECS
	ColorOptionRow[cosmetics::COLOR_OPTION_COUNT] rows;
	<* the tunics' Blend Mode box: its items are TUNIC_BLEND_MODE_LABELS, index for index with TunicBlendMode *>
	ComboBox tunic_blend_mode_box;
	<* the "New Navi and tunic colors for every seed" switch *>
	Checkbox new_colors_each_seed_switch;
	<* the tunic preview under a hovered tunic swatch *>
	TunicPreviewPopup preview_popup;
	<* the QOL & Cosmetics tab's page: the preview's textures load as soon as that tab is open *>
	Widget cosmetics_page;

	// the model
	<*
	 The colors every new seed (and every Rebuild Seed) gets, and user_settings.toml's [cosmetics]: the window reads
	 this field (Zig `cosmetics: Cosmetics = .{}`, so it starts as cosmetics::GAME_DEFAULTS).
	*>
	Cosmetics cosmetics;
	<* every Generate rolls new Navi and tunic colors first (`colors_for_new_seed`); user_settings.toml's [app] *>
	bool new_navi_and_tunic_colors_each_seed;
	SaveTimer save_timer;
	<* the tunic option whose swatch the cursor is on (`has_hovered_tunic_option`), and for how many timer ticks *>
	bool has_hovered_tunic_option;
	ColorOptionKey hovered_tunic_option;
	uint hover_ticks;
	<* the tunic option whose color picker is open, with its preview beside it (`has_live_preview_option`) *>
	bool has_live_preview_option;
	ColorOptionKey live_preview_option;
	<* the popup was made (so `free` frees it once) *>
	bool popup_made;
}

<* Zig: init(gpa, window, root) App.AppError!CosmeticsTab. A fault is app::WINDOW_FAILED (made with app::fail). *>
fn void? CosmeticsTab.init(&self, alloc::Allocator allocator, Window window, Widget root)
{
	*self = { .cosmetics = cosmetics::GAME_DEFAULTS };
	foreach (option_index, spec : cosmetics::COLOR_OPTION_SPECS)
	{
		@pool()
		{
			String key_name = spec.key.toml_key;
			self.rows[option_index].picker = (ColorPicker)app::find(root, string::tformat_zstr("cosmetic_picker_%s", key_name), COLOR_PICKER)!;
			// a swatch in a row shows no code
			self.rows[option_index].code_label = spec.row_id.len == 0
				? (Label)app::find(root, string::tformat_zstr("cosmetic_code_%s", key_name), LABEL)!
				: (Label)raven::INVALID_ID;
		};
	}
	self.tunic_blend_mode_box = (ComboBox)app::find(root, "cosmetic_tunic_blend_mode", COMBO_BOX)!;
	self.new_colors_each_seed_switch = (Checkbox)app::find(root, "cosmetic_new_colors_each_seed", CHECKBOX)!;
	self.cosmetics_page = root.find("qol_cosmetics_page");
	if (!self.cosmetics_page.is_valid()) return app::fail("the window has no qol_cosmetics_page")~;
	if (catch self.preview_popup.init(allocator, window))
	{
		return app::fail("widgets.xml's TunicPreviewPopup couldn't be made")~;
	}
	self.popup_made = true;
}

<* Not in Zig (its window never freed the tab): releases what the tab holds. Called once, after save_before_closing. *>
fn void CosmeticsTab.free(&self)
{
	if (self.popup_made) self.preview_popup.free();
	self.popup_made = false;
}

<*
 Binds the page's actions and pickers and shows `saved_cosmetics` (user_settings.toml's [cosmetics] table) and
 `new_colors_each_seed` (its [app] table's switch).
*>
fn void bind_actions(App* app, Cosmetics saved_cosmetics, bool new_colors_each_seed)
{
	CosmeticsTab* self = &app.cosmetics_tab;
	self.cosmetics = saved_cosmetics;
	self.new_navi_and_tunic_colors_each_seed = new_colors_each_seed;
	foreach (spec : cosmetics::COLOR_OPTION_SPECS)
	{
		String key_name = spec.key.toml_key;
		app.bind_action(app.fmt_z("%s%s", RANDOMIZE_ACTION_PREFIX, key_name), &on_randomize_option);
		app.bind_action(app.fmt_z("%s%s", GAME_COLOR_ACTION_PREFIX, key_name), &on_game_color_option);
	}
	foreach (row : cosmetics::COLOR_ROW_SPECS)
	{
		app.bind_action(app.fmt_z("%s%s", RANDOMIZE_ROW_ACTION_PREFIX, row.id), &on_randomize_row);
		app.bind_action(app.fmt_z("%s%s", GAME_COLORS_OF_ROW_ACTION_PREFIX, row.id), &on_game_colors_of_row);
	}
	app.bind_action(RANDOMIZE_ALL_ACTION, &on_randomize_all);
	app.bind_action(RESET_ALL_ACTION, &on_reset_all);
	app.bind_action(TUNIC_BLEND_MODE_ACTION, &on_tunic_blend_mode_chosen);
	app.bind_action(NEW_COLORS_EACH_SEED_ACTION, &on_new_colors_each_seed_switched);
	foreach (option_index, spec : cosmetics::COLOR_OPTION_SPECS)
	{
		ColorPicker picker = self.rows[option_index].picker;
		// a swatch that opens the full picker in a popup; game colors are opaque, so no opacity strip
		picker.set_popup(1);
		picker.set_alpha_enabled(false);
		float[4] game_color = unit_color(spec.game_color);
		picker.add_swatch(game_color[0], game_color[1], game_color[2], game_color[3]);
		picker.set_changed_callback(&on_picker_changed, app);
		// a tunic swatch's tip is in its preview instead (the two would cover each other)
		if (is_tunic_option(spec.key)) picker.set_tooltip(null);
	}
	self.show_all(app);
}

<* Saves colors still waiting for their pause and lets the preview's texture loading finish (the window is closing). *>
fn void save_before_closing(App* app)
{
	CosmeticsTab* self = &app.cosmetics_tab;
	if (self.popup_made) self.preview_popup.free();
	if (!self.save_timer.colors_unsaved) return;
	self.save_timer.colors_unsaved = false;
	(void)app.save();
}

// ----------------------------------------------------------------------------------------------------- update

<*
 The model's part of `update` (pure): changes `chosen_cosmetics` by `message` and says whether it changed (the
 colors are then to be saved: SaveTimer.mark_changed). Randomizing draws from `random` in ColorOptionKey order, as
 Zig did. A picked color equal to the one shown, or the Blend Mode already chosen, changes nothing; TIMER_TICKED
 isn't the model's.
*>
fn bool update_colors(Cosmetics* chosen_cosmetics, CosmeticsMessage message, Xoshiro256* random)
{
	switch (message.kind)
	{
		case COLOR_PICKED:
			if (chosen_cosmetics.shown_color(message.key).equals(message.color)) return false;
			chosen_cosmetics.choose_color(message.key, message.color);
		case RANDOMIZE_REQUESTED:
			chosen_cosmetics.randomize_color(message.key, random);
		case GAME_COLOR_REQUESTED:
			chosen_cosmetics.reset_to_game_color(message.key);
		case RANDOMIZE_ROW_REQUESTED:
			foreach (key : ColorOptionKey::values)
			{
				if (!cosmetics::is_in_row(key, message.row_index)) continue;
				chosen_cosmetics.randomize_color(key, random);
			}
		case GAME_COLORS_OF_ROW_REQUESTED:
			foreach (key : ColorOptionKey::values)
			{
				if (!cosmetics::is_in_row(key, message.row_index)) continue;
				chosen_cosmetics.reset_to_game_color(key);
			}
		case RANDOMIZE_ALL_REQUESTED:
			foreach (key : ColorOptionKey::values) chosen_cosmetics.randomize_color(key, random);
		case RESET_ALL_REQUESTED:
			chosen_cosmetics.reset_all_colors();
		case TUNIC_BLEND_MODE_CHOSEN:
			// setSelected (show_tunic_blend_mode) may report the mode already shown: nothing to do then
			if (chosen_cosmetics.tunic_blend_mode == message.blend_mode) return false;
			chosen_cosmetics.tunic_blend_mode = message.blend_mode;
		case TIMER_TICKED:
		case NEW_COLORS_EACH_SEED_SWITCHED:
			// not a color: `update` keeps the switch's state itself
			return false;
	}
	return true;
}

<*
 The model's part of `colors_for_new_seed` (pure): with the switch on, new random Navi and tunic colors drawn from
 `random`; true when it rolled them.
*>
fn bool roll_colors_for_new_seed(Cosmetics* chosen_cosmetics, bool new_colors_each_seed, Xoshiro256* random)
{
	if (!new_colors_each_seed) return false;
	chosen_cosmetics.randomize_navi_and_tunic_colors(random);
	return true;
}

<*
 Called by Generate before it makes a new seed: with the switch on, new Navi and tunic colors from the window's own
 random source, shown in their swatches (the caller saves user_settings.toml before the seed is made). The seed's
 items never depend on them.
*>
fn void colors_for_new_seed(App* app)
{
	CosmeticsTab* self = &app.cosmetics_tab;
	if (!self.new_navi_and_tunic_colors_each_seed) return;
	Xoshiro256 random_source = window_random_source();
	if (!roll_colors_for_new_seed(&self.cosmetics, true, &random_source)) return;
	self.show_all(app);
	app.write("New Navi and tunic colors for this seed (QOL & Cosmetics tab).");
}

<* Turns the switch on (a built-in preset was chosen); the caller saves user_settings.toml. *>
fn void turn_on_new_colors_each_seed(App* app)
{
	CosmeticsTab* self = &app.cosmetics_tab;
	self.new_navi_and_tunic_colors_each_seed = true;
	self.show_new_colors_each_seed_switch();
}

<* Whether `message` needs the window's random source (only the Randomize buttons draw from it). *>
fn bool needs_random(CosmeticsMessageKind kind)
{
	return kind == RANDOMIZE_REQUESTED || kind == RANDOMIZE_ROW_REQUESTED || kind == RANDOMIZE_ALL_REQUESTED;
}

<* Changes the model by `message` and shows it. *>
fn void update(App* app, CosmeticsMessage message)
{
	CosmeticsTab* self = &app.cosmetics_tab;
	if (message.kind == NEW_COLORS_EACH_SEED_SWITCHED)
	{
		// set_checked (show_new_colors_each_seed_switch) may report the state already kept: nothing to do then
		if (self.new_navi_and_tunic_colors_each_seed == message.on) return;
		self.new_navi_and_tunic_colors_each_seed = message.on;
		(void)app.save();
		return;
	}
	if (message.kind == TIMER_TICKED)
	{
		self.load_preview_textures_when_tab_opens(app);
		self.follow_tunic_swatch_hover(app);
		if (self.save_timer.tick()) (void)app.save();
		return;
	}
	Xoshiro256 random_source;
	if (needs_random(message.kind)) random_source = window_random_source();
	if (!update_colors(&self.cosmetics, message, &random_source)) return;
	switch (message.kind)
	{
		case COLOR_PICKED:
			// the picker already shows the color: only the code changes
			self.show_color_code(app, message.key);
			self.save_timer.mark_changed();
			self.show_live_preview_of_change(app, message.key);
			return;
		case RANDOMIZE_REQUESTED:
		case GAME_COLOR_REQUESTED:
			self.show_color_option(app, message.key);
		case RANDOMIZE_ROW_REQUESTED:
		case GAME_COLORS_OF_ROW_REQUESTED:
			foreach (key : ColorOptionKey::values)
			{
				if (cosmetics::is_in_row(key, message.row_index)) self.show_color_option(app, key);
			}
		case RANDOMIZE_ALL_REQUESTED:
		case RESET_ALL_REQUESTED:
			self.show_all(app);
		case TUNIC_BLEND_MODE_CHOSEN:
		case TIMER_TICKED:
		case NEW_COLORS_EACH_SEED_SWITCHED:
			break;
	}
	self.save_timer.mark_changed();
}

<*
 Starts loading the tunic previews' textures (in the background, about half a second) once the QOL & Cosmetics tab is
 open, so the first preview shows its picture at once rather than "Loading". Nothing happens when they are loaded
 (or loading) already for this game.
*>
fn void CosmeticsTab.load_preview_textures_when_tab_opens(&self, App* app)
{
	if (!app.main_tabs.shows(self.cosmetics_page)) return;
	self.preview_popup.ensure_loading(app.game_path);
}

<*
 Opens a tunic's preview once the cursor has rested on one of its swatches for PREVIEW_DELAY_TICKS, and closes it
 when the cursor leaves. The textures start loading as soon as a tunic swatch is hovered. When a click on the swatch
 opens its color picker, the preview moves beside the picker (`follow_tunic_color_picker`).
*>
fn void CosmeticsTab.follow_tunic_swatch_hover(&self, App* app)
{
	bool just_loaded = self.preview_popup.poll_loader();
	ColorOptionKey? hovered = self.find_hovered_tunic_option();
	bool is_hovered = @ok(hovered);
	bool was_hovered = self.has_hovered_tunic_option;
	ColorOptionKey previously_hovered = self.hovered_tunic_option;
	bool hover_changed = is_hovered != was_hovered || (is_hovered && hovered!! != previously_hovered);
	if (hover_changed)
	{
		self.has_hovered_tunic_option = is_hovered;
		if (is_hovered) self.hovered_tunic_option = hovered!!;
		self.hover_ticks = 0;
	}
	if (self.follow_tunic_color_picker(app, just_loaded)) return;
	if (self.preview_popup.another_popup_is_open())
	{
		// a popup opened since the last tick. Opened from a tunic swatch (the cursor is on it, or was until the
		// picker's popup covered it): that color's picker, and its preview goes beside it. Else (a combo's list)
		// the preview gives way to it, and stays closed until the cursor leaves the swatch.
		if (is_hovered)
		{
			self.start_live_preview(app, hovered!!);
			return;
		}
		if (was_hovered)
		{
			self.start_live_preview(app, previously_hovered);
			return;
		}
		self.preview_popup.close();
		self.preview_popup.stays_closed_while_hovered = is_hovered;
		return;
	}
	if (hover_changed)
	{
		self.preview_popup.close();
		self.preview_popup.stays_closed_while_hovered = false;
	}
	if (!is_hovered) return;
	ColorOptionKey option = hovered!!;
	if (self.hover_ticks < uint::max) self.hover_ticks++;
	if (self.hover_ticks == 1) self.preview_popup.ensure_loading(app.game_path);
	if (self.preview_popup.stays_closed_while_hovered) return;
	if (self.preview_popup.is_shown)
	{
		if (just_loaded) self.preview_popup.show_content(app, &self.cosmetics);
		return;
	}
	if (self.hover_ticks < PREVIEW_DELAY_TICKS) return;
	Shown? shown = tunic_preview_popup::shown_of_option(option);
	if (catch shown) return;
	Widget swatch = self.rows[option.ordinal].picker;
	self.preview_popup.open_under_swatch(app, shown, swatch, &self.cosmetics);
}

<*
 While a tunic color's picker is open: keeps its preview beside it (showing the textures once they load) and closes
 it with the picker. False when no tunic color's picker is open.
*>
fn bool CosmeticsTab.follow_tunic_color_picker(&self, App* app, bool just_loaded)
{
	if (!self.has_live_preview_option) return false;
	if (!self.preview_popup.another_popup_is_open())
	{
		// the picker closed: so does its preview, which doesn't come back under the swatch until the cursor leaves it
		self.has_live_preview_option = false;
		self.preview_popup.close();
		self.preview_popup.stays_closed_while_hovered = self.has_hovered_tunic_option;
		return true;
	}
	if (!self.preview_popup.is_shown)
	{
		// Raven closed the preview itself (Escape closes the topmost popup, which is the preview): the player meant
		// to close the picker, so it closes too
		Widget picker_popup = self.preview_popup.other_popup();
		if (picker_popup.is_valid()) raven::popup_close(picker_popup, 0);
		self.has_live_preview_option = false;
		self.preview_popup.stays_closed_while_hovered = self.has_hovered_tunic_option;
		return true;
	}
	if (just_loaded) self.preview_popup.show_content(app, &self.cosmetics);
	return true;
}

<* Moves `option`'s preview beside its color picker, which has just opened (the window's topmost other popup). *>
fn void CosmeticsTab.start_live_preview(&self, App* app, ColorOptionKey option)
{
	Shown? shown = tunic_preview_popup::shown_of_option(option);
	if (catch shown) return;
	Widget picker_popup = self.preview_popup.other_popup();
	if (!picker_popup.is_valid()) return;
	self.preview_popup.close();
	self.preview_popup.ensure_loading(app.game_path);
	self.has_live_preview_option = true;
	self.live_preview_option = option;
	self.preview_popup.open_beside_picker(app, shown, picker_popup, &self.cosmetics);
}

<*
 Shows the live preview again after color option `key` changed in its picker, as the player drags (every texture a
 tunic color is in holds only that tunic's colors, so a change of another tunic's color can't show).
*>
fn void CosmeticsTab.show_live_preview_of_change(&self, App* app, ColorOptionKey key)
{
	if (!self.has_live_preview_option)
	{
		// the picker's popup opened and was changed before the timer saw it open (a fast click and drag)
		if (@ok(tunic_preview_popup::shown_of_option(key)) && self.preview_popup.another_popup_is_open())
		{
			self.start_live_preview(app, key);
		}
		return;
	}
	if (!self.preview_popup.is_shown) return;
	Shown shown = self.preview_popup.shown;
	Shown? changed = tunic_preview_popup::shown_of_option(key);
	if (catch changed) return;
	if (changed.preview_index != shown.preview_index || changed.tile_index != shown.tile_index) return;
	self.preview_popup.show_content(app, &self.cosmetics);
}

<* A tunic color option (one with a preview). *>
fn bool is_tunic_option(ColorOptionKey key) => @ok(tunic_preview::preview_index_of_option(key));

<* The tunic color option whose swatch the cursor is on; NO_HOVERED_TUNIC when none is (Zig null). *>
fn ColorOptionKey? CosmeticsTab.find_hovered_tunic_option(&self)
{
	foreach (option_index, spec : cosmetics::COLOR_OPTION_SPECS)
	{
		if (!is_tunic_option(spec.key)) continue;
		if (self.rows[option_index].picker.is_hovered()) return spec.key;
	}
	return NO_HOVERED_TUNIC~;
}

<* no tunic swatch is hovered (CosmeticsTab.find_hovered_tunic_option) *>
excuse NO_HOVERED_TUNIC;

<*
 A random source seeded from the system, for the window's Randomize buttons only (Zig: io.random's 8 bytes into a
 DefaultPrng, which is Xoshiro256++).
*>
fn Xoshiro256 window_random_source() @local
{
	return rng::xoshiro256_from_seed(rng::os_random_seed_number());
}

// ------------------------------------------------------------------------------------------------------- view

fn void CosmeticsTab.show_all(&self, App* app)
{
	foreach (key : ColorOptionKey::values) self.show_color_option(app, key);
	self.show_tunic_blend_mode();
	self.show_new_colors_each_seed_switch();
}

fn void CosmeticsTab.show_new_colors_each_seed_switch(&self)
{
	self.new_colors_each_seed_switch.set_checked(self.new_navi_and_tunic_colors_each_seed);
}

fn void CosmeticsTab.show_tunic_blend_mode(&self)
{
	self.tunic_blend_mode_box.set_selected((CInt)self.cosmetics.tunic_blend_mode.ordinal);
}

fn void CosmeticsTab.show_color_option(&self, App* app, ColorOptionKey key)
{
	ColorPicker picker = self.rows[key.ordinal].picker;
	float[4] shown_color = unit_color(self.cosmetics.shown_color(key));
	picker.set_color(shown_color[0], shown_color[1], shown_color[2], shown_color[3]);
	// why: a popup picker compares with its previous color; the game's own color is the one worth going back to
	float[4] game_color = unit_color(cosmetics::color_option_spec(key).game_color);
	picker.set_previous_color(game_color[0], game_color[1], game_color[2], game_color[3]);
	self.show_color_code(app, key);
}

<* The code beside the swatch: "#RRGGBB", with "(game color)" when it is the game's own (pure; Zig: showColorCode's text). *>
fn String color_code_text(alloc::Allocator allocator, Cosmetics* chosen_cosmetics, ColorOptionKey key)
{
	HexCodeText hex_code = chosen_cosmetics.shown_color(key).hex_code();
	if (@ok(chosen_cosmetics.chosen_color(key))) return hex_code.text().copy(allocator);
	return string::format(allocator, "%s (game color)", hex_code.text());
}

fn void CosmeticsTab.show_color_code(&self, App* app, ColorOptionKey key)
{
	Label code_label = self.rows[key.ordinal].code_label;
	if (!code_label.is_valid()) return;
	code_label.set_text(app.z(color_code_text(app.frame_allocator(), &self.cosmetics, key)));
}

<* A color as the picker takes it: red, green, blue (0..1 each) and an opaque alpha. Zig: unitColor. *>
fn float[4] unit_color(Rgb color)
{
	float[3] unit = color.to_unit_floats();
	return { unit[0], unit[1], unit[2], 1 };
}

<* The picker's color (0..1 each) as 8-bit red, green and blue. Zig: rgbFromUnitColor. *>
fn Rgb rgb_from_unit_color(float red, float green, float blue)
{
	return { .red = unit_to_byte(red), .green = unit_to_byte(green), .blue = unit_to_byte(blue) };
}

<*
 Zig: `@intFromFloat(@round(std.math.clamp(unit, 0, 1) * 255))`. clamp is @max(0, @min(unit, 1)), which gives 1 for
 NaN (Zig's @min returns the other operand), as min/max below do; @round rounds halves away from zero, as C's round.
*>
fn char unit_to_byte(float unit)
{
	float clamped = max(0.0f, min(unit, 1.0f));
	return (char)math::round(clamped * 255.0f);
}

// ----------------------------------------------------------------------------------------------- the widgets

fn void on_picker_changed(Id picker, float red, float green, float blue, float alpha, void* user_data) @local
{
	App* app = user_data;
	foreach (option_index, row : app.cosmetics_tab.rows)
	{
		if ((Id)row.picker != picker) continue;
		update(app, { .kind = COLOR_PICKED, .key = cosmetics::COLOR_OPTION_SPECS[option_index].key, .color = rgb_from_unit_color(red, green, blue) });
		return;
	}
}

<* The color option an action names after `prefix` (Zig: std.meta.stringToEnum on the rest). *>
fn ColorOptionKey? option_of_action(String action, String prefix)
{
	if (!action.starts_with(prefix)) return cosmetics::UNKNOWN_KEY~;
	return cosmetics::color_option_key_named(action[prefix.len..]);
}

<* The COLOR_ROW_SPECS index a row action names after `prefix` (Zig: colorRowIndex on the rest). *>
fn usz? row_of_action(String action, String prefix)
{
	if (!action.starts_with(prefix)) return cosmetics::NO_SUCH_ROW~;
	return cosmetics::color_row_index(action[prefix.len..]);
}

fn void on_randomize_option(App* app, Widget sender, String action) @local
{
	ColorOptionKey? key = option_of_action(action, RANDOMIZE_ACTION_PREFIX);
	if (catch key) return;
	update(app, { .kind = RANDOMIZE_REQUESTED, .key = key });
}

fn void on_game_color_option(App* app, Widget sender, String action) @local
{
	ColorOptionKey? key = option_of_action(action, GAME_COLOR_ACTION_PREFIX);
	if (catch key) return;
	update(app, { .kind = GAME_COLOR_REQUESTED, .key = key });
}

fn void on_randomize_row(App* app, Widget sender, String action) @local
{
	usz? row_index = row_of_action(action, RANDOMIZE_ROW_ACTION_PREFIX);
	if (catch row_index) return;
	update(app, { .kind = RANDOMIZE_ROW_REQUESTED, .row_index = row_index });
}

fn void on_game_colors_of_row(App* app, Widget sender, String action) @local
{
	usz? row_index = row_of_action(action, GAME_COLORS_OF_ROW_ACTION_PREFIX);
	if (catch row_index) return;
	update(app, { .kind = GAME_COLORS_OF_ROW_REQUESTED, .row_index = row_index });
}

fn void on_randomize_all(App* app, Widget sender, String action) @local
{
	update(app, { .kind = RANDOMIZE_ALL_REQUESTED });
}

fn void on_reset_all(App* app, Widget sender, String action) @local
{
	update(app, { .kind = RESET_ALL_REQUESTED });
}

fn void on_new_colors_each_seed_switched(App* app, Widget sender, String action) @local
{
	if (!sender.is_valid() || sender.get_type() != CHECKBOX) return;
	update(app, { .kind = NEW_COLORS_EACH_SEED_SWITCHED, .on = ((Checkbox)sender).is_checked() });
}

fn void on_tunic_blend_mode_chosen(App* app, Widget sender, String action) @local
{
	if (!sender.is_valid() || sender.get_type() != COMBO_BOX) return;
	CInt item_index = ((ComboBox)sender).get_selected();
	if (item_index < 0 || item_index >= TunicBlendMode::len) return;
	update(app, { .kind = TUNIC_BLEND_MODE_CHOSEN, .blend_mode = TunicBlendMode::from_ordinal(item_index) });
}
