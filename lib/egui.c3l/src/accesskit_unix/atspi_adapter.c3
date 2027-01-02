<*
 accesskit_atspi_common: context.rs (`Context`, `AppContext`) and adapter.rs (`Adapter`, its tree change handler).

 Ownership (Rust: `Arc<Context>` shared by the `Adapter` and the `AppContext`, `Weak` in `PlatformNode`): an
 `Adapter` owns its `Context` (allocated with the allocator given to `adapter::new`) and registers it in the
 `AppContext`, which only borrows it; `Adapter.free` unregisters and frees it, after which `PlatformNode`s of that
 adapter resolve to DEFUNCT. The `AppContext` is owned by whoever made it (`app_context::new`, freed with `free`) and
 must outlive its adapters.
*>
module accesskit_atspi_common @feat(LINUX);
import accesskit, accesskit_consumer, std::collections::list, std::collections::set, std::io, std::atomic, std::thread;

alias ActionRequest @private = accesskit::ActionRequest;
alias TreeUpdate @private = accesskit::TreeUpdate;

// ---------------------------------------------------------------------------------------------------------------------
// context.rs

<*
 This is an implementation detail of `accesskit_unix`, required for robust state transitions with minimal overhead.
 Rust: `accesskit_atspi_common::ActionHandlerNoMut` (an action handler callable through a shared reference; the
 implementation does its own locking).
*>
interface ActionHandlerNoMut
{
	<* Rust: `ActionHandlerNoMut::do_action` (`request` is borrowed for the call). *>
	fn void do_action(ActionRequest* request);
}

<*
 This is an implementation detail of `accesskit_unix`, required for robust state transitions with minimal overhead.
 Rust: `accesskit_atspi_common::ActionHandlerWrapper<H>` (`Mutex<H>`): an `ActionHandler` (borrowed) behind a mutex,
 so that it can be called through `ActionHandlerNoMut` from any thread. Make it with `action_handler_wrapper::new`,
 free it with `free`.
*>
struct ActionHandlerWrapper (ActionHandlerNoMut)
{
	ActionHandler inner;
	Mutex mutex;
	Allocator allocator;
}

<* Rust: `ActionHandlerNoMut for ActionHandlerWrapper` (locks the mutex around the inner handler). *>
fn void ActionHandlerWrapper.do_action(&self, ActionRequest* request) @dynamic
{
	self.mutex.lock();
	defer self.mutex.unlock();
	self.inner.do_action(request);
}

<* Destroy the mutex and free the wrapper (Rust: dropping the last `Arc` of it). The inner handler is not freed. *>
fn void ActionHandlerWrapper.free(&self)
{
	(void)self.mutex.destroy();
	alloc::free(self.allocator, self);
}

<* Constructors of `ActionHandlerWrapper`. *>
module accesskit_atspi_common::action_handler_wrapper @feat(LINUX);
import accesskit_atspi_common, accesskit;

<*
 Wrap `inner` (borrowed, must outlive the wrapper). Rust: `ActionHandlerWrapper::new`, always put in an `Arc`; here it
 is allocated from `allocator` (the mutex must not move) and freed with `ActionHandlerWrapper.free`.
*>
fn ActionHandlerWrapper* new(accesskit::ActionHandler inner, Allocator allocator = mem)
{
	ActionHandlerWrapper* wrapper = alloc::new(allocator, ActionHandlerWrapper);
	*wrapper = { .inner = inner, .allocator = allocator };
	wrapper.mutex.init()!!;
	return wrapper;
}

module accesskit_atspi_common @feat(LINUX);
import accesskit, accesskit_consumer, std::collections::list, std::collections::set, std::io, std::atomic;

<*
 The state of one adapter: its tree, its action handler and the bounds of its window. Rust: `Context` (behind
 `Arc`, with `RwLock`s; here the caller serializes access).
*>
struct Context
{
	AppContext* app_context;
	Tree tree;
	<* Where action requests go (Rust: `Arc<dyn ActionHandlerNoMut>`); borrowed unless it is `owned_action_handler`. *>
	ActionHandlerNoMut action_handler;
	<* The wrapper `adapter::new` / `with_id` made around their `ActionHandler`, freed with the context (or null). *>
	ActionHandlerWrapper* owned_action_handler;
	WindowBounds root_window_bounds;
	Allocator allocator;
}

