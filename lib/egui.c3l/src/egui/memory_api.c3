<*
 The public API of Memory, Areas and IdTypeMap (egui/src/memory/mod.rs, egui/src/util/id_type_map.rs):
 keyboard focus and its movement, modal layers, areas and sublayers, and the typed id -> value storage.

 Focus moves: Tab / Shift+Tab move the focus to the next / previous widget interested in focus, the arrow keys
 (without modifiers) move it geometrically to the closest widget in that direction, and Escape removes it, as in
 Rust. The focused widget can keep any of these keys for itself with `Memory.set_focus_lock_filter` (a `TextEdit`
 keeps the arrows, a slider the arrows along its axis). `Memory.move_focus` requests the same moves from code.
*>
module egui;
import emath, ecolor, epaint, std::collections::list, std::collections::map, std::math @norecurse, std::io;

<* A direction in which to move the keyboard focus. Rust: `egui::FocusDirection` (default `NONE`). *>
enum FocusDirection : char
{
	<* Select the widget closest above the current focused widget. *>
	UP,
	<* Select the widget to the right of the current focused widget. *>
	RIGHT,
	<* Select the widget below the current focused widget. *>
	DOWN,
	<* Select the widget to the left of the current focused widget. *>
	LEFT,
	<* Select the previous widget that had focus (Shift+Tab). *>
	PREVIOUS,
	<* Select the next widget that wants focus (Tab). *>
	NEXT,
	<* Don't change focus. *>
	NONE,
}

<* Is this UP, RIGHT, DOWN or LEFT? Rust: `FocusDirection::is_cardinal` (crate-private). *>
fn bool FocusDirection.is_cardinal(self) => self == UP || self == RIGHT || self == DOWN || self == LEFT;

<* Are we currently clicking or dragging an egui widget? Rust: `InteractionState::is_using_pointer`. *>
fn bool InteractionState.is_using_pointer(&self) => !self.potential_click_id.is_null() || !self.potential_drag_id.is_null();

// ---------------------------------------------------------------------------
// Pass logic

<* Start a pass: apply delayed focus changes and read the arrow keys / Tab / Shift+Tab / Escape. Rust: `Memory::begin_pass`. *>
fn void Memory.begin_pass(&self, RawInput* new_raw_input)
{
	self.requested_interrupt_ime = false;
	self.options.begin_pass(new_raw_input);
	// Rust `Focus::begin_pass`: id_two_frames_ago = id_previous_frame; id_previous_frame = focused().
	self.focus_id_two_frames_ago = self.focus_id_prev_pass_;
	self.focus_id_last_frame = self.focus_id;
	self.focus_id_prev_pass_ = self.focus_id;
	if (!self.focus_next_frame.is_null())
	{
		if (self.focus_id != self.focus_next_frame)
		{
			// A new focused widget starts without an event filter (Rust: `FocusWidget::new`).
			self.focus_lock = false;
			self.focus_filter = {};
		}
		self.focus_id = self.focus_next_frame;
		self.focused_via_ = PREVIOUS;
		self.focus_next_frame = ID_NULL;
		self.focus_given_this_frame = true;
	}
	self.focus_direction = NONE;
	EventFilter filter = self.focus_filter;
	if (self.focus_lock) filter.tab = true; // `focus_lock` is the port's older form of a Tab filter
	if (self.focus_id.is_null()) filter = {};
	bool has_accesskit_focus_request;
	AccessKitNodeId focus_requested_by_accesskit;
	foreach (&e : new_raw_input.events)
	{
		if (try node_id = accesskit_focus_request(e))
		{
			has_accesskit_focus_request = true;
			focus_requested_by_accesskit = node_id;
		}
		if (e.kind != KEY || !e.key.pressed || filter.matches(e)) continue;
		Modifiers m = e.key.modifiers;
		switch (e.key.key)
		{
			case ARROW_UP: if (m.is_none()) self.focus_direction = UP;
			case ARROW_RIGHT: if (m.is_none()) self.focus_direction = RIGHT;
			case ARROW_DOWN: if (m.is_none()) self.focus_direction = DOWN;
			case ARROW_LEFT: if (m.is_none()) self.focus_direction = LEFT;
			case TAB:
				if (m.is_none()) self.focus_direction = NEXT;
				if (m.shift_only()) self.focus_direction = PREVIOUS;
			case ESCAPE:
				if (m.is_none())
				{
					self.focus_id = ID_NULL;
					self.focus_direction = NONE;
				}
			default:
				break;
		}
	}
	// Handle accesskit focus requests
	if (has_accesskit_focus_request)
	{
		foreach (id : self.focus_widgets_cache.tkeys())
		{
			if (id.accesskit_id() != focus_requested_by_accesskit) continue;
			if (self.focus_id != id)
			{
				// A new focused widget starts without an event filter (Rust: `FocusWidget::new`).
				self.focus_lock = false;
				self.focus_filter = {};
			}
			self.focus_id = id;
			self.give_to_next = false;
			self.focus_direction = NONE; // Rust: `Focus::reset_focus`
			break;
		}
	}
}

