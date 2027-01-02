<*
 The Windows platform adapter (Rust: adapter.rs): owns the accessibility tree of one window, answers WM_GETOBJECT with
 the root provider and turns tree updates into UIA events.

 Lifecycle (Rust: `State`): INACTIVE until the first WM_GETOBJECT; then the `ActivationHandler` is asked for the
 initial tree. If it gives one the adapter is ACTIVE; if not (it will send the tree later through `update_if_active`)
 the adapter serves a placeholder tree (one WINDOW node) until that first update arrives: PLACEHOLDER.

 C3: `update_if_active` and `update_window_focus_state` return the events as `QueuedEvents` (Rust's
 `Option<QueuedEvents>`: the fault NOT_ACTIVE for `None`); the caller raises them with `QueuedEvents.raise` once it
 holds no lock that the WM_GETOBJECT handler needs, which also frees them.
*>
module accesskit_windows @feat(WIN32);
import accesskit, accesskit_consumer, accesskit_windows::ffi, std::collections::list;

alias ChangeHandler @local = accesskit_consumer::ChangeHandler;

<* The event that the focus moved to node `id` (call with the lock held). Rust: `focus_event`. *>
fn QueuedEvent focus_event(Context* context, FullNodeId id) @private
{
	PlatformNode* node = context.get_or_create_platform_node(id);
	defer node.release();
	return simple_event(node, ffi::UIA_AUTOMATION_FOCUS_CHANGED_EVENT_ID);
}

<* The selection changes of one selection container (or of a single node). Rust: `SelectionChanges`. *>
struct SelectionChanges @private
{
	FullNodeId key;
	List{FullNodeId} added_items;
	List{FullNodeId} removed_items;
}

fn void add_unique(List{FullNodeId}* list, FullNodeId id) @private
{
	foreach (item : *list) if (item == id) return;
	list.push(id);
}

<*
 Collects the UIA events of a tree change. Rust: `AdapterChangeHandler`.
 C3: its lists use `mem` (the consumer calls it inside its own `@pool`) and are released by `free`.
*>
struct AdapterChangeHandler (ChangeHandler)
{
	Context* context;
	List{QueuedEvent} queue;
	List{FullNodeId} text_changed;
	List{SelectionChanges} selection_changed;
}

fn void AdapterChangeHandler.init(&self, Context* context)
{
	*self = { .context = context };
	self.queue.init(mem);
	self.text_changed.init(mem);
	self.selection_changed.init(mem);
}

<* Release the bookkeeping (not `queue`, which the caller takes with `take_events`). *>
fn void AdapterChangeHandler.free(&self)
{
	self.text_changed.free();
	foreach (&c : self.selection_changed)
	{
		c.added_items.free();
		c.removed_items.free();
	}
	self.selection_changed.free();
}

<* The queued events (taken over by the caller). *>
fn QueuedEvents AdapterChangeHandler.take_events(&self)
{
	QueuedEvents result = { self.queue };
	self.queue = {};
	return result;
}

<* Rust: `insert_text_change_if_needed_parent`. *>
fn void AdapterChangeHandler.insert_text_change_if_needed_parent(&self, NodeRef* node)
{
	if (!TEXT_PATTERN_SUPPORTED || !node.supports_text_ranges()) return;
	FullNodeId id = node.full_id();
	foreach (c : self.text_changed) if (c == id) return;
	PlatformNode* element = self.context.get_or_create_platform_node(id);
	defer element.release();
	// Text change events must come before selection change
	// events. It doesn't matter if text change events come
	// before other events.
	self.queue.push_front(simple_event(element, ffi::UIA_TEXT_TEXT_CHANGED_EVENT_ID));
	self.text_changed.push(id);
}

<* Rust: `insert_text_change_if_needed`. *>
fn void AdapterChangeHandler.insert_text_change_if_needed(&self, NodeRef* node)
{
	if (node.role() != TEXT_RUN) return;
	if (try parent = node.filtered_parent(&filter)) self.insert_text_change_if_needed_parent(&parent);
}