<* Rust: `Context::do_action`. *>
fn void Context.do_action(&self, ActionRequest* request)
{
	if (self.action_handler) self.action_handler.do_action(request);
}

<* An adapter registered in the application (Rust: the `(usize, Arc<Context>)` of `AppContext.adapters`). *>
struct AdapterSlot
{
	usz id;
	Context* context;
}

<*
 What the application root knows: its name, the toolkit, the id the registry gave it and the adapters (windows) in
 id order. Rust: `accesskit_atspi_common::AppContext`. Strings are owned (allocated with `allocator`).
*>
struct AppContext
{
	String name;              // empty: none (Rust: `Option<String>`)
	String toolkit_name;      // empty: none
	String toolkit_version;   // empty: none
	bool has_id;
	int id;
	List{AdapterSlot} adapters;
	Allocator allocator;
}

<* Rust: `AppContext::adapter_index` (`Ok`). @return? NOT_FOUND *>
fn usz? AppContext.adapter_index(&self, usz id)
{
	usz index = self.insertion_index(id);
	if (index < (usz)self.adapters.len() && self.adapters[(sz)index].id == id) return index;
	return NOT_FOUND~;
}

<* Where an adapter with this id goes (Rust: the `Err` of `AppContext::adapter_index`). *>
fn usz AppContext.insertion_index(&self, usz id)
{
	usz lo = 0;
	usz hi = (usz)self.adapters.len();
	while (lo < hi)
	{
		usz mid = lo + (hi - lo) / 2;
		if (self.adapters[(sz)mid].id < id) { lo = mid + 1; } else { hi = mid; }
	}
	return lo;
}

<* Rust: `AppContext::push_adapter`. *>
fn void AppContext.push_adapter(&self, usz id, Context* context)
	=> self.adapters.insert_at((sz)self.insertion_index(id), { id, context });

<* Rust: `AppContext::remove_adapter`. *>
fn void AppContext.remove_adapter(&self, usz id)
{
	if (try index = self.adapter_index(id)) self.adapters.remove_at((sz)index);
}

<* The context of an adapter (Rust: `Weak<Context>::upgrade`). @return? DEFUNCT *>
fn Context*? AppContext.context_of(&self, usz adapter_id)
{
	usz index = self.adapter_index(adapter_id) ?? DEFUNCT~!;
	return self.adapters[(sz)index].context;
}

fn void AppContext.set_string(&self, String* field, String value)
{
	if (field.len) field.free(self.allocator);
	*field = value.len ? value.copy(self.allocator) : "";
}

<* Release the strings and the adapter list (the adapters themselves belong to their owners). *>
fn void AppContext.free(&self)
{
	if (self.name.len) self.name.free(self.allocator);
	if (self.toolkit_name.len) self.toolkit_name.free(self.allocator);
	if (self.toolkit_version.len) self.toolkit_version.free(self.allocator);
	self.adapters.free();
	*self = {};
}

<* Constructors of `AppContext`. *>
module accesskit_atspi_common::app_context @feat(LINUX);
import accesskit_atspi_common;

<* Rust: `AppContext::new(name)` (empty `name`: `None`). Free with `AppContext.free`. *>
fn AppContext new(String name, Allocator allocator = mem)
{
	AppContext c = { .allocator = allocator, .name = name.len ? name.copy(allocator) : "" };
	c.adapters.init(allocator);
	return c;
}

// ---------------------------------------------------------------------------------------------------------------------
// adapter.rs

module accesskit_atspi_common @feat(LINUX);
import accesskit, accesskit_consumer, std::collections::list, std::collections::set, std::io, std::atomic;

<*
 Where an `Adapter` sends what the assistive technologies must learn. Rust: `accesskit_atspi_common::AdapterCallback`.
 The events (and their strings) are only borrowed for the call.
*>
interface AdapterCallback
{
	fn void register_interfaces(Adapter* adapter, FullNodeId id, InterfaceSet interfaces);
	fn void unregister_interfaces(Adapter* adapter, FullNodeId id, InterfaceSet interfaces);
	fn void emit_event(Adapter* adapter, Event* event);
}

usz g_next_adapter_id @local;

<*
 A new adapter id. If you use this function, you must ensure that only one adapter at a time has a given ID.
 Rust: `next_adapter_id`.
*>
fn usz next_adapter_id() => atomic::fetch_add(&g_next_adapter_id, (usz)1);

