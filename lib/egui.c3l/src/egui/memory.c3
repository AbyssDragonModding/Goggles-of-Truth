<*
 Memory: state that persists between frames (egui/src/memory.rs): focus, interaction,
 window positions and per-widget state (collapsing headers, scroll offsets, text cursors).
*>
module egui;
import emath, ecolor, epaint, std::collections::list, std::collections::map;

<* Key of `IdTypeMap`: an id and the type stored under it. *>
struct IdTypeKey
{
	Id id; // the id
	typeid type; // the type of the value
}

<* Hash for use as a HashMap key. *>
fn uint IdTypeKey.hash(self) => self.id.hash() ^ (uint)(usz)self.type * 0x9E3779B1;
<* Equality for use as a HashMap key. *>
fn bool IdTypeKey.equals(self, IdTypeKey o) => self.id == o.id && self.type == o.type;

<* Releases what a value stored in an `IdTypeMap` owns (its `free` method; Rust: `Drop`). *>
alias IdTypeDropFn = fn void(void* value);

<* A value of an `IdTypeMap`: the heap allocated value and how to release what it owns (null: nothing). *>
struct IdTypeEntry
{
	void* value; // the `$Type*` given out by `get_or_default`
	IdTypeDropFn drop; // calls `$Type.free` before the value is freed, if the type has one
	bool persisted; // inserted with the `_persisted` API (Rust: serialized with the memory)
}

<* Release the entry: its type's `free` (if any), then the value itself (allocated by the map's `allocator`). *>
fn void IdTypeEntry.free(&self, Allocator allocator)
{
	if (self.drop) self.drop(self.value);
	alloc::free(allocator, self.value);
}

<*
 Stores values identified by an `Id` AND the type of the value: it maps `(Id, typeid)` to any value you want.

 Values are allocated with the map's allocator (default `mem`), zero initialized on first access, and live
 until removed, replaced or the Memory is freed; a type with a `free(&self)` method has it called then (Rust: `Drop`).
 The map owns a value only through such a zero-argument `free()`: a type whose `free` needs an allocator (for
 example `String`) is stored as a borrowed value and never freed by the map. A value that is replaced by
 `insert_temp` / `insert_persisted` is released first (unless the new value is a bit-identical copy of it), so do
 not insert a copy that shares owned memory with the stored value; change it in place through `get_or_default`.
 Keep them small and light.

 Values can either be "persisted" (serializable) or "temporary" (cleared when egui is shut down).

 You can store state using the key `Id.NULL` (ID_NULL). The state will then only be identified by its type.
*>
struct IdTypeMap
{
	HashMap{IdTypeKey, IdTypeEntry} map;
	<*
	 The maximum number of bytes that will be used to
	 store the persisted state of a single widget type (see `set_max_bytes_per_type`).

	 Some egui widgets store persisted state that is
	 serialized to disk by some backends (e.g. `eframe`).

	 Example of such widgets is `CollapsingHeader` and `Window`.
	 If you keep creating widgets with unique ids (e.g. `Window`s with many different names),
	 egui will use up more and more space for these widgets, until this limit is reached.

	 Once this limit is reached, the state that was read the longest time ago will be dropped first
	 (in Rust; this port records the budget but does not enforce it).

	 This value in itself will not be serialized.
	*>
	usz max_bytes_per_type_;
	Allocator allocator; // owns the map and the values (a zero-initialized map uses `mem` on first insert)
}

<* Set up an empty map whose values are allocated with `allocator`. *>
fn void IdTypeMap.init(&self, Allocator allocator = mem)
{
	self.allocator = allocator;
	self.map.init(allocator);
}

<* The value of type `$Type` stored under `id`, creating a zeroed one if missing. Rust: `get_temp_mut_or_default`. *>
macro IdTypeMap.get_or_default(&self, Id id, $Type)
{
	IdTypeKey key = { id, $Type::typeid };
	if (try existing = self.map.get(key)) return ($Type*)existing.value;
	if (!self.allocator) self.init();
	IdTypeEntry entry = { .value = alloc::new(self.allocator, $Type) };
	$if $defined(($Type){}.free()): // a `free()` that needs no allocator (a borrowed String has none)
		entry.drop = fn void(void* value) => (($Type*)value).free();
	$endif
	self.map.set(key, entry);
	return ($Type*)entry.value;
}