<* A provider for `id`, which may already be gone from the tree (a new reference). Rust: `element_for_possibly_removed_node`. *>
fn PlatformNode* AdapterChangeHandler.element_for_possibly_removed_node(&self, TreeState* tree_state, FullNodeId id)
{
	if (tree_state.has_node(id)) return self.context.get_or_create_platform_node(id);
	return platform_node::new(self.context, id);
}

<* Rust: `handle_selection_state_change`. *>
fn void AdapterChangeHandler.handle_selection_state_change(&self, NodeRef* node, bool is_selected)
{
	// If `node` belongs to a selection container, then map the events with the
	// selection container as the key because |FinalizeSelectionEvents| needs to
	// determine whether or not there is only one element selected in order to
	// optimize what platform events are sent.
	FullNodeId key = node.full_id();
	if (try container = node.selection_container(&filter)) key = container.full_id();
	SelectionChanges* changes;
	foreach (&c : self.selection_changed)
	{
		if (c.key == key)
		{
			changes = c;
			break;
		}
	}
	if (!changes)
	{
		SelectionChanges fresh = { .key = key };
		fresh.added_items.init(mem);
		fresh.removed_items.init(mem);
		self.selection_changed.push(fresh);
		changes = &self.selection_changed[^1];
	}
	add_unique(is_selected ? &changes.added_items : &changes.removed_items, node.full_id());
}

<* Push a SIMPLE event for node `id` (call with the lock held). *>
fn void AdapterChangeHandler.push_simple(&self, FullNodeId id, int event_id)
{
	PlatformNode* element = self.context.get_or_create_platform_node(id);
	defer element.release();
	self.queue.push(simple_event(element, event_id));
}

<* Push an IsSelected property change for `element`. *>
fn void AdapterChangeHandler.push_is_selected(&self, PlatformNode* element, bool new_value)
{
	self.queue.push(property_changed_event(element, ffi::UIA_SELECTION_ITEM_IS_SELECTED_PROPERTY_ID,
		variant::from_bool(!new_value), variant::from_bool(new_value)));
}

<* Per UIA documentation, the "invalidate limit" (System.Windows.Automation.Provider uses 20). *>
const sz INVALIDATE_LIMIT = 20;

<* Turn the selection bookkeeping into events, after the update (call with the lock held). Rust: `enqueue_selection_changes`. *>
fn void AdapterChangeHandler.enqueue_selection_changes(&self, Tree* tree)
{
	TreeState* tree_state = tree.get_state();
	foreach (&changes : self.selection_changed)
	{
		NodeRef? node = tree_state.node_by_id(changes.key);
		if (catch node) continue;
		@pool()
		{
			// Determine if `node` is a selection container with one selected child in
			// order to optimize what platform events are sent.
			bool is_container = false;
			NodeRef only_selected_child;
			bool has_only_selected_child = false;
			if (node.is_container_with_selectable_children())
			{
				is_container = true;
				foreach (child : node.filtered_children(&filter, null, tmem))
				{
					if (child.is_selected() ?? false)
					{
						if (!has_only_selected_child)
						{
							only_selected_child = child;
							has_only_selected_child = true;
						}
						else
						{
							has_only_selected_child = false;
							break;
						}
					}
				}
			}

			if (has_only_selected_child)
			{
				PlatformNode* element = self.context.get_or_create_platform_node(only_selected_child.full_id());
				self.queue.push(simple_event(element, ffi::UIA_SELECTION_ITEM_ELEMENT_SELECTED_EVENT_ID));
				self.push_is_selected(element, true);
				element.release();
				foreach (child_id : changes.removed_items)
				{
					PlatformNode* removed = self.element_for_possibly_removed_node(tree_state, child_id);
					self.push_is_selected(removed, false);
					removed.release();
				}
			}
			else if (is_container && changes.added_items.len() + changes.removed_items.len() > INVALIDATE_LIMIT)
			{
				self.push_simple(node.full_id(), ffi::UIA_SELECTION_INVALIDATED_EVENT_ID);
			}
			else
			{
				bool container_is_multiselectable = is_container && node.is_multiselectable();
				foreach (added_id : changes.added_items)
				{
					PlatformNode* element = self.context.get_or_create_platform_node(added_id);
					self.queue.push(simple_event(element, container_is_multiselectable
						? ffi::UIA_SELECTION_ITEM_ELEMENT_ADDED_TO_SELECTION_EVENT_ID
						: ffi::UIA_SELECTION_ITEM_ELEMENT_SELECTED_EVENT_ID));
					self.push_is_selected(element, true);
					element.release();
				}
				foreach (removed_id : changes.removed_items)
				{
					PlatformNode* element = self.element_for_possibly_removed_node(tree_state, removed_id);
					self.queue.push(simple_event(element, ffi::UIA_SELECTION_ITEM_ELEMENT_REMOVED_FROM_SELECTION_EVENT_ID));
					self.push_is_selected(element, false);
					element.release();
				}
			}
		};
	}
}