<* Finish a pass: geometric focus moves, drop the focus of a vanished widget, rotate the modal layer. Rust: `Memory::end_pass`. *>
fn void Memory.end_pass(&self, WidgetRect[] used_widgets)
{
	self.caches.update();
	if (self.focus_direction.is_cardinal())
	{
		if (try found = self.find_widget_in_direction(used_widgets))
		{
			// The newly focused widget starts without an event filter (Rust: `FocusWidget::new(..).via(..)`).
			if (self.focus_id != found)
			{
				self.focus_lock = false;
				self.focus_filter = {};
			}
			self.focus_id = found;
			self.focused_via_ = self.focus_direction;
		}
	}
	if (!self.focus_id.is_null())
	{
		bool recently_gained_focus = self.focus_id_last_frame != self.focus_id;
		bool used = false;
		foreach (&w : used_widgets) if (w.id == self.focus_id) { used = true; break; }
		if (!recently_gained_focus && !used) self.focus_id = ID_NULL; // dead man's switch: the widget is gone
	}
	self.has_top_modal_layer = self.has_top_modal_layer_current_frame;
	self.top_modal_layer_ = self.top_modal_layer_current_frame;
	self.has_top_modal_layer_current_frame = false;
}

<* Range difference used by the geometric focus search: 0 if the ranges overlap significantly. *>
fn float focus_range_diff(Rangef a, Rangef b) @private
{
	float overlap = math::max(0.0f, math::min(a.max, b.max) - math::max(a.min, b.min));
	if (overlap >= 0.5f * math::min(b.max - b.min, a.max - a.min)) return 0.0f;
	return (a.min + a.max) * 0.5f - (b.min + b.max) * 0.5f;
}

<*
 The focusable widget closest to the focused one in `focus_direction`. Rust: `Focus::find_widget_in_direction`.
 @return? NOT_FOUND
*>
fn Id? Memory.find_widget_in_direction(&self, WidgetRect[] new_rects)
{
	if (self.focus_id.is_null()) return NOT_FOUND~;
	Vec2 search_direction;
	switch (self.focus_direction)
	{
		case UP: search_direction = { 0, -1 };
		case RIGHT: search_direction = { 1, 0 };
		case DOWN: search_direction = { 0, 1 };
		case LEFT: search_direction = { -1, 0 };
		default: return NOT_FOUND~;
	}
	// Update the cache with this pass's rects; forget widgets that are gone.
	Id[] ids = self.focus_widgets_cache.keys(tmem);
	foreach (id : ids)
	{
		bool found = false;
		foreach (&w : new_rects)
		{
			if (w.id == id)
			{
				self.focus_widgets_cache.set(id, w.rect);
				found = true;
				break;
			}
		}
		if (!found) self.focus_widgets_cache.remove(id)!!; // a key just listed
	}
	Rect current_rect = self.focus_widgets_cache.get(self.focus_id)!;
	float best_score = float::inf;
	Id best_id = ID_NULL;
	foreach (candidate_id : self.focus_widgets_cache.keys(tmem))
	{
		if (candidate_id == self.focus_id) continue;
		Rect candidate_rect = self.focus_widgets_cache.get(candidate_id)!!;
		Vec2 to_candidate = { focus_range_diff(candidate_rect.x_range(), current_rect.x_range()),
		                      focus_range_diff(candidate_rect.y_range(), current_rect.y_range()) };
		float len = to_candidate.length();
		if (len <= 0.0f) continue;
		float acos_angle = (to_candidate / len).dot(search_direction);
		if (acos_angle < math::sqrt(0.5f)) continue; // only a 90 degree cone around the search direction
		float score = len / (acos_angle * acos_angle);
		if (score < best_score)
		{
			best_score = score;
			best_id = candidate_id;
		}
	}
	if (best_id.is_null()) return NOT_FOUND~;
	return best_id;
}