<* The AT-SPI side of one window's tree. Rust: `accesskit_atspi_common::Adapter`. Free with `free`. *>
struct Adapter
{
	usz id_;   // Rust: `id` (C3 cannot have a method named like a field: see `id()`)
	AdapterCallback callback;
	Context* context;
}

<* Rust: `Adapter::register_tree`. *>
fn void Adapter.register_tree(&self)
{
	@pool()
	{
		List{FullNodeId} ids;
		ids.init(tmem);
		List{InterfaceSet} interfaces;
		interfaces.init(tmem);
		TreeState* tree_state = self.context.tree.get_state();
		AppContext* app = self.context.app_context;
		app.set_string(&app.toolkit_name, tree_state.toolkit_name());
		app.set_string(&app.toolkit_version, tree_state.toolkit_version() ?? "");
		usz adapter_index = app.adapter_index(self.id_)!!;
		NodeRef root = tree_state.root_node();
		FullNodeId root_id = root.full_id();
		ids.push(root_id);
		interfaces.push(node_wrapper(&root).interfaces());
		add_children(&root, &ids, &interfaces);
		foreach (i, id : ids)
		{
			self.register_interfaces(id, interfaces[i]);
			if (id == root_id) self.window_created(adapter_index, id);
		}
	};
}

fn void add_children(NodeRef* node, List{FullNodeId}* ids, List{InterfaceSet}* interfaces) @private
{
	foreach (&child : node.filtered_children(&filter))
	{
		ids.push(child.full_id());
		interfaces.push(node_wrapper(child).interfaces());
		add_children(child, ids, interfaces);
	}
}

<* Rust: `Adapter::platform_node`. *>
fn PlatformNode Adapter.platform_node(&self, FullNodeId id) => { self.context.app_context, self.id_, id };

<* Rust: `Adapter::root_id`. *>
fn FullNodeId Adapter.root_id(&self) => self.context.tree.get_state().root_id();

<* Rust: `Adapter::platform_root`. *>
fn PlatformRoot Adapter.platform_root(&self) => platform_root::new(self.context.app_context);

fn void Adapter.register_interfaces(&self, FullNodeId id, InterfaceSet new_interfaces)
	=> self.callback.register_interfaces(self, id, new_interfaces);

fn void Adapter.unregister_interfaces(&self, FullNodeId id, InterfaceSet old_interfaces)
	=> self.callback.unregister_interfaces(self, id, old_interfaces);

<* Rust: `Adapter::emit_object_event`. *>
fn void Adapter.emit_object_event(&self, FullNodeId target, ObjectEvent event)
{
	Event e = { .kind = OBJECT, .target = node_or_root(target), .object = event };
	self.callback.emit_event(self, &e);
}

fn void Adapter.emit_root_object_event(&self, ObjectEvent event)
{
	Event e = { .kind = OBJECT, .target = ROOT, .object = event };
	self.callback.emit_event(self, &e);
}

<* Rust: `Adapter::emit_document_event`. *>
fn void Adapter.emit_document_event(&self, FullNodeId target, DocumentEvent event)
{
	Event e = { .kind = DOCUMENT, .target = node_or_root(target), .document = event };
	self.callback.emit_event(self, &e);
}

fn void Adapter.emit_cache_added(&self, FullNodeId target)
{
	Event e = { .kind = CACHE, .target = node_or_root(target), .cache = { ADDED, target } };
	self.callback.emit_event(self, &e);
}

fn void Adapter.emit_cache_removed(&self, FullNodeId target)
{
	Event e = { .kind = CACHE, .target = node_or_root(target), .cache = { REMOVED, target } };
	self.callback.emit_event(self, &e);
}

<* Rust: `Adapter::set_root_window_bounds`. *>
fn void Adapter.set_root_window_bounds(&self, WindowBounds new_bounds) => self.context.root_window_bounds = new_bounds;

<* Apply a tree update (borrowed) and tell the callback what changed. Rust: `Adapter::update`. *>
fn void Adapter.update(&self, TreeUpdate* update)
{
	AdapterChangeHandler handler;
	handler.init(self);
	defer handler.free();
	self.context.tree.update_and_process_changes(update, &handler);
	@pool()
	{
		handler.emit_selection_changed();
	};
}

<* Rust: `Adapter::update_window_focus_state`. *>
fn void Adapter.update_window_focus_state(&self, bool is_focused)
{
	AdapterChangeHandler handler;
	handler.init(self);
	defer handler.free();
	self.context.tree.update_host_focus_state_and_process_changes(is_focused, &handler);
}