<* Rust: `TreeChangeHandler::node_added`. *>
fn void AdapterChangeHandler.node_added(&self, NodeRef* node) @dynamic
{
	self.insert_text_change_if_needed(node);
	if (filter(node) != INCLUDE) return;
	NodeWrapper wrapper = { node };
	if (node.is_dialog()) self.push_simple(node.full_id(), ffi::UIA_WINDOW_WINDOW_OPENED_EVENT_ID);
	@pool()
	{
		if (@ok(wrapper.name()) && node.live() != OFF) self.push_simple(node.full_id(), ffi::UIA_LIVE_REGION_CHANGED_EVENT_ID);
	};
	if (wrapper.is_selection_item_pattern_supported() && wrapper.is_selected()) self.handle_selection_state_change(node, true);
}

<* Rust: `TreeChangeHandler::node_updated`. *>
fn void AdapterChangeHandler.node_updated(&self, NodeRef* old_node, NodeRef* new_node) @dynamic
{
	String? old_raw = old_node.raw_value();
	String? new_raw = new_node.raw_value();
	bool raw_changed = @ok(old_raw) != @ok(new_raw);
	if (!raw_changed && @ok(old_raw)) raw_changed = (old_raw!!) != (new_raw!!);
	if (raw_changed) self.insert_text_change_if_needed(new_node);

	bool old_node_was_filtered_out = filter(old_node) != INCLUDE;
	NodeWrapper old_wrapper = { old_node };
	if (filter(new_node) != INCLUDE)
	{
		if (!old_node_was_filtered_out)
		{
			if (old_node.is_dialog()) self.push_simple(old_node.full_id(), ffi::UIA_WINDOW_WINDOW_CLOSED_EVENT_ID);
			if (old_wrapper.is_selection_item_pattern_supported() && old_wrapper.is_selected())
			{
				self.handle_selection_state_change(old_node, false);
			}
		}
		return;
	}
	PlatformNode* element = self.context.get_or_create_platform_node(new_node.full_id());
	defer element.release();
	NodeWrapper new_wrapper = { new_node };
	new_wrapper.enqueue_property_changes(&self.queue, self.context, element, &old_wrapper);
	@pool()
	{
		String? new_name = new_wrapper.name();
		if (try new_name)
		{
			if (new_node.live() != OFF)
			{
				bool changed = new_node.live() != old_node.live() || old_node_was_filtered_out;
				if (!changed)
				{
					String? old_name = old_wrapper.name();
					changed = !@ok(old_name) || (old_name!!) != new_name;
				}
				if (changed) self.queue.push(simple_event(element, ffi::UIA_LIVE_REGION_CHANGED_EVENT_ID));
			}
		}
	};
	if (old_node_was_filtered_out && new_node.is_dialog())
	{
		self.queue.push(simple_event(element, ffi::UIA_WINDOW_WINDOW_OPENED_EVENT_ID));
	}
	if (new_wrapper.is_selection_item_pattern_supported()
		&& (new_wrapper.is_selected() != old_wrapper.is_selected() || (old_node_was_filtered_out && new_wrapper.is_selected())))
	{
		self.handle_selection_state_change(new_node, new_wrapper.is_selected());
	}
}