// ---------------------------------------------------------------------------
// Focus

<*
 Which widget has keyboard focus? Rust: `Memory::focused`.
 @return? NOT_FOUND : "no widget has focus"
*>
fn Id? Memory.focused(&self)
{
	if (self.focus_id.is_null()) return NOT_FOUND~;
	return self.focus_id;
}

<* Did the widget have focus at the start of this pass? Rust: `Memory::had_focus_last_frame`. *>
fn bool Memory.had_focus_last_frame(&self, Id id) => !id.is_null() && self.focus_id_last_frame == id;

<*
 Check if the widget lost keyboard focus. Rust: `Memory::lost_focus`.

 Returns `true` when `id` was the focused widget at the start
 of this frame *or* the start of the previous frame, but is
 not focused now. The two-frame window matters when focus
 transfers mid-frame: the previously-focused widget has
 usually already been rendered by the time another widget
 claims focus, so the loss signal can only reach it on its
 next render pass.
*>
fn bool Memory.lost_focus(&self, Id id)
	=> !id.is_null() && (self.focus_id_last_frame == id || self.focus_id_two_frames_ago == id) && !self.has_focus(id);

<* Did the widget gain focus this pass? Rust: `Memory::gained_focus`. *>
fn bool Memory.gained_focus(&self, Id id) => !self.had_focus_last_frame(id) && self.has_focus(id);

<*
 Set which events (Tab, arrows, Escape) the focused widget keeps for itself instead of moving or losing the focus.
 The widget must have had focus since last pass. Rust: `Memory::set_focus_lock_filter`.
*>
fn void Memory.set_focus_lock_filter(&self, Id id, EventFilter event_filter)
{
	if (self.had_focus_last_frame(id) && self.has_focus(id)) self.focus_filter = event_filter;
}

<* Give the focus to a widget at the start of the next pass (so an already painted widget sees `gained_focus`). *>
fn void Memory.request_focus_next_frame(&self, Id id)
{
	if (!self.has_focus(id)) self.interrupt_ime();
	self.focus_next_frame = id;
}

<*
 How the keyboard focus got to the focused widget. Rust: `Memory::focused_via`.

 This is `FocusDirection.NEXT` after Tab and `FocusDirection.PREVIOUS` after
 Shift-Tab. A move started with `move_focus` counts too.

 It is `FocusDirection.NONE` if the widget got the focus without a direction, such as
 by a click or `request_focus`.

 Use it together with `Response.gained_focus` in a widget that has focusable
 parts of its own. It tells you whether to start at the first or the last part.

 See also `Response.focused_via`.

 @return? NOT_FOUND : "no widget has focus"
*>
fn FocusDirection? Memory.focused_via(&self)
{
	if (self.focus_id.is_null()) return NOT_FOUND~;
	return self.focused_via_;
}

<* Stop offering keyboard focus for a widget. Rust: `Memory::ignore_focus`. *>
fn void Memory.ignore_focus(&self, Id id)
{
	(void)self.focus_widgets_cache.remove(id);
	if (self.focus_id == id) self.focus_id = ID_NULL;
}

<* Move the keyboard focus in a direction (applied during this pass). Rust: `Memory::move_focus`. *>
fn void Memory.move_focus(&self, FocusDirection direction) => self.focus_direction = direction;

<*
 Register this widget as being interested in getting keyboard focus, so the user can select it with Tab and
 Shift+Tab. Rust: `Memory::interested_in_focus`.

 This is normally done automatically for focusable widgets by `Context.interact`,
 but it is sometimes useful to pre-register interest in focus,
 e.g. before deciding which type of underlying widget to use,
 as in the `DragValue` widget, so a widget can be focused
 and rendered correctly in a single frame.

 Pass in the `layer_id` of the layer that the widget is in.

 @param id : "the widget"
 @param layer_id : "the widget's layer"