<* The value of type `$Type` stored under `id`, or null. Rust: `get_temp`. *>
macro IdTypeMap.get(&self, Id id, $Type)
{
	if (try existing = self.map.get({ id, $Type::typeid })) return ($Type*)existing.value;
	return ($Type*)null;
}

<* Remove (and free) the value of type `$Type` stored under `id`, if any. *>
macro void IdTypeMap.remove(&self, Id id, $Type)
{
	IdTypeKey key = { id, $Type::typeid };
	if (try existing = self.map.get(key))
	{
		existing.free(self.allocator);
		self.map.remove(key)!!; // just found, so it is there
	}
}

<* Free the map and all values. *>
fn void IdTypeMap.free(&self)
{
	self.map.@each(; IdTypeKey key, IdTypeEntry entry) { entry.free(self.allocator); };
	self.map.free();
}

<*
 The state of the interaction in egui,
 i.e. what is being dragged.

 Say there is a button in a scroll area.
 If the user clicks the button, the button should click.
 If the user drags the button we should scroll the scroll area.
 Therefore, when the mouse is pressed, we register both the button
 and the scroll area (as the potential click and drag ids).
 If the user releases the button without moving the mouse, we register it as a click.
 If the cursor moves too much, we clear the click id and start passing move events to the drag id.
*>
struct InteractionState
{
	<* A widget interested in clicks that has a mouse press on it. *>
	Id potential_click_id;
	<*
	 A widget interested in drags that has a mouse press on it.

	 Note that this is set as soon as the mouse is pressed,
	 so the widget may not yet be marked as "dragged",
	 as that can only happen after the mouse has moved a bit
	 (at least if the widget is interested in both clicks and drags).
	*>
	Id potential_drag_id;
	<* The widget currently being dragged (decidedly), if any. *>
	Id dragged_id;
	<* The widget dragged last frame. *>
	Id prev_dragged_id;
	<* The widget the secondary button was pressed on. *>
	Id secondary_click_id;
	<* The widget each non-primary button (secondary, middle, extra) was pressed on, by `PointerButton` ordinal. *>
	Id[NUM_POINTER_BUTTONS] button_click_id;
	<* The potential drag widget doesn't sense clicks: the drag starts on press. *>
	bool drag_needs_no_click;
	<*
	 The widget that was long-pressed on a touch screen this pass (ID_NULL: none), which triggers a secondary click
	 on it (context menu). Rust: `InteractionSnapshot::long_touched`.
	*>
	Id long_touched_id;
	<* The widget clicked (primary button) this pass, decided at its start. Rust: `InteractionSnapshot::clicked`. *>
	Id clicked_id;
}

<*
 State of an `Area` that is persisted between frames.

 Areas back `Window`s and other floating containers,
 like tooltips and the popups of `ComboBox`.
*>
struct AreaState
{
	<* Last known position of the pivot (here the left-top corner). *>
	Pos2 pivot_pos;
	<*
	 Last known size.

	 Area size is intentionally NOT persisted between sessions,
	 so that a bad tooltip or menu size won't be remembered forever.
	 A resizable `Window` remembers the size the user picked using
	 the state in the `Resize` container.
	*>
	Vec2 size;
	<* Is `size` known. *>
	bool has_size;
	<* If false, clicks go straight through to what is behind us. Useful for tooltips etc. *>
	bool interactable;
	<* Shown this frame. *>
	bool visible_this_frame;
	<* Was it shown last frame. *>
	bool visible_last_frame;
	<* Last frame it was shown. *>
	ulong last_frame_nr;
}

<* Where the area is on screen. *>
fn Rect AreaState.rect(&self) => rect::from_min_size(self.pivot_pos, self.size);

<*
 Keeps track of `Area`s, which are free-floating `Ui`s (their z-order and states).
 These areas can be in any `Order`.
*>
struct Areas
{
	<* State per area id. *>
	HashMap{Id, AreaState} states;
	<* All layers back-to-front, top is last. *>
	List{LayerId} order;
	<*
	 When an area wants to be on top, it is assigned here.
	 This is used to reorder the layers at the end of the frame.
	 If several layers want to be on top, they will keep their relative order.
	 This means closing three windows and then reopening them all in one frame
	 results in them being sent to the top and keeping their previous internal order.
	*>
	List{LayerId} wants_to_be_on_top;
	<*
	 (parent, child) pairs set this pass, see `set_sublayer`.

