<*
 The overlay's equipment radial menu (experimental, off by default: the "Equipment radial menu" switch in the overlay's
 Settings). Longshot only: equipping goes through Longshot's ModAPI, so outside Longshot the menu, its switch and its
 keys don't show at all (goggles_overlay_radial_available). The items and the has-it / age rules are in
 radial_equipment.c3; equipping goes through equip_bridge.c3: the overlay model hands the choice to the companion
 Longshot mod that Install to game puts in the profile (src/platform/longshot_radial_mod.c3), and that mod equips it.

 One ring, nested (egui's RadialMenu with sections: a section's ring opens around it, centred on it):
   the root ring:  Equipment on the left, Items on the right (start_angle PI; a section with nothing in it is greyed
                   out);
   Equipment:      the equipment Link has and can use at his age;
   Items:          the items likewise, the bottles gathered under one Bottle wedge, which opens a ring of the bottles,
                   each showing the icon of what it holds (the save's contents; the plain bottle before a save is
                   read).

 Opening and choosing:
   Controller: hold the hold button (Left Trigger) and press the open button (D-pad Up). Tilt either stick towards a
               wedge of the outermost open ring. Letting go of the hold button, or A, chooses it: a section (Equipment,
               Items, the Bottle wedge) opens its ring, an item is equipped and the menu closes. B closes the
               outermost ring (from the root ring: the menu). The mouse is ignored meanwhile: the testbed's pointer
               (or the game's) resting on a section would open it, and a ring that wraps all the way round would leave
               the stick no direction back to the root ring.
   Keyboard:   the radial key (Page Up) opens it. The mouse (moving onto a section opens its ring) or the arrow keys
               highlight a wedge; a click, Enter, or the key again chooses it. A click in the middle closes a ring.
   Esc closes it without choosing.
 With nothing in either section (no item in the save yet, or none for Link's age) it doesn't open.
 The ring is drawn in the overlay's egui context, so it takes the overlay's theme. Each item's wedge is its icon only
 (its name only when the randomizer's icon cache has no icon for it); what a choice did goes to the overlay's log.
 While it shows, the companion mod gives the game no controller input and holds its camera still
 (goggles_overlay_radial_report_shown).

 The controller is read on Windows through the game's own SDL3 (when the game reads its controllers itself, as the
 overlay testbed does), the PlayStation controllers' HID reports (Longshot reads controllers in another process) and
 XInput (overlay_platform's pad_state). Linux reads no controller yet: the key works there.
*>
module goggles::overlay::overlay_view @feat(GOGGLES_OVERLAY_LAYER);

import goggles::overlay::overlay_library;
import goggles::overlay::overlay_platform;
import goggles::overlay::radial_equipment;
import goggles::overlay::equip_bridge;
import goggles::platform::overlay_settings;
import egui, emath, epaint, ecolor;

<* The ring's size in points: the outer edge, and the dead zone in the middle. *>
const float RADIAL_MENU_RADIUS @local = 190.0f;
const float RADIAL_MENU_INNER_RADIUS @local = 52.0f;
<* The item icons in the wedges (points at full size). *>
const float RADIAL_ICON_SIZE @local = 44.0f;
<* A stick tilted past this (of 1) highlights the wedge it points at. *>
const float RADIAL_STICK_DEAD_ZONE @local = 0.5f;
<* The controller's choose and back buttons (indexes into overlay_settings::PAD_BUTTON_NAMES: A and B). *>
const usz RADIAL_PAD_CHOOSE_INDEX @local = 8;
const usz RADIAL_PAD_BACK_INDEX @local = 9;
<* The root ring's item 0 (Equipment) on the left, item 1 (Items) on the right (radians, clockwise on screen). *>
const float RADIAL_ROOT_START_ANGLE @local = 3.14159265358979f;
<* The root ring's two wedges, in RadialSection's order. *>
const String[*] RADIAL_SECTION_LABELS @local = { "Equipment", "Items" };
<* The Items ring's wedge that stands for the bottles (in `RadialMenuView.items_wedge_item`). *>
const usz BOTTLE_WEDGE @local = usz::max;

<* What opened the menu: it decides how it is chosen from. *>
enum RadialOpener : char
{
	KEYBOARD,
	CONTROLLER,
}

<* The radial menu between frames (the egui RadialMenu keeps its own open state and the ring shown in egui's memory). *>
struct RadialMenuView
{
	<* open after the last frame, or to open in the next (`open_requested`) *>
	bool open;
	bool open_requested;
	RadialOpener opener;
	<* Link's age when it opened *>
	LinkAge age;
	<* the wedges of the Equipment ring and of the Items ring, as indexes into RADIAL_EQUIPMENT_ITEMS (the Items ring's
	   Bottle wedge: BOTTLE_WEDGE), and the bottles' ring; read when it opened *>
	usz[radial_equipment::RADIAL_EQUIPMENT_ITEM_COUNT] equipment_wedge_item;
	usz equipment_wedge_count;
	usz[radial_equipment::RADIAL_EQUIPMENT_ITEM_COUNT] items_wedge_item;
	usz items_wedge_count;
	usz[radial_equipment::RADIAL_EQUIPMENT_ITEM_COUNT] bottle_wedge_item;
	BottleContents[radial_equipment::RADIAL_EQUIPMENT_ITEM_COUNT] bottle_wedge_contents;
	usz bottle_wedge_count;
	<* choose the highlighted wedge now (the key again, A, or the held button let go); go back a ring (B) *>
	bool choose_requested;
	bool back_requested;
	<* the stick this frame: tilted past the dead zone, and where it points (screen directions: y down) *>
	bool stick_tilted;
	Vec2 stick_direction;
	<* the wedge the stick points at, ring `stick_ring` (0: the root) item `stick_selection` (kept after the stick goes
	   back to the middle, until it points at another) *>
	bool has_stick_selection;
	usz stick_ring;
	usz stick_selection;
	<* in the last frame: the wedge highlighted (ring `hovered_ring`, item `hovered`) *>
	bool has_hovered;
	usz hovered_ring;
	usz hovered;
	<* the controller's buttons in the last frame (to see presses and letting go) *>
	bool open_button_was_down;
	bool hold_button_was_down;
	bool choose_button_was_down;
	bool back_button_was_down;
}

RadialMenuView radial_view @local;
<* whether the game runs under Longshot (asked once: it can't change while the game runs) *>
bool radial_availability_known @local;
bool radial_available_here @local;

<* Can the radial menu be used here (Longshot)? Outside Longshot it, its switch and its keys don't show. *>
fn bool radial_menu_available() @private
{
	if (!radial_availability_known)
	{
		radial_available_here = overlay_library::goggles_overlay_radial_available();
		radial_availability_known = true;
	}
	return radial_available_here;
}

<* Is the ring showing (or opening), whoever opened it? *>
fn bool radial_menu_showing() @private => radial_view.open || radial_view.open_requested;

<* Is the ring showing because a controller opened it? The overlay then draws no mouse pointer over it. *>
fn bool radial_menu_held_by_controller() @private
	=> (radial_view.open || radial_view.open_requested) && radial_view.opener == CONTROLLER;

<* Is the radial menu in use: available here and switched on? *>
fn bool radial_menu_in_use(Settings* settings) @private => settings.radial_menu_enabled && radial_menu_available();
fn Id radial_menu_id() @local => id::new("goggles_equipment_radial_menu");

<* Reads Link's age and the items of both sections, lays out the Equipment and Items rings, and asks the next frame to
   open the menu. *>
fn void open_radial_menu(RadialOpener opener) @local
{
	usz[radial_equipment::RADIAL_EQUIPMENT_ITEM_COUNT] equipment_items;
	usz[radial_equipment::RADIAL_EQUIPMENT_ITEM_COUNT] items_items;
	overlay_library::goggles_overlay_view_begin();
	CInt age = overlay_library::goggles_overlay_link_age();
	usz equipment_count = overlay_library::goggles_overlay_radial_items((CInt)RadialSection.EQUIPMENT.ordinal, age,
		&equipment_items, equipment_items.len);
	usz items_count = overlay_library::goggles_overlay_radial_items((CInt)RadialSection.ITEMS.ordinal, age,
		&items_items, items_items.len);
	@pool()
	{
		log_view_line(string::tformat("equipment radial menu: %s (%s, %s), %d equipment and %d items",
			equipment_count + items_count > 0 ? "opened" : "has nothing to choose yet, so it doesn't open",
			opener == KEYBOARD ? "key" : "controller", age_text(LinkAge::from_ordinal(age)), equipment_count, items_count));
	};
	// nothing to choose: it doesn't open (an item joins its ring once the save holds it)
	if (equipment_count + items_count == 0)
	{
		overlay_library::goggles_overlay_view_end();
		return;
	}

	radial_view.equipment_wedge_item[:equipment_count] = equipment_items[:equipment_count];
	radial_view.equipment_wedge_count = equipment_count;
	// the Items ring: each item a wedge, except the bottles, which share one Bottle wedge (where the first one is)
	radial_view.items_wedge_count = 0;
	radial_view.bottle_wedge_count = 0;
	foreach (item_index : items_items[:items_count])
	{
		RadialEquipmentItem* item = &radial_equipment::RADIAL_EQUIPMENT_ITEMS[item_index];
		if (item.in_bottle_ring)
		{
			if (radial_view.bottle_wedge_count == 0) radial_view.items_wedge_item[radial_view.items_wedge_count++] = BOTTLE_WEDGE;
			radial_view.bottle_wedge_contents[radial_view.bottle_wedge_count] = bottle_contents_of(item);
			radial_view.bottle_wedge_item[radial_view.bottle_wedge_count++] = item_index;
			continue;
		}
		radial_view.items_wedge_item[radial_view.items_wedge_count++] = item_index;
	}
	overlay_library::goggles_overlay_view_end();
	radial_view.opener = opener;
	radial_view.age = LinkAge::from_ordinal(age);
	radial_view.open_requested = true;
	radial_view.choose_requested = false;
	radial_view.back_requested = false;
	radial_view.has_stick_selection = false;
	radial_view.has_hovered = false;
}

<* What bottle `item` holds, as the save says (UNKNOWN before a save is read). Between view_begin and view_end. *>
fn BottleContents bottle_contents_of(RadialEquipmentItem* item) @local
{
	usz? slot = item.bottle_slot();
	if (catch slot) return UNKNOWN;
	CInt contents = overlay_library::goggles_overlay_radial_bottle_contents(slot);
	if (contents < 0 || contents >= BottleContents::values.len) return UNKNOWN;
	return BottleContents::from_ordinal(contents);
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

<* Was button `button_index` pressed this frame (down now, up in the last)? Remembers it in `was_down`. *>
fn bool pad_button_pressed(PadState* pad, usz button_index, bool* was_down) @local
{
	bool down = pad.is_down(button_index);
	bool pressed = down && !*was_down;
	*was_down = down;
	return pressed;
}

<*
 Once per frame, before the overlay decides whether it shows: the radial menu's key and controller buttons. True while
 the menu shows, so the overlay draws this frame.
*>
fn bool step_radial_menu_input(Settings* settings, void* native_window) @private
{
	if (!radial_menu_in_use(settings))
	{
		// its key goes back to the game while it is off
		overlay_platform::forget_hotkey(RADIAL);
		radial_view.open_requested = false;
		radial_view.choose_requested = false;
		radial_view.back_requested = false;
		radial_view.open = false;
		return false;
	}
	bool showing = radial_view.open || radial_view.open_requested;
	if (overlay_platform::hotkey_pressed(RADIAL, hotkey_name(settings.radial_key_index), native_window))
	{
		// the key opens it, and chooses the highlighted wedge while it shows
		if (showing)
		{
			radial_view.choose_requested = true;
		}
		else
		{
			open_radial_menu(KEYBOARD);
		}
	}

	PadState pad = overlay_platform::pad_state(native_window);
	bool hold_down = pad.is_down(settings.radial_pad_hold_index);
	bool hold_let_go = !hold_down && radial_view.hold_button_was_down;
	radial_view.hold_button_was_down = hold_down;
	bool open_pressed = pad_button_pressed(&pad, settings.radial_pad_open_index, &radial_view.open_button_was_down);
	bool choose_pressed = pad_button_pressed(&pad, RADIAL_PAD_CHOOSE_INDEX, &radial_view.choose_button_was_down);
	bool back_pressed = pad_button_pressed(&pad, RADIAL_PAD_BACK_INDEX, &radial_view.back_button_was_down);
	if (hold_down && open_pressed && !showing) open_radial_menu(CONTROLLER);
	showing = radial_view.open || radial_view.open_requested;
	if (showing && radial_view.opener == CONTROLLER)
	{
		// the stick tilted furthest points (draw_radial_menu finds the wedge, among the rings open then)
		float x = pad.left_stick_x;
		float y = pad.left_stick_y;
		if (pad.right_stick_x * pad.right_stick_x + pad.right_stick_y * pad.right_stick_y > x * x + y * y)
		{
			x = pad.right_stick_x;
			y = pad.right_stick_y;
		}
		radial_view.stick_tilted = x * x + y * y > RADIAL_STICK_DEAD_ZONE * RADIAL_STICK_DEAD_ZONE;
		radial_view.stick_direction = { x, y };
		// letting go of the hold button, or A, chooses; B goes back
		if (hold_let_go || choose_pressed) radial_view.choose_requested = true;
		if (back_pressed) radial_view.back_requested = true;
	}
	// the companion mod keeps the controller from the game and the camera still while it shows
	overlay_library::goggles_overlay_view_begin();
	overlay_library::goggles_overlay_radial_report_shown(showing, radial_view.opener == KEYBOARD);
	overlay_library::goggles_overlay_view_end();
	return showing;
}

<*
 The item a path of wedges ends at (`path[0]` the section, then the wedge in its ring, then for the Bottle wedge the
 bottle), as an index into RADIAL_EQUIPMENT_ITEMS; NOT_FOUND for a path that ends at a section or the Bottle wedge.
*>
fn usz? radial_item_of_path(usz[] path) @local
{
	if (path.len < 2) return NOT_FOUND~;
	if (path[0] == RadialSection.EQUIPMENT.ordinal)
	{
		if (path.len != 2 || path[1] >= radial_view.equipment_wedge_count) return NOT_FOUND~;
		return radial_view.equipment_wedge_item[path[1]];
	}
	if (path[1] >= radial_view.items_wedge_count) return NOT_FOUND~;
	usz wedge_item = radial_view.items_wedge_item[path[1]];
	if (wedge_item != BOTTLE_WEDGE)
	{
		if (path.len != 2) return NOT_FOUND~;
		return wedge_item;
	}
	if (path.len != 3 || path[2] >= radial_view.bottle_wedge_count) return NOT_FOUND~;
	return radial_view.bottle_wedge_item[path[2]];
}

<*
 Asks the model to equip item `item_index` of RADIAL_EQUIPMENT_ITEMS (the model logs what became of it). Called while
 the frame is drawn, so the view's lock is already held (build_frame's view_begin): taking it again here would lock it
 twice.
*>
fn void choose_radial_item(usz item_index) @local
{
	(void)overlay_library::goggles_overlay_radial_request_equip(item_index);
}

<* Can wedge `wedge` of ring `ring` open a ring of its own (as egui's RadialMenu decides)? *>
fn bool radial_wedge_is_section(RadialMenuItem* wedge, usz ring) @local
	=> wedge.has_sub_items() && !wedge.disabled && ring < egui::RADIAL_MENU_MAX_DEPTH;

<* Opens wedge `index` of ring `ring` if it is a section, and closes the rings outside the ring it then leaves open
   (what egui's RadialMenu does when the mouse moves onto a wedge). *>
fn void open_rings_for(RadialMenu* menu, RadialMenuState* state, RadialMenuItem[] top, usz ring, usz index) @local
{
	RadialMenuRing? shown = menu.ring(top, state.path[:ring]);
	if (catch shown) return;
	if (index < shown.items.len && radial_wedge_is_section(&shown.items[index], ring))
	{
		state.path[ring] = index;
		state.depth = ring + 1;
		return;
	}
	state.depth = ring;
}

<* The stick's wedge: the outermost open ring's wedge in the direction it points. Before egui draws the frame. *>
fn void point_with_stick(RadialMenu* menu, Context* ctx, RadialMenuItem[] top) @local
{
	RadialMenuState* state = menu.state(ctx);
	// a ring closed (B, or the item set changed): its wedge is gone
	if (radial_view.has_stick_selection && radial_view.stick_ring != state.depth) radial_view.has_stick_selection = false;
	if (!radial_view.stick_tilted) return;
	RadialMenuRing? outermost = menu.ring(top, state.path[:state.depth]);
	if (catch outermost) return;
	usz? pointed = outermost.item_at(radial_view.stick_direction);
	if (catch pointed) return;
	radial_view.has_stick_selection = true;
	radial_view.stick_ring = state.depth;
	radial_view.stick_selection = pointed;
}

<*
 The controller's or the key's choice: the highlighted wedge (with the controller, the stick's; else the mouse's or the
 arrow keys'). An item is equipped and the menu closes; a section opens its ring; nothing highlighted on the root ring
 closes the menu.
*>
fn void choose_highlighted_wedge(RadialMenu* menu, Context* ctx, RadialMenuItem[] top) @local
{
	RadialMenuState* state = menu.state(ctx);
	bool by_stick = radial_view.opener == CONTROLLER;
	bool has_highlighted = by_stick ? radial_view.has_stick_selection : radial_view.has_hovered;
	usz ring = by_stick ? radial_view.stick_ring : radial_view.hovered_ring;
	usz highlighted = by_stick ? radial_view.stick_selection : radial_view.hovered;
	RadialMenuRing? shown = has_highlighted && ring <= state.depth ? menu.ring(top, state.path[:ring]) : NOT_FOUND~;
	if (catch shown)
	{
		if (state.depth == 0) menu.close(ctx);
		return;
	}
	if (highlighted >= shown.items.len || shown.items[highlighted].disabled) return;
	if (radial_wedge_is_section(&shown.items[highlighted], ring))
	{
		// into its ring (as egui does for a click)
		float section_angle = shown.mid_angle(highlighted);
		open_rings_for(menu, state, top, ring, highlighted);
		state.mode = CLICK_TO_PICK;
		state.press_seen = false;
		state.opened_pass = ctx.frame_nr;
		radial_view.has_stick_selection = false;
		// with the controller, the highlight moves into the new ring, onto its wedge facing the section opened (the
		// other side, or the ring the section is in, is never left highlighted)
		if (!by_stick) return;
		RadialMenuRing? opened = menu.ring(top, state.path[:state.depth]);
		if (catch opened) return;
		if (opened.items.len == 0) return;
		radial_view.has_stick_selection = true;
		radial_view.stick_ring = state.depth;
		radial_view.stick_selection = radial_equipment::wedge_nearest_angle(opened.items.len, opened.start, opened.step, section_angle);
		return;
	}
	usz[egui::RADIAL_MENU_MAX_DEPTH + 1] path;
	path[:ring] = state.path[:ring];
	path[ring] = highlighted;
	if (try item_index = radial_item_of_path(path[:ring + 1])) choose_radial_item(item_index);
	menu.close(ctx);
}

<* B: closes the outermost open ring, or from the root ring the menu. *>
fn void go_back_a_ring(RadialMenu* menu, Context* ctx) @local
{
	RadialMenuState* state = menu.state(ctx);
	radial_view.has_stick_selection = false;
	state.keyboard = false;
	if (state.depth == 0)
	{
		menu.close(ctx);
		return;
	}
	state.depth--;
}

<* An item's wedge: its icon alone, when the randomizer's icon cache has it (Scan Game makes it); else its name. *>
fn RadialMenuItem radial_wedge_of(String label, String icon_actor_name) @local
{
	IconTexture* icon = radial_icon_of(icon_actor_name);
	if (icon) return radial_menu_item::new("").image(icon.texture.id, { RADIAL_ICON_SIZE, RADIAL_ICON_SIZE });
	return radial_menu_item::new(label);
}

<* Draws the radial menu (every frame while its setting is on, also while closed: egui animates the close). *>
fn void draw_radial_menu(Context* ctx, Settings* settings) @private
{
	if (!radial_menu_in_use(settings)) return;

	// the wedges, nested: the top ring's sections, their rings, and the bottles' ring under the Bottle wedge
	RadialMenuItem[radial_equipment::RADIAL_EQUIPMENT_ITEM_COUNT] equipment_wedges;
	RadialMenuItem[radial_equipment::RADIAL_EQUIPMENT_ITEM_COUNT] items_wedges;
	RadialMenuItem[radial_equipment::RADIAL_EQUIPMENT_ITEM_COUNT] bottle_wedges;
	foreach (position, item_index : radial_view.bottle_wedge_item[:radial_view.bottle_wedge_count])
	{
		// each bottle shows what it holds; before a save is read, the plain bottle, named so
		BottleContents contents = radial_view.bottle_wedge_contents[position];
		RadialEquipmentItem* item = &radial_equipment::RADIAL_EQUIPMENT_ITEMS[item_index];
		bottle_wedges[position] = radial_wedge_of(string::tformat("%s (%s)", item.label, contents.label), contents.icon_name);
		if (contents == UNKNOWN) bottle_wedges[position].label = "Not read yet";
	}
	foreach (position, item_index : radial_view.equipment_wedge_item[:radial_view.equipment_wedge_count])
	{
		RadialEquipmentItem* item = &radial_equipment::RADIAL_EQUIPMENT_ITEMS[item_index];
		equipment_wedges[position] = radial_wedge_of(item.label, item.icon_actor_name());
	}
	foreach (position, item_index : radial_view.items_wedge_item[:radial_view.items_wedge_count])
	{
		if (item_index == BOTTLE_WEDGE)
		{
			items_wedges[position] = radial_wedge_of(radial_equipment::BOTTLE_WEDGE_LABEL, radial_equipment::BOTTLE_WEDGE_ICON_NAME)
				.sub_items(bottle_wedges[:radial_view.bottle_wedge_count]);
			continue;
		}
		RadialEquipmentItem* item = &radial_equipment::RADIAL_EQUIPMENT_ITEMS[item_index];
		items_wedges[position] = radial_wedge_of(item.label, item.icon_actor_name());
	}
	// a section with nothing in it stays in its place, greyed out
	RadialMenuItem[2] top = {
		radial_menu_item::new(RADIAL_SECTION_LABELS[0]).sub_items(equipment_wedges[:radial_view.equipment_wedge_count])
			.enabled(radial_view.equipment_wedge_count > 0),
		radial_menu_item::new(RADIAL_SECTION_LABELS[1]).sub_items(items_wedges[:radial_view.items_wedge_count])
			.enabled(radial_view.items_wedge_count > 0),
	};

	RadialMenu menu = radial_menu::new(radial_menu_id())
		.radius(RADIAL_MENU_RADIUS)
		.inner_radius(RADIAL_MENU_INNER_RADIUS)
		.start_angle(RADIAL_ROOT_START_ANGLE)
		// with the controller, no arrow keys: egui drops its keyboard selection (the stick's) when the mouse moves
		.arrow_keys(radial_view.opener != CONTROLLER)
		.accessible_name("Equipment radial menu");
	Pos2 middle = { window_points_width * 0.5f, window_points_height * 0.5f };
	if (radial_view.open_requested)
	{
		radial_view.open_requested = false;
		menu.open_at(ctx, middle);
	}
	if (menu.is_open(ctx))
	{
		if (radial_view.opener == CONTROLLER) point_with_stick(&menu, ctx, &top);
		if (radial_view.back_requested) go_back_a_ring(&menu, ctx);
		if (radial_view.choose_requested && menu.is_open(ctx)) choose_highlighted_wedge(&menu, ctx, &top);
	}
	radial_view.back_requested = false;
	radial_view.choose_requested = false;
	if (menu.is_open(ctx) && radial_view.opener == CONTROLLER)
	{
		// the stick drives egui's keyboard selection, and the mouse is ignored (egui follows the pointer only while
		// `keyboard` is off): nothing highlighted until the stick points (an index past the ring's end)
		RadialMenuState* state = menu.state(ctx);
		state.keyboard = true;
		state.key_ring = state.depth;
		state.key_selection = radial_view.has_stick_selection ? radial_view.stick_selection : usz::max;
	}

	RadialMenuResponse response = menu.show(ctx, &top);
	if (response.has_picked)
	{
		if (try item_index = radial_item_of_path(response.picked_path())) choose_radial_item(item_index);
	}
	radial_view.open = response.is_open;
	radial_view.has_hovered = response.has_hovered;
	radial_view.hovered_ring = response.hovered_depth;
	radial_view.hovered = response.hovered_;
}

<* The icon texture of the icon cache's `icon_actor_name` (an actor's icon), or null without one. *>
fn IconTexture* radial_icon_of(String icon_actor_name) @local => @pool()
{
	return icon_texture(icon_actor_name.zstr_tcopy(), false);
}

<* "Page Up or Left Trigger + D-pad Up": how the radial menu opens, for the bar's help line. *>
fn String radial_binding_text(Settings* settings) @private
{
	return string::tformat("%s or %s + %s", hotkey_name(settings.radial_key_index),
		overlay_settings::pad_button_name(settings.radial_pad_hold_index), overlay_settings::pad_button_name(settings.radial_pad_open_index));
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

<* The radial menu's key and controller buttons, in the Settings window's form (shown while the menu is on). *>
fn void draw_radial_menu_bindings(GridUi* form, void* user) @private
{
	form_label(form, "Key").on_hover_text("Opens the radial menu. Press it again to choose the highlighted wedge.");
	form.add_ui(grid_item::new(), fn (Ui* cell, void* user) {
		Settings* s = &frame_settings;
		usz[2] taken = { s.hotkey_index, s.menu_hotkey_index };
		if (radial_binding_combo(cell, "radial_key", &s.radial_key_index, &overlay_settings::HOTKEY_NAMES, &taken)) frame_settings_changed = true;
	});
	form_label(form, "Controller: hold").on_hover_text("Hold this button, then press the open button. Let go of it (or press A) to choose; B goes back.");
	form.add_ui(grid_item::new(), fn (Ui* cell, void* user) {
		Settings* s = &frame_settings;
		usz[1] taken = { s.radial_pad_open_index };
		if (radial_binding_combo(cell, "radial_pad_hold", &s.radial_pad_hold_index, &overlay_settings::PAD_BUTTON_NAMES, &taken)) frame_settings_changed = true;
	});
	form_label(form, "Controller: open");
	form.add_ui(grid_item::new(), fn (Ui* cell, void* user) {
		Settings* s = &frame_settings;
		usz[1] taken = { s.radial_pad_hold_index };
		if (radial_binding_combo(cell, "radial_pad_open", &s.radial_pad_open_index, &overlay_settings::PAD_BUTTON_NAMES, &taken)) frame_settings_changed = true;
	});
}