*>
fn void Memory.interested_in_focus(&self, Id id, LayerId layer_id)
{
	if (!self.allows_interaction(layer_id)) return;
	if (!self.focus_widgets_cache.has_key(id)) self.focus_widgets_cache.set(id, rect::EVERYTHING);
	if (self.give_to_next && !self.had_focus_last_frame(id))
	{
		self.set_focus_via(id, NEXT);
		self.give_to_next = false;
	}
	else if (self.focus_id == id)
	{
		if (self.focus_direction == NEXT)
		{
			self.focus_id = ID_NULL;
			self.give_to_next = true;
			self.focus_direction = NONE;
		}
		else if (self.focus_direction == PREVIOUS)
		{
			if (!self.last_interested.is_null()) self.focus_next_frame = self.last_interested; // frame delay so gained_focus works
			self.focus_direction = NONE;
		}
	}
	else if (self.focus_direction == NEXT && self.focus_id.is_null() && !self.give_to_next)
	{
		// Nothing has focus and the user pressed Tab: give it to the first widget that wants it.
		self.set_focus_via(id, NEXT);
		self.focus_direction = NONE;
	}
	else if (self.focus_direction == PREVIOUS && self.focus_id.is_null() && !self.give_to_next)
	{
		// Nothing has focus and the user pressed Shift+Tab: give it to the last widget that wants it.
		if (!self.last_interested.is_null()) self.set_focus_via(self.last_interested, PREVIOUS);
		self.focus_direction = NONE;
	}
	self.last_interested = id;
}

<* Give the focus to `id`, remembering how it got there. *>
fn void Memory.set_focus_via(&self, Id id, FocusDirection via)
{
	self.request_focus(id);
	self.focused_via_ = via;
}

// ---------------------------------------------------------------------------
// Modal layers

<* Is this layer the top-most modal layer or above it (or is there no modal layer)? Rust: `Memory::is_above_modal_layer`. *>
fn bool Memory.is_above_modal_layer(&self, LayerId layer_id)
{
	if (!self.has_top_modal_layer) return true;
	return self.areas.compare_order(layer_id, self.top_modal_layer_) >= 0;
}

<* Can widgets on this layer be interacted with (not behind a modal layer, and its order allows it)? Rust: `Memory::allows_interaction`. *>
fn bool Memory.allows_interaction(&self, LayerId layer_id) => self.is_above_modal_layer(layer_id) && layer_id.order.allow_interaction();

<* Limit focus and interaction to this layer and above; if called several times per pass, the top layer wins. Rust: `Memory::set_modal_layer`. *>
fn void Memory.set_modal_layer(&self, LayerId layer_id)
{
	if (self.has_top_modal_layer_current_frame && self.areas.compare_order(layer_id, self.top_modal_layer_current_frame) < 0) return;
	self.has_top_modal_layer_current_frame = true;
	self.top_modal_layer_current_frame = layer_id;
}

<*
 The top modal layer (from the previous pass). Rust: `Memory::top_modal_layer`.
 @return? NOT_FOUND : "there is no modal layer"
*>
fn LayerId? Memory.top_modal_layer(&self)
{
	if (!self.has_top_modal_layer) return NOT_FOUND~;
	return self.top_modal_layer_;
}

// ---------------------------------------------------------------------------
// Areas

<* The areas (windows, popups, ...). Rust: `Memory::areas_mut` (`Memory::areas` is the `areas` field here). *>
fn Areas* Memory.areas_mut(&self) => &self.areas;

<* All layers, back to front (top is last; frame allocated). Rust: `Memory::layer_ids`. *>
fn LayerId[] Memory.layer_ids(&self, Allocator allocator = tmem) => self.areas.order.to_array(allocator);

<* The top-most layer at a position (the modal layer if the position is behind it). Rust: `Memory::layer_id_at`. *>
fn LayerId Memory.layer_id_at(&self, Pos2 pos, float resize_margin = 0.0f)
{
	LayerId layer_id = self.areas.layer_id_at(pos, resize_margin, &self.to_global);
	if (self.is_above_modal_layer(layer_id)) return layer_id;
	return self.top_modal_layer_;
}