fn void Adapter.window_created(&self, usz adapter_index, FullNodeId window)
	=> self.emit_root_object_event({ .kind = CHILD_ADDED, .index = adapter_index, .child = window });

fn void Adapter.window_activated(&self, NodeWrapper* window)
{
	@pool()
	{
		Event e = { .kind = WINDOW, .target = node_or_root(window.id()), .window_name = window.name(tmem) ?? "", .window = ACTIVATED };
		self.callback.emit_event(self, &e);
	};
	self.emit_object_event(window.id(), { .kind = STATE_CHANGED, .state = ACTIVE, .enabled = true });
	self.emit_root_object_event({ .kind = ACTIVE_DESCENDANT_CHANGED, .child = window.id() });
}

fn void Adapter.window_deactivated(&self, NodeWrapper* window)
{
	@pool()
	{
		Event e = { .kind = WINDOW, .target = node_or_root(window.id()), .window_name = window.name(tmem) ?? "", .window = DEACTIVATED };
		self.callback.emit_event(self, &e);
	};
	self.emit_object_event(window.id(), { .kind = STATE_CHANGED, .state = ACTIVE, .enabled = false });
}

fn void Adapter.window_destroyed(&self, FullNodeId window)
	=> self.emit_root_object_event({ .kind = CHILD_REMOVED, .child = window });

<* Rust: `Adapter::id`. *>
fn usz Adapter.id(&self) => self.id_;

<* Rust: `Adapter::is_window_focused`. *>
fn bool Adapter.is_window_focused(&self) => self.context.tree.get_state().host_focused();

<* Rust: `Adapter::root_window_bounds`. *>
fn WindowBounds Adapter.root_window_bounds(&self) => self.context.root_window_bounds;

<*
 This is an implementation detail of `accesskit_unix`, required for robust state transitions with minimal overhead.
 Rust: `Adapter::wrapped_action_handler` (borrowed: valid while the adapter, or whoever owns the handler, lives).
*>
fn ActionHandlerNoMut Adapter.wrapped_action_handler(&self) => self.context.action_handler;

<* Rust: `Drop for Adapter`: the root window is reported destroyed and the adapter leaves the application. *>
fn void Adapter.free(&self)
{
	if (!self.context) return;
	self.window_destroyed(self.root_id());
	self.context.app_context.remove_adapter(self.id_);
	self.context.tree.free();
	if (self.context.owned_action_handler) self.context.owned_action_handler.free();
	Allocator a = self.context.allocator;
	alloc::free(a, self.context);
	self.context = null;
}

<* Rust: `root_window` (the root, if it is a window or a dialog). @return? NOT_FOUND *>
fn NodeRef? root_window(TreeState* current_state) @private
{
	NodeRef root = current_state.root_node();
	switch (root.role())
	{
		case ALERT_DIALOG:
		case DIALOG:
		case WINDOW:
			return root;
		default:
			return NOT_FOUND~;
	}
}

<* Constructors of `Adapter`. *>
module accesskit_atspi_common::adapter @feat(LINUX);
import accesskit_atspi_common, accesskit, accesskit_consumer;

<*
 Make the adapter of a window from its initial tree (borrowed, must be a full tree) and register it with
 `app_context`, which must outlive it. `callback` and `action_handler` are borrowed. Rust: `Adapter::new`.
*>
fn Adapter new(AppContext* app_context, AdapterCallback callback, accesskit::TreeUpdate* initial_state, bool is_window_focused,
	WindowBounds root_window_bounds, ActionHandler action_handler, Allocator allocator = mem)
	=> with_id(accesskit_atspi_common::next_adapter_id(), app_context, callback, initial_state, is_window_focused,
	           root_window_bounds, action_handler, allocator);

<*
 Rust: `Adapter::with_id`. You must ensure that only one adapter at a time has a given ID. `action_handler` is
 borrowed; the adapter wraps it in an `ActionHandlerWrapper` (allocated from `allocator`) that it frees in `free`.
*>
fn Adapter with_id(usz id, AppContext* app_context, AdapterCallback callback, accesskit::TreeUpdate* initial_state,
	bool is_window_focused, WindowBounds root_window_bounds, ActionHandler action_handler, Allocator allocator = mem)
{
	ActionHandlerWrapper* wrapper = action_handler_wrapper::new(action_handler, allocator);
	Adapter adapter = with_wrapped_action_handler(id, app_context, callback, initial_state, is_window_focused,
	                                              root_window_bounds, wrapper, allocator);
	adapter.context.owned_action_handler = wrapper;
	return adapter;
}