	 The child sublayers are moved directly above the parent layer in the ordering.
	*>
	List{LayerId[2]} sublayers;
	<*
	 The (parent, child) sublayer pairs of the last pass (what `sublayers` was at its end).
	 Hit testing uses these to also consider the sublayers of the layer under the pointer.
	*>
	List{LayerId[2]} sublayers_last_pass;
}

<* Set up empty lists, allocated with `allocator`. *>
fn void Areas.init(&self, Allocator allocator = mem)
{
	self.states.init(allocator);
	self.order.init(allocator);
	self.wants_to_be_on_top.init(allocator);
	self.sublayers.init(allocator);
	self.sublayers_last_pass.init(allocator);
}

<* Free the lists. *>
fn void Areas.free(&self)
{
	self.states.free();
	self.order.free();
	self.wants_to_be_on_top.free();
	self.sublayers.free();
	self.sublayers_last_pass.free();
}

<* The state of an area, or null. *>
fn AreaState* Areas.get(&self, Id id) => self.states.get_ref(id) ?? null;

<*
 Set the state of the area of the given layer for this pass, adding it to the z-order if new.

 `Area` does this for you. Call it yourself for a layer you show without an
 `Area` (e.g. with `UiBuilder.layer_id`) that should still be found by
 `layer_id_at`, so that it gets the hover and the scroll wheel over its rectangle
 instead of the layers behind it.

 The rectangle is `AreaState.rect`, in the coordinates of the layer
 (before any `Context.set_transform_layer`).
 If `AreaState.interactable` is `false`, the pointer goes through the layer.

 Call this every pass the layer is shown.
 Once you stop, the layer is still found for one more pass, like an `Area` that is no longer shown.

 @param layer : "the area's layer"
 @param state : "its state this pass"
*>
fn void Areas.set_state(&self, LayerId layer, AreaState state)
{
	// The layer is visible this pass; whether it was visible last pass is the Areas' own bookkeeping.
	state.visible_this_frame = true;
	state.visible_last_frame = false;
	if (try old = self.states.get_ref(layer.id)) state.visible_last_frame = old.visible_last_frame;
	self.states.set(layer.id, state);
	foreach (l : self.order) if (l.eq(layer)) return;
	self.order.push(layer);
}

<* Move this layer to the top of its `Order`. *>
fn void Areas.move_to_top(&self, LayerId layer)
{
	foreach (i, l : self.order)
	{
		if (l.eq(layer))
		{
			self.order.remove_at(i);
			break;
		}
	}
	self.order.push(layer);
	foreach (l : self.wants_to_be_on_top) if (l.eq(layer)) return;
	self.wants_to_be_on_top.push(layer);
}

<*
 Index in the paint order (higher is on top).
 @return? NOT_FOUND : "the layer is not an area known to `Areas` (e.g. a panel)"
*>
fn sz? Areas.order_index(&self, LayerId layer)
{
	foreach (i, l : self.order) if (l.eq(layer)) return i;
	return NOT_FOUND~;
}

<*
 The top-most interactable area layer under `pos`, or the background layer. Rust: `Areas::layer_id_at`.

 The area rectangles are in their layer's coordinates: they are transformed with `layer_to_global`
 (see `Context.set_transform_layer`) before testing them against the global `pos`.
*>
fn LayerId Areas.layer_id_at(&self, Pos2 pos, float resize_margin, HashMap{LayerId, TSTransform}* layer_to_global = null)
{
	LayerId best = layer_id::background();
	int best_order = -1;
	sz best_index = -1;
	foreach (i, layer : self.order)
	{
		AreaState*? st = self.states.get_ref(layer.id);
		if (catch st) continue;
		if (!(st.visible_last_frame || st.visible_this_frame) || !st.interactable || !layer.allow_interaction()) continue;
		Rect r = st.rect();
		if (layer_to_global)
		{
			if (try to_global = layer_to_global.get(layer)) r = to_global.mul_rect(r);
		}
		if (layer.order == MIDDLE) r = r.expand(resize_margin);
		if (!r.contains(pos)) continue;
		int ord = layer.order.ordinal;
		if (ord > best_order || (ord == best_order && i > best_index))
		{
			best = layer;
			best_order = ord;
			best_index = i;
		}
	}
	return best;
}