<* Forget window positions, sizes etc. (to auto-layout windows). Rust: `Memory::reset_areas`. *>
fn void Memory.reset_areas(&self)
{
	self.areas.free();
	self.areas.init();
}

<*
 The rectangle an area had last pass. Rust: `Memory::area_rect`.
 @return? NOT_FOUND
*>
fn Rect? Memory.area_rect(&self, Id id)
{
	AreaState* st = self.areas.get(id);
	if (!st) return NOT_FOUND~;
	return st.rect();
}

<*
 Check if the widget owns IME events (it has focus). Rust: `Memory::owns_ime_events`.

 A widget should only consume IME events if this returns `true`. At most
 one widget can own IME events for each frame.
*>
fn bool Memory.owns_ime_events(&self, Id id) => self.has_focus(id);
<* Interrupt the current IME composition, if any. Rust: `Memory::interrupt_ime`. *>
fn void Memory.interrupt_ime(&self) => self.requested_interrupt_ime = true;
<* Was `interrupt_ime` called this pass? *>
fn bool Memory.should_interrupt_ime(&self) => self.requested_interrupt_ime;

<*
 If true, all windows, menus, tooltips, etc., will be visible at once. Rust: `Memory::everything_is_visible`.

 This is useful for testing, benchmarking, pre-caching, etc.

 Experimental feature!
*>
fn bool Memory.everything_is_visible(&self) => self.everything_is_visible_;
<*
 If true, all windows, menus, tooltips etc. are to be visible at once. Rust: `Memory::set_everything_is_visible`.

 This is useful for testing, benchmarking, pre-caching, etc.

 Experimental feature!
*>
fn void Memory.set_everything_is_visible(&self, bool value) => self.everything_is_visible_ = value;

<* Number of known areas. *>
fn usz Areas.count(&self) => (usz)self.states.len();

<* Can the pointer interact with this layer (or do clicks go through it)? Rust: `Areas::is_interactable`. *>
fn bool Areas.is_interactable(&self, LayerId layer_id)
{
	AreaState* st = self.get(layer_id.id);
	return !st || st.interactable;
}

<*
 Compare the paint order of two layers: by `Order`, then by the z-order of last pass (unknown layers below).
 Negative if `a` is below `b`, 0 if equal, positive if above. Rust: `Areas::compare_order`.
*>
fn int Areas.compare_order(&self, LayerId a, LayerId b)
{
	if (a.order != b.order) return a.order.ordinal < b.order.ordinal ? -1 : 1;
	sz ia = self.order_index(a) ?? -1;
	sz ib = self.order_index(b) ?? -1;
	return ia < ib ? -1 : ia > ib ? 1 : 0;
}

<* Was this layer visible last pass? Rust: `Areas::visible_last_frame`. *>
fn bool Areas.visible_last_frame(&self, LayerId layer_id)
{
	AreaState* st = self.get(layer_id.id);
	return st && st.visible_last_frame && self.contains_layer(layer_id);
}

<* Was this layer visible last pass, or is it visible this pass? Rust: `Areas::is_visible`. *>
fn bool Areas.is_visible(&self, LayerId layer_id)
{
	AreaState* st = self.get(layer_id.id);
	return st && (st.visible_last_frame || st.visible_this_frame) && self.contains_layer(layer_id);
}

<* All layers visible last pass or this pass (allocated with `allocator`). Rust: `Areas::visible_layer_ids`. *>
fn LayerId[] Areas.visible_layer_ids(&self, Allocator allocator = tmem)
{
	List{LayerId} out;
	out.init(allocator);
	foreach (l : self.order) if (self.is_visible(l)) out.push(l);
	return out.array_view();
}

<* Is the layer in the z-order? *>
fn bool Areas.contains_layer(&self, LayerId layer_id) => @ok(self.order_index(layer_id));

