<*
 The overlay's equipment radial menu (experimental, off by default: the "Equipment radial menu" switch in the overlay's
 Settings). The items each menu offers and the owned / age rules are in radial_equipment.c3; equipping goes through
 equip_bridge.c3, whose only bridge so far is a stub (choosing an item doesn't equip it yet).

 Opening and choosing:
   Controller: hold the hold button (Left Trigger) and press the gear's or the items' button (D-pad Up / Down). Tilt
               either stick towards an item; letting go of the hold button chooses the highlighted item (none: closes).
   Keyboard:   the gear's or the items' key (Page Up / Page Down) opens it. The mouse or the arrow keys highlight an
               item; a click, Enter, or the same key again chooses it; the other key switches menus.
   Esc closes it without choosing.
 The ring is egui's RadialMenu, drawn in the overlay's egui context, so it takes the overlay's theme: the ring is a
 `radial_menu` (a kind of `popup`) with the theme's window fill and border, the highlighted wedge the theme's
 selection colour, the centre the theme's extreme background. Below the ring: the keys and buttons that work now,
 Link's age, and that choosing doesn't equip yet.

 The controller is read with XInput on Windows (overlay_platform's pad_state); the game still gets those buttons
 (XInput can't hold them back). Linux reads no controller yet: the keys work there.
*>
module goggles::overlay::overlay_view @feat(GOGGLES_OVERLAY_LAYER);

import goggles::overlay::overlay_library;
import goggles::overlay::overlay_platform;
import goggles::overlay::radial_equipment;
import goggles::overlay::equip_bridge;
import goggles::platform::overlay_settings;
import egui, emath, epaint, ecolor;
import std::math @norecurse;

<* The ring's size in points: the outer edge, and the dead zone in the middle. *>
const float RADIAL_MENU_RADIUS @local = 190.0f;
const float RADIAL_MENU_INNER_RADIUS @local = 52.0f;
<* The item icons in the wedges (points), above each item's name. *>
const float RADIAL_ICON_SIZE @local = 34.0f;
<* What stands in for the icon in egui's RadialMenuItem (it takes a text glyph only): two empty lines, so egui moves
   the name down and leaves room above it, where `paint_radial_icons` paints the item's icon texture. *>
const String RADIAL_ICON_ROOM @local = "\n";
<*
 The ring is a band between the two radii with a thin line round its outer edge. egui.c3l (a6b6281) paints the band
 as a circle stroke centred on its middle radius, but egui strokes circles outside their radius, so the band reaches
 half its width past the outer edge: a thick dark rim. This rule (added to every theme's sheet) leaves egui's band
 out, and `draw_radial_menu` paints it between the radii under the wedges (`radial_ring_band`). Drop both once
 egui.c3l paints the band in place (asked of the egui session).
*>
const String RADIAL_RING_RULE @private = "background: transparent;";
<* A stick tilted past this (of 1) highlights the item it points at. *>
const float RADIAL_STICK_DEAD_ZONE @local = 0.5f;
<* How long the line on what a choice did stays (seconds). *>
const double RADIAL_FEEDBACK_SECONDS @local = 3.5;

<* What opened the menu: it decides how it is chosen from and what the hint says. *>
enum RadialOpener : char
{
	KEYBOARD,
	CONTROLLER,
}

<* The radial menu between frames (the egui RadialMenu keeps its own open state in egui's memory). *>
struct RadialMenuView
{
	<* open after the last frame, or to open in the next (`open_requested`) *>
	bool open;
	bool open_requested;
	RadialMenuKind kind;
	RadialOpener opener;
	<* Link's age and the items shown, read when it opened *>
	LinkAge age;
	usz[radial_equipment::RADIAL_EQUIPMENT_ITEM_COUNT] item_indices;
	usz item_count;
	<* choose the highlighted item now: the key pressed again, or the held button let go *>
	bool pick_requested;
	<* the item the stick points at (kept after the stick goes back to the middle, until it points at another) *>
	bool has_stick_selection;
	usz stick_selection;
	<* the item highlighted in the last frame *>
	bool has_hovered;
	usz hovered;
	<* the controller's buttons in the last frame (to see presses) *>
	bool gear_button_was_down;
	bool items_button_was_down;
	<* the last item chosen and what became of it, shown until `feedback_until` (the frame clock) *>
	RadialEquipmentItem* feedback_item;
	EquipRequestOutcome feedback_outcome;
	double feedback_until;
}

RadialMenuView radial_view @local;
<* the only bridge to Longshot's ModAPI so far (equip_bridge.c3) *>
StubEquipBridge radial_stub_bridge @local;

fn EquipBridge radial_equip_bridge() @local => &radial_stub_bridge;

fn Id radial_menu_id() @local => id::new("goggles_equipment_radial_menu");

<* Reads Link's age and the items menu `kind` shows, and asks the next frame to open it. *>
fn void open_radial_menu(RadialMenuKind kind, RadialOpener opener) @local
{
	overlay_library::goggles_overlay_view_begin();
	CInt age = overlay_library::goggles_overlay_link_age();
	usz count = overlay_library::goggles_overlay_radial_items((CInt)kind.ordinal, age, &radial_view.item_indices,
		radial_view.item_indices.len);
	overlay_library::goggles_overlay_view_end();
	radial_view.kind = kind;
	radial_view.opener = opener;
	radial_view.age = LinkAge::from_ordinal(age);
	radial_view.item_count = count;
	radial_view.open_requested = true;
	radial_view.pick_requested = false;
	radial_view.has_stick_selection = false;
	radial_view.has_hovered = false;
	@pool()
	{
		log_view_line(string::tformat("equipment radial menu: the %s opened (%s, %s), %d items",
			kind == GEAR ? "gear" : "items", opener == KEYBOARD ? "key" : "controller", age_text(radial_view.age), count));
	};
}

fn String age_text(LinkAge age) @local
{
	switch (age)
	{
		case CHILD: return "child Link";
		case ADULT: return "adult Link";
		case UNKNOWN: return "Link's age unknown";
	}
}

<* A key of the radial menu was pressed: opens its menu, chooses from it when it is open, or switches to it. *>
fn void radial_key_pressed(RadialMenuKind kind) @local
{
	bool showing = radial_view.open || radial_view.open_requested;
	if (showing && radial_view.kind == kind)
	{
		radial_view.pick_requested = true;
		return;
	}
	open_radial_menu(kind, KEYBOARD);
}

<*
 Once per frame, before the overlay decides whether it shows: the radial menu's keys and controller combos. True while
 the menu shows (or the line on the last choice), so the overlay draws this frame.
*>
fn bool step_radial_menu_input(Settings* settings, void* native_window) @private
{
	if (!settings.radial_menu_enabled)
	{
		// its keys go back to the game while it is off
		overlay_platform::forget_hotkey(RADIAL_GEAR);
		overlay_platform::forget_hotkey(RADIAL_ITEMS);
		radial_view.open_requested = false;
		radial_view.pick_requested = false;
		radial_view.open = false;
		return false;
	}
	if (overlay_platform::hotkey_pressed(RADIAL_GEAR, hotkey_name(settings.radial_gear_key_index), native_window)) radial_key_pressed(GEAR);
	if (overlay_platform::hotkey_pressed(RADIAL_ITEMS, hotkey_name(settings.radial_items_key_index), native_window)) radial_key_pressed(ITEMS);

	PadState pad = overlay_platform::pad_state(native_window);
	bool hold_down = pad.is_down(settings.radial_pad_hold_index);
	bool gear_down = pad.is_down(settings.radial_pad_gear_index);
	bool items_down = pad.is_down(settings.radial_pad_items_index);
	bool gear_pressed = gear_down && !radial_view.gear_button_was_down;
	bool items_pressed = items_down && !radial_view.items_button_was_down;
	radial_view.gear_button_was_down = gear_down;
	radial_view.items_button_was_down = items_down;
	bool showing = radial_view.open || radial_view.open_requested;
	if (hold_down && gear_pressed && !(showing && radial_view.kind == GEAR)) open_radial_menu(GEAR, CONTROLLER);
	if (hold_down && items_pressed && !(showing && radial_view.kind == ITEMS)) open_radial_menu(ITEMS, CONTROLLER);
	showing = radial_view.open || radial_view.open_requested;
	if (showing && radial_view.opener == CONTROLLER)
	{
		// the stick tilted furthest points at an item
		float x = pad.left_stick_x;
		float y = pad.left_stick_y;
		if (pad.right_stick_x * pad.right_stick_x + pad.right_stick_y * pad.right_stick_y > x * x + y * y)
		{
			x = pad.right_stick_x;
			y = pad.right_stick_y;
		}
		if (x * x + y * y > RADIAL_STICK_DEAD_ZONE * RADIAL_STICK_DEAD_ZONE && radial_view.item_count > 0)
		{
			if (try pointed = radial_menu::item_at({ x, y }, radial_view.item_count, 0.0f))
			{
				radial_view.has_stick_selection = true;
				radial_view.stick_selection = pointed;
			}
		}
		// letting go of the hold button chooses
		if (!hold_down) radial_view.pick_requested = true;
	}
	return showing || frame_time < radial_view.feedback_until;
}

<* Chooses item `position` of the menu shown: asks the bridge to equip it, logs it, and shows what became of it. *>
fn void choose_radial_item(usz position) @local
{
	if (position >= radial_view.item_count) return;
	RadialEquipmentItem* item = &radial_equipment::RADIAL_EQUIPMENT_ITEMS[radial_view.item_indices[position]];
	EquipRequestOutcome outcome = radial_equip_bridge().request_equip(item);
	radial_view.feedback_item = item;
	radial_view.feedback_outcome = outcome;
	radial_view.feedback_until = frame_time + RADIAL_FEEDBACK_SECONDS;
	@pool()
	{
		log_view_line(string::tformat("equipment radial menu: %s chosen, %s (%s)", item.label,
			outcome == SENT_TO_GAME ? "sent to the game" : "not equipped: the bridge to Longshot isn't made yet",
			equip_bridge::modapi_call_text(tmem, item)));
	};
}

<* What the hint under the ring says, for how the menu was opened. *>
fn String radial_hint_text(Settings* settings) @local
{
	if (radial_view.opener == CONTROLLER)
	{
		return string::tformat("Tilt a stick to choose.   Let go of %s to equip.   Esc closes.",
			overlay_settings::pad_button_name(settings.radial_pad_hold_index));
	}
	usz key_index = radial_view.kind == GEAR ? settings.radial_gear_key_index : settings.radial_items_key_index;
	usz other_key_index = radial_view.kind == GEAR ? settings.radial_items_key_index : settings.radial_gear_key_index;
	return string::tformat("Mouse or arrow keys to choose.   Click, Enter or %s to equip.   %s: the %s.   Esc closes.",
		hotkey_name(key_index), hotkey_name(other_key_index), radial_view.kind == GEAR ? "items" : "gear");
}

<* One line of the radial menu's text, centred at `pos` (top centre), over the game. *>
fn void radial_text_box(Context* ctx, String id_salt, Pos2 pos, String[] lines) @local
{
	area::new(id::new(id_salt))
		.fixed_pos(pos)
		.pivot(emath::CENTER_TOP)
		.order(FOREGROUND)
		.interactable(false)
		.show(ctx, fn (Ui* ui, void* user) {
			String[]* lines = user;
			frame::popup(&ui.style).show(ui, fn (Ui* framed, void* user) {
				String[]* lines = user;
				foreach (index, line : *lines)
				{
					if (index == 0) { framed.label(line); } else { framed.colored_label(muted_color(), line); }
				}
			}, lines);
		}, &lines);
}

<* Draws the radial menu (every frame while its setting is on, also while closed: egui animates the close). *>
fn void draw_radial_menu(Context* ctx, Settings* settings) @private
{
	if (!settings.radial_menu_enabled) return;
	RadialMenu menu = radial_menu::new(radial_menu_id())
		.radius(RADIAL_MENU_RADIUS)
		.inner_radius(RADIAL_MENU_INNER_RADIUS)
		.accessible_name("Equipment radial menu");
	Pos2 middle = { window_points_width * 0.5f, window_points_height * 0.5f };
	if (radial_view.open_requested)
	{
		radial_view.open_requested = false;
		menu.open_at(ctx, middle);
	}
	bool open_now = menu.is_open(ctx);
	if (open_now && radial_view.has_stick_selection && radial_view.stick_selection < radial_view.item_count)
	{
		// the stick drives egui's keyboard selection (moving the mouse takes over again)
		RadialMenuState* state = menu.state(ctx);
		state.keyboard = true;
		state.key_selection = radial_view.stick_selection;
	}
	if (radial_view.pick_requested)
	{
		radial_view.pick_requested = false;
		if (open_now)
		{
			if (radial_view.has_hovered) choose_radial_item(radial_view.hovered);
			menu.close(ctx);
		}
	}

	RadialMenuItem[radial_equipment::RADIAL_EQUIPMENT_ITEM_COUNT] wedges;
	usz wedge_count = radial_view.item_count;
	foreach (position, item_index : radial_view.item_indices[:radial_view.item_count])
	{
		RadialEquipmentItem* item = &radial_equipment::RADIAL_EQUIPMENT_ITEMS[item_index];
		wedges[position] = radial_menu_item::new(item.label);
		// room for its icon above the name, when the randomizer's icon cache has it (Scan Game makes it)
		if (radial_icon_of(item)) wedges[position] = wedges[position].icon(RADIAL_ICON_ROOM);
	}
	if (wedge_count == 0)
	{
		wedges[0] = radial_menu_item::new("Nothing to equip").enabled(false);
		wedge_count = 1;
	}
	// a place under everything egui paints of the menu, for the ring's band (known once it has shown: its centre)
	Painter ring_painter = ctx.layer_painter(layer_id::new(FOREGROUND, radial_menu_id()));
	sz band_slot = ring_painter.add_placeholder();
	RadialMenuResponse response = menu.show(ctx, wedges[:wedge_count]);
	radial_ring_band(ctx, &ring_painter, band_slot, &response);
	if (try picked = response.picked()) choose_radial_item(picked);
	radial_view.open = response.is_open;
	radial_view.has_hovered = response.has_hovered && radial_view.item_count > 0;
	radial_view.hovered = response.hovered_;
	paint_radial_icons(ctx, &response);

	Pos2 below_ring = response.center + (Vec2){ 0.0f, RADIAL_MENU_RADIUS + 12.0f };
	if (response.is_open)
	{
		@pool()
		{
			String title = string::tformat("%s, %s", radial_view.kind == GEAR ? "Gear" : "Items", age_text(radial_view.age));
			if (radial_view.age == UNKNOWN) title = string::tformat("%s: items of both ages", title);
			String[3] lines = { title, radial_hint_text(settings),
				"Experimental: choosing an item doesn't equip it yet (it will need Longshot)." };
			radial_text_box(ctx, "goggles_radial_hint", below_ring, &lines);
		};
	}
	else if (frame_time < radial_view.feedback_until && radial_view.feedback_item)
	{
		@pool()
		{
			String[1] lines = { radial_view.feedback_outcome == SENT_TO_GAME
				? string::tformat("%s: sent to the game.", radial_view.feedback_item.label)
				: string::tformat("%s: not equipped. Equipping through Longshot isn't connected yet.", radial_view.feedback_item.label) };
			radial_text_box(ctx, "goggles_radial_feedback", below_ring, &lines);
		};
	}
}

<*
 The ring's band, between the inner and outer radius, in the theme's window colour, following egui's open / close
 animation (scale 0.6 to 1 and opacity, both with a cubic ease-out). A circle stroke lies outside its radius, so a
 stroke as wide as the band on the inner radius fills it exactly. Painted into `slot`, under the wedges.
*>
fn void radial_ring_band(Context* ctx, Painter* painter, sz slot, RadialMenuResponse* response) @local
{
	float opened = ctx.animate_bool_with_time(radial_menu_id().with("__radial_open"), response.is_open, ctx.style.animation_time);
	if (opened <= 0.0f) return;
	float eased = easing::cubic_out(opened);
	float scale = emath::lerp(0.6f, 1.0f, eased);
	float inner = RADIAL_MENU_INNER_RADIUS * scale;
	float outer = RADIAL_MENU_RADIUS * scale;
	Color32 band_color = ctx.style.visuals.window_fill;
	painter.set(slot, shape::circle_stroke(response.center, inner, stroke::new(outer - inner, band_color.gamma_multiply(eased))));
}

<* The icon texture of `item` (its actor's icon in the randomizer's icon cache), or null without one. *>
fn IconTexture* radial_icon_of(RadialEquipmentItem* item) @local => @pool()
{
	return icon_texture(item.actor_name.zstr_tcopy(), false);
}

<*
 Paints each wedge's item icon on the menu's own layer, over the room egui left above its name, following the menu's
 open / close animation (egui's: scale 0.6 to 1 with a cubic ease-out, fading in). Where egui puts the name and its
 room: their galleys' heights `name` and `room` share the wedge's middle point, the room's centre half their mean
 above it.
*>
fn void paint_radial_icons(Context* ctx, RadialMenuResponse* response) @local
{
	if (radial_view.item_count == 0) return;
	float opened = ctx.animate_bool_with_time(radial_menu_id().with("__radial_open"), response.is_open, ctx.style.animation_time);
	if (opened <= 0.0f) return;
	float scale = emath::lerp(0.6f, 1.0f, easing::cubic_out(opened));
	float middle_radius = 0.5f * (RADIAL_MENU_INNER_RADIUS + RADIAL_MENU_RADIUS) * scale;
	Painter painter = ctx.layer_painter(layer_id::new(FOREGROUND, radial_menu_id()));
	painter.set_opacity(opened);
	FontId font = ctx.style.body_font();
	Galley* room = painter.layout_no_wrap(RADIAL_ICON_ROOM, font, color32::TRANSPARENT);
	float icon_size = RADIAL_ICON_SIZE * scale;
	foreach (position, item_index : radial_view.item_indices[:radial_view.item_count])
	{
		RadialEquipmentItem* item = &radial_equipment::RADIAL_EQUIPMENT_ITEMS[item_index];
		IconTexture* icon = radial_icon_of(item);
		if (!icon) continue;
		Galley* name = painter.layout_no_wrap(item.label, font, color32::TRANSPARENT);
		float angle = radial_menu::mid_angle((usz)position, radial_view.item_count);
		Pos2 wedge_middle = response.center + (Vec2){ math::cos(angle), math::sin(angle) } * middle_radius;
		float shared_height = 0.5f * (name.size().y + room.size().y);
		Pos2 icon_centre = wedge_middle - (Vec2){ 0.0f, 0.5f * shared_height };
		Rect icon_rect = emath::CENTER_CENTER.anchor_size(icon_centre, { icon_size, icon_size });
		painter.image(icon.texture.id, icon_rect, { { 0, 0 }, { 1, 1 } }, color32::from_rgb(255, 255, 255));
	}
}

<* "Page Up or Left Trigger + D-pad Up": how menu `kind` opens, for the bar's help line. *>
fn String radial_binding_text(Settings* settings, RadialMenuKind kind) @private
{
	usz key_index = kind == GEAR ? settings.radial_gear_key_index : settings.radial_items_key_index;
	usz button_index = kind == GEAR ? settings.radial_pad_gear_index : settings.radial_pad_items_index;
	return string::tformat("%s or %s + %s", hotkey_name(key_index), overlay_settings::pad_button_name(settings.radial_pad_hold_index),
		overlay_settings::pad_button_name(button_index));
}

// ------------------------------------------------------------------------------------------------- Settings

<* What a binding picker changes, for its list's closure. *>
struct RadialBindingChoice @local
{
	char* index;
	ZString[] names;
	<* indexes that can't be chosen (the other bindings) *>
	usz[] taken;
	bool changed;
}

<* A picker of a key (`names` = HOTKEY_NAMES) or button (PAD_BUTTON_NAMES); `taken` are left out. True when changed. *>
fn bool radial_binding_combo(Ui* ui, String id_salt, char* index, ZString[] names, usz[] taken) @local
{
	RadialBindingChoice choice = { index, names, taken, false };
	ZString shown = names[*index < names.len ? *index : 0];
	combo_box::from_id_salt(id_salt).selected_text(shown.str_view()).width(form_control_width(ui, 160.0f)).show_ui(ui, fn (Ui* list, void* user) {
		RadialBindingChoice* choice = user;
		foreach (usz candidate, name : choice.names)
		{
			bool is_taken = false;
			foreach (taken_index : choice.taken) if (taken_index == candidate && candidate != *choice.index) is_taken = true;
			if (is_taken) continue;
			if (list.selectable_label(candidate == *choice.index, name.str_view()).clicked())
			{
				*choice.index = (char)candidate;
				choice.changed = true;
			}
		}
	}, &choice);
	return choice.changed;
}

<* The radial menu's keys and controller combo, in the Settings window's form (shown while the menu is on). *>
fn void draw_radial_menu_bindings(GridUi* form, void* user) @private
{
	form_label(form, "Gear key").on_hover_text("Opens the Lens of Truth, masks, boots and tunics. Press it again to equip the highlighted one.");
	form.add_ui(grid_item::new(), fn (Ui* cell, void* user) {
		Settings* s = &frame_settings;
		usz[3] taken = { s.hotkey_index, s.menu_hotkey_index, s.radial_items_key_index };
		if (radial_binding_combo(cell, "radial_gear_key", &s.radial_gear_key_index, &overlay_settings::HOTKEY_NAMES, &taken)) frame_settings_changed = true;
	});
	form_label(form, "Items key").on_hover_text("Opens Link's items for his age. Press it again to equip the highlighted one.");
	form.add_ui(grid_item::new(), fn (Ui* cell, void* user) {
		Settings* s = &frame_settings;
		usz[3] taken = { s.hotkey_index, s.menu_hotkey_index, s.radial_gear_key_index };
		if (radial_binding_combo(cell, "radial_items_key", &s.radial_items_key_index, &overlay_settings::HOTKEY_NAMES, &taken)) frame_settings_changed = true;
	});
	form_label(form, "Controller: hold").on_hover_text("Hold this button, then press the gear's or the items' button. Let go of it to equip.");
	form.add_ui(grid_item::new(), fn (Ui* cell, void* user) {
		Settings* s = &frame_settings;
		usz[2] taken = { s.radial_pad_gear_index, s.radial_pad_items_index };
		if (radial_binding_combo(cell, "radial_pad_hold", &s.radial_pad_hold_index, &overlay_settings::PAD_BUTTON_NAMES, &taken)) frame_settings_changed = true;
	});
	form_label(form, "Controller: gear");
	form.add_ui(grid_item::new(), fn (Ui* cell, void* user) {
		Settings* s = &frame_settings;
		usz[2] taken = { s.radial_pad_hold_index, s.radial_pad_items_index };
		if (radial_binding_combo(cell, "radial_pad_gear", &s.radial_pad_gear_index, &overlay_settings::PAD_BUTTON_NAMES, &taken)) frame_settings_changed = true;
	});
	form_label(form, "Controller: items");
	form.add_ui(grid_item::new(), fn (Ui* cell, void* user) {
		Settings* s = &frame_settings;
		usz[2] taken = { s.radial_pad_hold_index, s.radial_pad_gear_index };
		if (radial_binding_combo(cell, "radial_pad_items", &s.radial_pad_items_index, &overlay_settings::PAD_BUTTON_NAMES, &taken)) frame_settings_changed = true;
	});
}
