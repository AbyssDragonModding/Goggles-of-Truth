<*
 egui's AccessKit integration: the accessibility tree built each pass (Rust: the `accesskit` parts of context.rs,
 pass_state.rs, response.rs, ui.rs, input_state/mod.rs and lib.rs).

 After `Context.enable_accesskit`, every pass builds one `accesskit::Node` per widget that reports a `WidgetInfo`
 (or can take focus), plus one per `Ui` (with its role and label), under a root `WINDOW` node. The nodes are
 allocated with the pass allocator; `Context.end_pass` turns them into a complete `accesskit::TreeUpdate` in
 `PlatformOutput.accesskit_update`, which the integration hands to its AccessKit adapter (see
 `egui_winit::AccessKitAdapter`). Assistive technologies answer with `Event`s of kind `ACCESSKIT_ACTION_REQUEST`.

 C3: this file is the only egui file that imports `accesskit`: the AccessKit types are used elsewhere in egui through
 the aliases below (their names, e.g. `Rect` and `Vec2`, would clash with emath's).
*>
module egui;
import accesskit, emath, std::collections::list, std::collections::map, std::io;

<* The role of a widget, for accessibility and `WidgetInfo`. Rust: `egui::Role` (`pub use accesskit::Role`). *>
alias Role = accesskit::Role;
alias AccessKitNode = accesskit::Node;
alias AccessKitNodeId = accesskit::NodeId;
alias AccessKitAction = accesskit::Action;
alias AccessKitActionRequest = accesskit::ActionRequest;
alias AccessKitActionData = accesskit::ActionData;
alias AccessKitTreeUpdate = accesskit::TreeUpdate;
alias AccessKitTextPosition = accesskit::TextPosition;
alias AccessKitTextSelection = accesskit::TextSelection;
alias AccessKitRect = accesskit::Rect;
alias AccessKitTextDirection = accesskit::TextDirection;
alias AccessKitOrientation = accesskit::Orientation;
alias AccessKitToggled = accesskit::Toggled;

<* The AccessKit node id of this widget id. Rust: `Id::accesskit_id`. *>
fn AccessKitNodeId Id.accesskit_id(self) => (AccessKitNodeId)self.value();

<* The id of the root node of egui's accessibility tree. Rust: `egui::accesskit_root_id`. *>
fn Id accesskit_root_id() => id::new("accesskit_root");

<* Is `request` for egui's (root) tree? *>
fn bool AccessKitActionRequest.targets_root_tree(&self) @private => self.target_tree == tree_id::ROOT;

// ---------------------------------------------------------------------------------------------------------------------
// Pass state

<*
 The accessibility tree under construction this pass (allocated with the pass allocator).
 Rust: `egui::pass_state::AccessKitPassState`.
*>
struct AccessKitPassState
{
	HashMap{Id, AccessKitNode} nodes; // the node of each widget / Ui
	List{Id} order; // the ids of `nodes` in creation order (C3: makes the tree update deterministic)
	HashMap{Id, Id} parent_map; // the accessibility parent of an id (see `Context.register_accesskit_parent`)
}

<* Start the tree of a pass with its root node (Rust: in `ContextImpl::begin_pass`). *>
fn void Context.accesskit_begin_pass(&self) @private
{
	PassState* pass = &self.pass_state_;
	pass.has_accesskit_state = false;
	if (!self.accesskit_enabled_) return;
	Allocator a = self.frame_alloc;
	AccessKitPassState* state = &pass.accesskit_state;
	*state = {};
	state.nodes.init(a);
	state.order.init(a);
	state.parent_map.init(a);
	AccessKitNode root_node = accesskit::node::new(WINDOW, a);
	root_node.set_transform(accesskit::affine::scale((double)self.input_.pixels_per_point));
	Id id = accesskit_root_id();
	state.nodes.set(id, root_node);
	state.order.push(id);
	pass.has_accesskit_state = true;
}

<*
 Nodes that aren't widgets themselves (e.g. text runs) inherit the visibility of their closest ancestor that is.
 Rust: `is_accesskit_visible` (in context.rs).
*>
fn bool is_accesskit_visible(WidgetRects* widgets, HashMap{Id, Id}* parent_map, Id id) @private
{
	while (true)
	{
		if (try w = widgets.get(id)) return w.visible();
		Id? parent_id = parent_map ? parent_map.get(id) : NOT_FOUND~;
		if (catch parent_id) return true;
		id = parent_id;
	}
}

<*
 Is the widget `id` exposed to accessibility, i.e. visible (see `Ui.is_visible`)? An unknown id is visible.
 Rust: `is_accesskit_visible` (in context.rs).
*>
fn bool Context.is_accesskit_visible(&self, Id id)
{
	// The widget was usually registered last: check that one first.
	sz n = self.widgets_cur.list.len();
	if (n > 0 && self.widgets_cur.list[n - 1].id == id) return self.widgets_cur.list[n - 1].visible();
	HashMap{Id, Id}* parent_map = self.pass_state_.has_accesskit_state ? &self.pass_state_.accesskit_state.parent_map : null;
	return is_accesskit_visible(&self.widgets_cur, parent_map, id);
}

<*
 The AccessKit node of the widget `id` this pass, created on first use and made a child of its accessibility parent's
 node (see `UiBuilder.accessibility_parent`), or of the root.

 Returns null if AccessKit is off, or if the widget is invisible (see `Ui.is_visible`). The node lives until the end
 of the pass. Rust: `Context::accesskit_node_builder` (which takes the writer closure; here: write to the pointer).
*>
fn AccessKitNode* Context.accesskit_node_builder(&self, Id id)
{
	if (!self.pass_state_.has_accesskit_state) return null;
	AccessKitPassState* state = &self.pass_state_.accesskit_state;
	if (!is_accesskit_visible(&self.widgets_cur, &state.parent_map, id)) return null;
	if (try node = state.nodes.get_ref(id)) return node;
	state.nodes.set(id, accesskit::node::new(UNKNOWN, self.frame_alloc));
	state.order.push(id);
	// Find the first ancestor that already has an accesskit node.
	Id parent_id = accesskit_root_id();
	Id current = id;
	while (try p = state.parent_map.get(current))
	{
		if (state.nodes.has_key(p))
		{
			parent_id = p;
			break;
		}
		current = p;
	}
	AccessKitNode* parent_builder = state.nodes.get_ref(parent_id) ?? null;
	if (!parent_builder) return null;
	parent_builder.push_child(id.accesskit_id());
	return state.nodes.get_ref(id)!!;
}

<*
 Does the widget with this id have a node in the accessibility tree this pass?

 Only widgets that report `WidgetInfo` do; a plain `Ui.allocate_rect` does not. Rust: `Context::has_accesskit_node`.
*>
fn bool Context.has_accesskit_node(&self, Id id)
	=> self.pass_state_.has_accesskit_state && self.pass_state_.accesskit_state.nodes.has_key(id);

<* Make `parent_id` the accessibility parent of `id`. Rust: `Context::register_accesskit_parent`. *>
fn void Context.register_accesskit_parent(&self, Id id, Id parent_id)
{
	if (self.pass_state_.has_accesskit_state) self.pass_state_.accesskit_state.parent_map.set(id, parent_id);
}

<* Enable generation of AccessKit tree updates in all future frames. Rust: `Context::enable_accesskit`. *>
fn void Context.enable_accesskit(&self) => self.accesskit_enabled_ = true;

<* Disable generation of AccessKit tree updates in all future frames. Rust: `Context::disable_accesskit`. *>
fn void Context.disable_accesskit(&self) => self.accesskit_enabled_ = false;

<* Is AccessKit enabled? *>
fn bool Context.is_accesskit_enabled(&self) => self.accesskit_enabled_;

<*
 Finish the tree of the pass into `out.accesskit_update` (Rust: in `ContextImpl::end_pass`).
*>
fn void Context.accesskit_end_pass(&self, PlatformOutput* out) @private
{
	if (!self.pass_state_.has_accesskit_state) return;
	self.pass_state_.has_accesskit_state = false;
	AccessKitPassState* state = &self.pass_state_.accesskit_state;
	AccessKitNodeId root_id = accesskit_root_id().accesskit_id();
	// A widget can have focus without a node, e.g. if it requested focus while invisible.
	AccessKitNodeId focus_id = root_id;
	if (try focused = self.memory_.focused())
	{
		if (state.nodes.has_key(focused)) focus_id = focused.accesskit_id();
	}
	// The `(id, node)` pairs of the coming `accesskit::TreeUpdate`:
	AccessKitTreeUpdate update;
	update.init(self.frame_alloc);
	foreach (id : state.order) update.push(id.accesskit_id(), state.nodes.get(id)!!);
	flatten_labelled_by(&update);
	update.has_tree = true;
	update.tree = accesskit::tree_info::new(root_id);
	update.tree_id = tree_id::ROOT;
	update.focus = focus_id;
	out.has_accesskit_update = true;
	out.accesskit_update = update;
}

<*
 Resolve chains of `labelled_by`, so that `a -> b -> label` becomes `a -> label`.

 Screen readers follow `labelled_by` a single step. The number field of a text-less `Slider` is labelled by the
 slider, which in turn may be labelled by `Response.labelled_by`. Without this, the number field would have no name.
 Rust: `flatten_labelled_by` (in context.rs).
*>
fn void flatten_labelled_by(AccessKitTreeUpdate* update) @private
{
	@pool()
	{
		HashMap{ulong, usz} index;
		index.init(tmem);
		foreach (i, &e : update.nodes) index.set((ulong)e.id, (usz)i);

		// A node that has no name of its own, only a `labelled_by` to follow.
		AccessKitNode*[] nodes = alloc::new_array(tmem, AccessKitNode*, update.nodes.len());
		foreach (i, &e : update.nodes) nodes[i] = &e.node;

		foreach (i, &e : update.nodes)
		{
			AccessKitNode* node = &e.node;
			bool has_chain = false;
			foreach (target : node.labelled_by())
			{
				if (try j = index.get((ulong)target))
				{
					if (is_label_link(nodes[j])) has_chain = true;
				}
			}
			if (!has_chain) continue;

			List{AccessKitNodeId} resolved;
			resolved.init(tmem);
			List{AccessKitNodeId} visited;
			visited.init(tmem);
			visited.push(e.id);
			List{AccessKitNodeId} stack;
			stack.init(tmem);
			AccessKitNodeId[] own = node.labelled_by();
			for (usz k = own.len; k > 0; k--) stack.push(own[k - 1]);
			while (try target = stack.pop())
			{
				bool seen = false;
				foreach (v : visited) if (v == target) seen = true;
				if (seen) continue; // A cycle names nothing.
				visited.push(target);
				usz? j = index.get((ulong)target);
				if (try j && is_label_link(nodes[j]))
				{
					AccessKitNodeId[] next = nodes[j].labelled_by();
					for (usz k = next.len; k > 0; k--) stack.push(next[k - 1]);
				}
				else
				{
					resolved.push(target);
				}
			}
			node.set_labelled_by(resolved.array_view());
		}
	};
}

<* A node that has no name of its own, only a `labelled_by` to follow (Rust: `is_link` in `flatten_labelled_by`). *>
fn bool is_label_link(AccessKitNode* node) @private => !@ok(node.label()) && node.labelled_by().len > 0;

// ---------------------------------------------------------------------------------------------------------------------
// Widgets (Rust: `Context::create_widget`, `Context::interact` and response.rs)

<*
 The AccessKit part of registering a widget: anything that can receive focus gets a node, and the scroll requests
 aimed at the widget are performed. Rust: the end of `Context::create_widget`.
*>
fn void Context.accesskit_create_widget(&self, Response* res, emath::Rect clip_rect) @private
{
	if (!self.pass_state_.has_accesskit_state) return;
	if (res.sense.focusable)
	{
		// Make sure anything that can receive focus has an AccessKit node.
		if (AccessKitNode* builder = self.accesskit_node_builder(res.id)) res.fill_accesskit_node_common(builder);
	}
	// A `Ui` registers with `rect::NOTHING` before its real rect is known; scrolling needs the real one.
	if (!res.rect.is_positive()) return;
	emath::Rect rect = res.rect;
	// Rust: `consume_accesskit_action_requests` with a closure over the pass state; C3 lambdas cannot capture, so the
	// matching requests are handled in place.
	EventList* events = &self.input_.events;
	AccessKitNodeId accesskit_id = res.id.accesskit_id();
	for (sz i = 0; i < events.len();)
	{
		Event* e = &(*events)[i];
		if (e.kind != ACCESSKIT_ACTION_REQUEST || e.accesskit.target_node != accesskit_id || !e.accesskit.targets_root_tree())
		{
			i++;
			continue;
		}
		// TODO(lucasmerlin): Correctly handle the scroll unit:
		// https://github.com/AccessKit/accesskit/blob/e639c0e0d8ccbfd9dff302d972fa06f9766d608e/common/src/lib.rs#L2621
		const float DISTANCE = 100.0f;
		emath::Vec2 delta;
		switch (e.accesskit.action)
		{
			case SCROLL_INTO_VIEW:
				Align center = CENTER;
				ScrollAnimation none = scroll_animation::none();
				set_scroll_target(self, rect, &center, &none);
				events.remove_at(i);
				continue;
			case SCROLL_DOWN: delta = { 0, DISTANCE };
			case SCROLL_UP: delta = { 0, -DISTANCE };
			case SCROLL_LEFT: delta = { -DISTANCE, 0 };
			case SCROLL_RIGHT: delta = { DISTANCE, 0 };
			default:
				i++;
				continue;
		}
		// Rust adds the delta to the pass' scroll delta; here: ask the enclosing ScrollArea to show the view shifted by it.
		ScrollAnimation none = scroll_animation::none();
		set_scroll_target(self, clip_rect.translate(delta), null, &none);
		events.remove_at(i);
	}
}

<* Rust: `Response::fill_accesskit_node_common`. *>
fn void Response.fill_accesskit_node_common(&self, AccessKitNode* builder)
{
	if (!self.enabled) builder.set_disabled();
	builder.set_bounds({ self.rect.min.x, self.rect.min.y, self.rect.max.x, self.rect.max.y });
	if (self.sense.focusable) builder.add_action(FOCUS);
	if (self.sense.click) builder.add_action(CLICK);
}

<* Rust: `Response::fill_accesskit_node_from_widget_info`. *>
fn void Response.fill_accesskit_node_from_widget_info(&self, AccessKitNode* builder, WidgetInfo info)
{
	self.fill_accesskit_node_common(builder);
	builder.set_role(info.role);
	if (!info.enabled) builder.set_disabled();
	// An empty label would take precedence over `labelled_by`, so leave it unset.
	if (info.has_label && info.label.len)
	{
		if (builder.role() == LABEL)
		{
			builder.set_value(info.label);
		}
		else
		{
			builder.set_label(info.label);
		}
	}
	if (info.has_current_text_value) builder.set_value(info.current_text_value);
	if (info.has_value) builder.set_numeric_value(info.value);
	if (info.has_selected)
	{
		builder.set_toggled(info.selected ? accesskit::Toggled.TRUE : accesskit::Toggled.FALSE);
	}
	else if (info.role == CHECK_BOX)
	{
		// Indeterminate state
		builder.set_toggled(MIXED);
	}
	if (info.has_hint_text) builder.set_placeholder(info.hint_text);
}

<*
 Associate a label with a control for accessibility.

 The label becomes the accessible name of the widget, replacing any name the widget gave itself (e.g. a `DragValue`
 named after its prefix or suffix). Rust: `Response::labelled_by`.
*>
fn Response Response.labelled_by(self, Id id)
{
	if (AccessKitNode* builder = self.ctx.accesskit_node_builder(self.id))
	{
		// A screen reader reads the widget's own label over `labelled_by`, so clear it to let the label win.
		builder.clear_label();
		builder.push_labelled_by(id.accesskit_id());
	}
	return self;
}

<*
 Name the widget in the accessibility tree when nothing visible names it, e.g. an icon-only button or a text field
 without a label next to it. Prefer `labelled_by` when a visible label sits next to the widget.
 Rust: `Response::accessible_name`.
*>
fn Response Response.accessible_name(self, String name)
{
	if (AccessKitNode* builder = self.ctx.accesskit_node_builder(self.id)) builder.set_label(name);
	return self;
}

<*
 Use the tooltip text as the accessible description of the widget, and as its name if it has none (e.g. an icon-only
 button). Rust: `Response::describe_for_accessibility`.
*>
fn void Response.describe_for_accessibility(&self, String text)
{
	// Only widgets that already have a node; don't invent nodes for hover-only rects.
	if (!self.ctx.has_accesskit_node(self.id)) return;
	AccessKitNode* node = self.ctx.accesskit_node_builder(self.id);
	if (!node) return;
	if (!@ok(node.description())) node.set_description(text);
	// A `Label` is named by its value, and a widget named by `labelled_by` already has a name, so leave those be.
	String? label = node.label();
	if (node.role() != LABEL && !node.labelled_by().len && (!@ok(label) || !label!!.len)) node.set_label(text);
}

<* The AccessKit role of the Ui kind. Rust: `UiKind::accesskit_role`. *>
fn Role UiKind.accesskit_role(self)
{
	switch (self)
	{
		case LEFT_PANEL:
		case RIGHT_PANEL:
		case TOP_PANEL:
		case BOTTOM_PANEL:
		case CENTRAL_PANEL:
			return PANE;
		case MODAL:
		case POPUP:
			return DIALOG;
		case MENU:
			return MENU;
		case TOOLTIP:
			return TOOLTIP;
		default:
			return GENERIC_CONTAINER;
	}
}

// ---------------------------------------------------------------------------------------------------------------------
// InputState (Rust: input_state/mod.rs)

<*
 The AccessKit action requests of this pass for the widget `id` and `action`, collected with `allocator`.
 Rust: `InputState::accesskit_action_requests`.
*>
fn AccessKitActionRequest*[] InputState.accesskit_action_requests(&self, Id id, AccessKitAction action, Allocator allocator = tmem)
{
	AccessKitNodeId accesskit_id = id.accesskit_id();
	List{AccessKitActionRequest*} out;
	out.init(allocator);
	foreach (&e : self.events)
	{
		if (e.kind == ACCESSKIT_ACTION_REQUEST && e.accesskit.target_node == accesskit_id && e.accesskit.targets_root_tree()
		    && e.accesskit.action == action)
		{
			out.push(&e.accesskit);
		}
	}
	return out.array_view();
}

<* Decides whether an AccessKit request is consumed (see `consume_accesskit_action_requests`). *>
alias AccessKitConsumeFn = fn bool(AccessKitActionRequest* request, void* user);

<*
 Remove the AccessKit action requests for the widget `id` for which `consume` returns true.
 Rust: `InputState::consume_accesskit_action_requests`.
*>
fn void InputState.consume_accesskit_action_requests(&self, Id id, AccessKitConsumeFn consume, void* user = null)
{
	AccessKitNodeId accesskit_id = id.accesskit_id();
	for (sz i = 0; i < self.events.len();)
	{
		Event* e = &self.events[i];
		if (e.kind == ACCESSKIT_ACTION_REQUEST && e.accesskit.target_node == accesskit_id && e.accesskit.targets_root_tree()
		    && consume(&e.accesskit, user))
		{
			self.events.remove_at(i);
			continue;
		}
		i++;
	}
}

<* Rust: `InputState::has_accesskit_action_request`. *>
fn bool InputState.has_accesskit_action_request(&self, Id id, AccessKitAction action)
	=> self.num_accesskit_action_requests(id, action) > 0;

<* Rust: `InputState::num_accesskit_action_requests`. *>
fn usz InputState.num_accesskit_action_requests(&self, Id id, AccessKitAction action)
{
	AccessKitNodeId accesskit_id = id.accesskit_id();
	usz n = 0;
	foreach (&e : self.events)
	{
		if (e.kind == ACCESSKIT_ACTION_REQUEST && e.accesskit.target_node == accesskit_id && e.accesskit.targets_root_tree()
		    && e.accesskit.action == action) n++;
	}
	return n;
}

<* The node a focus request from an assistive technology aims at (Rust: in `Focus::begin_pass`). *>
fn AccessKitNodeId? accesskit_focus_request(Event* e) @private
{
	if (e.kind != ACCESSKIT_ACTION_REQUEST || e.accesskit.action != FOCUS || e.accesskit.has_data
	    || !e.accesskit.targets_root_tree()) return NOT_FOUND~;
	return e.accesskit.target_node;
}

// ---------------------------------------------------------------------------------------------------------------------
// Ui (Rust: ui.rs)

<*
 Run `add_contents`, then mark every input widget it added that has no accessible name as labelled by `label_id`.
 Rust: `Ui::label_inputs_by`.

 An input widget is one whose role passes `accessibility::is_input`. For a row whose label is painted apart from its
 value widgets (a property row, a form), this names the value widgets without each editor having to know the row
 label. Costs a lookup per widget added, and nothing when accessibility is off.
*>
fn void Ui.label_inputs_by(&self, Id label_id, UiFn add_contents, void* user = null)
{
	usz first = self.widget_count_in_layer();
	add_contents(self, user);
	foreach (id : self.unnamed_inputs_added_since(first))
	{
		if (AccessKitNode* node = self.ctx.accesskit_node_builder(id))
		{
			// As in `Response.labelled_by`: an own label, even a blank one, wins.
			node.clear_label();
			node.push_labelled_by(label_id.accesskit_id());
		}
	}
}

<*
 Run `add_contents`, then give every input widget it added that has no accessible name the name `name`.
 Rust: `Ui::name_inputs`.

 An input widget is one whose role passes `accessibility::is_input`. This is for widgets that cannot be named where
 they are built, e.g. inside a third-party library. Costs a lookup per widget added, and nothing when accessibility
 is off.
*>
fn void Ui.name_inputs(&self, String name, UiFn add_contents, void* user = null)
{
	usz first = self.widget_count_in_layer();
	add_contents(self, user);
	foreach (id : self.unnamed_inputs_added_since(first))
	{
		if (AccessKitNode* node = self.ctx.accesskit_node_builder(id)) node.set_label(name);
	}
}

<* How many widgets this pass has registered on this `Ui`'s layer so far. Rust: `Ui::widget_count_in_layer` (private). *>
fn usz Ui.widget_count_in_layer(&self)
{
	LayerId layer_id = self.layer_id();
	usz n = 0;
	foreach (&w : self.ctx.widgets_cur.list) if (w.layer_id.eq(layer_id)) n++;
	return n;
}

<*
 The input widgets registered on this `Ui`'s layer from index `first` on that have no name: no label, no
 `labelled_by`, and no placeholder (which names a text field). Allocated with `allocator`.
 Rust: `Ui::unnamed_inputs_added_since` (private).

 A layer's widget list only grows during a pass. The one exception, a window dragged by its title bar
 (`InteractOptions.move_to_top`), lives on its own layer.
*>
fn Id[] Ui.unnamed_inputs_added_since(&self, usz first, Allocator allocator = tmem)
{
	Context* ctx = self.ctx;
	if (!ctx.pass_state_.has_accesskit_state) return {};
	AccessKitPassState* state = &ctx.pass_state_.accesskit_state;
	LayerId layer_id = self.layer_id();
	List{Id} out;
	out.init(allocator);
	usz index = 0;
	foreach (&w : ctx.widgets_cur.list)
	{
		if (!w.layer_id.eq(layer_id)) continue;
		if (index++ < first) continue;
		AccessKitNode* node = state.nodes.get_ref(w.id) ?? null;
		if (!node) continue;
		String? label = node.label();
		String? placeholder = node.placeholder();
		bool unnamed = accessibility::is_input(node.role()) && (!@ok(label) || !label!!.trim().len)
			&& !node.labelled_by().len && (!@ok(placeholder) || !placeholder!!.trim().len);
		if (unnamed) out.push(w.id);
	}
	return out.array_view();
}

<* Helpers for the accessibility tree. Rust: `egui::accessibility`. *>
module egui::accessibility;
import egui;

<*
 Is this a role a user reaches by name: something to click, toggle, pick from, drag, or type into?
 Rust: `egui::accessibility::is_input`.

 A widget with such a role and no accessible name cannot be found by a screen reader, nor by a test that looks it up
 by label.
*>
fn bool is_input(Role role)
{
	switch (role)
	{
		case BUTTON:
		case CHECK_BOX:
		case COLOR_WELL:
		case COMBO_BOX:
		case DISCLOSURE_TRIANGLE:
		case LINK:
		case MENU_ITEM:
		case MULTILINE_TEXT_INPUT:
		case PASSWORD_INPUT:
		case RADIO_BUTTON:
		case SLIDER:
		case SPIN_BUTTON:
		case SPLITTER:
		case TAB:
		case TEXT_INPUT:
			return true;
		default:
			return false;
	}
}

module egui::event;
import egui;

<*
 An `ACCESSKIT_ACTION_REQUEST` event (the request is copied, its `VALUE` string with `allocator`; `Event.free` frees
 it). Rust: `Event::AccessKitActionRequest`.
*>
fn Event accesskit_action_request(AccessKitActionRequest request, Allocator allocator = mem)
	=> { .kind = ACCESSKIT_ACTION_REQUEST, .accesskit = request.copy(allocator) };