<*
 Mark `child` as a sublayer of `parent`: it is painted directly above the parent. Call it each pass.
 Rust: `Areas::set_sublayer`.

 Sublayers are moved directly above the parent layer at the end of the frame. This is mainly
 intended for adding a new `Area` inside a `Window`.

 This currently only supports one level of nesting. If `parent` is a sublayer of another
 layer, the behavior is unspecified.

 The two layers must have the same `LayerId.order`.

 @require parent.order == child.order : "sublayers must have the same order as their parent"
*>
fn void Areas.set_sublayer(&self, LayerId parent, LayerId child)
{
	self.sublayers.push({ parent, child });
	if (!self.contains_layer(parent)) self.order.push(parent);
	if (!self.contains_layer(child)) self.order.push(child);
}

<*
 The top-most layer of an order, ignoring sublayers. Rust: `Areas::top_layer_id`.
 @return? NOT_FOUND
*>
fn LayerId? Areas.top_layer_id(&self, Order order)
{
	for (sz i = self.order.len(); i > 0; i--)
	{
		LayerId l = self.order[i - 1];
		if (l.order == order && !self.is_sublayer(l)) return l;
	}
	return NOT_FOUND~;
}

<*
 The parent of a sublayer. Rust: `Areas::parent_layer`.
 @return? NOT_FOUND : "the layer is not a sublayer"
*>
fn LayerId? Areas.parent_layer(&self, LayerId layer_id)
{
	foreach (pair : self.sublayers) if (pair[1].eq(layer_id)) return pair[0];
	return NOT_FOUND~;
}

<* The child layers of a layer (allocated with `allocator`). Rust: `Areas::child_layers`. *>
fn LayerId[] Areas.child_layers(&self, LayerId layer_id, Allocator allocator = tmem)
{
	List{LayerId} out;
	out.init(allocator);
	foreach (pair : self.sublayers) if (pair[0].eq(layer_id)) out.push(pair[1]);
	return out.array_view();
}

<* Is this layer a sublayer of another one? *>
fn bool Areas.is_sublayer(&self, LayerId layer) => @ok(self.parent_layer(layer));

<* Is `child` a sublayer of `parent`? *>
fn bool Areas.is_sublayer_of(&self, LayerId child, LayerId parent)
{
	foreach (pair : self.sublayers) if (pair[0].eq(parent) && pair[1].eq(child)) return true;
	return false;
}

// ---------------------------------------------------------------------------
// IdTypeMap: the typed API (Rust's generic methods become macros taking the type)

<*
 The key used in `IdTypeMap`, which is a combination of an `Id` and a type.
 Rust: `egui::util::id_type_map::RawKey`.

 This key can be used to remove or access values in the `IdTypeMap` without
 knowledge of the type that is required for other accessors.

 RawKeys make no guarantees about layout or their ability to be persisted.
 They only produce deterministic results if they are used with the map
 they were initially obtained from. Using them on other instances of `IdTypeMap`
 may produce unexpected behavior.
*>
alias RawKey = IdTypeKey;

<* Is this value temporary (not persisted)? Rust: `Element::is_temp`. *>
fn bool IdTypeEntry.is_temp(&self) => !self.persisted;

<*
 Store `value` under `id`, taking ownership of it. A value of the same type already stored there is released
 first (its `free()`, Rust: `Drop`), unless `value` is a bit-identical copy of it.
*>
macro void IdTypeMap.insert_value(&self, Id id, value, bool persisted) @private
{
	var $Type = $Typeof(value);
	$Type* existing = self.get(id, $Type);
	if (existing)
	{
		$if $defined(($Type){}.free()):
			$Type new_value = value;
			if (!mem::equals(existing, &new_value, $Type::size)) existing.free();
		$endif
	}
	else
	{
		existing = self.get_or_default(id, $Type);
	}
	*existing = value;
	self.map.get_ref({ id, $Type::typeid })!!.persisted = persisted;
}

<*
 Store `value` under `id` (replacing, and releasing, any value of the same type), as a temporary value.
 Rust: `IdTypeMap::insert_temp`.
*>
macro void IdTypeMap.insert_temp(&self, Id id, value) => self.insert_value(id, value, false);

<*
 Store `value` under `id`, marked as persisted. This port serializes only egui's own state types (see
 memory_persistence.c3); other persisted values live as long as the Memory. Rust: `IdTypeMap::insert_persisted`.