<* Rust: `TreeChangeHandler::focus_moved`. *>
fn void AdapterChangeHandler.focus_moved(&self, NodeRef* old_node, NodeRef* new_node) @dynamic
{
	if (new_node) self.queue.push(focus_event(self.context, new_node.full_id()));
}

<* Rust: `TreeChangeHandler::node_removed`. *>
fn void AdapterChangeHandler.node_removed(&self, NodeRef* node) @dynamic
{
	self.insert_text_change_if_needed(node);
	self.context.remove_platform_node(node.full_id());
	if (filter(node) != INCLUDE) return;
	if (node.is_dialog())
	{
		PlatformNode* element = platform_node::new(self.context, node.full_id());
		self.queue.push(simple_event(element, ffi::UIA_WINDOW_WINDOW_CLOSED_EVENT_ID));
		element.release();
	}
	NodeWrapper wrapper = { node };
	if (wrapper.is_selection_item_pattern_supported()) self.handle_selection_state_change(node, false);
}

// ---------------------------------------------------------------------------------------------------------------------
// QueuedEvents

<*
 Events generated by a tree update. Rust: `QueuedEvents`. Must be raised (`raise`) or released (`free`).
*>
struct QueuedEvents
{
	List{QueuedEvent} events;
}

<*
 Raise all queued events synchronously, then release them.

 The window may receive `WM_GETOBJECT` messages during this call.
 This means that any locks required by the `WM_GETOBJECT` handler
 must not be held when this method is called.

 This method should be called on the thread that owns the window.
 It's not clear whether this is a strict requirement of UIA itself,
 but based on the known behavior of UIA, MSAA, and some ATs,
 it's strongly recommended.
*>
fn void QueuedEvents.raise(&self)
{
	foreach (&e : self.events) e.raise();
	self.free();
}

<* Release the events without raising them. *>
fn void QueuedEvents.free(&self)
{
	foreach (&e : self.events) e.free();
	self.events.free();
}

<* The number of events. *>
fn sz QueuedEvents.len(&self) => self.events.len();

// ---------------------------------------------------------------------------------------------------------------------
// Adapter

<* Rust: `PLACEHOLDER_ROOT_ID`. *>
const accesskit::NodeId PLACEHOLDER_ROOT_ID = (accesskit::NodeId)0;

<* Rust: `adapter::State`. *>
enum AdapterState : char
{
	INACTIVE,
	PLACEHOLDER,
	ACTIVE,
}

