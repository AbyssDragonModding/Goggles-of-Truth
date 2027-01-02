<*
 Viewport items that need the rest of egui (Id, Context, Ui, Theme); the plain viewport data types are in
 data/input.c3 and data/output.c3 (egui/src/viewport.rs).

 egui supports multiple viewports, corresponding to multiple native windows. Not all egui backends support
 multiple viewports; those that do register an immediate viewport renderer
 (`Context.set_immediate_viewport_renderer`) and call `Context.set_embed_viewports(false)`, the others get
 embedded viewports.

 You can spawn a new viewport using `Context.show_viewport_deferred` and `Context.show_viewport_immediate`.
 These need to be called every frame the viewport should be visible.

 The viewports form a tree of parent-child relationships. There are different classes of viewports:
 * Root viewport: the original viewport, which cannot be closed without closing the application.
 * Deferred viewports: created with `Context.show_viewport_deferred`; their callback is called by the integration
   at a later time, perhaps multiple times, and they are repainted independently of the parent.
 * Immediate viewports: created with `Context.show_viewport_immediate`; the callback is called immediately.
   Simpler to use, but whenever the parent needs to be repainted, so does the child, and vice versa.
 * Embedded viewports: not real viewports, but a fallback when the integration does not support real ones.
   The callback is given `ViewportClass.EMBEDDED_WINDOW` and the viewport is a `Window` inside the parent.

 Only one viewport is active at any one time, identified with `Context.viewport_id`. You can modify the
 current one (title, size, etc.) by sending a `ViewportCommand` with `Context.send_viewport_cmd`, and others
 with `Context.send_viewport_cmd_to`. The active viewport is in `InputState.viewport`.
*>
module egui;
import emath, ecolor, epaint, std::collections::list;

<* The `Id` this viewport id wraps. Rust: `impl From<ViewportId> for Id`. *>
fn Id ViewportId.id(self) => (Id)(ulong)self;

<* The `Id` of the root `Ui` of this viewport. Rust: `ViewportId::root_ui_id`. *>
fn Id ViewportId.root_ui_id(self) => id::new("__top_ui").with_int((ulong)self);

<* `SystemTheme.theme`: SYSTEM_DEFAULT has no concrete theme. *>
excuse SYSTEM_THEME_UNKNOWN;

<*
 The concrete theme (Rust: `RawInput.system_theme: Option<Theme>`).
 @return? SYSTEM_THEME_UNKNOWN : "for SYSTEM_DEFAULT"
*>
fn Theme? SystemTheme.theme(self)
{
	switch (self)
	{
		case LIGHT: return Theme.LIGHT;
		case DARK: return Theme.DARK;
		case SYSTEM_DEFAULT: return SYSTEM_THEME_UNKNOWN~;
	}
}

<* A deferred viewport's ui: called each time the viewport is painted. Rust: `egui::DeferredViewportUiCallback`. *>
alias DeferredViewportUiCallback = fn void(Ui* ui, void* user);

<* Render an immediate viewport (backend side). Rust: `egui::ImmediateViewportRendererCallback`. *>
alias ImmediateViewportRendererCallback = fn void(Context* ctx, ImmediateViewport* viewport, void* user);

<* Describes an immediate viewport to the backend: ids, builder and the ui to show. Rust: `egui::ImmediateViewport`. *>
struct ImmediateViewport
{
	<* Id of us and our parent. *>
	ViewportIdPair ids;
	<*
	 The window attributes such as title, position, size, etc.

	 Use this when first constructing the native window.
	*>
	ViewportBuilder builder;
	<* The user-code that shows the GUI. *>
	DeferredViewportUiCallback viewport_ui_cb;
	void* user; // passed to `viewport_ui_cb`
}

<*
 State stored per viewport. Rust: `egui::ViewportState`.

 Mostly for internal use.
 Things here may move and change without warning.

 Heap allocated (stable address) and owned by the Context (see `Context.viewport_state_for`).

 The per-pass fields (the input, the graphics, the widgets, the pass state, the hits, the platform output, the
 root `Ui`, the per-viewport `Memory` (`memory`) and a few more, from `input_` down) are swapped with the
 Context's fields of the same name when the current viewport changes: the Context always holds the values of
 the current viewport, and for the current viewport those fields of its ViewportState are only a spare set.
 Use `Context.input_for` / `Context.viewport_for` to read them for any viewport.
