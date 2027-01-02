<*
 Tracking of a drag-and-drop payload (egui/src/drag_and_drop.rs).
*>
module egui;
import emath, ecolor, epaint, std::collections::list, std::collections::map, std::math @norecurse, std::io;

<*
 Plugin for tracking the drag-and-drop payload. This plugin stores the current drag-and-drop payload internally and
 handles automatic cleanup when the drag operation ends (via Escape key or pointer release). Rust:
 `egui::DragAndDrop`.

 This is a low-level API. For a higher-level API, see `Ui.dnd_drag_source`, `Ui.dnd_drop_zone`,
 `Response.dnd_set_drag_payload`, `Response.dnd_hover_payload` and `Response.dnd_release_payload`.

 This is a built-in plugin, automatically registered during Context creation.

 Rust keeps an `Arc<dyn Any>`; here the payload is a copy of the value (in the Context's allocator) with its
 type, owned by the plugin: a type with a `free()` method has it called when the payload is dropped (Rust: `Drop`),
 but not when it is taken with `take_payload`. Use the `drag_and_drop::` functions.
*>
struct DragAndDrop (Plugin)
{
	<* The current drag-and-drop payload (a copy), or null. Automatically cleared when the drag ends. *>
	void* payload_;
	typeid payload_type; // its type
	IdTypeDropFn payload_drop; // its type's `free`, if it has one
	Allocator allocator; // `payload_` was allocated with this
}

<* Rust: `Plugin::debug_name`. *>
fn String DragAndDrop.debug_name(&self) @dynamic => "DragAndDrop";

<*
 Interrupt drag-and-drop if the user presses the escape key.

 This needs to happen at frame start so we can properly capture the escape key.
*>
fn void DragAndDrop.on_begin_pass(&self, Ui* ui) @dynamic
{
	if (self.payload_ && ui.ctx.input().consume_key(MODIFIERS_NONE, ESCAPE)) self.clear();
}

<*
 Interrupt drag-and-drop if the user releases the mouse button; show a grabbing cursor while dragging.

 This is a catch-all safety net in case user code doesn't capture the drag payload itself. This must happen at
 end-of-frame such that we don't shadow the mouse release event from user code.
*>
fn void DragAndDrop.on_end_pass(&self, Ui* ui) @dynamic
{
	if (!self.payload_) return;
	if (ui.ctx.input().pointer.any_released())
	{
		self.clear();
	}
	else if (ui.ctx.output().cursor_icon == DEFAULT)
	{
		ui.ctx.output().cursor_icon = GRABBING;
	}
}

<* Drop the payload (calling its type's `free`, if any). *>
fn void DragAndDrop.clear(&self)
{
	if (self.payload_ && self.payload_drop) self.payload_drop(self.payload_);
	self.release_box();
}

<* Free the copy of the payload without calling its type's `free` (its contents were moved out). *>
fn void DragAndDrop.release_box(&self) @private
{
	if (self.payload_) alloc::free(self.allocator, self.payload_);
	self.payload_ = null;
	self.payload_drop = null;
}

<* Release the payload. *>
fn void DragAndDrop.free(&self) => self.clear();

<* The drag-and-drop functions (Rust: `DragAndDrop::...`, which take the Context). *>
module egui::drag_and_drop;
import emath, ecolor, epaint, std::collections::list, std::collections::map, std::math @norecurse, std::io, egui;

<*
 Set a drag-and-drop payload; the value is moved in (a type with `free()` is freed when the payload is dropped).
 This can be read by `payload` until the pointer is released. Rust: `DragAndDrop::set_payload`.
*>
macro void set_payload(Context* ctx, payload)
{
	var $Type = $Typeof(payload);
	DragAndDrop* d = ctx.dnd;
	d.clear();
	d.allocator = ctx.allocator ?: mem;
	d.payload_ = alloc::new(d.allocator, $Type, payload);
	d.payload_type = $Type::typeid;
	$if $defined(($Type){}.free()):
		d.payload_drop = fn void(void* value) => (($Type*)value).free();
	$endif
}

<* Clears the payload. Rust: `DragAndDrop::clear_payload`. *>
fn void clear_payload(Context* ctx) => ctx.dnd.clear();

<*
 Retrieve the payload, if any (valid until the payload changes). Rust: `DragAndDrop::payload`.

 Fails with `NOT_FOUND` if there is no payload, or if it is not a `$Type`.

 Succeeds both during a drag and on the frame the pointer is released (if there is a payload).
 @return? NOT_FOUND
*>
macro payload(Context* ctx, $Type)
{
	DragAndDrop* d = ctx.dnd;
	if (!d.payload_ || d.payload_type != $Type::typeid) return ($Type*)NOT_FOUND~;
	return ($Type*)d.payload_;
}

<*
 Retrieve and clear the payload, if any. Rust: `DragAndDrop::take_payload`.

 Fails with `NOT_FOUND` if there is no payload, or if it is not a `$Type`.

 Succeeds both during a drag and on the frame the pointer is released (if there is a payload).
 @return? NOT_FOUND
*>
macro take_payload(Context* ctx, $Type)
{
	DragAndDrop* d = ctx.dnd;
	if (!d.payload_ || d.payload_type != $Type::typeid) return ($Type)NOT_FOUND~;
	$Type value = *($Type*)d.payload_;
	d.release_box(); // moved out: the caller owns the value now
	return value;
}

<*
 Are we carrying a payload of type `$Type`? Rust: `DragAndDrop::has_payload_of_type`.

 True both during a drag and on the frame the pointer is released (if there is a payload).
*>
macro bool has_payload_of_type(Context* ctx, $Type) => ctx.dnd.payload_ && ctx.dnd.payload_type == $Type::typeid;

<*
 Are we carrying a payload? Rust: `DragAndDrop::has_any_payload`.

 True both during a drag and on the frame the pointer is released (if there is a payload).
*>
fn bool has_any_payload(Context* ctx) => ctx.dnd.payload_ != null;