*>
macro void IdTypeMap.insert_persisted(&self, Id id, value) => self.insert_value(id, value, true);

<*
 Read a value without trying to deserialize a persisted value. Rust: `IdTypeMap::get_temp`.

 The call copies the value (if found), so make sure it is cheap to copy!
*>
macro IdTypeMap.get_temp(&self, Id id, $Type)
{
	$Type* p = self.get(id, $Type);
	if (!p) return ($Type)NOT_FOUND~;
	return *p;
}

<*
 Read a value (in Rust, deserializing it first if needed; here the same as `get_temp`).
 Rust: `IdTypeMap::get_persisted`.

 The call copies the value (if found), so make sure it is cheap to copy!
*>
macro IdTypeMap.get_persisted(&self, Id id, $Type) => self.get_temp(id, $Type);

<*
 The value under a raw key (as an `any`). Rust: `IdTypeMap::get_temp_raw`.
 @return? NOT_FOUND
*>
fn any? IdTypeMap.get_temp_raw(&self, RawKey raw)
{
	IdTypeEntry e = self.map.get(raw)!;
	return any_make(e.value, raw.type);
}

<*
 The value under a raw key (as an `any`), to change. Rust: `IdTypeMap::get_temp_raw_mut`.
 @return? NOT_FOUND
*>
fn any? IdTypeMap.get_temp_raw_mut(&self, RawKey raw) => self.get_temp_raw(raw);

<* The `$Type` under `id`, inserting `or_insert` first if missing. Rust: `IdTypeMap::get_temp_mut_or`. *>
macro IdTypeMap.get_temp_mut_or(&self, Id id, or_insert)
{
	var $Type = $Typeof(or_insert);
	if (!self.get(id, $Type)) self.insert_temp(id, or_insert);
	return self.get(id, $Type);
}

<* The `$Type` under `id`, inserting `or_insert` (persisted) first if missing. Rust: `IdTypeMap::get_persisted_mut_or`. *>
macro IdTypeMap.get_persisted_mut_or(&self, Id id, or_insert)
{
	var $Type = $Typeof(or_insert);
	if (!self.get(id, $Type)) self.insert_persisted(id, or_insert);
	return self.get(id, $Type);
}

<* The `$Type` under `id`, inserting a zeroed one first if missing. Rust: `IdTypeMap::get_temp_mut_or_default`. *>
macro IdTypeMap.get_temp_mut_or_default(&self, Id id, $Type) => self.get_or_default(id, $Type);

<* The `$Type` under `id`, inserting a zeroed persisted one first if missing. Rust: `IdTypeMap::get_persisted_mut_or_default`. *>
macro IdTypeMap.get_persisted_mut_or_default(&self, Id id, $Type)
{
	$Type* p = self.get_or_default(id, $Type);
	self.map.get_ref({ id, $Type::typeid })!!.persisted = true;
	return p;
}

<* The `$Type` under `id`, inserting `insert_with()` first if missing. Rust: `IdTypeMap::get_temp_mut_or_insert_with`. *>
macro IdTypeMap.get_temp_mut_or_insert_with(&self, Id id, insert_with)
{
	var $Type = $Typeof(insert_with());
	if (!self.get(id, $Type)) self.insert_temp(id, insert_with());
	return self.get(id, $Type);
}

<* The `$Type` under `id`, inserting `insert_with()` (persisted) first if missing. Rust: `IdTypeMap::get_persisted_mut_or_insert_with`. *>
macro IdTypeMap.get_persisted_mut_or_insert_with(&self, Id id, insert_with)
{
	var $Type = $Typeof(insert_with());
	if (!self.get(id, $Type)) self.insert_persisted(id, insert_with());
	return self.get(id, $Type);
}

<* Remove the `$Type` stored under `id` and return it. Rust: `IdTypeMap::remove_temp`. *>
macro IdTypeMap.remove_temp(&self, Id id, $Type)
{
	$Type* p = self.get(id, $Type);
	if (!p) return ($Type)NOT_FOUND~;
	$Type value = *p;
	IdTypeKey key = { id, $Type::typeid };
	alloc::free(self.allocator, p); // the value is returned, so its `free` is not called
	self.map.remove(key)!!;
	return value;
}