<*
 This is an implementation detail of `accesskit_unix`, required for robust state transitions with minimal overhead.
 Rust: `Adapter::with_wrapped_action_handler`. `action_handler` is borrowed (Rust: a shared `Arc`) and must outlive the
 adapter.
*>
fn Adapter with_wrapped_action_handler(usz id, AppContext* app_context, AdapterCallback callback,
	accesskit::TreeUpdate* initial_state, bool is_window_focused, WindowBounds root_window_bounds,
	ActionHandlerNoMut action_handler, Allocator allocator = mem)
{
	Context* context = alloc::new(allocator, Context);
	*context = {
		.app_context = app_context,
		.tree = accesskit_consumer::tree::new(initial_state, is_window_focused, allocator),
		.action_handler = action_handler,
		.root_window_bounds = root_window_bounds,
		.allocator = allocator,
	};
	NodeRef? focus = context.tree.get_state().focus_node();
	app_context.push_adapter(id, context);
	Adapter adapter = { id, callback, context };
	adapter.register_tree();
	if (try focus) adapter.emit_object_event(focus.full_id(), { .kind = STATE_CHANGED, .state = FOCUSED, .enabled = true });
	return adapter;
}

// ---------------------------------------------------------------------------------------------------------------------
// The tree change handler

module accesskit_atspi_common @feat(LINUX);
import accesskit, accesskit_consumer, std::collections::list, std::collections::set, std::io;

<* Rust: `AdapterChangeHandler`. *>
struct AdapterChangeHandler (ChangeHandler) @private
{
	Adapter* adapter;
	HashSet{uint128} added_nodes;
	HashSet{uint128} removed_nodes;
	HashSet{uint128} checked_text_change;
	List{FullNodeId} selection_changed;
}

fn void AdapterChangeHandler.init(&self, Adapter* adapter)
{
	*self = { .adapter = adapter };
	self.added_nodes.init(mem);
	self.removed_nodes.init(mem);
	self.checked_text_change.init(mem);
	self.selection_changed.init(mem);
}

fn void AdapterChangeHandler.free(&self)
{
	self.added_nodes.free();
	self.removed_nodes.free();
	self.checked_text_change.free();
	self.selection_changed.free();
}

fn void AdapterChangeHandler.add_node(&self, NodeRef* node)
{
	FullNodeId id = node.full_id();
	if (self.added_nodes.contains((uint128)id)) return;
	self.added_nodes.add((uint128)id);

	accesskit::Role role = node.role();
	bool is_root = node.is_root();
	NodeWrapper wrapper = node_wrapper(node);
	InterfaceSet interfaces = wrapper.interfaces();
	self.adapter.register_interfaces(id, interfaces);
	self.adapter.emit_cache_added(id);
	if (is_root && role == WINDOW)
	{
		usz adapter_index = self.adapter.context.app_context.adapter_index(self.adapter.id_)!!;
		self.adapter.window_created(adapter_index, id);
	}

	Politeness live = wrapper.live();
	if (live != NONE)
	{
		@pool()
		{
			if (try name = wrapper.name(tmem))
			{
				self.adapter.emit_object_event(id, { .kind = ANNOUNCEMENT, .text = name, .politeness = live });
			}
		};
	}
	if (node.is_selected() ?? false) self.enqueue_selection_changed_if_needed(node);
}

fn void AdapterChangeHandler.add_subtree(&self, NodeRef* node)
{
	self.add_node(node);
	@pool()
	{
		foreach (&child : node.filtered_children(&filter)) self.add_subtree(child);
	};
}

fn void AdapterChangeHandler.remove_node(&self, NodeRef* node)
{
	FullNodeId id = node.full_id();
	if (self.removed_nodes.contains((uint128)id)) return;
	self.removed_nodes.add((uint128)id);

	accesskit::Role role = node.role();
	bool is_root = node.is_root();
	NodeWrapper wrapper = node_wrapper(node);
	if (is_root && role == WINDOW) self.adapter.window_destroyed(id);
	self.adapter.emit_object_event(id, { .kind = STATE_CHANGED, .state = State.DEFUNCT, .enabled = true });
	self.adapter.emit_cache_removed(id);
	self.adapter.unregister_interfaces(id, wrapper.interfaces());
	if (node.is_selected() ?? false) self.enqueue_selection_changed_if_needed(node);
}

