<*
 Showing one leaf of the dock: its tab bar (the tabs, the add / close all / collapse buttons and the tab bar's
 scroll bar) and the body of its active tab (egui_dock/src/widgets/dock_area/show/leaf.rs).

 These are methods of `DockArea` (Rust: `impl<Tab> DockArea<'_, Tab>` in show/leaf.rs). `show_leaf` is called by
 `DockArea.show` (`dock_area_show.c3`) for every leaf of every surface; the other methods are private to it.

 C3 shape of the port:
 - Rust's `fade_style: Option<(&Style, f32)>` is `egui_dock::Style* fade_style` (null for `None`) plus
   `float fade_factor`; `Option<&Style>` is a nullable `egui_dock::Style*`.
 - `preferred_width: Option<f32>` is a plain `float`, 0 for `None` (Rust only uses it as `unwrap_or(0.0)`).
 - The closures given to `Response.context_menu`, `Ui.scope_builder`, `Popup.show`, `ScrollArea.show` and
   `Frame.show` are lambdas with a small private context struct passed as `void* user`.
*>
module egui_dock;
import egui, emath;

<*
 The id of the body `Ui` of a tab: derived from the dock area id, the surface and the tab's own id, so the tab keeps
 its id when it is moved from node to node within a surface (Rust: private `fn tab_body_id`).
*>
fn Id tab_body_id(Id dock_area_id, NodePath path, Id tab_id)
	=> dock_area_id.with(leaf_tuple_salt((ulong)path.surface, "surface")).with(tab_id);

<* Rust's tuple salts such as `(path.node, "node")`: an index mixed with a tag. *>
fn IdSalt leaf_tuple_salt(ulong index, String tag)
	=> id_salt::from_int(egui::id::new(tag).with_int(index).value());