<* Called at the end of each frame: forget areas that were not shown. *>
fn void Areas.end_pass(&self, ulong frame_nr)
{
	self.wants_to_be_on_top.clear();
	for (sz i = self.order.len(); i > 0; i--)
	{
		LayerId layer = self.order[i - 1];
		AreaState*? st = self.states.get_ref(layer.id);
		if (catch st)
		{
			self.order.remove_at(i - 1);
			continue;
		}
		st.visible_last_frame = st.visible_this_frame || st.last_frame_nr == frame_nr;
		st.visible_this_frame = false;
		if (!st.visible_last_frame && frame_nr - st.last_frame_nr > 2)
		{
			self.order.remove_at(i - 1);
		}
	}
	// Put sublayers directly above their parent (Rust: `Areas::end_pass`).
	foreach (pair : self.sublayers)
	{
		sz? parent_pos = self.order_index(pair[0]);
		sz? child_pos = self.order_index(pair[1]);
		if (catch parent_pos) continue;
		if (catch child_pos) continue;
		self.order.remove_at(child_pos);
		if (child_pos < parent_pos) parent_pos--;
		sz insert_at = parent_pos + 1;
		while (insert_at < self.order.len() && self.is_sublayer_of(self.order[insert_at], pair[0])) insert_at++;
		self.order.insert_at(insert_at, pair[1]);
	}
	self.sublayers_last_pass.clear();
	foreach (pair : self.sublayers) self.sublayers_last_pass.push(pair);
	self.sublayers.clear();
}

<* How deeply sub-menus can nest. *>
const usz MAX_POPUP_DEPTH = 8;

<*
 The data that egui persists between frames.

 This includes window positions and sizes,
 how far the user has scrolled in a `ScrollArea` etc.

 If you want this to persist when closing your app, you should serialize Memory and store it
 (see `Memory.save` / `Memory.load`).

 If you want to store data for your widgets, you should look at `data`.
*>
struct Memory
{
	Id focus_id; // widget with keyboard focus
	Id focus_id_last_frame; // who had focus last frame
	bool focus_lock;                 // e.g. a multiline text edit eats Tab
	bool focus_given_this_frame;
	Id[MAX_POPUP_DEPTH] popup_stack; // open popups: [0] is the root, the rest are nested sub-menus
	usz popup_depth; // number of open popups
	Id open_popup_this_frame; // popup opened this frame
	<* How and when interaction happens (clicks and drags). *>
	InteractionState interaction;
	<* The memory of the `Area`s, such as `Window`s. *>
	Areas areas;
	<*
	 This map stores some superficial state for all widgets with custom `Id`s.

	 This includes storing whether a `CollapsingHeader` is open, how far scrolled a
	 `ScrollArea` is, where the cursor in a `TextEdit` is, etc.

	 This is NOT meant to store any important data. Store that in your own structures!

	 Keep your values cheap to copy.

	 To store a state common for all your widgets (a singleton), use ID_NULL as the key.
	*>
	IdTypeMap data;
	Id everything_is_visible_id; // reserved

	// Added for the Memory API port (memory_api.c3):
	<* Global egui options (theme, styles, zoom, ...). *>
	Options options;
	EventFilter focus_filter; // events the focused widget keeps for itself, see `set_focus_lock_filter`
	<* The focus move requested this pass, after applying the focused widget's event filter (Tab, Shift+Tab, `move_focus`). *>
	FocusDirection focus_direction;
	<* How the keyboard focus got to the focused widget, see `focused_via`. *>
	FocusDirection focused_via_;
	<*
	 If set, the next widget that is interested in focus will automatically get it.
	 Probably because the user pressed Tab.
	*>
	bool give_to_next;
	<* The last widget interested in focus. *>
	Id last_interested;
	Id focus_id_two_frames_ago; // who had focus two passes ago (for `lost_focus`)
	Id focus_id_prev_pass_; // `focus_id_last_frame` as set by the last `begin_pass`
	Id focus_next_frame; // focus given at the start of the next pass
	bool has_top_modal_layer; // is `top_modal_layer_` set
	<* The top modal layer (from the previous frame). *>
	LayerId top_modal_layer_;
	bool has_top_modal_layer_current_frame;
	<* The top-most modal layer from the current frame. *>
	LayerId top_modal_layer_current_frame;
	HashMap{Id, Rect} focus_widgets_cache; // widgets interested in focus, with their rects
	<*
	 If true, all windows, menus, tooltips, etc., will be visible at once.

	 This is useful for testing, benchmarking, pre-caching, etc.

