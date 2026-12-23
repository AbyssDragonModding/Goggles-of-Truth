<*
 The tracker windows (Checks, Items, Notes, Map, Archipelago) as egui_dock tabs, so they can be tabbed together and
 split side by side as the ImGui overlay's could.

 The dock covers the game window as ImGui's dock space did, with a pass-through central node: the game picture in
 the middle, which egui neither paints nor takes clicks on. Dropping a tab on an edge of the game docks it there (it
 takes a quarter of the game's area and can be resized); dragging a tab onto a window tabs or splits it there, and
 dragging it out makes a floating window of its own. Moving a floating window (by its tab bar or frame) docks it the
 same way, as in ImGui.

 The tabs follow the settings: a window turned on in the settings (or a seed's Notes, or the room's Archipelago log
 when it gets lines) gets a window of its own at its first-time place; closing a tab turns its setting off. The
 layout is saved next to the overlay (overlay_dock_egui.txt), as egui's own memory is (overlay_layout_egui.txt).
*>
module goggles::overlay::overlay_view @feat(GOGGLES_OVERLAY_LAYER);

import goggles::overlay::overlay_library;
import goggles::overlay::overlay_platform;
import egui, emath, epaint, ecolor, egui_dock, egui_dock::dock_state;
import std::io;
import std::math @norecurse;

enum OverlayTab : char
{
	CHECKS,
	ITEMS,
	NOTES,
	MAP,
	ARCHIPELAGO,
}

const String[*] OVERLAY_TAB_TITLES @local = { "Checks", "Items", "Notes", "Map", "Archipelago" };
const double DOCK_SAVE_INTERVAL_SECONDS @local = 5.0;

DockState{OverlayTab} tracker_dock @local;
bool tracker_dock_made @local;
String dock_file_path @local;
String dock_saved @local;
double dock_saved_at @local;

<* Draws each tab, and turns a window's setting off when its tab is closed. *>
struct TrackerTabs (TabViewer{OverlayTab})
{
	Settings* settings;
	bool* settings_changed;
	bool* map_wants_keyboard;
}

fn Id TrackerTabs.id(&self, OverlayTab* tab) @dynamic => egui::id::from_int((ulong)tab.ordinal + 1);

fn WidgetText TrackerTabs.title(&self, OverlayTab* tab) @dynamic => widget_text::from_str(OVERLAY_TAB_TITLES[tab.ordinal]);

fn void TrackerTabs.ui(&self, Ui* ui, OverlayTab* tab) @dynamic
{
	switch (*tab)
	{
		case CHECKS: draw_checks_tab(ui);
		case ITEMS: draw_items_tab(ui);
		case NOTES: draw_notes_tab(ui);
		case MAP: overlay_view::draw_map_tab(ui, self.settings, self.map_wants_keyboard);
		case ARCHIPELAGO: draw_archipelago_tab(ui);
	}
}

<* The Archipelago log shows while the room has lines, as before: it has no setting to turn off. *>
fn bool TrackerTabs.is_closeable(&self, OverlayTab* tab) @dynamic => *tab != ARCHIPELAGO;

fn OnCloseResponse TrackerTabs.on_close(&self, OverlayTab* tab) @dynamic
{
	switch (*tab)
	{
		case CHECKS: self.settings.show_checks_window = false;
		case ITEMS: self.settings.show_items_window = false;
		case NOTES: self.settings.show_notes_window = false;
		case MAP: self.settings.show_map_window = false;
		case ARCHIPELAGO: return IGNORE;
	}
	*self.settings_changed = true;
	return CLOSE;
}

<* Each tab scrolls what it needs itself (the map's mouse wheel zooms it). *>
fn bool[2] TrackerTabs.scroll_bars(&self, OverlayTab* tab) @dynamic => { false, false };

<* Whether `tab` should be in the dock this frame. *>
fn bool tab_wanted(OverlayTab tab, Settings* settings) @local
{
	switch (tab)
	{
		case CHECKS: return settings.show_checks_window;
		case ITEMS: return settings.show_items_window;
		case NOTES: return settings.show_notes_window && overlay_library::goggles_overlay_has_checklist();
		case MAP: return settings.show_map_window;
		case ARCHIPELAGO: return archipelago_has_lines();
	}
}

<* Where a tab's window opens the first time, in points (the ImGui overlay's first-time places). *>
fn Rect first_time_window_rect(OverlayTab tab) @local
{
	float width = window_points_width;
	float height = window_points_height;
	switch (tab)
	{
		case CHECKS:
			return rect::from_min_size({ 10.0f, 120.0f }, { math::min(560.0f, width * 0.45f), height * 0.7f });
		case ITEMS:
			Vec2 size = { math::min(460.0f, width * 0.4f), height * 0.7f };
			return rect::from_min_size({ width - 10.0f - size.x, 120.0f }, size);
		case NOTES:
			// under the Items window, on the right
			Vec2 size = { math::min(460.0f, width * 0.4f), height * 0.22f };
			return rect::from_min_size({ width - 10.0f - size.x, height * 0.72f }, size);
		case MAP:
			Vec2 size = { math::min(760.0f, width * 0.5f), math::min(640.0f, height * 0.6f) };
			return rect::from_min_size({ (width - size.x) * 0.5f, height * 0.15f }, size);
		case ARCHIPELAGO:
			return rect::from_min_size({ width * 0.55f, height * 0.62f }, { math::min(640.0f, width * 0.42f), height * 0.3f });
	}
}

<* The windows the Hide window headers setting takes the tab bar from (not Archipelago: it has no setting of its own). *>
fn bool header_can_hide(OverlayTab tab) @local => tab != ARCHIPELAGO;

<*
 The Hide window headers setting on each leaf of the dock: a leaf hides its tab bar when it holds just one tab, one
 of the four. Why only one: a hidden tab bar shows only its leaf's active tab, so Checks and Items tabbed together
 would leave one of them out of reach; such a leaf keeps its bar. Set every frame, so a leaf that gains or loses a
 tab follows at once, and the layout file's own `tab_bar_hidden` never matters.
*>
fn void match_tab_bars_to_settings(Settings* settings) @local
{
	foreach (&surface : tracker_dock.surfaces)
	{
		Tree{OverlayTab}*? tree = surface.node_tree_mut();
		if (catch tree) continue;
		foreach (&node : tree.iter())
		{
			if (!node.is_leaf() || node.is_central()) continue;
			bool hidden = settings.hide_window_headers && node.tabs_count() == 1 && header_can_hide(*node.leaf_.tab_at((TabIndex)0));
			node.set_tab_bar_hidden(hidden);
		}
	}
}

<*
 While the Hide window headers setting is on, the layout is locked: no tab or window undocks, docks or moves, so a
 window without its header can't be pulled out or dragged by accident when clicking inside it. Resizing stays (the
 split lines between docked windows, a floating window's edges): it changes only how much each window shows. The
 whole dock locks, the Archipelago log too, so a locked layout stays the way the player left it.
*>
fn bool layout_locked(Settings* settings) @local => settings.hide_window_headers;

<* The saved layout, or an empty dock (no saved file, or one that can't be read). *>
fn void make_tracker_dock() @local
{
	tracker_dock_made = true;
	String folder = overlay_platform::overlay_folder().str_view();
	if (folder.len > 0) dock_file_path = string::format(mem, "%s/overlay_dock_egui.txt", folder);
	if (dock_file_path.len > 0)
	{
		@pool()
		{
			if (try char[] saved = file::load_temp(dock_file_path))
			{
				if (try DockState{OverlayTab} loaded = dock_state::from_text{OverlayTab}(mem, (String)saved))
				{
					tracker_dock = loaded;
					// a layout saved before the dock had a game node in the middle gets one
					tracker_dock.enable_central_node();
					dock_saved = ((String)saved).copy(mem);
					return;
				}
			}
		};
	}
	tracker_dock = dock_state::new_with_central{OverlayTab}(mem);
}

<* Adds the tabs the settings turned on (each in a window of its own) and takes out the ones turned off. *>
fn void match_tabs_to_settings(Settings* settings) @local
{
	foreach (tab : OverlayTab::values)
	{
		bool wanted = tab_wanted(tab, settings);
		TabPath? path = tracker_dock.find_tab(tab);
		if (try path)
		{
			if (!wanted) (void)tracker_dock.remove_tab(path);
			continue;
		}
		if (!wanted) continue;
		SurfaceIndex window = tracker_dock.add_window({ tab });
		Rect rect = first_time_window_rect(tab);
		if (try state = tracker_dock.get_window_state_mut(window)) state.set_position(rect.min).set_size(rect.size());
	}
}

<* The tracker tabs, docked as the player arranged them. *>
fn void show_tracker_dock(Context* ctx, Settings* settings, bool* settings_changed, bool* map_wants_keyboard) @private
{
	if (!tracker_dock_made) make_tracker_dock();
	match_tabs_to_settings(settings);
	match_tab_bars_to_settings(settings);

	TrackerTabs viewer = { settings, settings_changed, map_wants_keyboard };
	egui_dock::Style style = egui_dock::style::from_egui(&ctx.style);
	// a hidden tab bar comes back only with the setting: no "show the tab bar" corner button
	style.buttons.show_tab_bar_size = 0.0f;
	Rect game_window = rect::from_min_size({ 0, 0 }, { window_points_width, window_points_height });
	bool locked = layout_locked(settings);
	dock_area::new{OverlayTab}(&tracker_dock)
		.id(id::new("tracker_dock"))
		.style(style)
		.window_bounds(game_window)
		.central_pass_through(true)
		// as ImGui: moving a window by its tab bar or frame docks it where it is dropped (unless locked)
		.window_drag_docks(!locked)
		.draggable_tabs(!locked)
		.windows_movable(!locked)
		// Windows can leave the game: a window dragged past the game window's edge becomes a desktop window of its
		// own (only while the view renders egui's viewports: overlay_view's render_own_window)
		.windows_leave_bounds(settings.windows_leave_game)
		// on Wayland the compositor places, moves and resizes them (no program may, or may learn where they are)
		.native_windows_placed_by_system(overlay_platform::own_windows_placed_by_system())
		.show_add_buttons(false)
		.show_window_collapse_buttons(true)
		.hidable_tab_bars(true)
		// a tab's right-click menu: off while headers are hidden, where it would only offer to show a tab bar the
		// setting hides again
		.tab_context_menus(!settings.hide_window_headers)
		.show(ctx, &viewer);
}

<* Writes the dock layout when it changed, at most every few seconds. *>
fn void save_dock_layout_now_and_then(double now) @private
{
	if (!tracker_dock_made || dock_file_path.len == 0 || now - dock_saved_at < DOCK_SAVE_INTERVAL_SECONDS) return;
	dock_saved_at = now;
	@pool()
	{
		String text = tracker_dock.to_text(tmem);
		if (text == dock_saved) return;
		if (catch file::save(dock_file_path, text)) return;
		free_owned_text(&dock_saved);
		dock_saved = text.copy(mem);
	};
}