<*
 The Windows platform adapter of one window. Rust: `accesskit_windows::Adapter`. Made by `adapter::new`, freed by
 `free`. The action handler is borrowed and may be called on any thread (UIA's).
*>
struct Adapter
{
	AdapterState state;
	Hwnd hwnd;
	<* INACTIVE: the window focus, until a tree exists. *>
	bool is_window_focused;
	accesskit::ActionHandler action_handler;
	<* PLACEHOLDER / ACTIVE: the shared state (one reference). *>
	Context* context;
	Allocator allocator;
}

<*
 If and only if the tree has been initialized, apply `update` (borrowed). Note: If the
 `ActivationHandler.request_initial_tree` initially failed (Rust: returned `None`), this update must contain a full
 tree. The caller must `raise` (or `free`) the returned events. Rust: `Adapter::update_if_active`.

 @return? NOT_ACTIVE
*>
fn QueuedEvents? Adapter.update_if_active(&self, accesskit::TreeUpdate* update)
{
	switch (self.state)
	{
		case INACTIVE:
			return NOT_ACTIVE~;
		case PLACEHOLDER:
			Context* context = self.context;
			context.lock_tree();
			bool is_window_focused = context.state().is_host_focused();
			Tree tree = accesskit_consumer::tree::new(update, is_window_focused, self.allocator);
			context.tree.free();
			context.tree = tree;
			context.is_placeholder = false;
			QueuedEvents result;
			result.events.init(mem);
			if (try focus = context.state().focus_node()) result.events.push(focus_event(context, focus.full_id()));
			context.unlock_tree();
			self.state = ACTIVE;
			return result;
		case ACTIVE:
			Context* context = self.context;
			AdapterChangeHandler handler;
			handler.init(context);
			defer handler.free();
			context.lock_tree();
			context.tree.update_and_process_changes(update, &handler);
			handler.enqueue_selection_changes(&context.tree);
			context.unlock_tree();
			return handler.take_events();
	}
}

<*
 Update the tree state based on whether the window is focused. The caller must `raise` (or `free`) the returned
 events. Rust: `Adapter::update_window_focus_state`.

 @return? NOT_ACTIVE
*>
fn QueuedEvents? Adapter.update_window_focus_state(&self, bool is_focused)
{
	if (self.state == INACTIVE)
	{
		self.is_window_focused = is_focused;
		return NOT_ACTIVE~;
	}
	Context* context = self.context;
	AdapterChangeHandler handler;
	handler.init(context);
	defer handler.free();
	context.lock_tree();
	context.tree.update_host_focus_state_and_process_changes(is_focused, &handler);
	context.unlock_tree();
	return handler.take_events();
}

<* The answer to a WM_GETOBJECT message. Rust: `WmGetObjectResult`. Turn it into the LRESULT with `into_lresult`. *>
struct WmGetObjectResult
{
	Hwnd hwnd;
	uptr wparam;
	iptr lparam;
	<* The root provider (one reference, released by `into_lresult`). *>
	PlatformNode* el;
}

<*
 Hand the provider to UIA (which may send a nested WM_GETOBJECT: call it without the window's locks) and release it.
 Rust: `From<WmGetObjectResult> for LRESULT`.
*>
fn iptr WmGetObjectResult.into_lresult(&self)
{
	iptr result = ffi::uia_return_raw_element_provider(self.hwnd, self.wparam, self.lparam, self.el.as_simple());
	self.el.release();
	self.el = null;
	return result;
}

<* Rust: `normalize_objid` (the object id is a 32-bit value however the sender extended it). *>
fn int normalize_objid(iptr lparam) => (int)(lparam & 0xFFFFFFFF);

<*
 Handle the `WM_GETOBJECT` window message. The accessibility tree is lazily initialized if necessary with
 `activation_handler` (borrowed). Fails with NOT_HANDLED when the caller should pass the message to `DefWindowProc`.
 The result's `into_lresult` must be called outside of any lock the caller holds on the adapter or the window state.
 Rust: `Adapter::handle_wm_getobject`.

 @return? NOT_HANDLED
*>
fn WmGetObjectResult? Adapter.handle_wm_getobject(&self, uptr wparam, iptr lparam, accesskit::ActivationHandler activation_handler)
{
	// Don't bother with MSAA object IDs that are asking for something other
	// than the client area of the window. DefWindowProc can handle those.
	// First, cast the lparam to i32, to handle inconsistent conversion
	// behavior in senders.
	int objid = normalize_objid(lparam);
	if (objid < 0 && objid != ffi::UIA_ROOT_OBJECT_ID && objid != ffi::OBJID_CLIENT) return NOT_HANDLED~;

	PlatformNode* platform_node;
	switch (self.state)
	{
		case INACTIVE:
			accesskit::TreeUpdate? initial_state = activation_handler ? activation_handler.request_initial_tree() : accesskit::NOT_SET~;
			if (try initial_state)
			{
				Tree tree = accesskit_consumer::tree::new(&initial_state, self.is_window_focused, self.allocator);
				initial_state.free();
				Context* context = context::new(self.hwnd, tree, self.action_handler, false, self.allocator);
				context.lock_tree();
				platform_node = context.get_or_create_platform_node(context.state().root_id());
				context.unlock_tree();
				self.context = context;
				self.state = ACTIVE;
			}
			else
			{
				accesskit::TreeUpdate placeholder_update;
				placeholder_update.init(self.allocator);
				placeholder_update.push(PLACEHOLDER_ROOT_ID, accesskit::node::new(WINDOW, self.allocator));
				placeholder_update.has_tree = true;
				placeholder_update.tree = accesskit::tree_info::new(PLACEHOLDER_ROOT_ID);
				placeholder_update.tree_id = accesskit::tree_id::ROOT;
				placeholder_update.focus = PLACEHOLDER_ROOT_ID;
				Tree placeholder_tree = accesskit_consumer::tree::new(&placeholder_update, self.is_window_focused, self.allocator);
				placeholder_update.free();
				Context* context = context::new(self.hwnd, placeholder_tree, self.action_handler, true, self.allocator);
				platform_node = platform_node::unspecified_root(context);
				self.context = context;
				self.state = PLACEHOLDER;
			}
		case PLACEHOLDER:
			platform_node = platform_node::unspecified_root(self.context);
		case ACTIVE:
			self.context.lock_tree();
			platform_node = self.context.get_or_create_platform_node(self.context.state().root_id());
			self.context.unlock_tree();
	}
	return { .hwnd = self.hwnd, .wparam = wparam, .lparam = lparam, .el = platform_node };
}

<* The adapter has a tree (ACTIVE or PLACEHOLDER). *>
fn bool Adapter.is_active(&self) => self.state != INACTIVE;

<* The shared context (null while INACTIVE), e.g. for tests. *>
fn Context* Adapter.get_context(&self) => self.context;

<*
 Release the tree. Providers that UIA still holds answer UIA_E_ELEMENTNOTAVAILABLE from now on (Rust: dropping the
 adapter, after which their `Weak<Context>` no longer upgrades).
*>
fn void Adapter.free(&self)
{
	if (self.context)
	{
		// The window is going away: release every provider UIA was given for it (UiaReturnRawElementProvider with
		// null, as Microsoft documents for WM_DESTROY; C3 addition).
		ffi::uia_return_raw_element_provider(self.hwnd, 0, 0, null);
		self.context.shutdown();
		self.context.release();
		self.context = null;
	}
	self.state = INACTIVE;
}

<* Rust: `init_uia`: `UiaLookupId` is a cheap way of forcing UIA to initialize itself. *>
fn void init_uia()
{
	ffi::uia_lookup_id(ffi::AUTOMATION_IDENTIFIER_TYPE_PROPERTY, &ffi::CONTROL_TYPE_PROPERTY_GUID);
}

<* Constructors of `Adapter`. *>
module accesskit_windows::adapter @feat(WIN32);
import accesskit, accesskit_windows, accesskit_windows::ffi;

<*
 A new Windows platform adapter for window `hwnd`. Rust: `Adapter::new`.

 The action handler (borrowed) may or may not be called on the thread that owns the window.

 This must not be called while handling the `WM_GETOBJECT` message, because this function must initialize UI
 Automation before that message is handled. This is necessary to prevent a race condition that leads to nested
 `WM_GETOBJECT` messages and, in some cases, assistive technologies not realizing that the window natively implements
 UIA. See [AccessKit issue #37](https://github.com/AccessKit/accesskit/issues/37) for more details.
*>
fn Adapter new(ffi::Hwnd hwnd, bool is_window_focused, accesskit::ActionHandler action_handler, Allocator allocator = mem)
{
	accesskit_windows::init_uia();
	return { .state = INACTIVE, .hwnd = hwnd, .is_window_focused = is_window_focused, .action_handler = action_handler, .allocator = allocator };
}
