<*
 accesskit_macos: the platform-independent part of event.rs: the NSAccessibility notifications a tree update causes
 (`EventGenerator`, the consumer's change handler) and the queued events that the adapter raises afterwards
 (`QueuedEvent`; raising them is ObjC glue, see adapter.c3).

 Built on every OS with feature ACCESSKIT_MACOS_LOGIC (unit tests), always on macOS.
*>
module accesskit_macos @feat(MACOS | ACCESSKIT_MACOS_LOGIC);
import accesskit, accesskit_consumer, std::collections::list, std::collections::map;

alias NodeRef @local = accesskit_consumer::NodeRef;
alias FullNodeId @local = accesskit_consumer::FullNodeId;
alias Live @local = accesskit::Live;
alias FilterResult @local = accesskit_consumer::FilterResult;

<* The NSAccessibility notifications the adapter posts (Rust: the `NSAccessibility*Notification` statics used). *>
enum Notification : char (String ns_name, ZString appkit_symbol)
{
	FOCUSED_UI_ELEMENT_CHANGED { "AXFocusedUIElementChanged", "NSAccessibilityFocusedUIElementChangedNotification" },
	VALUE_CHANGED { "AXValueChanged", "NSAccessibilityValueChangedNotification" },
	SELECTED_ROWS_CHANGED { "AXSelectedRowsChanged", "NSAccessibilitySelectedRowsChangedNotification" },
	TITLE_CHANGED { "AXTitleChanged", "NSAccessibilityTitleChangedNotification" },
	SELECTED_TEXT_CHANGED { "AXSelectedTextChanged", "NSAccessibilitySelectedTextChangedNotification" },
	UI_ELEMENT_DESTROYED { "AXUIElementDestroyed", "NSAccessibilityUIElementDestroyedNotification" },
	ANNOUNCEMENT_REQUESTED { "AXAnnouncementRequested", "NSAccessibilityAnnouncementRequestedNotification" },
}

<* NSAccessibilityPriorityLevel values. *>
const long NS_ACCESSIBILITY_PRIORITY_LOW = 10;
const long NS_ACCESSIBILITY_PRIORITY_MEDIUM = 50;
const long NS_ACCESSIBILITY_PRIORITY_HIGH = 90;

<* The kind of a `QueuedEvent` (Rust: its variants). *>
enum QueuedEventKind : char
{
	GENERIC,
	NODE_DESTROYED,
	ANNOUNCEMENT,
}

<*
 One event of a tree update, raised after the update (Rust: `event::QueuedEvent`). An ANNOUNCEMENT's `text` is owned
 by the list holding the event (see `EventGenerator.free` / `free_events`).
*>
struct QueuedEvent
{
	QueuedEventKind kind;
	FullNodeId node_id;          // GENERIC, NODE_DESTROYED
	Notification notification;   // GENERIC
	String text;                 // ANNOUNCEMENT
	long priority;               // ANNOUNCEMENT: an NSAccessibilityPriorityLevel
}

<* Rust: `QueuedEvent::live_region_announcement` (takes ownership of `text`). *>
fn QueuedEvent live_region_announcement(String text, Live live)
	=> { .kind = ANNOUNCEMENT, .text = text,
	     .priority = live == ASSERTIVE ? NS_ACCESSIBILITY_PRIORITY_HIGH : NS_ACCESSIBILITY_PRIORITY_MEDIUM };

<* Rust: `event::focus_event`. *>
fn QueuedEvent focus_event(FullNodeId node_id) => { .kind = GENERIC, .node_id = node_id, .notification = FOCUSED_UI_ELEMENT_CHANGED };

<* A GENERIC event. *>
fn QueuedEvent generic_event(FullNodeId node_id, Notification notification) @local
	=> { .kind = GENERIC, .node_id = node_id, .notification = notification };

<* Free the announcement texts of `events` (allocated with `allocator`) and the list itself. *>
fn void free_events(Allocator allocator, List{QueuedEvent}* events)
{
	foreach (&event : *events)
	{
		if (event.kind == ANNOUNCEMENT && event.text.ptr) event.text.free(allocator);
	}
	events.free();
}

<* Are two optionals equal (both none, or both some and `==`)? (Rust: `PartialEq for Option<T>`) *>
macro bool @opt_eq(#a, #b) @local
{
	var a = #a;
	var b = #b;
	if (catch a) return !@ok(b);
	if (catch b) return false;
	return a == b;
}

<*
 Turns the changes of a tree update into NSAccessibility events (Rust: `event::EventGenerator`, the
 `TreeChangeHandler` of the adapter). Init with `init`, read `events` after the update, free with `free`.
*>
struct EventGenerator (accesskit_consumer::ChangeHandler)
{
	<* The events, in the order they must be raised. *>
	List{QueuedEvent} events;
	HashMap{uint128, bool} text_changed;
	HashMap{uint128, bool} selected_rows_changed;
	Allocator allocator;
}

<* Start with no events; the lists and announcement texts are allocated with `allocator`. *>
fn void EventGenerator.init(&self, Allocator allocator = mem)
{
	*self = { .allocator = allocator };
	self.events.init(allocator);
	self.text_changed.init(allocator);
	self.selected_rows_changed.init(allocator);
}

<* Free the events still held (see `take_events`) and the bookkeeping. *>
fn void EventGenerator.free(&self)
{
	free_events(self.allocator, &self.events);
	self.text_changed.free();
	self.selected_rows_changed.free();
}

<* Move the events out (Rust: `EventGenerator::into_result`); the caller frees them with `free_events`. *>
fn List{QueuedEvent} EventGenerator.take_events(&self)
{
	List{QueuedEvent} events = self.events;
	self.events = {};
	self.events.init(self.allocator);
	return events;
}

fn void EventGenerator.remove_subtree(&self, NodeRef* node)
{
	@pool()
	{
		List{NodeRef} to_remove;
		to_remove.init(tmem);
		to_remove.push(*node);
		for (sz i = 0; i < to_remove.len(); i++)
		{
			NodeRef current = to_remove[i];
			foreach (child : current.filtered_children(&filter, null, tmem)) to_remove.push(child);
			self.events.push({ .kind = NODE_DESTROYED, .node_id = current.full_id() });
		}
	};
}

fn void EventGenerator.insert_text_change_if_needed_parent(&self, NodeRef node)
{
	if (!node.supports_text_ranges()) return;
	uint128 id = (uint128)node.full_id();
	if (self.text_changed.has_key(id)) return;
	// Text change events must come before selection change
	// events. It doesn't matter if text change events come
	// before other events.
	self.events.insert_at(0, generic_event(node.full_id(), VALUE_CHANGED));
	self.text_changed.set(id, true);
}

fn void EventGenerator.insert_text_change_if_needed(&self, NodeRef* node)
{
	if (node.role() != TEXT_RUN) return;
	if (try parent = node.filtered_parent(&filter)) self.insert_text_change_if_needed_parent(parent);
}

fn void EventGenerator.enqueue_selected_rows_change_if_needed_parent(&self, NodeRef node)
{
	uint128 id = (uint128)node.full_id();
	if (self.selected_rows_changed.has_key(id)) return;
	self.events.push(generic_event(node.full_id(), SELECTED_ROWS_CHANGED));
	self.selected_rows_changed.set(id, true);
}

fn void EventGenerator.enqueue_selected_rows_change_if_needed(&self, NodeRef* node)
{
	NodeWrapper wrapper = { node };
	if (!wrapper.is_item_like()) return;
	if (try container = node.selection_container(&filter)) self.enqueue_selected_rows_change_if_needed_parent(container);
}

<* Rust: `TreeChangeHandler::node_added`. *>
fn void EventGenerator.node_added(&self, NodeRef* node) @dynamic
{
	self.insert_text_change_if_needed(node);
	if (filter(node) != INCLUDE) return;
	if (node.is_selected() ?? false) self.enqueue_selected_rows_change_if_needed(node);
	NodeWrapper wrapper = { node };
	if (node.live() != OFF)
	{
		if (try label = wrapper.label(self.allocator)) self.events.push(live_region_announcement(label, node.live()));
	}
}

<* Rust: `TreeChangeHandler::node_updated`. *>
fn void EventGenerator.node_updated(&self, NodeRef* old_node, NodeRef* new_node) @dynamic
{
	if (!@opt_eq(old_node.raw_value(), new_node.raw_value())) self.insert_text_change_if_needed(new_node);
	FilterResult old_filter_result = filter(old_node);
	FilterResult new_filter_result = filter(new_node);
	if (new_filter_result != INCLUDE)
	{
		if (old_filter_result == INCLUDE && (old_node.is_selected() ?? false)) self.enqueue_selected_rows_change_if_needed(old_node);
		if (new_filter_result == EXCLUDE_SUBTREE)
		{
			self.remove_subtree(old_node);
		}
		else
		{
			self.events.push({ .kind = NODE_DESTROYED, .node_id = new_node.full_id() });
		}
		return;
	}
	FullNodeId node_id = new_node.full_id();
	NodeWrapper old_wrapper = { old_node };
	NodeWrapper new_wrapper = { new_node };
	@pool()
	{
		if (!@opt_eq(old_wrapper.title(tmem), new_wrapper.title(tmem)))
		{
			self.events.push(generic_event(node_id, TITLE_CHANGED));
		}
		Value? new_value = new_wrapper.value(tmem);
		if (!@opt_eq(old_wrapper.value(tmem), new_value))
		{
			bool new_is_bool = @ok(new_value) && new_value!!.kind == BOOL;
			if (!new_node.is_focused() && new_is_bool)
			{
				// Bool value changed event for the focused node must come last
				// in order for VoiceOver to announce it. Otherwise, if we raise
				// bool value changed events for other nodes after this one, VoiceOver
				// will announce them instead.
				self.events.insert_at(0, generic_event(node_id, VALUE_CHANGED));
			}
			else
			{
				self.events.push(generic_event(node_id, VALUE_CHANGED));
			}
		}
		if (old_wrapper.supports_text_ranges() && new_wrapper.supports_text_ranges()
		    && !@opt_eq(old_wrapper.raw_text_selection(), new_wrapper.raw_text_selection()))
		{
			self.events.push(generic_event(node_id, SELECTED_TEXT_CHANGED));
		}
		if (try new_label = new_wrapper.label(tmem))
		{
			String? old_label = old_wrapper.label(tmem);
			bool label_changed = true;
			if (try old_label) label_changed = old_label != new_label;
			if (new_node.live() != OFF
			    && (label_changed || new_node.live() != old_node.live()
			        || old_filter_result != INCLUDE))
			{
				self.events.push(live_region_announcement(new_label.copy(self.allocator), new_node.live()));
			}
		}
	};
	if (!@opt_eq(new_node.is_selected(), old_node.is_selected())
	    || (old_filter_result != INCLUDE && (new_node.is_selected() ?? false)))
	{
		self.enqueue_selected_rows_change_if_needed(new_node);
	}
}

<* Rust: `TreeChangeHandler::focus_moved` (`new_node` is null when no node has the focus). *>
fn void EventGenerator.focus_moved(&self, NodeRef* old_node, NodeRef* new_node) @dynamic
{
	if (!new_node) return;
	if (filter(new_node) != INCLUDE) return;
	self.events.push(focus_event(new_node.full_id()));
}

<* Rust: `TreeChangeHandler::node_removed`. *>
fn void EventGenerator.node_removed(&self, NodeRef* node) @dynamic
{
	self.insert_text_change_if_needed(node);
	if (node.is_selected() ?? false) self.enqueue_selected_rows_change_if_needed(node);
	self.events.push({ .kind = NODE_DESTROYED, .node_id = node.full_id() });
}
