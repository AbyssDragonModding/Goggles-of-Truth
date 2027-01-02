<*
 eframe's native run loop, written once for every window backend × renderer pair: the generic
 module `eframe::runner <WindowT, PainterT>` is instantiated by `create_with` (below) with one of
 the window backends of window_backends.c3 and one of the painters of painters.c3.

 Lifecycle (Rust: `WinitAppWrapper` + `GlowWinitApp` / `WgpuWinitApp` + `EpiIntegration`):
   create  storage -> egui Context -> ViewportBuilder (NativeOptions.viewport, saved window, centered,
           window_builder hook) -> window -> renderer -> CreationContext -> AppCreator -> App.on_start
   pump    events of all windows -> (frame of each window that needs one: input -> egui -> tessellate -> paint ->
           platform output -> viewport output) -> auto save; a close request of the root window (close button,
           ViewportCommand CLOSE, Frame.close) runs one more frame with `ViewportInfo.close_requested()`: unless the
           app sent ViewportCommand CANCEL_CLOSE the window closes and the app exits: EXIT (App.save, App.on_exit)
   destroy free the child windows, the renderer, the window, the Context and the storage

 Multiple viewports (Rust: `Viewport` / `SharedState` of eframe's wgpu_integration.rs and glow_integration.rs):
 when the painter and the window backend support several windows, egui's `show_viewport_deferred` /
 `show_viewport_immediate` get real OS windows (`Context.set_embed_viewports(false)`). Every child viewport has a
 heap allocated `Viewport` with its own window, input State and renderer surface, made from its `ViewportBuilder`
 when it first appears in `FullOutput.viewport_outputs` (`handle_viewport_output`), patched with every later output
 (the window is recreated when `ViewportBuilder.patch` says so), and destroyed once egui drops the viewport
 (`remove_viewports_not_in`). One `pump_events` routes the events of all windows; a window that got input or whose
 repaint is due runs its frame: the root runs the App, a deferred viewport its `viewport_ui_cb`, an immediate one
 repaints its parent instead (its ui only runs inside the parent's pass, through the immediate viewport renderer
 `render_immediate_viewport`). Pressing the close button of a child window puts `ViewportEvent.CLOSE` into that
 viewport's next input and repaints it and its parent; the window stays until egui drops the viewport.
 A deferred viewport whose window is hidden (`ViewportInfo.visible`: minimized or occluded) is not painted, and runs
 no pass at all unless a descendant window is visible (`is_viewport_or_descendant_visible`) or a SCREENSHOT /
 REQUEST_PAINT_WHILE_HIDDEN command wants its pixels.
*>
module eframe::runner <WindowT, PainterT> @feat(!WASM);
import eframe, eframe::icon_data, eframe::event_loop_builder, eframe::user_event, egui_winit, egui, emath, ecolor, epaint, raw_window_handle, std::io, std::math @norecurse, std::collections::list @norecurse;

<*
 A child viewport and its native window (Rust: eframe's `Viewport`). Heap allocated: its window's redraw callback and
 the painter's surface callback keep its address.
*>
struct Viewport
{
	Runner* runner;          // the runner this viewport belongs to
	ViewportIdPair ids;      // this viewport and its parent
	ViewportClass class;     // DEFERRED or IMMEDIATE
	<* The builder of the window, patched with every output (title and app id are owned copies). *>
	ViewportBuilder builder;
	<* Deferred viewports: the ui, called whenever the viewport is repainted (null for immediate viewports). *>
	DeferredViewportUiCallback viewport_ui_cb;
	void* viewport_ui_user;  // passed to `viewport_ui_cb`
	WindowT* win;            // the window (null until created)
	<* How the painter reaches the window (its address is the user data of the painter's surface callback). *>
	WindowSurface surface;
	bool state_open;         // `win.init_state` ran
	bool surface_open;       // the painter has a surface for the window
	bool create_failed;      // creating the window failed: don't try again every frame
	bool show_after_paint;   // created hidden: show it once a frame was painted
	<* The close button was pressed (or ViewportCommand CLOSE sent): ViewportEvent CLOSE in its next input. *>
	bool close_requested;
	<*
	 A SCREENSHOT or REQUEST_PAINT_WHILE_HIDDEN command asked for the next frame to be painted, even while the window
	 is hidden. Rust: `viewport.actions_requested.iter().any(ActionRequested::wants_paint)`.
	*>
	bool wants_paint;
	double repaint_at;       // root `state.time()` at which egui wants the next frame of this viewport
}

<*
 Everything a running app needs. Allocated with `allocator` (the window stores its address), as are its child
 viewports, their windows, the input states and the raw input of every frame.
*>
struct Runner (FrameBackend, WinitApp)
{
	Allocator allocator;
	WindowT win;
	PainterT painter;
	Context own_ctx;
	Context* ctx;
	bool owns_ctx;
	App app_;
	eframe::Frame frame;
	FileStorage storage;
	bool has_storage;
	bool persist_egui;
	bool persist_window;
	bool clipboard_shortcuts;
	WindowBackend backend;
	double repaint_at;      // state.time() at which egui wants the next frame
	double last_save;       // state.time() of the last save
	double save_interval;
	bool in_frame;
	bool exited;            // App.save + App.on_exit ran
	bool close_requested;   // the window was asked to close: the next frame tells the app (ViewportEvent CLOSE)
	bool close;             // the app did not cancel the close: time to close the window (Rust: `EpiIntegration.close`)
	IconData default_icon;  // eframe's default window icon, when the app set none (freed in `destroy`)
	bool window_open;
	bool painter_open;
	bool state_open;
	fault frame_error;      // a fault of a frame run from the redraw callback
	<* The builder of the root window (children inherit its icon and transparency). *>
	ViewportBuilder root_builder;
	<* What every child window is created with besides its builder (graphics API, vsync, GL buffers). *>
	WindowSpec child_spec;
	<* The child viewports with their windows (Rust: `SharedState.viewports` without the root). *>
	List{Viewport*} viewports;
	<* The child viewport whose pass runs now (null: the root), for `Frame.winit_window`. *>
	Viewport* active_vp;
	<*
	 The `UserEvent`s sent by egui's request-repaint callback (Rust: the event loop proxy); it may be called from any
	 thread. Taken by `pump`.
	*>
	UserEventQueue user_events;
	bool user_events_open;
	<* The repaint callback is ours to remove (Rust drops it with the integration). *>
	bool repaint_callback_set;
	<*
	 The input of a logic-only tick of the hidden root window, which no pass consumed: given to the next pass (Rust:
	 `EpiIntegration.pending_raw_input`).
	*>
	RawInput pending_raw_input;
	bool has_pending_raw_input;
	<* A SCREENSHOT or REQUEST_PAINT_WHILE_HIDDEN command of the root asked for a painted frame while hidden. *>
	bool root_wants_paint;
}

<* Seconds between the logic ticks of a hidden or minimized window (Rust: `INVISIBLE_WINDOW_REPAINT_INTERVAL`). *>
const double INVISIBLE_WINDOW_REPAINT_INTERVAL = 0.1;

<*
 Create the window, the renderer and the app. `*started` is set once the window and renderer work, so the caller
 knows whether another renderer may be tried. The runner and everything it owns are allocated with `allocator`
 (released by `destroy`).
*>
fn WinitApp? create(WindowBackend backend, String app_name, NativeOptions* options, AppCreator app_creator, void* user,
	Context* egui_ctx, bool* started, Allocator allocator = mem)
{
	*started = false;
	Runner* r = alloc::new(allocator, Runner);
	r.allocator = allocator;
	defer catch r.destroy();
	r.backend = backend;
	r.frame.backend = r;
	r.persist_window = options.persist_window;
	r.clipboard_shortcuts = options.clipboard_shortcuts;
	r.viewports.init(allocator);

	// Rust `init_native`: the title and app id default to the app name.
	ViewportBuilder vb = options.viewport;
	if (!vb.has_title) vb = vb.with_title(app_name);
	if (!vb.has_app_id) vb = vb.with_app_id(app_name);
	// Rust `EpiIntegration::new`: without an icon, eframe's default icon (an empty icon means none).
	if (!vb.has_icon)
	{
		if (try icon = icon_data::default_icon(allocator))
		{
			r.default_icon = icon;
			vb = vb.with_icon(icon);
		}
	}

	// Storage (Rust: `create_storage(app_id)` / `create_storage_with_file(persistence_path)`).
	if (options.persistence_path.len || vb.app_id.len)
	{
		r.storage.init(allocator: allocator);
		@pool()
		{
			r.storage.load_from(options.persistence_path.len ? options.persistence_path : eframe::storage_location(tmem, vb.app_id));
		};
		r.has_storage = true;
		r.frame.storage_ = &r.storage;
	}

	if (egui_ctx)
	{
		r.ctx = egui_ctx;
	}
	else
	{
		r.own_ctx.init();
		r.ctx = &r.own_ctx;
		r.owns_ctx = true;
	}
	if (!options.dark_mode) r.ctx.set_visuals(visuals::light());
	if (r.has_storage)
	{
		// The memory is loaded before the app exists; App.persist_egui_memory is asked once it does.
		if (try text = r.storage.get_string(eframe::STORAGE_EGUI_MEMORY_KEY)) r.ctx.memory().load(text);
	}

	// Rust `epi_integration::viewport_builder`: restore the saved window, or apply the asked size and position.
	SavedWindow saved;
	bool restore = r.has_storage && r.persist_window && @ok(saved.load(&r.storage));
	if (restore && saved.size.x > 0 && saved.size.y > 0) vb = vb.with_inner_size(saved.size);
	if (options.window_builder) vb = options.window_builder(vb, options.window_builder_user);
	r.root_builder = vb;

	GraphicsApi graphics = r.painter.graphics_api();
	WindowSpec spec = {
		.title = vb.title,
		.inner_size = vb.has_inner_size ? vb.inner_size : (Vec2){ 800, 600 },
		.min_inner_size = vb.has_min_inner_size ? vb.min_inner_size : (Vec2){ 0, 0 },
		.resizable = vb.has_resizable ? vb.resizable : true,
		.decorations = vb.has_decorations ? vb.decorations : true,
		.transparent = vb.has_transparent ? vb.transparent : false,
		.vsync = options.vsync,
		.visible = graphics != OPENGL && (!vb.has_visible || vb.visible),   // GL: paint the first frame before showing
		.graphics = graphics,
		.multisampling = options.multisampling,
		.depth_buffer = options.depth_buffer,
		.stencil_buffer = options.stencil_buffer,
		.allocator = allocator,
	};
	$if $feat(EGUI_GLOW):
		if (graphics == OPENGL) spec.vsync = options.glow_options.vsync;
	$endif
	r.child_spec = spec;
	r.child_spec.title = "";

	// Rust: `NativeOptions.event_loop_builder` is called on winit's EventLoopBuilder before the event loop is built.
	EventLoopBuilder event_loop = event_loop_builder::default_();
	if (options.event_loop_builder) options.event_loop_builder(&event_loop, options.event_loop_builder_user);
	event_loop.apply(backend);

	r.win.open(&spec)!;
	r.window_open = true;
	r.apply_viewport_builder(vb, options, restore ? &saved : null);
	r.painter.init(r.win.surface(), options, spec.transparent, allocator)!;
	r.painter_open = true;
	*started = true;
	r.win.init_state(r.painter.max_texture_side(), allocator);
	r.win.state.set_egui_ctx(r.ctx); // egui_winit::State: zoom factor and `consumed`
	r.state_open = true;
	r.painter.fill_frame(&r.frame);
	r.frame.embedded_views_ = embedded_views::new(r.win.surface().handle);

	// Rust: the request-repaint callback sends `UserEvent::RequestRepaint` through the event loop proxy (any thread).
	r.user_events.init(fn (void* data) => ((Runner*)data).win.wake(), r, allocator);
	r.user_events_open = true;
	r.ctx.set_request_repaint_callback(fn (RequestRepaintInfo info, void* data) {
		Runner* r = data;
		r.user_events.send_event(user_event::request_repaint(info.viewport_id, r.win.state.time() + info.delay,
		                                                    info.current_cumulative_pass_nr));
	}, r);
	r.repaint_callback_set = true;

	// While the user drags the window border Windows (and macOS) run their own event loop:
	// keep painting from the window's redraw callback.
	r.win.set_redraw(fn (void* data) {
		Runner* r = data;
		if (catch err = r.run_frame()) r.frame_error = err;
	}, r);

	// Rust: viewports become real windows where the painter and the window backend can have several windows
	// (egui's default, embedding them as egui Windows, stays the fallback).
	bool multi_window = r.painter.supports_viewports() && r.win.supports_viewports();
	r.ctx.set_embed_viewports(!multi_window);
	if (multi_window)
	{
		r.ctx.set_immediate_viewport_renderer(fn (Context* ctx, ImmediateViewport* viewport, void* data) {
			((Runner*)data).render_immediate_viewport(viewport);
		}, r);
	}

	CreationContext cc = {
		.egui_ctx = r.ctx,
		.integration_info = r.frame.info_,
		.storage = r.has_storage ? (Storage)&r.storage : null,
		.embedded_views_ = r.frame.embedded_views_,
		.winit_window_ = r.win.winit_window(),
	};
	r.painter.fill_creation_context(&cc);
	r.app_ = app_creator(&cc, user)!;

	r.persist_egui = eframe::app_persists_egui_memory(r.app_);
	r.save_interval = eframe::app_auto_save_interval(r.app_);
	if (&r.app_.on_start) r.app_.on_start(r.ctx, &r.frame);
	r.last_save = r.win.state.time();
	if (!spec.visible && (!vb.has_visible || vb.visible))
	{
		r.run_frame()!;
		r.win.window.show();
	}
	return r;
}

<*
 Apply what the WindowSpec could not carry (Rust: the rest of `create_winit_window_attributes` and
 `apply_window_settings`): position, centering, the monitor clamp, maximized / fullscreen, icon, window level,
 enabled buttons, ... as viewport commands, which each backend applies as far as it can.
*>
fn void Runner.apply_viewport_builder(&self, ViewportBuilder vb, NativeOptions* options, SavedWindow* saved)
{
	List{ViewportCommand} cmds;
	cmds.init(tmem);
	Vec2 inner = vb.has_inner_size ? vb.inner_size : (Vec2){ 800, 600 };
	bool clamp = vb.has_clamp_size_to_monitor_size ? vb.clamp_size_to_monitor_size : true;
	Vec2? monitor = self.win.monitor_size_points();
	if (clamp)
	{
		Vec2 largest = monitor ?? (Vec2){ 16000, 16000 };
		if (inner.x > largest.x || inner.y > largest.y)
		{
			inner = { math::min(inner.x, largest.x), math::min(inner.y, largest.y) };
			cmds.push(viewport_command::inner_size(inner));
		}
	}
	// Everything else that is set and the window was not created with:
	ViewportBuilder rest = vb;
	rest.has_title = false;
	rest.has_inner_size = false;
	rest.has_min_inner_size = false;
	rest.has_resizable = false;
	rest.has_decorations = false;
	rest.has_transparent = false;
	rest.has_visible = false;
	if (options.centered && !saved)
	{
		if (try m = monitor)
		{
			if (m.x > 0 && m.y > 0) rest = rest.with_position({ (m.x - inner.x) * 0.5f, (m.y - inner.y) * 0.5f });
		}
	}
	ViewportBuilder empty;
	empty.patch(rest, &cmds);
	if (vb.has_close_button || vb.has_minimize_button || vb.has_maximize_button)
	{
		cmds.push({ .kind = ENABLE_BUTTONS,
		            .close = vb.has_close_button ? vb.close_button : true,
		            .minimized = vb.has_minimize_button ? vb.minimize_button : true,
		            .maximize = vb.has_maximize_button ? vb.maximize_button : true });
	}
	foreach (&cmd : cmds)
	{
		if (cmd.kind == OUTER_POSITION)
		{
			// ViewportBuilder positions are in points; the backends move windows in their screen units.
			self.win.set_position_points(cmd.pos);
			continue;
		}
		self.win.window.apply_viewport_command(cmd);
	}
	if (saved)
	{
		self.win.window.set_outer_position(saved.pos);
		if (saved.maximized) self.win.window.set_maximized(true);
	}
}

<* Seconds until egui wants the next frame of any window (0 = now, inf = only on input). *>
fn double Runner.time_until_repaint(&self)
{
	double at = self.repaint_at;
	foreach (vp : self.viewports) if (vp.win) at = math::min(at, vp.repaint_at);
	if (at == double::inf) return double::inf;
	return math::max(at - self.win.state.time(), 0.0);
}

<* WinitApp.pump: wait for events (at most `timeout` s, < 0 = as long as nothing is due), then run the due frames. *>
fn EframePumpStatus? Runner.pump(&self, double timeout) @dynamic
{
	if (self.exited) return { .kind = EXIT };
	if (self.frame_error)
	{
		fault err = self.frame_error;
		self.frame_error = {};
		return err~;
	}
	if (self.win.window.is_open())
	{
		self.take_viewport_close_requests();
		self.handle_user_events();
		double wait = self.time_until_repaint();
		if (self.win.window.is_minimized()) wait = math::max(wait, 0.25);
		if (self.has_storage) wait = math::min(wait, math::max(self.last_save + self.save_interval - self.win.state.time(), 0.0));
		if (timeout >= 0) wait = math::min(wait, timeout);
		// One pump routes the events of every window of the backend to its State.
		if (self.win.window.pump_events(wait) && self.win.window.is_open())
		{
			self.take_viewport_close_requests();
			self.handle_user_events();
			self.run_due_frames()!;
			if (self.has_storage && self.win.state.time() - self.last_save >= self.save_interval) self.save();
		}
	}
	self.take_close_request();
	// Rust: CloseRequested -> `ViewportEvent::Close` in the next frame's ViewportInfo; the app may cancel it.
	if (self.close_requested && !self.close) self.run_frame()!;
	if (self.close || !self.win.window.is_open())
	{
		self.exit();   // App.save (with the window geometry) and App.on_exit while the window still exists
		if (self.win.window.is_open()) self.win.window.request_close();
		return { .kind = EXIT };
	}
	double until = self.time_until_repaint();
	ControlFlow flow = until == double::inf ? (ControlFlow){ .kind = WAIT } : until <= 0 ? (ControlFlow){ .kind = POLL } : (ControlFlow){ .kind = WAIT_UNTIL, .wait_until = until };
	return { .kind = CONTINUE, .control_flow = flow };
}

<*
 Run the frame of every window that got input or whose repaint is due: the root (the App), then the deferred
 viewports. An immediate viewport can not run by itself: its parent is repainted instead (Rust:
 `EventResult::RepaintNext(parent)` of `run_ui_and_paint`).
*>
fn void? Runner.run_due_frames(&self)
{
	double now = self.win.state.time();
	bool root_due = self.win.window.take_repaint_request() || self.win.state.input.events.len() > 0 || self.repaint_at <= now;
	foreach (vp : self.viewports)
	{
		if (!vp.win) continue;
		bool due = vp.win.window.take_repaint_request() || vp.win.state.input.events.len() > 0 || vp.repaint_at <= now;
		if (due) vp.repaint_at = now;   // keep it due until its frame (or its parent's) runs
	}
	// Immediate viewports (and immediate children of those) repaint their parents.
	for (bool changed = true; changed;)
	{
		changed = false;
		foreach (vp : self.viewports)
		{
			if (!vp.win || vp.class != IMMEDIATE || vp.repaint_at > now) continue;
			if (vp.ids.parent == viewport_id::ROOT)
			{
				root_due = true;
			}
			else
			{
				Viewport* parent = self.find_viewport(vp.ids.parent);
				if (parent && parent.repaint_at > now)
				{
					parent.repaint_at = now;
					changed = true;
				}
			}
		}
	}
	if (root_due) self.run_frame()!;
	// The deferred viewports that are (still) due; the list may change while their frames run.
	List{ViewportId} due_ids;
	due_ids.init(tmem);
	foreach (vp : self.viewports)
	{
		if (vp.win && vp.class != IMMEDIATE && vp.viewport_ui_cb && vp.repaint_at <= now) due_ids.push(vp.ids.this);
	}
	foreach (id : due_ids)
	{
		Viewport* vp = self.find_viewport(id);
		if (vp) self.run_viewport_frame(vp)!;
	}
}

<*
 A window backend reports a close request (close button, alt+F4, ⌘Q, `request_close` from ViewportCommand CLOSE or
 Frame.close) by no longer being `is_open`. If the window still exists, take the request back (`cancel_close`) and
 remember it: the next frame tells the app, which may cancel it (Rust: eframe's `CloseRequested` handling).
*>
fn void Runner.take_close_request(&self)
{
	if (self.close || self.win.window.is_open()) return;
	self.win.window.cancel_close();
	if (self.win.window.is_open()) self.close_requested = true;   // else the window is gone: exit
}

<*
 The close requests of child windows (close button or ViewportCommand CLOSE): the window stays, egui gets
 `ViewportEvent.CLOSE` in the viewport's next input, and the viewport and its parent are repainted (Rust: the
 `CloseRequested` branch of `on_window_event`). The window is destroyed when egui drops the viewport.
*>
fn void Runner.take_viewport_close_requests(&self)
{
	foreach (vp : self.viewports)
	{
		if (!vp.win || vp.win.window.is_open()) continue;
		vp.win.window.cancel_close();
		vp.close_requested = true;
		self.request_repaint_now(vp.ids.this);
		self.request_repaint_now(vp.ids.parent);
	}
}

<* Make a viewport's frame due now. *>
fn void Runner.request_repaint_now(&self, ViewportId id)
{
	double now = self.win.state.time();
	if (id == viewport_id::ROOT)
	{
		self.repaint_at = math::min(self.repaint_at, now);
	}
	else
	{
		Viewport* vp = self.find_viewport(id);
		if (vp) vp.repaint_at = math::min(vp.repaint_at, now);
	}
}

<* The child viewport `id`, or null. *>
fn Viewport* Runner.find_viewport(&self, ViewportId id)
{
	foreach (vp : self.viewports) if (vp.ids.this == id) return vp;
	return null;
}

<*
 The last known `ViewportInfo.visible` of viewport `id` (true when unknown, or for a viewport without a window yet).
*>
fn bool Runner.is_viewport_visible(&self, ViewportId id)
{
	if (id == viewport_id::ROOT) return !self.state_open || (self.win.state.input.viewport.visible() ?? true);
	Viewport* vp = self.find_viewport(id);
	if (!vp || !vp.win || !vp.state_open) return true;
	return vp.win.state.input.viewport.visible() ?? true;
}

<*
 Is this viewport, or any of its (transitive) descendant viewports, visible?

 Immediate viewports are rendered inline while their parent's UI runs, so even
 if this viewport's window is occluded or minimized we must still run its UI to
 give any visible descendant a chance to be painted.
 Rust: `is_viewport_or_descendant_visible` of eframe's wgpu and glow integrations.
*>
fn bool Runner.is_viewport_or_descendant_visible(&self, ViewportId id)
{
	if (id != viewport_id::ROOT && !self.find_viewport(id)) return false;
	if (self.is_viewport_visible(id)) return true;
	foreach (child : self.viewports)
	{
		if (child.ids.parent == id && child.ids.this != id
			&& self.is_viewport_or_descendant_visible(child.ids.this)) return true;
	}
	return false;
}

<* The last save and App.on_exit (once). *>
fn void Runner.exit(&self)
{
	if (self.exited || !self.app_) return;
	self.exited = true;
	self.save();
	if (&self.app_.on_exit) self.app_.on_exit(self.ctx);
}

<* WinitApp.destroy: exit the app if needed, then free everything (also after a failed `create`). *>
fn void Runner.destroy(&self) @dynamic
{
	self.exit();
	if (self.repaint_callback_set) self.ctx.set_request_repaint_callback(null, null);   // the context may outlive us
	if (self.user_events_open) self.user_events.free();
	if (self.has_pending_raw_input) self.pending_raw_input.free(self.allocator);
	foreach (vp : self.viewports) self.free_viewport(vp);
	self.viewports.free();
	if (self.state_open) self.win.free_state();
	if (self.painter_open) self.painter.destroy();
	if (self.window_open) self.win.close();
	if (self.owns_ctx) self.own_ctx.free();
	if (self.has_storage) self.storage.free();
	Allocator allocator = self.allocator;
	icon_data::free(&self.default_icon, allocator);
	alloc::free(allocator, self);
}

<* WinitApp.egui_ctx. *>
fn Context* Runner.egui_ctx(&self) @dynamic => self.ctx;
<* WinitApp.app. *>
fn App Runner.app(&self) @dynamic => self.app_;

<* App.save, egui memory and window geometry into the storage, then write it (eframe's `save`). *>
fn void Runner.save(&self)
{
	self.last_save = self.win.state.time();
	if (!self.has_storage) return;
	if (&self.app_.save) self.app_.save(&self.storage);
	if (self.persist_egui)
	{
		@pool()
		{
			self.storage.set_string(eframe::STORAGE_EGUI_MEMORY_KEY, self.ctx.memory().save_to_string(tmem));
		};
	}
	if (self.persist_window && self.win.window.is_open() && !self.win.window.is_minimized())
	{
		SavedWindow w;
		bool had = @ok(w.load(&self.storage));
		w.maximized = self.win.window.is_maximized();
		if (!w.maximized || !had)
		{
			w.pos = (int[2])(self.win.window.outer_position() ?? (int[<2>])w.pos);
			w.size = self.win.window.inner_size_points();
		}
		w.store(&self.storage);
	}
	if (catch err = self.storage.flush()) io::eprintfn("eframe: could not save %s: %s", self.storage.location, err);
}

<* Drop the Ctrl/Cmd+C/X/V events when NativeOptions.clipboard_shortcuts is off. *>
fn void Runner.filter_clipboard_shortcuts(&self, RawInput* raw)
{
	if (self.clipboard_shortcuts) return;
	// Rust: egui-winit then does not turn Ctrl/Cmd+C/X/V into Copy / Cut / Paste events.
	for (sz i = raw.events.len(); i > 0; i--)
	{
		EventKind k = raw.events[i - 1].kind;
		if (k == COPY || k == CUT || k == PASTE) raw.events.remove_at(i - 1);
	}
}

<* One frame of the root viewport: input -> egui (the App) -> tessellate -> paint -> platform output -> viewport output. *>
fn void? Runner.run_frame(&self)
{
	if (self.in_frame || !self.app_) return;   // re-entrancy from the redraw callback / before the app exists
	self.in_frame = true;
	defer self.in_frame = false;

	RawInput raw = self.win.state.take_egui_input(&self.win.window);
	defer raw.free(self.allocator);
	raw.viewport_id = viewport_id::ROOT;
	bool close_requested = self.close_requested;
	self.close_requested = false;
	if (close_requested) raw.viewport.events = eframe::close_events[..];   // ViewportInfo.close_requested()
	self.filter_clipboard_shortcuts(&raw);
	if (self.has_pending_raw_input)
	{
		// Rust `prepare_raw_input`: the input of the logic-only ticks first, the new input wins where they overlap.
		RawInput pending = self.pending_raw_input;
		self.pending_raw_input = {};
		self.has_pending_raw_input = false;
		pending.append(&raw);
		raw.free(self.allocator);
		raw = pending;
	}

	// A hidden window is not painted, since nothing would be shown - unless someone wants the pixels anyway, e.g. to
	// screenshot an app that is in the background. Without any visible window, not even a descendant one, no egui
	// pass runs: only App.logic ticks (Rust `run_ui_and_paint` / `EpiIntegration::update_logic_only`).
	bool is_visible = (raw.viewport.visible() ?? true) || self.root_wants_paint;
	if (!is_visible && !self.is_any_child_visible(viewport_id::ROOT))
	{
		self.run_logic_only(&raw, close_requested);
		// No pass consumed the input, so save it for the next one; its dropped files too (the next
		// `take_egui_input` would release them otherwise).
		self.pending_raw_input = raw;
		self.has_pending_raw_input = true;
		raw = {};
		$if $defined(self.win.state.keep_dropped_files()):
			self.win.state.keep_dropped_files();
		$endif
		return;
	}
	self.root_wants_paint = false;   // painting this frame is all that was asked for

	double start = self.win.state.time();
	@pool()
	{
		FullOutput out = eframe::run_app_pass(self.ctx, self.app_, &self.frame, &raw);
		// Rust `EpiIntegration::handle_close_request`: close unless the app sent CANCEL_CLOSE.
		if (close_requested && !eframe::close_canceled(&out)) self.close = true;
		ClippedPrimitiveList prims = self.ctx.tessellate(out.shapes.array_view(), out.pixels_per_point);

		Color32 clear = eframe::clear_color_to_color32(eframe::app_clear_color(self.app_, &self.ctx.style.visuals));
		double paint_start = self.win.state.time();
		sz[2] size = self.win.window.inner_size_px();
		self.win.make_current();
		self.painter.paint(size, out.pixels_per_point, clear, prims.array_view(), &out.textures_delta)!;
		if (size[0] && size[1]) self.win.swap_buffers();
		self.frame.info_ = { .cpu_usage = (float)(paint_start - start), .has_cpu_usage = true };

		self.win.state.handle_platform_output(&self.win.window, &out.platform_output);
		self.handle_viewport_output(&out, viewport_id::ROOT);
	};
}

<*
 Is any (transitive) child viewport of `id` visible (Rust: the descendant part of `is_viewport_or_descendant_visible`)?
*>
fn bool Runner.is_any_child_visible(&self, ViewportId id)
{
	foreach (child : self.viewports)
	{
		if (child.ids.parent == id && child.ids.this != id && self.is_viewport_or_descendant_visible(child.ids.this)) return true;
	}
	return false;
}

<*
 Let the app tick its logic without showing any ui, because the root window is hidden or minimized and no child
 window is visible (Rust: `EpiIntegration::update_logic_only` and the `!show_ui` branch of `run_ui_and_paint`): the
 raw input hook and App.logic run (`Context.run_logic`), the platform output is handled and the root's commands are
 applied; a close request closes unless the app sent CANCEL_CLOSE. The next tick comes from a repaint request
 (`UserEvent`), throttled to INVISIBLE_WINDOW_REPAINT_INTERVAL while the window is hidden.
*>
fn void Runner.run_logic_only(&self, RawInput* raw, bool close_requested)
{
	if (&self.app_.raw_input_hook) self.app_.raw_input_hook(self.ctx, raw);
	self.repaint_at = double::inf;
	@pool()
	{
		LogicOutput out = self.ctx.run_logic(raw, fn (Context* ctx, void* data) {
			Runner* r = data;
			if (&r.app_.logic) r.app_.logic(ctx, &r.frame);
		}, self);
		if (close_requested)
		{
			bool canceled;
			foreach (&cmd : out.viewport_commands) if (cmd.kind == CANCEL_CLOSE) canceled = true;
			if (!canceled) self.close = true;
		}
		self.win.state.handle_platform_output(&self.win.window, &out.platform_output);
		foreach (&cmd : out.viewport_commands)
		{
			self.win.window.apply_viewport_command(cmd);
			if (cmd.kind == SCREENSHOT || cmd.kind == REQUEST_PAINT_WHILE_HIDDEN) self.root_wants_paint = true;
		}
		if (self.root_wants_paint) self.repaint_at = self.win.state.time();
	};
}

<*
 Handle the `UserEvent`s sent since the last call (Rust: `WinitAppWrapper::user_event`): a repaint request that is
 not outdated (the viewport ran no pass since, or only the one it was sent in) schedules a repaint of its window,
 at most every INVISIBLE_WINDOW_REPAINT_INTERVAL while the window is hidden or minimized.
*>
fn void Runner.handle_user_events(&self)
{
	if (!self.user_events_open) return;
	@pool()
	{
		double now = self.win.state.time();
		foreach (ev : self.user_events.take(tmem))
		{
			switch (ev.kind)
			{
				case REQUEST_REPAINT:
					Viewport* vp;
					if (ev.viewport_id != viewport_id::ROOT)
					{
						vp = self.find_viewport(ev.viewport_id);
						if (!vp || !vp.win) continue;
					}
					ulong current_pass_nr = self.ctx.cumulative_pass_nr_for(ev.viewport_id);
					// An old request: we've already repainted.
					if (current_pass_nr != ev.cumulative_pass_nr && current_pass_nr != ev.cumulative_pass_nr + 1) continue;
					double when = ev.when;
					// Throttle repaints for invisible windows to prevent high CPU usage on Windows.
					bool hidden = vp ? vp.win.window.is_minimized() || !self.is_viewport_visible(ev.viewport_id)
					                 : self.win.window.is_minimized() || !self.is_viewport_visible(viewport_id::ROOT);
					if (hidden) when = math::max(when, now + INVISIBLE_WINDOW_REPAINT_INTERVAL);
					if (vp)
					{
						vp.repaint_at = math::min(vp.repaint_at, when);
					}
					else
					{
						self.repaint_at = math::min(self.repaint_at, when);
					}
			}
		}
	};
}

<*
 The input of a child viewport's frame: its window's input, its id, the root's clock (Rust: one `beginning` for all
 viewports) and a pending close request (ViewportEvent CLOSE).
*>
fn RawInput Runner.take_viewport_input(&self, Viewport* vp)
{
	RawInput raw = vp.win.state.take_egui_input(&vp.win.window);
	raw.viewport_id = vp.ids.this;
	raw.time = self.win.state.time();
	if (vp.close_requested)
	{
		vp.close_requested = false;
		raw.viewport.events = eframe::close_events[..];
		// The ui probably stops showing the viewport now, which the parent's next pass notices (Rust: the
		// `request_repaint_of(parent)` of the CloseRequested handling).
		self.ctx.request_repaint_of(vp.ids.parent);
	}
	self.filter_clipboard_shortcuts(&raw);
	return raw;
}

<*
 One frame of a deferred viewport (Rust: `run_ui_and_paint` for a viewport with a `viewport_ui_cb`): its input ->
 egui runs its `viewport_ui_cb` -> paint into its window -> platform output -> viewport output.
*>
fn void? Runner.run_viewport_frame(&self, Viewport* vp)
{
	if (self.in_frame || !self.app_ || !vp.win || !vp.viewport_ui_cb) return;
	self.in_frame = true;
	defer self.in_frame = false;

	ViewportId id = vp.ids.this;
	vp.repaint_at = double::inf;
	RawInput raw = self.take_viewport_input(vp);
	defer raw.free(self.allocator);
	Viewport* prev_active = self.active_vp;
	self.active_vp = vp;
	defer self.active_vp = prev_active;

	// A hidden window is not painted, since nothing would be shown — unless someone
	// wants the pixels anyway, e.g. to screenshot an app that is in the background:
	bool is_visible = (raw.viewport.visible() ?? true) || vp.wants_paint;
	bool show_ui = is_visible || self.is_viewport_or_descendant_visible(id);
	if (!show_ui)
	{
		// Nothing will be shown, so we run no egui pass at all.
		// That way all ui state is left untouched, and is still there
		// when this viewport becomes visible again.
		// Port: Rust keeps a pending close request in the viewport's info; here it goes back to the viewport.
		if (raw.viewport.close_requested()) vp.close_requested = true;
		return;
	}

	if (&self.app_.raw_input_hook) self.app_.raw_input_hook(self.ctx, &raw);
	@pool()
	{
		FullOutput out = self.ctx.run_ui(&raw, vp.viewport_ui_cb, vp.viewport_ui_user);
		vp = self.find_viewport(id);
		if (vp && vp.win)
		{
			if (is_visible)
			{
				Color32 clear = eframe::clear_color_to_color32(eframe::app_clear_color(self.app_, &self.ctx.style.visuals));
				if (catch err = self.paint_viewport(vp, &out, clear)) io::eprintfn("eframe: painting viewport %x failed: %s", (ulong)id, err);
				vp.wants_paint = false;   // painting this frame is all that was asked for
			}
			vp.win.state.handle_platform_output(&vp.win.window, &out.platform_output);
		}
		self.handle_viewport_output(&out, id);
	};
}

<*
 Render an immediate viewport (Rust: `render_immediate_viewport`), called by egui from within the parent's pass:
 find or create its window, run its ui in a nested pass, paint it, then handle the output.
*>
fn void Runner.render_immediate_viewport(&self, ImmediateViewport* immediate)
{
	ViewportId id = immediate.ids.this;
	Viewport* vp = self.initialize_or_update_viewport(immediate.ids, IMMEDIATE, immediate.builder, null, null);
	self.ensure_window(vp);
	if (!vp.win) return;
	vp.repaint_at = double::inf;
	RawInput raw = self.take_viewport_input(vp);
	defer raw.free(self.allocator);
	Viewport* prev_active = self.active_vp;
	self.active_vp = vp;
	defer self.active_vp = prev_active;

	// Run the user code, which could re-entrantly call this function again.
	FullOutput out = self.ctx.run_ui(&raw, immediate.viewport_ui_cb, immediate.user);

	vp = self.find_viewport(id);
	if (vp && vp.win)
	{
		if (catch err = self.paint_viewport(vp, &out, { 0, 0, 0, 0 })) io::eprintfn("eframe: painting viewport %x failed: %s", (ulong)id, err);
		vp.win.state.handle_platform_output(&vp.win.window, &out.platform_output);
	}
	self.handle_viewport_output(&out, id);
}

<* Tessellate and paint a child viewport's output into its window (textures included), then show a new window. *>
fn void? Runner.paint_viewport(&self, Viewport* vp, FullOutput* out, Color32 clear)
{
	ClippedPrimitiveList prims = self.ctx.tessellate(out.shapes.array_view(), out.pixels_per_point);
	sz[2] size = vp.win.window.inner_size_px();
	vp.win.make_current();
	defer self.win.make_current();   // GL: the root's context stays the current one between frames
	self.painter.paint_viewport((ulong)vp.ids.this, size, out.pixels_per_point, clear, prims.array_view(), &out.textures_delta)!;
	if (size[0] && size[1]) vp.win.swap_buffers();
	if (vp.show_after_paint)
	{
		vp.show_after_paint = false;
		vp.win.window.show();
	}
}

<*
 Add new viewports and update existing ones from a pass's `FullOutput.viewport_outputs` (Rust:
 `handle_viewport_output`): create their windows, patch their builders, apply their commands, schedule their
 repaints, then destroy the windows of viewports egui dropped (`remove_viewports_not_in`). `ran` is the viewport
 whose pass produced the output.
*>
fn void Runner.handle_viewport_output(&self, FullOutput* out, ViewportId ran)
{
	double now = self.win.state.time();
	if (out.viewport_outputs.is_empty())
	{
		// No viewport map (an egui without real viewports): the output is the ran viewport's.
		self.apply_viewport_output(ran, &out.viewport_output, now, true);
		return;
	}
	foreach (id : out.viewport_outputs.tkeys())
	{
		ViewportOutput*? vo = out.viewport_outputs.get_ref(id);
		if (catch vo) continue;
		if (id != viewport_id::ROOT)
		{
			Viewport* vp = self.initialize_or_update_viewport({ id, vo.parent }, vo.class, vo.builder, vo.viewport_ui_cb, vo.viewport_ui_user);
			self.ensure_window(vp);
		}
		self.apply_viewport_output(id, vo, now, id == ran);
	}
	self.remove_viewports_not_in(out);
}

<*
 Apply one viewport's commands to its window (Rust: `Viewport::process_commands`) and schedule its next frame from
 `repaint_delay` (the ran viewport's is replaced; the others keep the earlier of the two).
*>
fn void Runner.apply_viewport_output(&self, ViewportId id, ViewportOutput* vo, double now, bool ran)
{
	double at = vo.repaint_delay == double::inf ? double::inf : now + vo.repaint_delay;
	if (id == viewport_id::ROOT)
	{
		foreach (&cmd : vo.commands)
		{
			self.win.window.apply_viewport_command(cmd);
			// Rust: `ActionRequested::wants_paint`.
			if (cmd.kind == SCREENSHOT || cmd.kind == REQUEST_PAINT_WHILE_HIDDEN) self.root_wants_paint = true;
		}
		self.repaint_at = ran ? at : math::min(self.repaint_at, at);
		if (self.root_wants_paint) self.repaint_at = math::min(self.repaint_at, now);
		return;
	}
	Viewport* vp = self.find_viewport(id);
	if (!vp) return;
	if (vp.win)
	{
		foreach (&cmd : vo.commands) vp.win.window.apply_viewport_command(cmd);
	}
	foreach (&cmd : vo.commands)
	{
		// Rust: `ActionRequested::wants_paint` (a screenshot of a hidden window still needs a painted frame).
		if (cmd.kind == SCREENSHOT || cmd.kind == REQUEST_PAINT_WHILE_HIDDEN) vp.wants_paint = true;
	}
	vp.repaint_at = ran ? at : math::min(vp.repaint_at, at);
}

<*
 Find a viewport or make a new one (without window yet), patching an existing one's builder (Rust:
 `initialize_or_update_viewport`). A builder without icon inherits its parent's; a new child without a
 transparency setting inherits the root's.
*>
fn Viewport* Runner.initialize_or_update_viewport(&self, ViewportIdPair ids, ViewportClass class, ViewportBuilder builder,
	DeferredViewportUiCallback viewport_ui_cb, void* viewport_ui_user)
{
	if (!builder.has_icon)
	{
		// Inherit the icon from the parent.
		if (ids.parent == viewport_id::ROOT)
		{
			if (self.root_builder.has_icon) builder = builder.with_icon(self.root_builder.icon);
		}
		else
		{
			Viewport* parent = self.find_viewport(ids.parent);
			if (parent && parent.builder.has_icon) builder = builder.with_icon(parent.builder.icon);
		}
	}
	Viewport* vp = self.find_viewport(ids.this);
	if (!vp)
	{
		// New viewport; children inherit the root's transparency unless they set it.
		if (!builder.has_transparent && self.root_builder.has_transparent) builder = builder.with_transparent(self.root_builder.transparent);
		vp = alloc::new(self.allocator, Viewport);
		*vp = {
			.runner = self,
			.ids = ids,
			.class = class,
			.builder = builder,
			.viewport_ui_cb = viewport_ui_cb,
			.viewport_ui_user = viewport_ui_user,
			.repaint_at = -double::inf,   // paint it at once
		};
		own_builder_strings(self.allocator, &vp.builder, (String){}, (String){});
		self.viewports.push(vp);
		return vp;
	}
	// Patch an existing viewport:
	vp.class = class;
	vp.ids.parent = ids.parent;
	vp.viewport_ui_cb = viewport_ui_cb;
	vp.viewport_ui_user = viewport_ui_user;
	List{ViewportCommand} delta_commands;
	delta_commands.init(tmem);
	String old_title = vp.builder.title;
	String old_app_id = vp.builder.app_id;
	bool recreate = vp.builder.patch(builder, &delta_commands);
	if (recreate)
	{
		if (eframe::log_viewport_windows) io::eprintfn("eframe: recreating the window of viewport %x (%s)", (ulong)ids.this, vp.builder.title);
		self.destroy_window(vp);
		vp.create_failed = false;
	}
	else if (vp.win)
	{
		foreach (&cmd : delta_commands) vp.win.window.apply_viewport_command(cmd);
	}
	own_builder_strings(self.allocator, &vp.builder, old_title, old_app_id);
	return vp;
}

<*
 Make the builder's title and app id copies owned by the viewport, allocated with `allocator` (they may point into a
 frame's memory), freeing the previous copies `old_title` / `old_app_id` (from `allocator`) unless they are still used.
*>
fn void own_builder_strings(Allocator allocator, ViewportBuilder* builder, String old_title, String old_app_id) @private
{
	if (builder.title.ptr != old_title.ptr)
	{
		builder.title = builder.title.copy(allocator);
		if (old_title.ptr) old_title.free(allocator);
	}
	if (builder.app_id.ptr != old_app_id.ptr)
	{
		builder.app_id = builder.app_id.copy(allocator);
		if (old_app_id.ptr) old_app_id.free(allocator);
	}
}

<*
 Create the window of a viewport if it has none (Rust: `Viewport::initialize_window`): the window from the
 viewport's builder (shown after its first frame was painted), its input State and the painter's surface.
 Failures are logged once.
*>
fn void Runner.ensure_window(&self, Viewport* vp)
{
	if (vp.win || vp.create_failed) return;
	ViewportBuilder builder = vp.builder;
	vp.show_after_paint = !builder.has_visible || builder.visible;
	builder = builder.with_visible(false);
	WindowSpec spec = self.child_spec;
	spec.title = builder.has_title ? builder.title : "";
	spec.transparent = builder.has_transparent && builder.transparent;
	WindowT* win = alloc::new(self.allocator, WindowT);
	if (catch err = win.open_viewport(self.ctx, &builder, &spec, &self.win))
	{
		io::eprintfn("eframe: could not create the window of viewport %x: %s", (ulong)vp.ids.this, err);
		alloc::free(self.allocator, win);
		vp.create_failed = true;
		self.win.make_current();
		return;
	}
	vp.win = win;
	vp.surface = win.surface();
	if (catch err = self.painter.add_viewport((ulong)vp.ids.this, &vp.surface))
	{
		io::eprintfn("eframe: the renderer can not paint the window of viewport %x: %s", (ulong)vp.ids.this, err);
		self.destroy_window(vp);
		vp.create_failed = true;
		return;
	}
	vp.surface_open = true;
	win.init_state(self.painter.max_texture_side(), self.allocator);
	win.state.set_egui_ctx(self.ctx);
	win.set_viewport_id(vp.ids.this);
	vp.state_open = true;
	// Live resize of this window: repaint the viewport (immediate ones through their parent).
	win.set_redraw(fn (void* data) {
		Viewport* vp = data;
		vp.runner.redraw_viewport(vp.ids.this);
	}, vp);
	self.win.make_current();
	vp.repaint_at = -double::inf;
	if (eframe::log_viewport_windows) io::eprintfn("eframe: created the window of viewport %x (%s, %s)", (ulong)vp.ids.this, vp.builder.title, vp.class);
}

<* A child window's redraw callback (live resize): run the frame of the viewport, or of its parent if it is immediate. *>
fn void Runner.redraw_viewport(&self, ViewportId id)
{
	if (self.in_frame) return;
	Viewport* vp = self.find_viewport(id);
	while (vp && vp.class == IMMEDIATE)
	{
		id = vp.ids.parent;
		vp = self.find_viewport(id);
	}
	if (id == viewport_id::ROOT)
	{
		if (catch err = self.run_frame()) self.frame_error = err;
	}
	else if (vp)
	{
		if (catch err = self.run_viewport_frame(vp)) self.frame_error = err;
	}
}

<* Destroy a viewport's window, its State and its renderer surface (the viewport itself stays). *>
fn void Runner.destroy_window(&self, Viewport* vp)
{
	if (!vp.win) return;
	if (vp.surface_open)
	{
		vp.win.make_current();   // GL: the per-context objects of this window are deleted in its context
		self.painter.remove_viewport((ulong)vp.ids.this);
		vp.surface_open = false;
	}
	if (vp.state_open) vp.win.free_state();
	vp.state_open = false;
	vp.win.close();
	alloc::free(self.allocator, vp.win);
	vp.win = null;
	self.win.make_current();
	if (eframe::log_viewport_windows) io::eprintfn("eframe: destroyed the window of viewport %x (%s)", (ulong)vp.ids.this, vp.builder.title);
}

<* Destroy a viewport's window and free the viewport. *>
fn void Runner.free_viewport(&self, Viewport* vp)
{
	self.destroy_window(vp);
	if (vp.builder.title.ptr) vp.builder.title.free(self.allocator);
	if (vp.builder.app_id.ptr) vp.builder.app_id.free(self.allocator);
	alloc::free(self.allocator, vp);
}

<*
 Destroy the viewports (and their windows) that are not in the output: egui dropped them (Rust:
 `remove_viewports_not_in`).
*>
fn void Runner.remove_viewports_not_in(&self, FullOutput* out)
{
	for (sz i = self.viewports.len(); i > 0; i--)
	{
		Viewport* vp = self.viewports[i - 1];
		if (out.viewport_outputs.has_key(vp.ids.this)) continue;
		self.viewports.remove_at(i - 1);
		self.free_viewport(vp);
	}
}

<* Frame.close. *>
fn void Runner.frame_close(&self) @dynamic => self.win.window.request_close();
<* Frame.is_minimized. *>
fn bool Runner.frame_is_minimized(&self) @dynamic => self.win.window.is_minimized();
<* Frame.inner_size. *>
fn Vec2 Runner.frame_inner_size(&self) @dynamic => self.win.window.inner_size_points();
<* Frame.adapter_name. *>
fn String Runner.frame_adapter_name(&self, Allocator allocator) @dynamic => self.painter.adapter_name(allocator);
<* Frame.renderer. *>
fn Renderer Runner.frame_renderer(&self) @dynamic => self.painter.renderer();
<* Frame.window_backend. *>
fn WindowBackend Runner.frame_window_backend(&self) @dynamic => self.backend;
<* Frame.set_traffic_lights_position: the platform window. *>
fn void* Runner.frame_platform_window(&self) @dynamic => self.win.platform_window();
<* Frame.winit_window: the window of the viewport whose pass runs now. *>
fn egui_winit::WinitWindow Runner.frame_winit_window(&self) @dynamic
{
	if (self.active_vp && self.active_vp.win) return self.active_vp.win.winit_window();
	return self.win.winit_window();
}

// ---------------------------------------------------------------------------

module eframe @feat(!WASM);
import egui, emath, std::io, std::collections::list @norecurse;

<* The viewport events of a frame that tells the app its window was asked to close. *>
const ViewportEvent[1] CLOSE_EVENTS = { CLOSE };
<*
 The same events in static storage: a frame's `ViewportInfo.events` borrows them. (A slice of the const array may
 point at a temporary copy, which dangles once the function that took it returns.)
*>
ViewportEvent[1] close_events = { CLOSE };

<*
 Did the app cancel a close request in this frame by sending ViewportCommand CANCEL_CLOSE (Rust: the
 `contains(&ViewportCommand::CancelClose)` check of `EpiIntegration::update`)?
*>
fn bool close_canceled(FullOutput* out)
{
	List{ViewportCommand}* commands = &out.viewport_output.commands;
	if (try root = out.viewport_outputs.get_ref(viewport_id::ROOT)) commands = &root.commands;
	foreach (&cmd : *commands) if (cmd.kind == CANCEL_CLOSE) return true;
	return false;
}

<* Print a line to stderr whenever eframe creates or destroys the window of a child viewport (debugging). *>
bool log_viewport_windows;

<* The window geometry kept under STORAGE_WINDOW_KEY: "x y w h maximized" (position in the backend's screen units, size in points). *>
struct SavedWindow
{
	int[2] pos;
	Vec2 size;
	bool maximized;
}

<*
 Read the saved geometry.
 @return? NO_SUCH_KEY : "nothing (valid) was saved"
*>
fn void? SavedWindow.load(&self, Storage storage)
{
	String text = storage.get_string(STORAGE_WINDOW_KEY)!;
	@pool()
	{
		String[] f = text.tsplit(" ");
		if (f.len < 5) return NO_SUCH_KEY~;
		*self = {
			.pos = { f[0].to_int() ?? 0, f[1].to_int() ?? 0 },
			.size = { f[2].to_float() ?? 0, f[3].to_float() ?? 0 },
			.maximized = f[4] == "1",
		};
	};
}

<* Write the geometry into the storage. *>
fn void SavedWindow.store(&self, Storage storage)
{
	@pool()
	{
		storage.set_string(STORAGE_WINDOW_KEY, string::tformat("%d %d %.1f %.1f %d", self.pos[0], self.pos[1], self.size.x, self.size.y, self.maximized ? 1 : 0));
	};
}

<* Create one window backend × renderer pair (see create_native). *>
fn WinitApp? create_with(Renderer renderer, WindowBackend backend, String app_name, NativeOptions* options,
	AppCreator app_creator, void* user, Context* egui_ctx, bool* started) @private
{
	switch (renderer)
	{
		case VULKAN:
			$if $feat(EGUI_VULKAN):
				switch (backend)
				{
					case NATIVE: return runner::create{NativeWindowBackend, VulkanPainter}(backend, app_name, options, app_creator, user, egui_ctx, started);
					case GLFW:
						$if $feat(EGUI_GLFW):
							return runner::create{GlfwWindowBackend, VulkanPainter}(backend, app_name, options, app_creator, user, egui_ctx, started);
						$else
							return UNSUPPORTED_BACKEND~;
						$endif
					case SDL3:
						$if $feat(EGUI_SDL3):
							return runner::create{Sdl3WindowBackend, VulkanPainter}(backend, app_name, options, app_creator, user, egui_ctx, started);
						$else
							return UNSUPPORTED_BACKEND~;
						$endif
					case GFX:
						$if $feat(EGUI_GFX):
							return runner::create{GfxWindowBackend, VulkanPainter}(backend, app_name, options, app_creator, user, egui_ctx, started);
						$else
							return UNSUPPORTED_BACKEND~;
						$endif
				}
			$else
				return NO_RENDERER~;
			$endif
		case WGPU:
			$if $feat(EGUI_WGPU):
				switch (backend)
				{
					case NATIVE: return runner::create{NativeWindowBackend, WgpuPainter}(backend, app_name, options, app_creator, user, egui_ctx, started);
					case GLFW:
						$if $feat(EGUI_GLFW):
							return runner::create{GlfwWindowBackend, WgpuPainter}(backend, app_name, options, app_creator, user, egui_ctx, started);
						$else
							return UNSUPPORTED_BACKEND~;
						$endif
					case SDL3:
						$if $feat(EGUI_SDL3):
							return runner::create{Sdl3WindowBackend, WgpuPainter}(backend, app_name, options, app_creator, user, egui_ctx, started);
						$else
							return UNSUPPORTED_BACKEND~;
						$endif
					case GFX:
						$if $feat(EGUI_GFX):
							return runner::create{GfxWindowBackend, WgpuPainter}(backend, app_name, options, app_creator, user, egui_ctx, started);
						$else
							return UNSUPPORTED_BACKEND~;
						$endif
				}
			$else
				return NO_RENDERER~;
			$endif
		case GLOW:
			$if $feat(EGUI_GLOW):
				switch (backend)
				{
					case NATIVE: return UNSUPPORTED_BACKEND~;
					case GLFW:
						$if $feat(EGUI_GLFW):
							return runner::create{GlfwWindowBackend, GlowPainter}(backend, app_name, options, app_creator, user, egui_ctx, started);
						$else
							return UNSUPPORTED_BACKEND~;
						$endif
					case SDL3:
						$if $feat(EGUI_SDL3):
							return runner::create{Sdl3WindowBackend, GlowPainter}(backend, app_name, options, app_creator, user, egui_ctx, started);
						$else
							return UNSUPPORTED_BACKEND~;
						$endif
					case GFX:
						$if $feat(EGUI_GFX):
							return runner::create{GfxWindowBackend, GlowPainter}(backend, app_name, options, app_creator, user, egui_ctx, started);
						$else
							return UNSUPPORTED_BACKEND~;
						$endif
				}
			$else
				return NO_RENDERER~;
			$endif
	}
}