*>
struct ViewportState
{
	<*
	 The type of viewport.

	 This will never be `ViewportClass.EMBEDDED_WINDOW`,
	 since those don't result in real viewports.
	*>
	ViewportClass class;
	<* The latest delta (title, app id and icon are owned copies). *>
	ViewportBuilder builder;
	<* Id of us and our parent. *>
	ViewportIdPair ids;
	<*
	 The user-code that shows the GUI, used for deferred viewports (with `viewport_ui_user`).

	 `null` for immediate viewports.
	*>
	ViewportUiFn viewport_ui_cb;
	void* viewport_ui_user;
	<* Has this viewport been updated this pass? *>
	bool used;
	<* State related to repaint scheduling. *>
	ViewportRepaintInfo repaint;
	<* Commands sent to this viewport, until the outermost pass hands them out (heap allocated). *>
	List{ViewportCommand} commands;
	<* The window info of the latest pass (title and events are owned copies); see `Context.viewport_for`. *>
	ViewportInfo info;

	// Swapped with the Context's fields of the same name (see above):
	InputState input_;
	ulong frame_nr;
	GraphicLayers graphics_;
	WidgetRects widgets_prev;
	WidgetRects widgets_cur;
	PassState pass_state_;
	HitInfo hits;
	PlatformOutput output_;
	Rect available_rect;
	Rect used_by_panels;
	Id tooltip_id;
	sz tooltip_count;
	float native_ppp;
	float applied_zoom;
	IdSet highlighted_this_pass;
	IdSet highlighted_next_pass;
	Ui root_ui_;
	bool has_root_ui;
	ViewportMemory memory;
	Allocator allocator; // owns the state and everything above it owns (see `viewport_state::new`)
}

<* Release everything the state owns, and the state itself. *>
fn void ViewportState.destroy(&self)
{
	self.repaint.free();
	self.clear_commands();
	self.commands.free();
	self.free_builder();
	if (self.info.title.ptr) self.info.title.free(self.allocator);
	alloc::free(self.allocator, self.info.events.ptr);
	self.input_.free();
	self.widgets_prev.free();
	self.widgets_cur.free();
	self.highlighted_this_pass.free();
	self.highlighted_next_pass.free();
	self.memory.free();
	alloc::free(self.allocator, self);
}

<* Forget the queued commands (freeing their owned titles). *>
fn void ViewportState.clear_commands(&self)
{
	foreach (cmd : self.commands) if (cmd.kind == TITLE) cmd.title.free(self.allocator);
	self.commands.clear();
}

<* Queue a command; its title is copied into the state's allocator. *>
fn void ViewportState.push_command(&self, ViewportCommand cmd)
{
	if (cmd.kind == TITLE) cmd.title = cmd.title.copy(self.allocator);
	self.commands.push(cmd);
}

<* Move the queued commands into a new list allocated with `allocator` (titles copied into it). *>
fn List{ViewportCommand} ViewportState.take_commands(&self, Allocator allocator)
{
	List{ViewportCommand} out;
	out.init(allocator);
	foreach (cmd : self.commands)
	{
		if (cmd.kind == TITLE) cmd.title = cmd.title.copy(allocator);
		out.push(cmd);
	}
	self.clear_commands();
	return out;
}

<* Free the owned strings and icon of `builder`. *>
fn void ViewportState.free_builder(&self) @private
{
	if (self.builder.title.ptr) self.builder.title.free(self.allocator);
	if (self.builder.app_id.ptr) self.builder.app_id.free(self.allocator);
	alloc::free(self.allocator, self.builder.icon.rgba.ptr);
	self.builder.title = {};
	self.builder.app_id = {};
	self.builder.icon.rgba = {};
}