fn void AdapterChangeHandler.remove_subtree(&self, NodeRef* node)
{
	@pool()
	{
		foreach (&child : node.filtered_children(&filter)) self.remove_subtree(child);
	};
	self.remove_node(node);
}

<* The number of bytes of the UTF-8 sequence that starts with `lead`. *>
fn usz utf8_sequence_length(char lead) @private
{
	if (lead < 0x80) return 1;
	if (lead >> 5 == 0b110) return 2;
	if (lead >> 4 == 0b1110) return 3;
	if (lead >> 3 == 0b11110) return 4;
	return 1;
}

<* The number of code points (USVs) of `s`. *>
fn usz usv_count(String s) @private
{
	usz count = 0;
	foreach (c : s) if ((c & 0xC0) != 0x80) count++;
	return count;
}

fn void AdapterChangeHandler.emit_text_change_if_needed_parent(&self, NodeRef* old_node, NodeRef* new_node)
{
	if (!new_node.supports_text_ranges() || !old_node.supports_text_ranges()) return;
	FullNodeId id = new_node.full_id();
	if (self.checked_text_change.contains((uint128)id)) return;
	self.checked_text_change.add((uint128)id);
	@pool()
	{
		String old_text = old_node.document_text(tmem);
		String new_text = new_node.document_text(tmem);

		// The common prefix, in whole characters.
		usz prefix_usv_count = 0;
		usz prefix_byte_count = 0;
		while (true)
		{
			bool old_end = prefix_byte_count >= old_text.len;
			bool new_end = prefix_byte_count >= new_text.len;
			if (old_end && new_end) return;   // the texts are equal
			if (old_end || new_end) break;
			usz old_len = utf8_sequence_length(old_text[prefix_byte_count]);
			usz new_len = utf8_sequence_length(new_text[prefix_byte_count]);
			if (old_len != new_len || prefix_byte_count + old_len > old_text.len || prefix_byte_count + new_len > new_text.len) break;
			if (old_text[prefix_byte_count : old_len] != new_text[prefix_byte_count : new_len]) break;
			prefix_usv_count++;
			prefix_byte_count += old_len;
		}

		// The common suffix of the rests, in whole characters.
		String old_rest = old_text[prefix_byte_count..];
		String new_rest = new_text[prefix_byte_count..];
		usz suffix_byte_count = 0;
		while (suffix_byte_count < old_rest.len && suffix_byte_count < new_rest.len)
		{
			// The last character before the suffix in each rest.
			usz old_start = old_rest.len - suffix_byte_count;
			usz new_start = new_rest.len - suffix_byte_count;
			do { old_start--; } while (old_start > 0 && (old_rest[old_start] & 0xC0) == 0x80);
			do { new_start--; } while (new_start > 0 && (new_rest[new_start] & 0xC0) == 0x80);
			usz old_len = old_rest.len - suffix_byte_count - old_start;
			usz new_len = new_rest.len - suffix_byte_count - new_start;
			if (old_len != new_len || old_rest[old_start : old_len] != new_rest[new_start : new_len]) break;
			suffix_byte_count += old_len;
		}

		String old_content = old_rest[:old_rest.len - suffix_byte_count];
		usz old_length = usv_count(old_content);
		if (old_length > 0 && old_length <= int::max && prefix_usv_count <= int::max)
		{
			self.adapter.emit_object_event(id, { .kind = TEXT_REMOVED, .offset = (int)prefix_usv_count,
			                                     .length = (int)old_length, .text = old_content });
		}
		String new_content = new_rest[:new_rest.len - suffix_byte_count];
		usz new_length = usv_count(new_content);
		if (new_length > 0 && new_length <= int::max && prefix_usv_count <= int::max)
		{
			self.adapter.emit_object_event(id, { .kind = TEXT_INSERTED, .offset = (int)prefix_usv_count,
			                                     .length = (int)new_length, .text = new_content });
		}
	};
}

fn void AdapterChangeHandler.emit_text_change_if_needed(&self, NodeRef* old_node, NodeRef* new_node)
{
	accesskit::Role role = new_node.role();
	if (role == TEXT_RUN || role == GENERIC_CONTAINER)
	{
		NodeRef? old_parent = old_node.filtered_parent(&filter);
		NodeRef? new_parent = new_node.filtered_parent(&filter);
		if (try old_parent && try new_parent) self.emit_text_change_if_needed_parent(&old_parent, &new_parent);
	}
	else
	{
		self.emit_text_change_if_needed_parent(old_node, new_node);
	}
}