	 Experimental feature!
	*>
	bool everything_is_visible_;
	<* Whether to inform the backend to interrupt any ongoing IME composition this pass. *>
	bool requested_interrupt_ime;
	HashMap{LayerId, TSTransform} to_global; // layer transforms, see `Context.set_transform_layer`
	<*
	 Can be used to cache computations from one frame to another (see cache.c3).
	 Values are evicted when unused for a pass.

	 This is for saving CPU time when you have something that may take 1-100ms to compute.
	 Very slow operations (>100ms) should instead be done async (i.e. in another thread)
	 so as not to lock the UI thread.
	*>
	CacheStorage caches;
	Allocator allocator; // owns the maps, the areas and the stored values (see `init`)
}

<* Set up an empty memory whose state is allocated with `allocator`; free it with `free()`. *>
fn void Memory.init(&self, Allocator allocator = mem)
{
	*self = { .options = options::default_(), .allocator = allocator };
	self.areas.init(allocator);
	self.data.init(allocator);
	self.focus_widgets_cache.init(allocator);
	self.to_global.init(allocator);
	self.caches.init(allocator);
}

<* Free the memory. *>
fn void Memory.free(&self)
{
	self.areas.free();
	self.data.free();
	self.focus_widgets_cache.free();
	self.to_global.free();
	self.caches.free();
}

<*
 The per-viewport part of `Memory` (Rust: the `ViewportIdMap`s `areas`, `interactions`, `focus` and `popups` of
 `Memory`): the `Area`s, the interaction state, the keyboard focus and the open popups of one viewport.

 The Memory holds the values of the current viewport in its own fields; the Context keeps one `ViewportMemory`
 per other viewport (in its `ViewportState`) and swaps them in with `Memory.swap_viewport` when the current
 viewport changes (Rust: `Memory::set_viewport_id`). The data, options, caches and layer transforms are shared.
*>
struct ViewportMemory
{
	Id focus_id;
	Id focus_id_last_frame;
	bool focus_lock;
	bool focus_given_this_frame;
	Id[MAX_POPUP_DEPTH] popup_stack;
	usz popup_depth;
	Id open_popup_this_frame;
	InteractionState interaction;
	Areas areas;
	EventFilter focus_filter;
	FocusDirection focus_direction;
	FocusDirection focused_via_;
	bool give_to_next;
	Id last_interested;
	Id focus_id_two_frames_ago;
	Id focus_id_prev_pass_;
	Id focus_next_frame;
	bool has_top_modal_layer;
	LayerId top_modal_layer_;
	bool has_top_modal_layer_current_frame;
	LayerId top_modal_layer_current_frame;
	HashMap{Id, Rect} focus_widgets_cache;
	bool requested_interrupt_ime;
}

<* Set up the memory of a new viewport (no focus, no areas), allocated with `allocator`. *>
fn void ViewportMemory.init(&self, Allocator allocator = mem)
{
	*self = {};
	self.areas.init(allocator);
	self.focus_widgets_cache.init(allocator);
}

<* Free the areas and the focus cache. *>
fn void ViewportMemory.free(&self)
{
	self.areas.free();
	self.focus_widgets_cache.free();
}

<*
 Exchange the per-viewport fields of the memory with `other`: the values of the current viewport go to `other`
 and those of `other` become current. Rust: `Memory::set_viewport_id`.
*>
fn void Memory.swap_viewport(&self, ViewportMemory* other)
{
	@swap(self.focus_id, other.focus_id);
	@swap(self.focus_id_last_frame, other.focus_id_last_frame);
	@swap(self.focus_lock, other.focus_lock);
	@swap(self.focus_given_this_frame, other.focus_given_this_frame);
	@swap(self.popup_stack, other.popup_stack);
	@swap(self.popup_depth, other.popup_depth);
	@swap(self.open_popup_this_frame, other.open_popup_this_frame);
	@swap(self.interaction, other.interaction);
	@swap(self.areas, other.areas);
	@swap(self.focus_filter, other.focus_filter);
	@swap(self.focus_direction, other.focus_direction);
	@swap(self.focused_via_, other.focused_via_);
	@swap(self.give_to_next, other.give_to_next);
	@swap(self.last_interested, other.last_interested);
	@swap(self.focus_id_two_frames_ago, other.focus_id_two_frames_ago);
	@swap(self.focus_id_prev_pass_, other.focus_id_prev_pass_);
	@swap(self.focus_next_frame, other.focus_next_frame);
	@swap(self.has_top_modal_layer, other.has_top_modal_layer);
	@swap(self.top_modal_layer_, other.top_modal_layer_);
	@swap(self.has_top_modal_layer_current_frame, other.has_top_modal_layer_current_frame);
	@swap(self.top_modal_layer_current_frame, other.top_modal_layer_current_frame);
	@swap(self.focus_widgets_cache, other.focus_widgets_cache);
	@swap(self.requested_interrupt_ime, other.requested_interrupt_ime);
}