<* Copy three points into the frame allocator (`Shape::convex_polygon` and `Shape::line` don't copy their points). *>
fn Pos2[] leaf_points(Ui* ui, Pos2[] points)
{
	Pos2[] out = alloc::new_array(ui.ctx.frame_allocator(), Pos2, points.len);
	out[..] = points[..];
	return out;
}

module egui_dock::dock_state <Tab>;
import egui_dock, egui, emath, epaint, ecolor, std::math @norecurse, std::collections::list;

<* The style used this frame: the faded one if there is one, else the dock area's (Rust: `fade.unwrap_or_else(|| self.style.as_ref().unwrap())`). *>
fn egui_dock::Style* DockArea.leaf_style(&self, egui_dock::Style* fade) => fade ?: &self.style_;

<* Rust's `self.id.with((path.surface, "surface")).with((path.node, "node"))`. *>
fn Id DockArea.leaf_node_id(&self, NodePath path)
	=> self.id_.with(egui_dock::leaf_tuple_salt((ulong)path.surface, "surface")).with(egui_dock::leaf_tuple_salt((ulong)path.node, "node"));

<*
 Show the leaf at `path`: its tab bar (or the controls of a hidden tab bar) and the body of its active tab
 (Rust: `pub(super) fn show_leaf`).

 @param fade_style : "the faded style while a window fades during a drag (Rust: `Option<(&Style, f32)>`), or null"
 @param fade_factor : "the fade factor that goes with `fade_style`"
 @require self.dock_state.node_at(path).is_leaf()
*>
fn void DockArea.show_leaf(&self, Ui* ui, State* state, NodePath path, TabViewer tab_viewer, egui_dock::Style* fade_style = null, float fade_factor = 1.0f)
{
	Node* node = self.dock_state.node_at(path);
	bool collapsed = node.is_collapsed();

	Rect rect = node.rect()!!; // "This node must be a leaf"

	if (rect.width() <= 0.0f || rect.height() <= 0.0f) return;

	// C3 extension: the central node paints and senses nothing; it is only a drop target.
	if (node.is_central())
	{
		self.central_leaf(ui, state, path);
		return;
	}

	Ui node_ui = ui.new_child(ui_builder::new()
		.max_rect(rect)
		.layout(layout::top_down_justified(MIN))
		.id_salt(egui_dock::leaf_tuple_salt((ulong)path.node, "node")));
	Vec2 spacing = node_ui.spacing().item_spacing;
	node_ui.spacing_mut().item_spacing = { 0, 0 };
	node_ui.set_clip_rect(rect);

	if (node.tabs_count() == 0) return;

	bool tab_bar_hidden = self.hidable_tab_bars_ && node.leaf_.tab_bar_hidden;

	Rect tabbar_rect;
	if (!tab_bar_hidden)
	{
		tabbar_rect = self.tab_bar(&node_ui, state, path, tab_viewer, fade_style, collapsed);
	}
	else
	{
		// use the top margin of the tab body as a tab bar
		egui_dock::Style* style = self.leaf_style(fade_style);
		TabBodyStyle* body = &style.tab.tab_body;
		float drag_height = body.has_hidden_tab_bar_drag_height ? body.hidden_tab_bar_drag_height : (float)body.inner_margin.top;
		Vec2 drag_size = { node_ui.available_width(), drag_height };
		tabbar_rect = rect::from_min_size(node_ui.cursor().min, drag_size);
	}
	self.tab_body(&node_ui, state, path, tab_viewer, spacing, tabbar_rect, fade_style, fade_factor, collapsed);

	if (tab_bar_hidden) self.hidden_tab_bar_controls(&node_ui, state, path, tabbar_rect, fade_style);

	// The tab viewer may have changed the dock: look the leaf up again.
	LeafNode* leaf = self.dock_state.node_at(path).get_leaf()!!; // "This node must be a leaf here"
	for (sz tab_index = 0; tab_index < leaf.tabs_.len(); tab_index++)
	{
		if (tab_viewer.call_force_close(leaf.tab_at((TabIndex)tab_index)))
		{
			self.to_remove.push(tab_removal::tab(tab_path::from_node_path(path, (TabIndex)tab_index), true));
		}
	}
}

<*
 C3 extension: the central node at `path` (see `Tree.enable_central_node`). It adds no widget and paints nothing:
 its `viewport` becomes its rect, and it records itself as the drop target while a tab is dragged over it.
*>
fn void DockArea.central_leaf(&self, Ui* ui, State* state, NodePath path)
{
	LeafNode* leaf = &self.dock_state.node_at(path).leaf_;
	leaf.viewport = leaf.rect_;
	// As in `tab_body`: `rect.contains` rather than a response, as the dragged tab covers the responses.
	if (!state.has_last_hover_pos || !state.has_drag_start || !leaf.rect_.contains(state.last_hover_pos)) return;
	HoverData hover_data = { .rect = leaf.rect_, .dst = tree_component::node(path) };
	ui.ctx.data().insert_temp(self.id_.with("hover_data"), hover_data);
}

<* The context of the hidden tab bar's context menu. *>
struct HiddenTabBarMenu @private
{
	DockArea* area;
	NodePath path;
}

<*
 Draws controls for the hidden tab bar: a triangle button to show it,
 a right-click context menu, and drag handling on the top margin.
*>
fn void DockArea.hidden_tab_bar_controls(&self, Ui* ui, State* state, NodePath path, Rect tabbar_rect, egui_dock::Style* fade_style)
{
	egui_dock::Style* style = self.leaf_style(fade_style);
	float btn_size = style.buttons.show_tab_bar_size;
	float btn_expand = style.buttons.show_tab_bar_hover_expand;
	Color32 btn_color = style.buttons.show_tab_bar_color;
	Color32 btn_active_color = style.buttons.show_tab_bar_active_color;

	// register the drag area first so the button takes priority over it
	Id drag_id = self.leaf_node_id(path).with("hidden_tab_bar_drag");
	Response drag_response = ui.interact(tabbar_rect, drag_id, egui::SENSE_CLICK_AND_DRAG);

	// triangle button in the top-left corner to show the tab bar
	Rect btn_rect = rect::from_min_size(tabbar_rect.left_top(), { btn_size, btn_size });
	Id btn_id = self.leaf_node_id(path).with("show_tab_bar_btn");
	Response btn_response = ui.interact(btn_rect, btn_id, egui::SENSE_CLICK);
	btn_response.widget_info_of(widget_info::labeled(Role.BUTTON, ui.is_enabled(),
		self.dock_state.translations.tab_context_menu.show_tab_bar_button));
	Rect draw_rect = btn_rect;
	Color32 color = btn_color;
	if (btn_response.hovered())
	{
		draw_rect = rect::from_min_size(btn_rect.left_top(), { btn_size + btn_expand, btn_size + btn_expand });
		color = btn_active_color;
	}
	ui.painter.add(shape::convex_polygon(egui_dock::leaf_points(ui, { draw_rect.left_top(), draw_rect.right_top(), draw_rect.left_bottom() }),
		color, stroke::NONE));
	if (btn_response.clicked())
	{
		self.dock_state.node_at(path).leaf_.tab_bar_hidden = false;
	}

	bool on_button = btn_response.hovered() || btn_response.clicked();

	// right-click context menu to show the tab bar
	if (self.tab_context_menus_ && !on_button)
	{
		HiddenTabBarMenu menu = { self, path };
		drag_response.context_menu(fn void(Ui* ui, void* user)
		{
			HiddenTabBarMenu* menu = user;
			if (ui.button(menu.area.dock_state.translations.tab_context_menu.show_tab_bar_button).clicked())
			{
				menu.area.dock_state.node_at(menu.path).leaf_.tab_bar_hidden = false;
				ui.close();
			}
		}, &menu);
	}

	// allow tab to be draggable via the top margin of the tab body

	TabBodyStyle* body = &style.tab.tab_body;
	bool drag_enabled = !body.has_hidden_tab_bar_drag_height || body.hidden_tab_bar_drag_height > 0.0f;
	if (self.draggable_tabs_ && drag_enabled && !on_button)
	{
		if (drag_response.hovered()) ui.ctx.set_cursor_icon(GRAB);
		bool is_being_dragged = ui.ctx.is_being_dragged(drag_id) && ui.input().pointer.is_decidedly_dragging();
		if (is_being_dragged)
		{
			ui.ctx.set_cursor_icon(GRABBING);
			TabIndex active = self.dock_state.node_at(path).leaf_.active;
			(void)self.try_initiate_tab_drag(ui, state, path, active);
		}
	}
}

<* Draws the tab bar of the leaf at `path` and returns its rect (Rust: `fn tab_bar`). *>
fn Rect DockArea.tab_bar(&self, Ui* ui, State* state, NodePath path, TabViewer tab_viewer, egui_dock::Style* fade_style, bool collapsed)
{
	assert(self.dock_state.node_at(path).is_leaf());

	egui_dock::Style* style = self.leaf_style(fade_style);
	Rect tabbar_outer_rect;
	Response tabbar_response = ui.allocate_exact_size({ ui.available_width(), style.tab_bar.height }, egui::SENSE_HOVER, &tabbar_outer_rect);
	// C3 styling framework: a rich `dock_tab_bar` look (a gradient, a shadow, borders) is painted by the framework; its
	// bottom border is the line under the tabs (`TabBarStyle.hline_color`).
	WidgetLook* bar_look = null;
	if (!fade_style && ui.ctx.has_style_sheet())
	{
		WidgetVisuals wv = {
			.bg_fill = style.tab_bar.bg_fill, .weak_bg_fill = style.tab_bar.bg_fill, .corner_radius = style.tab_bar.corner_radius,
			.fg_stroke = { 1.0f, ui.visuals().text_color() },
		};
		bar_look = ui.style_widget(DOCK_TAB_BAR, &tabbar_response, &wv);
		bar_look.v.border_width[2] = 0.0f;
		bar_look.v.border_color[2] = bar_look.v.border_color[0];
		if (!bar_look.is_rich()) bar_look = null;
	}
	if (bar_look)
	{
		ui.paint_look(bar_look, tabbar_outer_rect);
	}
	else
	{
		ui.painter.rect_filled(tabbar_outer_rect, style.tab_bar.corner_radius, style.tab_bar.bg_fill);
	}

	tabbar_outer_rect = tabbar_outer_rect - style.tab_bar.inner_margin;

	float available_width = tabbar_outer_rect.width();
	float scroll_bar_width = available_width;
	if (available_width == 0.0f) return tabbar_outer_rect;

	// Reserve space for the buttons at the ends of the tab bar.

	if (self.show_add_buttons_) available_width -= egui_dock::style::TAB_ADD_BUTTON_SIZE;

	if (self.show_leaf_close_all_buttons_) available_width -= egui_dock::style::TAB_CLOSE_ALL_BUTTON_SIZE;

	if (self.show_leaf_collapse_buttons_) available_width -= egui_dock::style::TAB_COLLAPSE_BUTTON_SIZE;

	float actual_width;
	bool tab_hovered;
	{
		LeafNode* leaf = self.dock_state.leaf_mut(path)!!; // "This node must be a leaf"

		float collapse_offset = self.show_leaf_collapse_buttons_ ? egui_dock::style::TAB_COLLAPSE_BUTTON_SIZE : 0.0f;
		Rect tabbar_inner_rect = rect::from_min_size(
			tabbar_outer_rect.min + (Vec2){ leaf.scroll, 0.0f } + (Vec2){ collapse_offset, 0.0f },
			{ tabbar_outer_rect.width(), tabbar_outer_rect.height() });

		Ui tabs_ui = ui.new_child(ui_builder::new()
			.max_rect(tabbar_inner_rect)
			.layout(layout::left_to_right(CENTER))
			.id_salt("tabs"));

		Rect clip_rect = tabbar_outer_rect;
		clip_rect.set_width(available_width);
		if (self.show_leaf_collapse_buttons_)
		{
			clip_rect = clip_rect.translate({ egui_dock::style::TAB_COLLAPSE_BUTTON_SIZE, 0.0f });
		}
		tabs_ui.set_clip_rect(clip_rect);

		// Desired size for tabs in "expanded" mode (0: none).
		float prefered_width = style.tab_bar.fill_tab_bar ? available_width / (float)leaf.tabs_.len() : 0.0f;

		tab_hovered = self.tabs(&tabs_ui, state, path, tab_viewer, tabbar_outer_rect, prefered_width, fade_style);

		// Draw hline from tab end to edge of tab bar.
		float px = 1.0f / ui.ctx.pixels_per_point();
		style = self.leaf_style(fade_style);

		ui.painter.hline(rangef::new(math::min(tabs_ui.min_rect().right(), clip_rect.right()), tabbar_outer_rect.right()),
			tabbar_outer_rect.bottom() - px, stroke::new(px, style.tab_bar.hline_color));

		// Add button at the ends of the tab bar.
		if (self.show_add_buttons_)
		{
			float offset;
			switch (style.buttons.add_tab_align)
			{
				case LEFT: offset = math::max(clip_rect.width() - tabs_ui.min_rect().width(), 0.0f);
				case RIGHT: offset = 0.0f;
			}
			if (self.show_leaf_close_all_buttons_) offset += egui_dock::style::TAB_CLOSE_ALL_BUTTON_SIZE;
			self.tab_plus(ui, path, tab_viewer, tabbar_outer_rect, offset, fade_style);
		}

		if (self.show_leaf_close_all_buttons_)
		{
			// Current leaf contains non-closable tabs.
			bool disabled = false;
			leaf = self.dock_state.leaf_mut(path)!!; // "This node must be a leaf"
			for (sz i = 0; i < leaf.tabs_.len(); i++)
			{
				if (!tab_viewer.call_is_closeable(leaf.tab_at((TabIndex)i))) disabled = true;
			}

			// Current window contains non-closable tabs.
			bool close_window_disabled = disabled;
			if (!close_window_disabled)
			{
				foreach (&n : self.dock_state.tree_at(path.surface).iter_mut())
				{
					if (n.kind != LEAF) continue;
					for (sz i = 0; i < n.leaf_.tabs_.len(); i++)
					{
						if (!tab_viewer.call_is_closeable(n.leaf_.tab_at((TabIndex)i))) close_window_disabled = true;
					}
				}
			}

			self.tab_close_all(ui, path, tabbar_outer_rect, fade_style, disabled, close_window_disabled);
		}

		if (self.show_leaf_collapse_buttons_)
		{
			self.tab_collapse(ui, path, tabbar_outer_rect, fade_style, collapsed);
		}

		actual_width = tabs_ui.min_rect().width();
	}

	self.tab_bar_scroll(ui, state, path, actual_width, available_width, scroll_bar_width, &tabbar_response, tab_hovered, fade_style);

	return tabbar_outer_rect;
}

<* The arguments and results of `tab_title` when it is called inside `Ui.scope_builder` for a dragged tab. *>
struct TabTitleCall @private
{
	DockArea* area;
	TabStyle* tab_style;
	Id id;
	WidgetText label;
	bool focused;
	bool active;
	bool is_being_dragged;
	float preferred_width;
	bool show_close_button;
	egui_dock::Style* fade;
}

<* The context of a tab's context menu. *>
struct TabContextMenu @private
{
	DockArea* area;
	TabViewer tab_viewer;
	NodePath path;
	TabIndex tab_index;
	bool is_lonely_tab;
	bool show_close_button;
}

<* The context of the tooltip that shows a tab's name on hover. *>
struct TabNameTooltip @private
{
	TabViewer tab_viewer;
	Tab* tab;
}

<* Draws the tabs of the leaf at `path`; returns whether one of them is hovered (Rust: `fn tabs`). *>
fn bool DockArea.tabs(&self, Ui* tabs_ui, State* state, NodePath path, TabViewer tab_viewer, Rect tabbar_outer_rect,
	float preferred_width, egui_dock::Style* fade)
{
	bool tab_hovered = false;

	assert(self.dock_state.node_at(path).is_leaf());

	NodePath? focused = self.dock_state.focused_leaf();
	bool path_is_focused = @ok(focused) && (focused ?? path) == path;
	sz tabs_len = self.dock_state.node_at(path).tabs_count();

	for (sz i = 0; i < tabs_len; i++)
	{
		Id id = self.leaf_node_id(path).with(egui_dock::leaf_tuple_salt((ulong)i, "tab"));
		TabIndex tab_index = (TabIndex)i;
		bool is_being_dragged = tabs_ui.ctx.is_being_dragged(id)
			&& tabs_ui.input().pointer.is_decidedly_dragging()
			&& self.draggable_tabs_;

		if (is_being_dragged) tabs_ui.ctx.set_cursor_icon(GRABBING);

		bool is_active;
		WidgetText label;
		TabStyle tab_style;
		bool closeable;
		{
			LeafNode* leaf = self.dock_state.node_at(path).get_leaf_mut()!!; // "This node must be a leaf"
			egui_dock::Style* style = self.leaf_style(fade);
			Tab* tab = leaf.tab_at(tab_index);
			is_active = leaf.active == tab_index || is_being_dragged;
			label = tab_viewer.title(tab);
			tab_style = tab_viewer.call_tab_style_override(tab, &style.tab) ?? style.tab;
			closeable = tab_viewer.call_is_closeable(tab);
		}

		bool show_close_button = self.show_close_buttons_ && closeable;

		Response response;
		Id title_id;
		if (is_being_dragged)
		{
			LayerId layer_id = layer_id::new(TOOLTIP, id);
			TabTitleCall call = {
				.area = self,
				.tab_style = &tab_style,
				.id = id,
				.label = label,
				.focused = is_active && path_is_focused,
				.active = is_active,
				.is_being_dragged = is_being_dragged,
				.preferred_width = preferred_width,
				.show_close_button = show_close_button,
				.fade = fade,
			};
			Response scope_response = tabs_ui.scope_builder(ui_builder::new().layer_id(layer_id), fn void(Ui* ui, void* user)
			{
				TabTitleCall* call = user;
				(void)call.area.tab_title(ui, call.tab_style, call.id, call.label, call.focused, call.active,
					call.is_being_dragged, call.preferred_width, call.show_close_button, call.fade);
			}, &call).response;
			title_id = scope_response.id;

			response = tabs_ui.interact(scope_response.rect, id.with("dragged"), egui::SENSE_CLICK_AND_DRAG);

			if (try delta = self.try_initiate_tab_drag(tabs_ui, state, path, tab_index))
			{
				tabs_ui.ctx.transform_layer_shapes(layer_id, ts_transform::new(delta, 1.0f));
			}
		}
		else
		{
			if (i != 0) tabs_ui.allocate_space({ tab_style.spacing, 0.0f });
			Response close_response;
			response = self.tab_title(tabs_ui, &tab_style, id, label, is_active && path_is_focused, is_active,
				is_being_dragged, preferred_width, show_close_button, fade, &close_response);
			title_id = response.id;
			bool close_clicked = show_close_button && close_response.clicked();
			bool is_lonely_tab = self.dock_state.tree_at(path.surface).num_tabs() == 1;

			if (self.show_tab_name_on_hover_)
			{
				TabNameTooltip tooltip = { tab_viewer, self.dock_state.node_at(path).leaf_.tab_at(tab_index) };
				response = response.on_hover_ui(fn void(Ui* ui, void* user)
				{
					TabNameTooltip* tooltip = user;
					label::from_rich(tooltip.tab_viewer.title(tooltip.tab)).ui(ui);
				}, &tooltip);
			}

			if (self.tab_context_menus_)
			{
				TabContextMenu menu = {
					.area = self,
					.tab_viewer = tab_viewer,
					.path = path,
					.tab_index = tab_index,
					.is_lonely_tab = is_lonely_tab,
					.show_close_button = show_close_button,
				};
				response.context_menu(fn void(Ui* ui, void* user)
				{
					TabContextMenu* menu = user;
					DockArea* self = menu.area;
					NodePath path = menu.path;
					TabIndex tab_index = menu.tab_index;
					Translations* translations = &self.dock_state.translations;
					LeafNode* leaf = self.dock_state.node_at(path).get_leaf_mut()!!; // "This node must be a leaf"
					Tab* tab = leaf.tab_at(tab_index);

					menu.tab_viewer.call_context_menu(ui, tab, path);
					if ((path.surface.is_main() || !menu.is_lonely_tab)
						&& menu.tab_viewer.call_allowed_in_windows(tab)
						&& ui.button(translations.tab_context_menu.eject_button).clicked())
					{
						self.to_detach.push(tab_path::from_node_path(path, tab_index));
						ui.close();
					}
					if (menu.show_close_button && ui.button(translations.tab_context_menu.close_button).clicked())
					{
						switch (menu.tab_viewer.call_on_close(tab))
						{
							case CLOSE:
								self.to_remove.push(tab_removal::tab(tab_path::from_node_path(path, tab_index), false));
							case FOCUS:
								leaf.active = tab_index;
								self.has_new_focused = true;
								self.new_focused = path;
							case IGNORE:
								break;
						}
						ui.close();
					}
					if (self.hidable_tab_bars_ && ui.button(translations.tab_context_menu.hide_tab_bar_button).clicked())
					{
						leaf.tab_bar_hidden = true;
					}
				}, &menu);
			}

			if (close_clicked)
			{
				self.to_remove.push(tab_removal::tab(tab_path::from_node_path(path, tab_index), false));
			}

			if (state.has_last_hover_pos)
			{
				// Use response.rect.contains instead of
				// response.hovered as the dragged tab covers
				// the underlying tab
				// C3: not over the leaves of a floating window being dragged (`window_drag_docks`).
				if (state.has_drag_start && response.rect.contains(state.last_hover_pos) && !state.is_dragged_window(path))
				{
					self.has_tab_hover_rect = true;
					self.tab_hover_rect = response.rect;
					self.tab_hover_index = tab_index;
				}
			}
		}

		if (response.hovered()) tab_hovered = true;

		// Paint hline below each tab unless its active (or option says otherwise).
		LeafNode* leaf = self.dock_state.leaf_mut(path)!!;
		Tab* tab = leaf.tab_at(tab_index);
		egui_dock::Style* style = self.leaf_style(fade);
		TabStyle tab_style_now = tab_viewer.call_tab_style_override(tab, &style.tab) ?? style.tab;

		if (!is_active || tab_style_now.hline_below_active_tab_name)
		{
			float px = 1.0f / tabs_ui.ctx.pixels_per_point();
			tabs_ui.painter.hline(response.rect.x_range(), tabbar_outer_rect.bottom() - px, stroke::new(px, style.tab_bar.hline_color));
		}

		if (response.clicked()
			|| (tabs_ui.ctx.memory().has_focus(title_id)
				&& (tabs_ui.input().key_pressed(ENTER) || tabs_ui.input().key_pressed(SPACE))))
		{
			leaf.active = tab_index;
			self.has_new_focused = true;
			self.new_focused = path;
		}

		tab_viewer.call_on_tab_button(tab, &response);

		if (self.show_close_buttons_ && tab_viewer.call_is_closeable(tab) && response.middle_clicked())
		{
			self.to_remove.push(tab_removal::tab(tab_path::from_node_path(path, tab_index), false));
		}
	}

	return tab_hovered;
}

<* The context of the add button's popup. *>
struct TabAddPopup @private
{
	TabViewer tab_viewer;
	NodePath path;
}

<* Draws the tab add button. *>
fn void DockArea.tab_plus(&self, Ui* ui, NodePath path, TabViewer tab_viewer, Rect tabbar_outer_rect, float offset, egui_dock::Style* fade_style)
{
	Rect rect = rect::from_min_max(
		tabbar_outer_rect.right_top() - (Vec2){ egui_dock::style::TAB_ADD_BUTTON_SIZE + offset, 0.0f },
		tabbar_outer_rect.right_bottom() - (Vec2){ offset, 2.0f });

	Ui button_ui = ui.new_child(ui_builder::new()
		.max_rect(rect)
		.layout(layout::left_to_right(CENTER))
		.id_salt(egui_dock::leaf_tuple_salt((ulong)path.node, "tab_add")));

	Response response = button_ui.allocate_exact_size(button_ui.available_size(), egui::SENSE_CLICK, &rect);

	response = response.on_hover_cursor(POINTING_HAND);
	response.widget_info_of(widget_info::labeled(Role.BUTTON, button_ui.is_enabled(), self.dock_state.translations.accessibility.add_button));

	egui_dock::Style* style = self.leaf_style(fade_style);
	Color32 color;
	if (response.hovered() || response.has_focus())
	{
		button_ui.painter.rect_filled(rect, corner_radius::ZERO, style.buttons.add_tab_bg_fill);
		color = style.buttons.add_tab_active_color;
	}
	else
	{
		color = style.buttons.add_tab_color;
	}

	Rect plus_rect = rect;

	egui_dock::rect_set_size_centered(&plus_rect, { egui_dock::style::TAB_ADD_PLUS_SIZE, egui_dock::style::TAB_ADD_PLUS_SIZE });

	button_ui.painter.line_segment(plus_rect.center_top(), plus_rect.center_bottom(), stroke::new(1.0f, color));
	button_ui.painter.line_segment(plus_rect.right_center(), plus_rect.left_center(), stroke::new(1.0f, color));

	// Draw button left border.
	button_ui.painter.vline(rect.left(), rect.y_range(),
		stroke::new(1.0f / button_ui.ctx.pixels_per_point(), style.buttons.add_tab_border_color));

	Id popup_id = button_ui.scope_id().with("tab_add_popup");
	if (self.show_add_popup_)
	{
		TabAddPopup popup = { tab_viewer, path };
		popup::from_toggle_button_response(&response)
			.id(popup_id)
			.close_behavior(CLOSE_ON_CLICK_OUTSIDE)
			.show(fn void(Ui* ui, void* user)
			{
				TabAddPopup* popup = user;
				popup.tab_viewer.call_add_popup(ui, popup.path);
			}, &popup);
	}

	if (response.clicked()) tab_viewer.call_on_add(path);
}

<* The context of the close all button's context menu. *>
struct CloseAllMenu @private
{
	DockArea* area;
	NodePath path;
	bool close_window_disabled;
}

<* Draws the close all button. *>
fn void DockArea.tab_close_all(&self, Ui* ui, NodePath path, Rect tabbar_outer_rect, egui_dock::Style* fade_style, bool disabled, bool close_window_disabled)
{
	Rect rect = rect::from_min_max(
		tabbar_outer_rect.right_top() - (Vec2){ egui_dock::style::TAB_CLOSE_ALL_BUTTON_SIZE, 0.0f },
		tabbar_outer_rect.right_bottom() - (Vec2){ 0.0f, 2.0f });

	Ui button_ui = ui.new_child(ui_builder::new()
		.max_rect(rect)
		.layout(layout::left_to_right(CENTER))
		.id_salt(egui_dock::leaf_tuple_salt((ulong)path.node, "tab_close_all")));

	Response response = button_ui.allocate_exact_size(button_ui.available_size(), egui::SENSE_CLICK, &rect);

	egui_dock::Style* style = self.leaf_style(fade_style);

	// Whether we're on "secondary button mode" due to modifier keys
	bool on_secondary_button = self.is_on_secondary_button(path.surface, &button_ui, &response);

	{
		Translations* translations = &self.dock_state.translations;
		String label = on_secondary_button ? translations.leaf.close_all_button : translations.accessibility.close_all_button;
		bool enabled = on_secondary_button ? !close_window_disabled : !disabled;
		response.widget_info_of(widget_info::labeled(Role.BUTTON, button_ui.is_enabled() && enabled, label));
	}

	Color32 stroke_color;
	if (disabled)
	{
		stroke_color = style.buttons.close_all_tabs_disabled_color;
	}
	else if (response.hovered() || response.has_focus())
	{
		if (!(close_window_disabled && on_secondary_button))
		{
			button_ui.painter.rect_filled(rect, corner_radius::ZERO, style.buttons.close_all_tabs_bg_fill);
		}
		stroke_color = style.buttons.close_all_tabs_active_color;
	}
	else
	{
		stroke_color = style.buttons.close_all_tabs_color;
	}

	Rect close_all_rect = rect;

	egui_dock::rect_set_size_centered(&close_all_rect, { egui_dock::style::TAB_CLOSE_ALL_SIZE, egui_dock::style::TAB_CLOSE_ALL_SIZE });

	if (!disabled) response = response.on_hover_cursor(POINTING_HAND);

	if (on_secondary_button)
	{
		// Close the entire window
		if (close_window_disabled)
		{
			stroke_color = style.buttons.close_all_tabs_disabled_color;
			response = response
				.on_hover_cursor(NOT_ALLOWED)
				.on_hover_text(self.dock_state.translations.leaf.close_all_button_disabled_tooltip);
		}
		draw_close_window_symbol(&button_ui, stroke_color, close_all_rect);
	}
	else
	{
		// Close all tabs in this leaf
		if (!disabled)
		{
			if (!path.surface.is_main() && self.secondary_button_context_menu_)
			{
				CloseAllMenu menu = { self, path, close_window_disabled };
				response.context_menu(fn void(Ui* ui, void* user)
				{
					ui.add_enabled_ui(!((CloseAllMenu*)user).close_window_disabled, fn void(Ui* ui, void* user)
					{
						CloseAllMenu* menu = user;
						LeafTranslations* leaf = &menu.area.dock_state.translations.leaf;
						if (ui.button(leaf.close_all_button)
							.on_disabled_hover_text(leaf.close_all_button_disabled_tooltip)
							.clicked())
						{
							menu.area.to_remove.push(tab_removal::window(menu.path.surface));
						}
					}, user);
				}, &menu);
			}
		}
		else
		{
			response = response
				.on_hover_cursor(NOT_ALLOWED)
				.on_hover_text(self.dock_state.translations.leaf.close_button_disabled_tooltip);
		}

		if (response.clicked())
		{
			if (on_secondary_button)
			{
				if (!close_window_disabled) self.to_remove.push(tab_removal::window(path.surface));
			}
			else if (!disabled)
			{
				self.to_remove.push(tab_removal::node(path));
			}
		}

		button_ui.painter.line_segment(close_all_rect.left_top(), close_all_rect.right_bottom(), stroke::new(1.0f, stroke_color));
		button_ui.painter.line_segment(close_all_rect.right_top(), close_all_rect.left_bottom(), stroke::new(1.0f, stroke_color));
	}

	// Draw button left border.
	button_ui.painter.vline(rect.left(), rect.y_range(),
		stroke::new(1.0f / button_ui.ctx.pixels_per_point(), style.buttons.close_all_tabs_border_color));

	if (!disabled && !on_secondary_button)
	{
		response = self.show_tooltip_hints(path.surface, response);
	}
}

<* The context of the collapse button's context menu. *>
struct CollapseMenu @private
{
	DockArea* area;
	SurfaceIndex surface;
}

<* Draws the collapse button. *>
fn void DockArea.tab_collapse(&self, Ui* ui, NodePath path, Rect tabbar_outer_rect, egui_dock::Style* fade_style, bool collapsed)
{
	Rect rect = rect::from_min_max(
		tabbar_outer_rect.left_top(),
		tabbar_outer_rect.left_bottom() + (Vec2){ egui_dock::style::TAB_COLLAPSE_BUTTON_SIZE, 0.0f });

	Ui button_ui = ui.new_child(ui_builder::new()
		.max_rect(rect)
		.layout(layout::left_to_right(CENTER))
		.id_salt(egui_dock::leaf_tuple_salt((ulong)path.node, "tab_collapse")));

	Response response = button_ui.allocate_exact_size(button_ui.available_size(), egui::SENSE_CLICK, &rect);

	response = response.on_hover_cursor(POINTING_HAND);

	egui_dock::Style* style = self.leaf_style(fade_style);

	// Whether we're on "secondary button mode" due to modifier keys
	bool on_secondary_button = self.is_on_secondary_button(path.surface, &button_ui, &response);

	{
		Translations* translations = &self.dock_state.translations;
		String label;
		if (on_secondary_button)
		{
			label = translations.leaf.minimize_button;
		}
		else if (collapsed)
		{
			label = translations.accessibility.expand_button;
		}
		else
		{
			label = translations.accessibility.collapse_button;
		}
		response.widget_info_of(widget_info::labeled(Role.BUTTON, button_ui.is_enabled(), label));
	}

	Color32 color;
	if (response.hovered() || response.has_focus())
	{
		button_ui.painter.rect_filled(rect, corner_radius::ZERO, style.buttons.collapse_tabs_bg_fill);
		color = style.buttons.collapse_tabs_active_color;
	}
	else
	{
		color = style.buttons.collapse_tabs_color;
	}

	Rect arrow_rect = rect;
	egui_dock::rect_set_size_centered(&arrow_rect, { egui_dock::style::TAB_COLLAPSE_ARROW_SIZE, egui_dock::style::TAB_COLLAPSE_ARROW_SIZE });

	if (on_secondary_button)
	{
		// Collapse the entire window
		draw_chevron_down(&button_ui, style, color, arrow_rect);
	}
	else
	{
		// Draw arrow.
		draw_arrow(collapsed, &button_ui, color, arrow_rect);
	}

	// Draw button right border.
	button_ui.painter.vline(rect.right(), rect.y_range(),
		stroke::new(1.0f / button_ui.ctx.pixels_per_point(), style.buttons.collapse_tabs_border_color));

	if (response.clicked())
	{
		if (on_secondary_button)
		{
			self.window_toggle_minimized(path.surface);
		}
		else
		{
			self.dock_state.node_at(path).set_collapsed(!collapsed);
			self.dock_state.tree_at(path.surface).node_update_collapsed(path.node);
			self.window_update_collapsed(path);
		}
	}

	if (!path.surface.is_main() && self.secondary_button_context_menu_)
	{
		CollapseMenu menu = { self, path.surface };
		response.context_menu(fn void(Ui* ui, void* user)
		{
			CollapseMenu* menu = user;
			if (ui.button(menu.area.dock_state.translations.leaf.minimize_button).clicked())
			{
				ui.close();
				menu.area.window_toggle_minimized(menu.surface);
			}
		}, &menu);
	}

	if (!on_secondary_button) (void)self.show_tooltip_hints(path.surface, response);
}

<* Adds the secondary button hint to the tooltip of a button of a window's tab bar (Rust: `fn show_tooltip_hints`). *>
fn Response DockArea.show_tooltip_hints(&self, SurfaceIndex surface_index, Response response)
{
	if (!surface_index.is_main()
		&& self.show_secondary_button_hint_
		&& (self.secondary_button_context_menu_ || self.secondary_button_on_modifier_))
	{
		LeafTranslations* leaf = &self.dock_state.translations.leaf;
		String hint;
		if (self.secondary_button_context_menu_ && self.secondary_button_on_modifier_)
		{
			hint = leaf.minimize_button_modifier_menu_hint;
		}
		else if (self.secondary_button_context_menu_)
		{
			hint = leaf.minimize_button_menu_hint;
		}
		else
		{
			hint = leaf.minimize_button_modifier_hint;
		}
		return response.on_hover_text(hint);
	}
	return response;
}

<* Whether the button of `response` acts as its secondary button (the modifiers are held on a window's tab bar). *>
fn bool DockArea.is_on_secondary_button(&self, SurfaceIndex surface_index, Ui* ui, Response* response)
{
	return !surface_index.is_main()
		&& self.secondary_button_on_modifier_
		&& ui.input().modifiers.matches_logically(self.secondary_button_modifiers_)
		&& (response.hovered() || response.has_focus() || response.is_pointer_button_down_on());
}

<* Draws the "close window" symbol of the close all button in secondary mode. *>
fn void draw_close_window_symbol(Ui* ui, Color32 stroke_color, Rect close_all_rect) @private
{
	ui.painter.add(shape::line(egui_dock::leaf_points(ui, {
		close_all_rect.right_center().lerp(close_all_rect.right_bottom(), 0.5f),
		close_all_rect.right_bottom(),
		close_all_rect.left_bottom(),
		close_all_rect.left_top(),
		close_all_rect.center_top().lerp(close_all_rect.left_top(), 0.5f),
	}), stroke::new(1.0f, stroke_color)));
	ui.painter.line_segment(close_all_rect.center_top(), close_all_rect.right_center(), stroke::new(1.0f, stroke_color));
	ui.painter.line_segment(close_all_rect.center(), close_all_rect.right_top(), stroke::new(1.0f, stroke_color));
}

<*
 Checks if a drag has exceeded the movement threshold, and if so,
 stores DragData for the given tab. Returns the drag delta if stored (else `NOT_FOUND`).
*>
fn Vec2? DockArea.try_initiate_tab_drag(&self, Ui* ui, State* state, NodePath path, TabIndex tab_index)
{
	Pos2 pointer_pos = ui.ctx.pointer_interact_pos()!;
	if (!state.has_drag_start)
	{
		state.has_drag_start = true;
		state.drag_start = pointer_pos;
	}
	Vec2 delta = pointer_pos - state.drag_start;
	if (math::abs(delta.x) > 30.0f || math::abs(delta.y) > 6.0f)
	{
		DragData drag_data = {
			.src = tree_component::tab(tab_path::from_node_path(path, tab_index)),
			.rect = self.dock_state.node_at(path).rect()!!,
		};
		ui.ctx.data().insert_temp(self.id_.with("drag_data"), drag_data);
		return delta;
	}
	return egui_dock::NOT_FOUND~;
}

<* Draws the arrow of the collapse button: rightwards when collapsed, else downwards. *>
fn void draw_arrow(bool collapsed, Ui* ui, Color32 color, Rect arrow_rect) @private
{
	Pos2[] points;
	if (collapsed)
	{
		// Arrow pointing rightwards.
		points = egui_dock::leaf_points(ui, { arrow_rect.left_top(), arrow_rect.right_center(), arrow_rect.left_bottom() });
	}
	else
	{
		// Arrow pointing downwards.
		points = egui_dock::leaf_points(ui, { arrow_rect.left_top(), arrow_rect.right_top(), arrow_rect.center_bottom() });
	}
	ui.painter.add(shape::convex_polygon(points, color, stroke::NONE));
}

<* Draws the "minimize window" chevron of the collapse button in secondary mode. *>
fn void draw_chevron_down(Ui* ui, egui_dock::Style* style, Color32 color, Rect arrow_rect) @private
{
	ui.painter.add(shape::convex_polygon(
		// Arrow pointing downwards.
		egui_dock::leaf_points(ui, { arrow_rect.left_top(), arrow_rect.right_top(), arrow_rect.center() }),
		color,
		stroke::NONE));

	// Chevron pointing downwards.
	ui.painter.add(shape::convex_polygon(
		egui_dock::leaf_points(ui, { arrow_rect.left_center(), arrow_rect.right_center(), arrow_rect.center_bottom() }),
		color,
		stroke::NONE));
	Color32 bg = style.buttons.minimize_window_bg_fill;
	ui.painter.add(shape::convex_polygon(
		egui_dock::leaf_points(ui, {
			arrow_rect.left_center().lerp(arrow_rect.right_center(), 0.25f),
			arrow_rect.left_center().lerp(arrow_rect.right_center(), 0.75f),
			arrow_rect.center().lerp(arrow_rect.center_bottom(), 0.5f),
		}),
		bg,
		stroke::NONE));
}

<* Updates the collapsed state of the node and its parents. *>
fn void DockArea.window_update_collapsed(&self, NodePath path)
{
	Tree* surface = self.dock_state.tree_at(path.surface);
	bool collapsed = surface.node_at(path.node).is_collapsed();
	if (!collapsed)
	{
		if (try window_state = self.dock_state.get_window_state_mut(path.surface))
		{
			window_state.set_new(true);
		}
	}
	else if (try root = surface.root_node())
	{
		if (!root.is_collapsed()) return;
		float surface_height = root.rect()!!.height();
		if (try window_state = self.dock_state.get_window_state_mut(path.surface))
		{
			window_state.set_expanded_height(surface_height);
		}
	}
}

<*
 Draws the title of a tab and its close button.

 * `active` means "the tab that is opened in the parent panel".
 * `focused` means "the tab that was last interacted with".

 Returns the main button response; the response of the close button, if any, goes to `close_response`
 (Rust returns `(Response, Option<Response>)`).
*>
fn Response DockArea.tab_title(&self, Ui* ui, TabStyle* tab_style, Id id, WidgetText label, bool focused, bool active,
	bool is_being_dragged, float preferred_width, bool show_close_button, egui_dock::Style* fade, Response* close_response = null)
{
	egui_dock::Style* style = self.leaf_style(fade);
	String title = label.text();
	// C3 styling framework: the title's font, padding and width (the BUTTON font and 8 left and right without a stylesheet).
	egui_dock::TabTitleLayout layout = egui_dock::tab_title_layout(ui, active, focused);
	Galley* galley = label.into_galley(ui, null, float::inf, layout.font);
	float text_width = galley.size().x + layout.padding[3] + layout.padding[1];
	float close_button_size = show_close_button ? math::min(egui_dock::style::TAB_CLOSE_BUTTON_SIZE, style.tab_bar.height) : 0.0f;

	// Compute total width of the tab bar.
	float minimum_width = math::max(tab_style.has_minimum_width ? tab_style.minimum_width : 0.0f, text_width + close_button_size);
	if (layout.width > 0.0f) minimum_width = layout.width;
	float tab_width = math::max(preferred_width, minimum_width);

	Rect tab_rect = ui.allocate_space({ tab_width, ui.available_height() });
	Response response = ui.interact(tab_rect, id, egui::SENSE_CLICK_AND_DRAG);
	response.widget_info_of(widget_info::selected(Role.BUTTON, ui.is_enabled(), active, title));
	AccessKitNode* node = ui.ctx.accesskit_node_builder(response.id);
	if (node)
	{
		node.set_role(Role.TAB);
		node.set_selected(active);
		node.clear_toggled();
	}
	if (!@ok(ui.ctx.dragged_id()) && self.draggable_tabs_)
	{
		response = response.on_hover_cursor(GRAB);
	}

	TabInteractionStyle* interaction;
	if (focused || is_being_dragged)
	{
		interaction = response.has_focus() ? &tab_style.focused_with_kb_focus : &tab_style.focused;
	}
	else if (active)
	{
		interaction = response.has_focus() ? &tab_style.active_with_kb_focus : &tab_style.active;
	}
	else if (response.hovered())
	{
		interaction = &tab_style.hovered;
	}
	else if (response.has_focus())
	{
		interaction = &tab_style.inactive_with_kb_focus;
	}
	else
	{
		interaction = &tab_style.inactive;
	}

	// C3 styling framework: the tab's own look in its states (transitions, gradients, shadows, per-side borders) over
	// the interaction style, which already has the sheet's colors and radii (`Style.apply_style_sheet`). A faded
	// window keeps the faded style.
	TabInteractionStyle drawn = *interaction;
	float outline_width = 1.0f;
	WidgetLook* look = null;
	if (layout.props && !layout.props.is_empty() && !fade)
	{
		WidgetVisuals wv = {
			.bg_fill = drawn.bg_fill, .weak_bg_fill = drawn.bg_fill, .bg_stroke = { 1.0f, drawn.outline_color },
			.corner_radius = drawn.corner_radius, .fg_stroke = { 1.0f, drawn.text_color },
		};
		look = ui.style_widget(DOCK_TAB, &response, &wv, {}, { .selected = active, .focused = focused });
		drawn.bg_fill = wv.bg_fill;
		drawn.outline_color = wv.bg_stroke.color;
		drawn.corner_radius = wv.corner_radius;
		drawn.text_color = wv.fg_stroke.color;
		outline_width = wv.bg_stroke.width;
		if (!look.is_rich()) look = null;
	}

	if (look)
	{
		ui.paint_look(look, tab_rect);
	}
	else
	{
		// Draw the full tab first and then the stroke on top to avoid the stroke
		// mixing with the background color.
		ui.painter.rect_filled(tab_rect, drawn.corner_radius, drawn.bg_fill);
		Rect stroke_rect = egui_dock::rect_stroke_box(tab_rect, 1.0f);
		ui.painter.rect_stroke(stroke_rect, drawn.corner_radius, stroke::new(outline_width, drawn.outline_color), INSIDE);
		if (!is_being_dragged)
		{
			// Make the tab name area connect with the tab ui area.
			ui.painter.hline(
				rangef::new(
					stroke_rect.min.x + math::max((float)drawn.corner_radius.sw, 1.5f),
					stroke_rect.max.x - math::max((float)drawn.corner_radius.se, 1.5f)),
				stroke_rect.bottom(),
				stroke::new(2.0f, drawn.bg_fill));
		}
	}

	Rect text_rect = tab_rect;
	text_rect.set_width(text_rect.width() - close_button_size);
	Rect text_area = rect::from_min_max(text_rect.min + (Vec2){ layout.padding[3], layout.padding[0] },
		text_rect.max - (Vec2){ layout.padding[1], layout.padding[2] });
	Pos2 text_pos = emath::CENTER_CENTER.pos_in_rect(&text_area) - galley.size() / 2.0f;

	ui.painter.add(shape::from(text_shape::new(text_pos, galley, drawn.text_color)));
	if (layout.faux_bold > 0.0f) ui.painter.add(shape::from(text_shape::new(text_pos + (Vec2){ layout.faux_bold, 0.0f }, galley, drawn.text_color)));

	if (show_close_button)
	{
		Rect close_button_rect = tab_rect;
		close_button_rect.set_left(text_rect.right());
		close_button_rect = rect::from_center_size(close_button_rect.center(), { close_button_size, close_button_size });

		Response close = ui.interact(close_button_rect, id.with("close-button"), egui::SENSE_CLICK)
			.on_hover_cursor(POINTING_HAND);
		close.widget_info_of(widget_info::labeled(Role.BUTTON, ui.is_enabled(), self.dock_state.translations.accessibility.close_button));

		Color32 color = close.hovered() || close.has_focus() ? style.buttons.close_tab_active_color : style.buttons.close_tab_color;

		if (close.hovered() || close.has_focus())
		{
			CornerRadius corner_radius = drawn.corner_radius;
			corner_radius.nw = 0;
			corner_radius.sw = 0;

			ui.painter.rect_filled(close_button_rect, corner_radius, style.buttons.close_tab_bg_fill);
		}

		Rect x_rect = close_button_rect;
		egui_dock::rect_set_size_centered(&x_rect, { egui_dock::style::TAB_CLOSE_X_SIZE, egui_dock::style::TAB_CLOSE_X_SIZE });
		ui.painter.line_segment(x_rect.left_top(), x_rect.right_bottom(), stroke::new(1.0f, color));
		ui.painter.line_segment(x_rect.right_top(), x_rect.left_bottom(), stroke::new(1.0f, color));

		if (close_response) *close_response = close;
	}

	return response;
}

<* Scrolls the tab bar of the leaf at `path` when its tabs overflow it, and draws its scroll bar (Rust: `fn tab_bar_scroll`). *>
fn void DockArea.tab_bar_scroll(&self, Ui* ui, State* state, NodePath path, float actual_width, float available_width,
	float scroll_bar_width, Response* tabbar_response, bool tab_hovered, egui_dock::Style* fade_style)
{
	if (available_width <= 0.0f) return;

	LeafNode* leaf = self.dock_state.node_at(path).get_leaf_mut()!!; // "This node must be a leaf"
	float overflow = math::max(actual_width - available_width, 0.0f);
	egui_dock::Style* style = self.leaf_style(fade_style);

	// Compare to 1.0 and not 0.0 to avoid drawing a scroll bar due
	// to floating point precision issue during tab drawing.
	if (overflow > 1.0f)
	{
		if (style.tab_bar.show_scroll_bar_on_overflow)
		{
			// Draw scroll bar
			float bar_height = 7.5f;
			Rect scroll_bar_rect;
			(void)ui.allocate_exact_size({ scroll_bar_width, bar_height }, egui::SENSE_CLICK_AND_DRAG, &scroll_bar_rect);

			// Compute scroll bar handle position and size.
			float overflow_ratio = actual_width / available_width;
			float scroll_ratio = -leaf.scroll / overflow;

			float scroll_bar_handle_size = (1.0f / overflow_ratio) * scroll_bar_rect.width();
			float scroll_bar_handle_start = emath::lerp(scroll_bar_rect.left(), scroll_bar_rect.right() - scroll_bar_handle_size, scroll_ratio);
			Rect scroll_bar_handle_rect = rect::from_min_size(
				{ scroll_bar_handle_start, scroll_bar_rect.min.y },
				{ scroll_bar_handle_size, bar_height });

			Response scroll_bar_handle_response = ui.interact(scroll_bar_handle_rect,
				self.id_.with(egui_dock::leaf_tuple_salt((ulong)path.node, "node")), egui::SENSE_DRAG);
			scroll_bar_handle_response.widget_info_of(widget_info::new(Role.SCROLL_BAR));

			// Coefficient to apply to input displacements so that we move the scroll by the correct amount.
			float points_to_scroll_coefficient = overflow / (scroll_bar_rect.width() - scroll_bar_handle_size);

			leaf.scroll -= scroll_bar_handle_response.drag_delta().x * points_to_scroll_coefficient;

			if (state.has_last_hover_pos && scroll_bar_rect.contains(state.last_hover_pos))
			{
				Vec2 smooth = ui.input().smooth_scroll_delta;
				leaf.scroll += (smooth.y + smooth.x) * points_to_scroll_coefficient;
			}

			// Draw the bar.
			ui.painter.rect_filled(scroll_bar_rect, corner_radius::ZERO, ui.visuals().extreme_bg_color);

			ui.painter.rect_filled(scroll_bar_handle_rect, corner_radius::from_f32(bar_height / 2.0f),
				ui.visuals().widgets.style(&scroll_bar_handle_response).bg_fill);
		}

		// Handle user input.
		if (tabbar_response.hovered() || tab_hovered)
		{
			Vec2 smooth = ui.input().smooth_scroll_delta;
			leaf.scroll += smooth.y + smooth.x;
		}
	}

	leaf.scroll = math::clamp(leaf.scroll, -overflow, 0.0f);
}

<* The context of the scroll area and frame around a tab's body. *>
struct TabBodyCall @private
{
	TabViewer tab_viewer;
	Tab* tab;
	Margin inner_margin;
	float fade_factor;
}

<* Draws the body of the active tab of the leaf at `path`, and records the drop target under the pointer during a drag. *>
fn void DockArea.tab_body(&self, Ui* ui, State* state, NodePath path, TabViewer tab_viewer, Vec2 spacing, Rect tabbar_rect,
	egui_dock::Style* fade_style, float fade_factor, bool collapsed)
{
	Rect body_rect;
	(void)ui.allocate_exact_size(ui.available_size_before_wrap(), egui::SENSE_HOVER, &body_rect);

	LeafNode* leaf = self.dock_state.leaf_mut(path)!!; // "This node must be a leaf"
	if (!collapsed && (sz)leaf.active < leaf.tabs_.len())
	{
		Tab* tab = leaf.tab_at(leaf.active);
		if (!leaf.viewport.eq(body_rect))
		{
			leaf.viewport = body_rect;
			tab_viewer.call_on_rect_changed(tab);
		}

		if (ui.input().pointer.any_click() && state.has_last_hover_pos)
		{
			Pos2 pos = state.last_hover_pos;
			if (body_rect.contains(pos) && !tabbar_rect.contains(pos))
			{
				if (try layer = ui.ctx.layer_id_at(pos))
				{
					if (layer.eq(ui.layer_id()))
					{
						self.has_new_focused = true;
						self.new_focused = path;
					}
				}
			}
		}

		egui_dock::Style* style = fade_style ?: &self.style_;
		if (!fade_style) fade_factor = 1.0f;
		TabStyle tabs_style = tab_viewer.call_tab_style_override(tab, &style.tab) ?? style.tab;

		if (tab_viewer.call_clear_background(tab))
		{
			// C3 styling framework: a rich `dock_tab_body` look (a gradient, a shadow) is painted by the framework.
			WidgetLook* body_look = null;
			if (!fade_style && ui.ctx.has_style_sheet())
			{
				WidgetVisuals wv = {
					.bg_fill = tabs_style.tab_body.bg_fill, .weak_bg_fill = tabs_style.tab_body.bg_fill,
					.corner_radius = tabs_style.tab_body.corner_radius, .fg_stroke = { 1.0f, ui.visuals().text_color() },
				};
				body_look = ui.style_look(DOCK_TAB_BODY, egui_dock::tab_body_id(self.id_, path, tab_viewer.id(tab)), &wv);
				// The border is `TabBodyStyle.stroke`, painted below.
				body_look.v.border_width = { 0, 0, 0, 0 };
				for (int i = 1; i < 4; i++) body_look.v.border_color[i] = body_look.v.border_color[0];
				if (!body_look.is_rich()) body_look = null;
			}
			if (body_look)
			{
				ui.paint_look(body_look, body_rect);
			}
			else
			{
				ui.painter.rect_filled(body_rect, tabs_style.tab_body.corner_radius, tabs_style.tab_body.bg_fill);
			}
		}

		// Construct a new ui with the correct tab id.
		//
		// We are forced to use `Ui::new` because other methods (eg: push_id) always mix
		// the provided id with their own which would cause tabs to change id when moved
		// from node to node.
		Id id = egui_dock::tab_body_id(self.id_, path, tab_viewer.id(tab));
		ui.ctx.check_for_id_clash(id, body_rect, "a tab with id");
		Ui body_ui = egui::ui::from_builder(ui.ctx, id, ui_builder::new().max_rect(body_rect).layer_id(ui.layer_id()));
		body_ui.set_clip_rect(rect::from_min_max(body_ui.cursor().min, body_ui.clip_rect().max));

		// Use initial spacing for ui.
		body_ui.spacing_mut().item_spacing = spacing;

		// Offset the background rectangle up to hide the top border behind the clip rect.
		// To avoid anti-aliasing lines when the stroke width is not divisible by two, we
		// need to calculate the effective anti-aliased stroke width.
		float effective_stroke_width = math::ceil(tabs_style.tab_body.stroke.width / 2.0f) * 2.0f;
		Rect tab_body_rect = rect::from_min_max(
			body_ui.clip_rect().min - (Vec2){ 0.0f, effective_stroke_width },
			body_ui.clip_rect().max);
		body_ui.painter.rect_stroke(
			egui_dock::rect_stroke_box(tab_body_rect, tabs_style.tab_body.stroke.width),
			tabs_style.tab_body.corner_radius,
			tabs_style.tab_body.stroke,
			INSIDE);

		bool[2] scroll_bars = tab_viewer.call_scroll_bars(tab);
		TabBodyCall call = { tab_viewer, tab, tabs_style.tab_body.inner_margin, fade_factor };
		(void)scroll_area::new(scroll_bars[0], scroll_bars[1]).show(&body_ui, fn void(Ui* ui, void* user)
		{
			TabBodyCall* call = user;
			(void)frame::new()
				.inner_margin(call.inner_margin)
				.show(ui, fn void(Ui* ui, void* user)
				{
					TabBodyCall* call = user;
					if (call.fade_factor != 1.0f) egui_dock::fade_visuals(ui.visuals_mut(), call.fade_factor);
					Rect available_rect = ui.available_rect_before_wrap();
					ui.expand_to_include_rect(available_rect);
					call.tab_viewer.ui(ui, call.tab);
				}, call);
		}, &call);
	}

	// change hover destination
	if (state.has_last_hover_pos)
	{
		Pos2 pointer = state.last_hover_pos;
		// The tab viewer may have changed the dock: look the leaf up again.
		Rect rect = self.dock_state.node_at(path).rect() ?? rect::NOTHING;

		// if the dragged tab isn't allowed in a window,
		// it's unnecessary to change the hover state
		bool is_dragged_valid = true;
		if (state.has_dnd)
		{
			TreeComponent* src = &state.dnd.drag.src;
			switch (src.kind)
			{
				case TAB:
					TabPath src_path = src.tab;
					Node* src_node = self.dock_state.tree_at(src_path.surface).node_at(src_path.node);
					if (src_node.kind == LEAF)
					{
						is_dragged_valid = tab_viewer.call_allowed_in_windows(src_node.leaf_.tab_at(src_path.tab))
							|| path.surface == surface_index::MAIN;
					}
				case NODE:
					// C3: a floating window dragged with `window_drag_docks`; it was in a window already.
					break;
				default:
					unreachable("collections of nodes can't be dragged (yet)");
			}
		}

		// Use rect.contains instead of response.hovered as the dragged tab covers
		// the underlying responses.
		// C3: the leaves of a floating window being dragged (`window_drag_docks`) are no drop target for it.
		if (state.has_drag_start && rect.contains(pointer) && is_dragged_valid && !state.is_dragged_window(path))
		{
			bool on_title_bar = tabbar_rect.contains(pointer);
			HoverData hover_data = { .rect = rect };
			if (self.has_tab_hover_rect)
			{
				hover_data.dst = tree_component::tab(tab_path::from_node_path(path, self.tab_hover_index));
				hover_data.has_tab = true;
				hover_data.tab = self.tab_hover_rect;
			}
			else
			{
				hover_data.dst = tree_component::node(path);
				hover_data.has_tab = on_title_bar;
				if (on_title_bar) hover_data.tab = tabbar_rect;
			}

			ui.ctx.data().insert_temp(self.id_.with("hover_data"), hover_data);
		}
	}
	// C3: the hovered tab is this leaf's: forget it before the next leaf (one under a dragged window) is shown.
	self.has_tab_hover_rect = false;
}