<* Store `builder`, with owned copies of its title, app id and icon (only re-copied when they change). *>
fn void ViewportState.set_builder(&self, ViewportBuilder builder)
{
	ViewportBuilder old = self.builder;
	if (old.title == builder.title)
	{
		builder.title = old.title;
	}
	else
	{
		if (old.title.ptr) old.title.free(self.allocator);
		builder.title = builder.title.len ? builder.title.copy(self.allocator) : (String){};
	}
	if (old.app_id == builder.app_id)
	{
		builder.app_id = old.app_id;
	}
	else
	{
		if (old.app_id.ptr) old.app_id.free(self.allocator);
		builder.app_id = builder.app_id.len ? builder.app_id.copy(self.allocator) : (String){};
	}
	if (old.icon.rgba == builder.icon.rgba)
	{
		builder.icon.rgba = old.icon.rgba;
	}
	else
	{
		alloc::free(self.allocator, old.icon.rgba.ptr);
		if (builder.icon.rgba.len)
		{
			char[] copy = alloc::new_array(self.allocator, char, builder.icon.rgba.len);
			copy[..] = builder.icon.rgba[..];
			builder.icon.rgba = copy;
		}
		else
		{
			builder.icon.rgba = {};
		}
	}
	self.builder = builder;
}

<* Remember the window info of a pass, with owned copies of the title and the events. *>
fn void ViewportState.store_info(&self, ViewportInfo info)
{
	ViewportInfo old = self.info;
	if (old.title == info.title)
	{
		info.title = old.title;
	}
	else
	{
		if (old.title.ptr) old.title.free(self.allocator);
		info.title = info.title.len ? info.title.copy(self.allocator) : (String){};
	}
	alloc::free(self.allocator, old.events.ptr);
	if (info.events.len)
	{
		ViewportEvent[] events = alloc::new_array(self.allocator, ViewportEvent, info.events.len);
		events[..] = info.events[..];
		info.events = events;
	}
	else
	{
		info.events = {};
	}
	self.info = info;
}

<* Calls the deferred viewport's callback (`ViewportOutput.viewport_ui_cb`, with the ViewportState as `user`). *>
fn void deferred_viewport_ui(Ui* ui, void* user) @private
{
	ViewportState* state = user;
	if (state.viewport_ui_cb) state.viewport_ui_cb(ui, DEFERRED, state.viewport_ui_user);
}

<* Constructors of `ViewportState`. *>
module egui::viewport_state;
import egui;

<* A new viewport state with empty per-pass data, allocated with `allocator`. Free it with `ViewportState.destroy`. *>
fn ViewportState* new(ViewportIdPair ids, Allocator allocator = mem)
{
	ViewportState* s = alloc::new(allocator, ViewportState);
	s.allocator = allocator;
	s.ids = ids;
	s.class = ids.this == viewport_id::ROOT ? ViewportClass.ROOT : ViewportClass.DEFERRED;
	s.repaint.init(allocator);
	s.commands.init(allocator);
	s.info = { .focused = true, .decorated = true };
	s.input_.init();
	s.widgets_prev.init(allocator);
	s.widgets_cur.init(allocator);
	s.highlighted_this_pass.init(allocator);
	s.highlighted_next_pass.init(allocator);
	s.memory.init(allocator);
	s.applied_zoom = 1.0f;
	return s;
}

<* Associated functions of `ViewportId` that need `Id`. *>
module egui::viewport_id;
import egui;

<* Generate a ViewportId using `Id::new(source)`. Rust: `ViewportId::from_hash_of`. *>
fn ViewportId from_hash_of(String source) => (ViewportId)(ulong)id::new(source);

<* Associated functions of `ViewportCommand` that need the Context. *>
module egui::viewport_command;
import egui, emath;

<* `center_on_screen`: the outer rect or the monitor size is unknown. *>
excuse UNKNOWN_MONITOR_SIZE;

<*
 A command that moves the window to the center of the monitor (needs `ViewportInfo.outer_rect` and `monitor_size`).
 Rust: `ViewportCommand::center_on_screen`.
 @return? UNKNOWN_MONITOR_SIZE
*>
fn ViewportCommand? center_on_screen(Context* ctx)
{
	ViewportInfo* info = ctx.input().viewport();
	if (!info.has_outer_rect) return UNKNOWN_MONITOR_SIZE~;
	Vec2 size = info.outer_rect.size();
	Vec2 monitor_size = info.monitor_size;
	if (1.0f < monitor_size.x && 1.0f < monitor_size.y)
	{
		return outer_position({ (monitor_size.x - size.x) * 0.5f, (monitor_size.y - size.y) * 0.5f });
	}
	return UNKNOWN_MONITOR_SIZE~;
}