<*
 Remove the value under a raw key; it is freed (with its type's `free`). Rust: `IdTypeMap::remove_temp_raw`
 (which returns the box; the value cannot outlive its entry here).
*>
fn void IdTypeMap.remove_temp_raw(&self, RawKey raw)
{
	if (try e = self.map.get(raw))
	{
		e.free(self.allocator);
		self.map.remove(raw)!!;
	}
}

<* Remove (and free) all values of type `$Type`. Rust: `IdTypeMap::remove_by_type`. *>
macro void IdTypeMap.remove_by_type(&self, $Type)
{
	IdTypeKey[] keys = self.map.keys(tmem);
	foreach (k : keys) if (k.type == $Type::typeid) self.remove_temp_raw(k);
}

<* Pointers to all values of type `$Type` (allocated with `allocator`). Rust: `IdTypeMap::iter_temp_by_type`. *>
macro IdTypeMap.iter_temp_by_type(&self, $Type, Allocator allocator = tmem)
{
	List{$Type*} out;
	out.init(allocator);
	self.map.@each(; IdTypeKey key, IdTypeEntry entry) {
		if (key.type == $Type::typeid) out.push(($Type*)entry.value);
	};
	return out.array_view();
}

<* Pointers to all values of type `$Type`, to change (allocated with `allocator`). Rust: `IdTypeMap::iter_mut_temp_by_type`. *>
macro IdTypeMap.iter_mut_temp_by_type(&self, $Type, Allocator allocator = tmem) => self.iter_temp_by_type($Type, allocator);

<* Remove (and free) all values. Rust: `IdTypeMap::clear`. *>
fn void IdTypeMap.clear(&self)
{
	self.map.@each(; IdTypeKey key, IdTypeEntry entry) { entry.free(self.allocator); };
	self.map.clear();
}

<* Is the map empty? Rust: `IdTypeMap::is_empty`. *>
fn bool IdTypeMap.is_empty(&self) => self.map.is_empty();
<* Number of values. Rust: `IdTypeMap::len`. *>
fn usz IdTypeMap.len(&self) => (usz)self.map.len();

<*
 Returns all `RawKey`s to the temporary (not persisted) values in this map (allocated with `allocator`).
 Rust: `IdTypeMap::temp_keys`.

 The returned keys can only be used with this map.
*>
fn RawKey[] IdTypeMap.temp_keys(&self, Allocator allocator = tmem)
{
	List{RawKey} out;
	out.init(allocator);
	self.map.@each(; IdTypeKey key, IdTypeEntry entry) {
		if (!entry.persisted) out.push(key);
	};
	return out.array_view();
}

<* Number of persisted values. Rust: `IdTypeMap::count_serialized`. *>
fn usz IdTypeMap.count_serialized(&self)
{
	usz n;
	self.map.@each(; IdTypeKey key, IdTypeEntry entry) { if (entry.persisted) n++; };
	return n;
}

<* Number of values of type `$Type`. Rust: `IdTypeMap::count`. *>
macro usz IdTypeMap.count(&self, $Type)
{
	usz n;
	self.map.@each(; IdTypeKey key, IdTypeEntry entry) { if (key.type == $Type::typeid) n++; };
	return n;
}

<* The persisted-bytes budget per type (0 = unlimited). Rust: `IdTypeMap::max_bytes_per_type`. *>
fn usz IdTypeMap.max_bytes_per_type(&self) => self.max_bytes_per_type_;

<*
 Set the persisted-bytes budget per type (Rust drops the oldest serialized values beyond it). This port only
 serializes egui's own small state records, so the budget is recorded but not needed. Rust: `IdTypeMap::set_max_bytes_per_type`.
*>
fn void IdTypeMap.set_max_bytes_per_type(&self, usz max_bytes_per_type) => self.max_bytes_per_type_ = max_bytes_per_type;

<* Constructors of `RawKey` (Rust: `RawKey::new::<T>(id)`). *>
module egui::raw_key;
import emath, ecolor, epaint, std::collections::list, std::collections::map, std::math @norecurse, std::io, egui;

<* The raw key of the `$Type` stored under `id`. Rust: `RawKey::new`. *>
macro RawKey new(Id id, $Type) => { id, $Type::typeid };