fn void AdapterChangeHandler.enqueue_selection_changed_if_needed_parent(&self, NodeRef* node)
{
	if (!node.is_container_with_selectable_children()) return;
	FullNodeId id = node.full_id();
	foreach (queued : self.selection_changed) if (queued == id) return;
	self.selection_changed.push(id);
}

fn void AdapterChangeHandler.enqueue_selection_changed_if_needed(&self, NodeRef* node)
{
	if (!node.is_item_like()) return;
	if (try container = node.selection_container(&filter)) self.enqueue_selection_changed_if_needed_parent(&container);
}

fn void AdapterChangeHandler.emit_selection_changed(&self)
{
	foreach (id : self.selection_changed)
	{
		if (self.removed_nodes.contains((uint128)id)) continue;
		self.adapter.emit_object_event(id, { .kind = SELECTION_CHANGED });
	}
}

<* -1: no selection state, 0: not selected, 1: selected (Rust: `Option<bool>`). *>
fn int selected_state(NodeRef* node) @private
{
	bool? selected = node.is_selected();
	if (catch selected) return -1;
	return selected ? 1 : 0;
}

fn void AdapterChangeHandler.node_added(&self, NodeRef* node) @dynamic
{
	if (filter(node) == INCLUDE) self.add_node(node);
}

fn void AdapterChangeHandler.node_updated(&self, NodeRef* old_node, NodeRef* new_node) @dynamic
{
	self.emit_text_change_if_needed(old_node, new_node);
	FilterResult filter_old = filter(old_node);
	FilterResult filter_new = filter(new_node);
	if (filter_new != filter_old)
	{
		if (filter_new == INCLUDE)
		{
			if (filter_old == EXCLUDE_SUBTREE)
			{
				self.add_subtree(new_node);
			}
			else
			{
				self.add_node(new_node);
			}
		}
		else if (filter_old == INCLUDE)
		{
			if (filter_new == EXCLUDE_SUBTREE)
			{
				self.remove_subtree(old_node);
			}
			else
			{
				self.remove_node(old_node);
			}
		}
	}
	else if (filter_new == INCLUDE)
	{
		NodeWrapper old_wrapper = node_wrapper(old_node);
		NodeWrapper new_wrapper = node_wrapper(new_node);
		InterfaceSet old_interfaces = old_wrapper.interfaces();
		InterfaceSet new_interfaces = new_wrapper.interfaces();
		InterfaceSet kept_interfaces = old_interfaces.and(new_interfaces);
		self.adapter.unregister_interfaces(new_wrapper.id(), old_interfaces.xor(kept_interfaces));
		self.adapter.register_interfaces(new_node.full_id(), new_interfaces.xor(kept_interfaces));
		WindowBounds bounds = self.adapter.context.root_window_bounds;
		new_wrapper.notify_changes(&bounds, self.adapter, &old_wrapper);
		self.emit_text_selection_change(old_node, new_node);
		if (selected_state(new_node) != selected_state(old_node)) self.enqueue_selection_changed_if_needed(new_node);
	}
}

fn void AdapterChangeHandler.focus_moved(&self, NodeRef* old_node, NodeRef* new_node) @dynamic
{
	if (!old_node && new_node)
	{
		if (try root_window = root_window(new_node.tree_state))
		{
			NodeWrapper w = node_wrapper(&root_window);
			self.adapter.window_activated(&w);
		}
	}
	else if (old_node && !new_node)
	{
		if (try root_window = root_window(old_node.tree_state))
		{
			NodeWrapper w = node_wrapper(&root_window);
			self.adapter.window_deactivated(&w);
		}
	}
	if (new_node)
	{
		self.adapter.emit_object_event(new_node.full_id(), { .kind = STATE_CHANGED, .state = FOCUSED, .enabled = true });
		self.emit_text_selection_change(null, new_node);
	}
	if (old_node)
	{
		self.adapter.emit_object_event(old_node.full_id(), { .kind = STATE_CHANGED, .state = FOCUSED, .enabled = false });
	}
}

fn void AdapterChangeHandler.node_removed(&self, NodeRef* node) @dynamic
{
	if (filter(node) == INCLUDE) self.remove_node(node);
}