<*
 Does this widget have keyboard focus?

 This function does not consider whether the UI as a whole (e.g. window)
 has the keyboard focus. That makes this function suitable for deciding
 widget state that should not be disrupted if the user moves away from
 the window and back.
*>
fn bool Memory.has_focus(&self, Id id) => self.focus_id == id && !id.is_null();
<*
 Give keyboard focus to a specific widget.
 See also `Response.request_focus`.

 Calling this will interrupt IME composition, unless the widget already has focus.
*>
fn void Memory.request_focus(&self, Id id)
{
	if (self.focus_id != id)
	{
		self.interrupt_ime();
		self.focus_lock = false; // the lock belongs to the widget that had focus (Rust: its EventFilter)
		self.focus_filter = {};
		self.focused_via_ = NONE;
	}
	self.focus_id = id;
	self.focus_given_this_frame = true;
}
<*
 Surrender keyboard focus for a specific widget, if it has it.
 See also `Response.surrender_focus`.
*>
fn void Memory.surrender_focus(&self, Id id)
{
	if (self.focus_id == id) self.focus_id = ID_NULL;
}
<* Remove keyboard focus from whichever widget has it. *>
fn void Memory.stop_text_input(&self) => self.focus_id = ID_NULL;

<* Is this popup (or sub-menu) open? *>
fn bool Memory.is_popup_open(&self, Id id)
{
	return (!id.is_null() && @ok(self.popup_level(id))) || self.everything_is_visible_;
}
<*
 Is a popup or (context) menu open?

 Will return false for tooltips (which are technically popups as well).
*>
fn bool Memory.any_popup_open(&self) => self.popup_depth > 0 || self.everything_is_visible_;
<* The outermost open popup (a menu, combo box, ...), or ID_NULL. *>
fn Id Memory.root_popup(&self) => self.popup_depth > 0 ? self.popup_stack[0] : ID_NULL;
<* The innermost open popup, or ID_NULL. *>
fn Id Memory.top_popup(&self) => self.popup_depth > 0 ? self.popup_stack[self.popup_depth - 1] : ID_NULL;
<*
 Depth of an open popup in the stack (0 = root).
 @return? NOT_FOUND : "the popup is not open"
*>
fn usz? Memory.popup_level(&self, Id id)
{
	foreach (usz i, open : self.popup_stack[:self.popup_depth]) if (open == id) return i;
	return NOT_FOUND~;
}
<* Open a popup, closing any other (only one popup tree is open at a time). *>
fn void Memory.open_popup(&self, Id id)
{
	self.popup_stack[0] = id;
	self.popup_depth = 1;
	self.open_popup_this_frame = id;
}
<* Open a sub-menu of the open popup `parent`, closing the parent's other sub-menus. *>
fn void Memory.open_sub_popup(&self, Id parent, Id id)
{
	usz? level = self.popup_level(parent);
	if (catch level) return;
	if (level + 1 >= MAX_POPUP_DEPTH) return;
	if (level + 1 < self.popup_depth && self.popup_stack[level + 1] == id) return;
	self.popup_stack[level + 1] = id;
	self.popup_depth = level + 2;
	self.open_popup_this_frame = id;
}
<* Close the sub-menus of `id` (keeping `id` open). *>
fn void Memory.close_popups_above(&self, Id id)
{
	if (try level = self.popup_level(id)) self.popup_depth = level + 1;
}
<*
 Close the popup `id` and its sub-menus, if it is open; with no id (ID_NULL), close all popups.
 Rust: `Memory::close_popup(id)` (this port keeps a stack of nested popups).
*>
fn void Memory.close_popup(&self, Id id = ID_NULL)
{
	if (id.is_null())
	{
		self.popup_depth = 0;
		return;
	}
	if (try level = self.popup_level(id)) self.popup_depth = level;
}
<* Open the popup if closed, close it if open. *>
fn void Memory.toggle_popup(&self, Id id)
{
	if (self.is_popup_open(id))
	{
		self.close_popup();
	}
	else
	{
		self.open_popup(id);
	}
}
