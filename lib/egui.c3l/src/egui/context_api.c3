<*
 The rest of the public Context API (egui/src/context.rs): running passes, repaint requests and multi-pass
 layout, pointer and keyboard state, drag state, layers and their transforms, highlighting, debug text.
*>
module egui;
import emath, ecolor, epaint, std::collections::list, std::collections::map, std::math @norecurse, std::io;

<*
 Information given to the backend about when it is time to repaint the ui. Rust: `egui::RequestRepaintInfo`.

 This is given in the callback set by `Context.set_request_repaint_callback`,
 and to the observer set by `Context.set_repaint_observer`.
*>
struct RequestRepaintInfo
{
	<* This is used to specify what viewport that should repaint. *>
	ViewportId viewport_id;
	<* Repaint after this duration (in seconds). If zero, repaint as soon as possible. *>
	double delay;
	<*
	 The number of fully completed passes, of the entire lifetime of the Context.

	 This can be compared to `Context.cumulative_pass_nr` to see if we still
	 need another repaint (ui pass / frame), or if one has already happened.
	*>
	ulong current_cumulative_pass_nr;
}

<* The integration's callback for repaint requests, with its captures behind `user`. Rust: `Fn(RequestRepaintInfo)`. *>
alias RequestRepaintFn = fn void(RequestRepaintInfo info, void* user);

<* The repaint callbacks of the Context (Rust: `ContextImpl.request_repaint_callback` and the repaint observer). *>
struct RepaintState
{
	RequestRepaintFn callback;
	void* callback_user;
	RequestRepaintFn observer;
	void* observer_user;
}

<* Per-viewport state related to repaint scheduling. Rust: `ViewportRepaintInfo` (and a few `ViewportState` fields). *>
struct ViewportRepaintInfo
{
	ulong cumulative_frame_nr; // completed `run` calls
	<*
	 What is the current repaint delay (seconds)?
	 `double::inf` means "only repaint on new input"; zero means "repaint as soon as possible".
	*>
	double repaint_delay;
	double prev_pass_paint_delay; // repaint delay requested by the previous pass
	<*
	 While positive, repaint again immediately (Rust: `outstanding`). Each immediate repaint request results in two
	 repaints, to give some things time to settle (frame-delayed responses). C3: starts at 0 (Rust: 1, which repaints
	 the first frame of a viewport twice); the first pass of a viewport is followed by another only if it asks for it.
	*>
	char outstanding;
	List{RepaintCause} causes; // why a repaint was requested this pass
	List{RepaintCause} prev_causes; // why a repaint was requested last pass
	usz num_completed_passes; // passes completed in the current `run` call
	bool in_run; // inside `Context.run` (which may run several passes)
	usz num_multipass_in_row; // how many frames in a row used more than one pass
}

<* Set up empty lists, allocated with `allocator`. *>
fn void ViewportRepaintInfo.init(&self, Allocator allocator = mem)
{
	*self = { .repaint_delay = double::inf, .prev_pass_paint_delay = double::inf };
	self.causes.init(allocator);
	self.prev_causes.init(allocator);
}

<* Free the lists. *>
fn void ViewportRepaintInfo.free(&self)
{
	self.causes.free();
	self.prev_causes.free();
}

<* Did the previous pass ask for an immediate repaint? Rust: `ViewportRepaintInfo::requested_immediate_repaint_prev_pass`. *>
fn bool ViewportRepaintInfo.requested_immediate_repaint_prev_pass(&self) => self.prev_pass_paint_delay == 0.0;

<* Constructors of `RepaintCause` (Rust: `RepaintCause::...`). *>
module egui::repaint_cause;
import emath, ecolor, epaint, std::collections::list, std::collections::map, std::math @norecurse, std::io, egui;

<* A cause at the calling location. Rust: `RepaintCause::new`. *>
fn RepaintCause new(String file = $$FILE, uint line = $$LINE) => { file, line, "" };
<* A cause with a reason, at the calling location. Rust: `RepaintCause::new_reason`. *>
fn RepaintCause new_reason(String reason, String file = $$FILE, uint line = $$LINE) => { file, line, reason };

module egui;
import emath, ecolor, epaint, std::collections::list, std::collections::map, std::math @norecurse, std::io;

// ---------------------------------------------------------------------------
// Running a pass

<*
 Run the ui code for one frame, in the root Ui (which covers the whole window, below the panels): begin_pass, the
 plugins, `run_ui`, end_pass, and more passes if `request_discard` asks for them. Rust: `Context::run_ui`.

 At most `Options.max_passes` calls will be issued to `run_ui`,
 and only on the rare occasion that `Context.request_discard` is called.
 Usually, `run_ui` will only be called once.

 You can organize your GUI using `Panel`. Use `Frame` to add a margin or background color.

 Instead of calling `run_ui`, you can alternatively use `Context.run_pass`,
 or `Context.begin_pass` and `Context.end_pass`.

 @param new_input : "the input of this frame"
 @param run_ui : "called with the root Ui, possibly more than once"
*>
fn FullOutput Context.run_ui(&self, RawInput* new_input, UiFn run_ui, void* user = null, Allocator allocator = tmem)
{
	UiFnCapture cap = { run_ui, user };
	return self.run_pass(new_input, fn (Context* ctx, void* cap) {
		UiFnCapture* c = cap;
		ctx.root_ui(c.f, c.user);
	}, &cap, allocator);
}

<* A UiFn and its user pointer, passed through a ContextFn. *>
struct UiFnCapture @private
{
	UiFn f;
	void* user;
}

<*
 Run the ui code for one frame, without being handed the root Ui (several passes if `request_discard` was called,
 at most `Options.max_passes`); the outputs of the passes are merged. Rust: `Context::run_pass` (this port's
 `Context.run`).

 This is the same as `Context.run_ui`, except the callback is given the Context
 rather than the root Ui.
 Use `Context.root_ui` to access the root Ui from anywhere during the pass,
 e.g. to add a `Panel` to it.

 This is useful for integrations where the ui code is split over several places
 that only share a `Context*`, and not a `Ui*`.

 Prefer `Context.run_ui` when you can.
*>
fn FullOutput Context.run_pass(&self, RawInput* new_input, ContextFn run_pass, void* user = null, Allocator allocator = tmem)
	=> self.run(new_input, run_pass, user, allocator);

<*
 The root Ui of the pass: it covers what is left of the window after the panels (Rust: the viewport rect), on the
 background layer. Calling it several times in a pass continues in the same Ui. Rust: `Context::root_ui`.

 It is the Ui given to the callback of `Context.run_ui`,
 and the one that eframe gives to your app each frame.

 This lets you add e.g. a `Panel` from code that only has access to a Context,
 such as when the ui code is split over several places that share a Context.
 Panels added this way share the root Ui, so they stack correctly.

 The root Ui is created on demand on the first call during a pass,
 so this also works when using `Context.begin_pass` and `Context.end_pass` directly.

 Do not call it from within the callback of `Context.run_ui` or another call to `root_ui` (Rust panics);
 use the `Ui*` you already have instead.
*>
fn void Context.root_ui(&self, UiFn add_contents, void* user = null)
{
	if (!self.has_root_ui)
	{
		// Rust: `viewport_id.root_ui_id()`, so that the widgets of different viewports get different ids.
		Id root_id = self.vp.ids.this == viewport_id::ROOT ? id::new("__root_ui") : id::new("__root_ui").with_int((ulong)self.vp.ids.this);
		self.root_ui_ = ui::new(self, layer_id::background(), root_id, self.available_rect, self.available_rect);
		self.has_root_ui = true;
	}
	add_contents(&self.root_ui_, user);
	self.used_by_panels = self.used_by_panels.union_(self.root_ui_.min_rect());
	self.pass_state_.has_root_ui_min_rect = true;
	self.pass_state_.root_ui_min_rect = self.root_ui_.min_rect();
	self.pass_state_.has_root_ui_available_rect = true;
	self.pass_state_.root_ui_available_rect = self.root_ui_.available_rect_before_wrap();
}

<*
 Run app logic without showing any ui: the platform output and window commands it
 produces are returned. Rust: `Context::run_logic`.

 Use this instead of `Context.run_ui` when nothing will be shown,
 e.g. because the window is minimized or occluded,
 but you still want to let the app tick its logic
 (so that it can e.g. ask to be shown again with `ViewportCommand` focus).

 No pass is run, so `logic` must not show any ui.
 This means everything egui knows about the ui is left untouched:
 no widget state is garbage-collected, no animation advances,
 and nothing loses focus.

 Any outstanding repaint request is consumed first, so that a new request from `logic` reaches the integration
 (the request-repaint callback) instead of being considered already served.

 Of `new_input`, only the viewport id, the viewport info (`ctx.input().viewport()`, e.g. `close_requested()`) and
 the window focus are used, so that `logic` can tell that the window is hidden. The ui input (events, time, ...) is
 not interpreted. The viewport info is put back after `logic`, since `new_input` may not outlive the call.

 `LogicOutput.viewport_commands` are the commands sent to that viewport (Rust: a map of all viewports' commands; the
 others stay queued for their next pass), allocated with `allocator`.

 @param new_input : "only `viewport_id`, `viewport` and `focused` are read"
 @param logic : "the app logic"
*>
fn LogicOutput Context.run_logic(&self, RawInput* new_input, ContextFn logic, void* user = null, Allocator allocator = tmem)
{
	// The logic runs for the viewport of `new_input` (outside a pass; inside one, for the current viewport).
	if (!self.in_pass) self.set_current_viewport(self.viewport_state_for(new_input.viewport_id));
	defer if (!self.in_pass) self.set_current_viewport(self.viewports[0]);
	// Rust: `begin_pass_repaint_logic`.
	self.begin_pass_repaint_logic(self.vp);
	self.input_.focused = new_input.focused;
	ViewportInfo saved_info = self.input_.raw.viewport;
	self.input_.raw.viewport = new_input.viewport;
	defer self.input_.raw.viewport = saved_info;
	PlatformOutput saved = self.output_;
	self.output_ = {};
	logic(self, user);
	LogicOutput out = { .platform_output = self.output_ };
	self.output_ = saved;
	out.viewport_commands = self.vp.take_commands(allocator);
	return out;
}

// ---------------------------------------------------------------------------
// Repaint

<*
 Call this if there is need to repaint the UI, i.e. if you are showing an animation. Rust: `Context::request_repaint`.

 If this is called at least once in a frame, then there will be another frame right after this.
 Call as many times as you wish, only one repaint will be issued.

 To request repaint with a delay, use `Context.request_repaint_after`.

 If called from outside the UI thread, the UI thread will wake up and run,
 provided the egui integration has set that up via `Context.set_request_repaint_callback`.

 This will repaint the current viewport.
*>
fn void Context.request_repaint(&self, String file = $$FILE, uint line = $$LINE) => self.request_repaint_after_secs(0.0f, file, line);

<*
 Request repaint after at most the specified duration elapses. Rust: `Context::request_repaint_after`.

 The backend can choose to repaint sooner, for instance if some other code called
 this method with a lower duration, or if new events arrived.

 The function can be called multiple times, but only the *smallest* duration will be considered.
 So, if the function is called two times with 1 second and 2 seconds, egui will repaint
 after 1 second.

 This is primarily useful for applications who would like to save battery by avoiding wasted
 redraws when the app is not in focus. But sometimes the GUI of the app might become stale
 and outdated if it is not updated for too long.

 Let's say, something like a stopwatch widget that displays the time in seconds. You would waste
 resources repainting multiple times within the same second (when you have no input),
 just calculate the difference of duration between current time and next second change,
 and call this function, to make sure that you are displaying the latest updated time, but
 not wasting resources on needless repaints within the same second.

 Quirk: the duration begins at the next frame. Let's say for example that it's a very inefficient app
 and takes 500 milliseconds per frame at 2 fps. The widget / user might want a repaint in
 next 500 milliseconds. Now, app takes 1000 ms per frame (1 fps) because the backend event
 timeout takes 500 milliseconds AFTER the vsync swap buffer.
 So, it's not that we are requesting repaint within X duration. We are rather timing out
 during app idle time where we are not receiving any new input events.

 This repaints the current viewport.

 @param seconds : "the longest acceptable delay"
*>
fn void Context.request_repaint_after(&self, double seconds, String file = $$FILE, uint line = $$LINE)
	=> self.request_repaint_after_secs((float)seconds, file, line);

<* Repaint in at most `seconds`. Rust: `Context::request_repaint_after_secs`. *>
fn void Context.request_repaint_after_secs(&self, float seconds, String file = $$FILE, uint line = $$LINE)
	=> self.request_repaint_after_for_at(math::max(0.0, (double)seconds), self.viewport_id(), file, line);

<* Rust `ContextImpl::request_repaint_after`: schedule a repaint of viewport `id` in at most `delay` seconds. *>
fn void Context.request_repaint_after_for_at(&self, double delay, ViewportId id, String file, uint line) @private
{
	ViewportState* s = self.viewport_state_for(id);
	if (s.repaint.causes.allocator) s.repaint.causes.push({ file, line, "" });
	// Each immediate request results in two repaints, just to give some things time to settle. This solves some
	// corner-cases of missing repaints on frame-delayed responses. For non-zero delays, we only repaint once
	// (otherwise a tooltip's delayed repaint would be served at once).
	if (delay == 0) s.repaint.outstanding = 1;
	RequestRepaintInfo info = { id, delay, self.pass_nr_of(s) };
	if (self.repaint.observer) self.repaint.observer(info, self.repaint.observer_user); // sees every request
	if (delay < s.repaint.repaint_delay)
	{
		s.repaint.repaint_delay = delay;
		if (self.repaint.callback) self.repaint.callback(info, self.repaint.callback_user);
	}
}

<*
 Request a repaint of the specified viewport. Rust: `Context::request_repaint_of`.

 Like `Context.request_repaint`: if this is called at least once in a frame, there will be another frame right
 after this. To request repaint with a delay, use `Context.request_repaint_after_for`.

 If called from outside the UI thread, the UI thread will wake up and run,
 provided the egui integration has set that up via `Context.set_request_repaint_callback`.

 This will repaint the specified viewport.

 @param id : "the viewport"
*>
fn void Context.request_repaint_of(&self, ViewportId id, String file = $$FILE, uint line = $$LINE)
	=> self.request_repaint_after_for_at(0.0, id, file, line);
<*
 Request a repaint of a viewport after at most the specified duration elapses.
 Rust: `Context::request_repaint_after_for`.

 See `Context.request_repaint_after` for the details.

 This repaints the specified viewport.

 @param seconds : "the longest acceptable delay"
 @param id : "the viewport"
*>
fn void Context.request_repaint_after_for(&self, double seconds, ViewportId id, String file = $$FILE, uint line = $$LINE)
	=> self.request_repaint_after_for_at(math::max(0.0, (double)(float)seconds), id, file, line);

<* Did the previous pass of the current viewport request an immediate repaint? Rust: `Context::requested_repaint_last_pass`. *>
fn bool Context.requested_repaint_last_pass(&self) => self.vp.repaint.requested_immediate_repaint_prev_pass();
<* Did the previous pass of a viewport request an immediate repaint? Rust: `Context::requested_repaint_last_pass_for`. *>
fn bool Context.requested_repaint_last_pass_for(&self, ViewportId* viewport_id)
{
	ViewportState* s = self.find_viewport(*viewport_id);
	return s && s.repaint.requested_immediate_repaint_prev_pass();
}
<* Has a repaint (immediate or delayed) been requested for the current viewport? Rust: `Context::has_requested_repaint`. *>
fn bool Context.has_requested_repaint(&self) => 0 < self.vp.repaint.outstanding || self.vp.repaint.repaint_delay < double::inf;
<* Has a repaint been requested for the given viewport? Rust: `Context::has_requested_repaint_for`. *>
fn bool Context.has_requested_repaint_for(&self, ViewportId* viewport_id)
{
	ViewportState* s = self.find_viewport(*viewport_id);
	return s && (0 < s.repaint.outstanding || s.repaint.repaint_delay < double::inf);
}

<* Why a repaint was requested last pass (frame allocated). Rust: `Context::repaint_causes`. *>
fn RepaintCause[] Context.repaint_causes(&self, Allocator allocator = tmem) => self.vp.repaint.prev_causes.to_array(allocator);

<*
 For integrations: `callback(info, user)` is called when an egui user calls `Context.request_repaint` or
 `Context.request_repaint_after`. Rust: `Context::set_request_repaint_callback`.

 This lets you wake up a sleeping UI thread.

 Note that only one callback can be set. Any new call overrides the previous callback.

 @param callback : "the callback"
 @param user : "passed to the callback"
*>
fn void Context.set_request_repaint_callback(&self, RequestRepaintFn callback, void* user = null)
{
	self.repaint.callback = callback;
	self.repaint.callback_user = user;
}

<*
 For integrations: `observer(info, user)` is called for every repaint request,
 i.e. every call to `Context.request_repaint`, `Context.request_repaint_after` and their variants,
 including the ones egui makes itself. Rust: `Context::set_repaint_observer`.

 The callback set with `Context.set_request_repaint_callback` is only called when a request
 makes the next repaint of a viewport come sooner. The observer also sees the requests
 that don't, e.g. a request for a later delay than one already scheduled.
 An integration can use this to see everything that was requested during a pass,
 for instance to make its own scheduling decisions, or to count repaint requests.

 The observer is called on the thread that made the request, and it must not call back into the Context.

 Note that only one observer can be set. Any new call overrides the previous observer.

 @param observer : "the observer"
 @param user : "passed to the observer"
*>
fn void Context.set_repaint_observer(&self, RequestRepaintFn observer, void* user = null)
{
	self.repaint.observer = observer;
	self.repaint.observer_user = user;
}

<*
 Request to discard the visual output of this pass,
 and to immediately do another one. Used by `Context.run`. Rust: `Context::request_discard`.

 This can be called to cover up visual glitches during a "sizing pass".
 For instance, when a `Grid` is first shown we don't yet know the
 width and heights of its columns and rows. egui will do a best guess,
 but it will likely be wrong. Next pass it can read the sizes from the previous
 pass, and from there on the widths will be stable.
 This means the first pass will look glitchy, and ideally should not be shown to the user.
 So `Grid` calls `request_discard` to cover up these glitches.

 There is a limit to how many passes egui will perform, set by `Options.max_passes` (default=2).
 Therefore, the request might be declined.

 You can check if the current pass will be discarded with `Context.will_discard`.

 You should be very conservative with when you call `request_discard`,
 as it will cause an extra ui pass, potentially leading to extra CPU use and frame judder.

 @param reason : "human-readable explanation of why the pass is discarded, shown in debug situations"
*>
fn void Context.request_discard(&self, String reason, String file = $$FILE, uint line = $$LINE)
{
	if (!self.output_.request_discard_reasons.allocator) self.output_.request_discard_reasons.init(self.frame_alloc);
	self.output_.request_discard_reasons.push({ file, line, reason });
}

<*
 Will the visual output of this pass be discarded? Rust: `Context::will_discard`.

 If true, you can early-out from expensive graphics operations.

 See `Context.request_discard` for more.
*>
fn bool Context.will_discard(&self)
	=> self.output_.requested_discard() && self.vp.repaint.num_completed_passes + 1 < self.memory_.options.max_passes;

<*
 The total number of completed frames (`run` calls). Rust: `Context::cumulative_frame_nr`.

 Starts at zero, and is incremented once at the end of each call to `Context.run_ui`.

 This is always smaller or equal to `Context.cumulative_pass_nr`.
*>
fn ulong Context.cumulative_frame_nr(&self) => self.vp.repaint.cumulative_frame_nr;
<*
 The total number of completed frames of a viewport. Rust: `Context::cumulative_frame_nr_for`.

 Starts at zero, and is incremented once at the end of each call to `Context.run_ui`.

 This is always smaller or equal to `Context.cumulative_pass_nr_for`.
*>
fn ulong Context.cumulative_frame_nr_for(&self, ViewportId id) => self.viewport_state_for(id).repaint.cumulative_frame_nr;
<*
 The total number of completed passes (`end_pass` calls; usually there is one pass per rendered frame).
 Rust: `Context::cumulative_pass_nr`.

 Starts at zero, and is incremented for each completed pass inside of `Context.run_ui` (usually once).

 If you instead want to know which pass index this is within the current frame,
 use `Context.current_pass_index`.
*>
fn ulong Context.cumulative_pass_nr(&self) => self.frame_nr;
<*
 The total number of completed passes of a viewport. Rust: `Context::cumulative_pass_nr_for`.

 Starts at zero, and is incremented for each completed pass inside of `Context.run_ui` (usually once).
*>
fn ulong Context.cumulative_pass_nr_for(&self, ViewportId id) => self.pass_nr_of(self.viewport_state_for(id));
<*
 The index of the current pass in the current frame, starting at zero. Rust: `Context::current_pass_index`.

 Usually this is zero, but if something called `Context.request_discard` to do multi-pass layout,
 then this will be incremented for each pass.

 This just reads the number of completed passes of the current frame.

 To know the total number of passes ever completed, use `Context.cumulative_pass_nr`.
*>
fn usz Context.current_pass_index(&self) => self.vp.repaint.num_completed_passes;

// ---------------------------------------------------------------------------
// Input, memory and state accessors

<* A closure over an IdTypeMap, with its captures behind `user` (Rust: `FnOnce(&mut IdTypeMap)`). *>
alias IdTypeMapFn = fn void(IdTypeMap* data, void* user);

<* Access the `IdTypeMap`, which stores superficial widget state (`memory().data`). Rust: `Context::data`. *>
fn IdTypeMap* Context.data(&self) => &self.memory_.data;
<* Read-write access to the `IdTypeMap`, which stores superficial widget state. Rust: `Context::data_mut`. *>
fn void Context.data_mut(&self, IdTypeMapFn writer, void* user = null) => writer(&self.memory_.data, user);
<*
 The input of a viewport (of its latest pass). Rust: `Context::input_for`.

 This will create a default `InputState` if there is no input state for that viewport (Rust does the same).
*>
fn InputState* Context.input_for(&self, ViewportId id) => self.input_of(self.viewport_state_for(id));
<*
 Change the input of a viewport. Rust: `Context::input_mut_for`.

 This will create a default `InputState` if there is no input state for that viewport.
*>
fn void Context.input_mut_for(&self, ViewportId id, InputFn writer, void* user = null) => writer(self.input_for(id), user);

<* Current time in seconds, relative to some unknown epoch. Rust: `Context::time`. *>
fn double Context.time(&self) => self.input_.time;

<*
 Returns the position and size of the egui area that is safe for content rendering, in points.
 Rust: `Context::content_rect`.

 This is `Context.viewport_rect` minus areas that might be partially covered by, for example,
 the OS status bar or display notches.

 If you want to render behind e.g. the dynamic island on iOS, use `Context.viewport_rect`.
*>
fn Rect Context.content_rect(&self) => self.input_.screen_rect;
<*
 Returns the position and size of the full area available to egui, in points. Rust: `Context::viewport_rect`.

 This includes areas that might be partially covered by, for example, the OS status bar or
 display notches. See `Context.content_rect` to get a rect that is safe for content.

 This rectangle includes e.g. the dynamic island on iOS.
 If you want to only render _below_ that (not behind), then you should use
 `Context.content_rect` instead.

 See also `RawInput.safe_area_insets`.
*>
fn Rect Context.viewport_rect(&self) => self.input_.screen_rect;
<* The whole window, in points (older name of `viewport_rect`). *>
fn Rect Context.screen_rect(&self) => self.input_.screen_rect;

<* How much space is used by panels, the root Ui and windows. Rust: `Context::globally_used_rect`. *>
fn Rect Context.globally_used_rect(&self)
{
	Rect used = self.used_by_panels;
	foreach (layer : self.memory_.areas.order)
	{
		if (layer.order != MIDDLE || self.memory_.areas.is_sublayer(layer) || !self.memory_.areas.is_visible(layer)) continue;
		used = used.union_(self.memory_.areas.get(layer.id).rect());
	}
	return used;
}

<*
 Is the pointer over egui (a window, a popup, a panel or the root Ui's contents), as opposed to the empty
 background? Rust: `Context::is_pointer_over_egui`.
*>
fn bool Context.is_pointer_over_egui(&self)
{
	Pos2? pos = self.input_.pointer.interact_pos();
	if (catch pos) return false;
	LayerId layer = self.layer_id_at(pos) ?? layer_id::background();
	if (layer.order == BACKGROUND) return self.used_by_panels.contains(pos);
	return true;
}

<*
 True if egui is currently interested in the pointer (mouse or touch), so the app should ignore it.
 Rust: `Context::egui_wants_pointer_input`.

 Could be the pointer is hovering over a `Window` or the user is dragging a widget.
 If `false`, the pointer is outside of any egui area and so
 you may be interested in what it is doing (e.g. controlling your game).
 Returns `false` if a drag started outside of egui and then moved over an egui area.
*>
fn bool Context.egui_wants_pointer_input(&self)
	=> self.egui_is_using_pointer() || (self.is_pointer_over_egui() && !self.input_.pointer.any_down());
<*
 Is egui currently using the pointer position (e.g. dragging a slider)? Rust: `Context::egui_is_using_pointer`.

 NOTE: this will return `false` if the pointer is just hovering over an egui area.
*>
fn bool Context.egui_is_using_pointer(&self) => self.memory_.interaction.is_using_pointer();
<* Does a widget have keyboard focus? Rust: `Context::egui_wants_keyboard_input`. *>
fn bool Context.egui_wants_keyboard_input(&self) => !self.memory_.focus_id.is_null();

<* Is a text edit focused? Rust: `Context::text_edit_focused`. *>
fn bool Context.text_edit_focused(&self)
{
	if (try id = self.memory_.focused()) return self.memory_.data.get(id, TextEditState) != null;
	return false;
}

<*
 Highlight this widget, to make it look like it is hovered, even if it isn't. Rust: `Context::highlight_widget`.

 The highlight shows in the next ui pass.

 See also `Response.highlight`.

 @param id : "the widget"
*>
fn void Context.highlight_widget(&self, Id id) => self.highlighted_next_pass.add(id);

<*
 Is a popup or (context) menu open? Rust: `Context::any_popup_open`.

 Returns false for tooltips (which are technically popups as well).
*>
fn bool Context.any_popup_open(&self) => self.memory_.any_popup_open();

<*
 Latest reported pointer position. Rust: `Context::pointer_latest_pos`.
 @return? NO_POINTER
*>
fn Pos2? Context.pointer_latest_pos(&self) => self.input_.pointer.latest_pos() ?? NO_POINTER~;
<*
 Where the pointer hovers (none while it is outside the window). Rust: `Context::pointer_hover_pos`.
 @return? NO_POINTER
*>
fn Pos2? Context.pointer_hover_pos(&self) => self.input_.pointer.hover_pos() ?? NO_POINTER~;
<*
 If you detect a click or drag and want to know where it happened, use this. Rust: `Context::pointer_interact_pos`.

 Latest position of the mouse, but ignoring any pointer-gone event
 if there were interactions this pass.
 When tapping a touch screen, this will be the location of the touch.

 @return? NO_POINTER
*>
fn Pos2? Context.pointer_interact_pos(&self) => self.input_.pointer.interact_pos() ?? NO_POINTER~;

<* Show debug info for any widget under the pointer. Rust: `Context::debug_on_hover`. *>
fn bool Context.debug_on_hover(&self) => self.debug_on_hover_;
<* Turn on/off debug info for widgets under the pointer. Rust: `Context::set_debug_on_hover`. *>
fn void Context.set_debug_on_hover(&self, bool debug_on_hover) => self.debug_on_hover_ = debug_on_hover;
<*
 Is the user holding down all modifier keys to inspect widgets on hover? Rust: `Context::is_inspecting_widgets`.

 See `DebugOptions.debug_on_hover_with_all_modifiers`. In this port it also requires debug-on-hover to be on.
*>
fn bool Context.is_inspecting_widgets(&self)
{
	Modifiers m = self.input_.modifiers;
	return self.debug_on_hover_ && m.alt && m.shift && (m.ctrl || m.command);
}

// ---------------------------------------------------------------------------
// Layers

<*
 The top-most layer at a position: windows and popups from last pass, else the background. Rust: `Context::layer_id_at`.
 @return? NOT_FOUND
*>
fn LayerId? Context.layer_id_at(&self, Pos2 pos) => self.memory_.layer_id_at(pos, self.style.interaction.resize_grab_radius_side);

<*
 Moves the given area to the top in its `Order`. Rust: `Context::move_to_top`.

 `Area`s and `Window`s also do this automatically when being clicked on or interacted with.
*>
fn void Context.move_to_top(&self, LayerId layer_id) => self.memory_.areas.move_to_top(layer_id);

<*
 Mark the `child` layer as a sublayer of `parent`; call it each pass. Rust: `Context::set_sublayer`.

 Sublayers are moved directly above the parent layer at the end of the frame. This is mainly
 intended for adding a new `Area` inside a `Window`.

 This currently only supports one level of nesting. If `parent` is a sublayer of another
 layer, the behavior is unspecified.

 @param parent : "the parent layer"
 @param child : "the layer to paint directly above it"
*>
fn void Context.set_sublayer(&self, LayerId parent, LayerId child) => self.memory_.areas.set_sublayer(parent, child);

<*
 The top-most `Order.MIDDLE` layer (window), ignoring sublayers. Rust: `Context::top_layer_id`.
 @return? NOT_FOUND
*>
fn LayerId? Context.top_layer_id(&self) => self.memory_.areas.top_layer_id(MIDDLE);

<*
 Does the given rectangle contain the mouse pointer? Rust: `Context::rect_contains_pointer`.

 Will return false if some other area is covering the given layer.

 The given rectangle is assumed to have been clipped by its parent clip rect.

 See also `Response.contains_pointer`.

 @param layer_id : "the layer the rect is on"
 @param rect : "in the layer's coordinates"
*>
fn bool Context.rect_contains_pointer(&self, LayerId layer_id, Rect rect)
{
	if (try t = self.layer_transform_to_global(layer_id)) rect = t.mul_rect(rect);
	if (!rect.is_positive()) return false;
	Pos2? pos = self.input_.pointer.interact_pos();
	if (catch pos) return false;
	if (!rect.contains(pos)) return false;
	LayerId? at = self.layer_id_at(pos);
	if (catch at) return false;
	return at.eq(layer_id);
}

<*
 Transform the graphics of the given layer (pan / zoom its contents): its shapes are transformed at the end of
 the pass, and the pointer is transformed into it for hit testing. Rust: `Context::set_transform_layer`.

 The direction of the given transform is "into the global coordinate system".

 This is a sticky setting, remembered from one frame to the next.

 Can be used to implement pan and zoom.

 For a temporary transform, use `Context.transform_layer_shapes` or
 `Ui.with_visual_transform`.

 @param layer_id : "the layer"
 @param transform : "from the layer to global coordinates; identity removes it"
*>
fn void Context.set_transform_layer(&self, LayerId layer_id, TSTransform transform)
{
	if (transform.scaling == 1.0f && transform.translation == (Vec2){ 0, 0 })
	{
		(void)self.memory_.to_global.remove(layer_id);
	}
	else
	{
		self.memory_.to_global.set(layer_id, transform);
	}
}

<*
 The transform from a layer to global coordinates. Rust: `Context::layer_transform_to_global`.
 @return? NOT_FOUND : "the layer is not transformed"
*>
fn TSTransform? Context.layer_transform_to_global(&self, LayerId layer_id) => self.memory_.to_global.get(layer_id);

<*
 Return how to transform the graphics of the global coordinate system into the local coordinate system of the
 given layer. Rust: `Context::layer_transform_from_global`.

 This returns the inverse of `Context.layer_transform_to_global`.

 @return? NOT_FOUND : "the layer is not transformed"
*>
fn TSTransform? Context.layer_transform_from_global(&self, LayerId layer_id)
{
	TSTransform t = self.memory_.to_global.get(layer_id)!;
	return t.inverse();
}

<*
 Transform all the graphics at the given layer. Rust: `Context::transform_layer_shapes`.

 Is used to implement drag-and-drop preview.

 This only applies to the existing graphics at the layer, not to new graphics added later.

 For a persistent transform, use `Context.set_transform_layer` instead.
*>
fn void Context.transform_layer_shapes(&self, LayerId layer_id, TSTransform transform)
{
	if (try list = self.graphics_.get_mut(layer_id)) list.transform(transform);
}

<*
 Transform all the graphics at the given layer, but only after they have been tessellated and
 snapped to the pixel grid. Rust: `Context::transform_layer_shapes_after_rounding`.

 Unlike `Context.transform_layer_shapes`, the snapping happens in the layer's own
 coordinates, so the rendering converges on the untransformed one.
 Use this for an animation that ends at the identity transform, such as a popup scaling
 into place: it doesn't end with a jump of up to a pixel.
 See `ClippedShape.transform_after_tessellation` for the trade-off.

 This only applies to the existing graphics at the layer, not to graphics added later, so
 call it once the layer is complete; `Plugin.on_end_pass` is a good place.

 Interaction is unaffected: the layer keeps its own input coordinates.
*>
fn void Context.transform_layer_shapes_after_rounding(&self, LayerId layer_id, TSTransform transform)
{
	if (try list = self.graphics_.get_mut(layer_id)) list.transform_after_rounding(transform);
}

// ---------------------------------------------------------------------------
// Drag state

<*
 The widget currently being dragged, if any. Rust: `Context::dragged_id`.

 For widgets that sense both clicks and drags, this will
 not be set until the mouse cursor has moved a certain distance.

 NOTE: if the widget was released this pass, there is none.
 Use `Context.drag_stopped_id` instead.

 @return? NOT_FOUND : "nothing is being dragged"
*>
fn Id? Context.dragged_id(&self)
{
	Id id = self.memory_.interaction.dragged_id;
	if (id.is_null()) return NOT_FOUND~;
	return id;
}

<*
 Is this specific widget being dragged? Rust: `Context::is_being_dragged`.

 A widget that senses both clicks and drags is only marked as "dragged"
 when the mouse has moved a bit.

 See also `Response.dragged`.
*>
fn bool Context.is_being_dragged(&self, Id id) => !id.is_null() && self.memory_.interaction.dragged_id == id;

<*
 This widget just started being dragged this pass. Rust: `Context::drag_started_id`.

 The same widget should also be found in `Context.dragged_id`.

 @return? NOT_FOUND
*>
fn Id? Context.drag_started_id(&self)
{
	InteractionState* ia = &self.memory_.interaction;
	if (ia.dragged_id.is_null() || ia.dragged_id == ia.prev_dragged_id) return NOT_FOUND~;
	return ia.dragged_id;
}

<*
 The widget whose drag stopped this pass. Rust: `Context::drag_stopped_id`.
 @return? NOT_FOUND
*>
fn Id? Context.drag_stopped_id(&self)
{
	InteractionState* ia = &self.memory_.interaction;
	if (ia.prev_dragged_id.is_null() || ia.prev_dragged_id == ia.dragged_id) return NOT_FOUND~;
	return ia.prev_dragged_id;
}

<* Make egui treat this widget as being dragged. Rust: `Context::set_dragged_id`. *>
fn void Context.set_dragged_id(&self, Id id)
{
	InteractionState* ia = &self.memory_.interaction;
	ia.dragged_id = id;
	ia.potential_drag_id = id;
	ia.drag_needs_no_click = true;
}

<* Stop any drag. Rust: `Context::stop_dragging`. *>
fn void Context.stop_dragging(&self)
{
	InteractionState* ia = &self.memory_.interaction;
	if (ia.potential_drag_id.is_null() && ia.dragged_id.is_null()) return;
	ia.potential_drag_id = ID_NULL;
	ia.dragged_id = ID_NULL;
}

<* Is something other than `not_this` being dragged? Rust: `Context::dragging_something_else`. *>
fn bool Context.dragging_something_else(&self, Id not_this)
{
	Id d = self.memory_.interaction.dragged_id;
	return !d.is_null() && d != not_this;
}

<*
 What the user is interacting with this pass. Rust: `egui::InteractionSnapshot`.

 Calculated based on:
 * Widget rects from the previous frame
 * Mouse/touch input
 * The current `InteractionState`.
*>
struct InteractionSnapshot
{
	<* The widget that got clicked this frame (ID_NULL: none). *>
	Id clicked;
	<*
	 This widget was long-pressed on a touch screen,
	 so trigger a secondary click on it (context menu).
	*>
	Id long_touched;
	<*
	 Drag started on this widget this frame.

	 This will also be found in `dragged` this frame.
	*>
	Id drag_started;
	<*
	 This widget is being dragged this frame.

	 Set the same frame a drag starts,
	 but unset the frame a drag ends.

	 NOTE: this may not have a corresponding `WidgetRect`,
	 if this for instance is a drag-and-drop widget which
	 isn't painted whilst being dragged.
	*>
	Id dragged;
	<*
	 This widget was let go this frame,
	 after having been dragged.

	 The widget will not be found in `dragged` this frame.
	*>
	Id drag_stopped;
	<*
	 All widgets that contain the pointer this frame,
	 regardless if the user is currently clicking or dragging (top-most last, frame allocated).

	 This is usually a larger set than `hovered`,
	 and can be used for e.g. drag-and-drop zones.
	*>
	Id[] contains_pointer;
	<*
	 A small set of widgets (usually 0-1) that the pointer is hovering over (frame allocated).

	 Show these widgets as highlighted, if they are interactive.

	 While dragging or clicking something, nothing else is hovered.

	 Use `contains_pointer` to find a drop-zone for drag-and-drop.
	*>
	Id[] hovered;
}

<* Show the snapshot as a grid of labels. Rust: `InteractionSnapshot::ui`. *>
fn void InteractionSnapshot.ui(&self, Ui* ui)
{
	Context* ctx = ui.ctx;
	ui.label(ctx.format("clicked: %s", id_or_dash(self.clicked)));
	ui.label(ctx.format("long_touched: %s", id_or_dash(self.long_touched)));
	ui.label(ctx.format("drag_started: %s", id_or_dash(self.drag_started)));
	ui.label(ctx.format("dragged: %s", id_or_dash(self.dragged)));
	ui.label(ctx.format("drag_stopped: %s", id_or_dash(self.drag_stopped)));
	ui.label(ctx.format("contains_pointer: %d widgets", self.contains_pointer.len));
	ui.label(ctx.format("hovered: %d widgets", self.hovered.len));
}

<* An id as short text, or "-". *>
fn String id_or_dash(Id id) @private => id.is_null() ? "-" : id.short_debug_format();

<* A closure reading an InteractionSnapshot (Rust: `FnOnce(&InteractionSnapshot)`). *>
alias InteractionSnapshotFn = fn void(InteractionSnapshot* snapshot, void* user);

<* The interaction state of this pass. Rust: `Context::interaction_snapshot`. *>
fn void Context.interaction_snapshot(&self, InteractionSnapshotFn reader, void* user = null)
{
	InteractionSnapshot s = self.snapshot_interaction();
	reader(&s, user);
}

<* Compute the interaction snapshot (frame allocated). *>
fn InteractionSnapshot Context.snapshot_interaction(&self)
{
	InteractionState* ia = &self.memory_.interaction;
	PointerState* p = &self.input_.pointer;
	InteractionSnapshot s = { .dragged = ia.dragged_id, .long_touched = ia.long_touched_id };
	s.drag_started = self.drag_started_id() ?? ID_NULL;
	s.drag_stopped = self.drag_stopped_id() ?? ID_NULL;
	if (p.primary_released() && p.clicked && !p.has_moved_too_much_for_a_click) s.clicked = ia.potential_click_id;
	if (!ia.long_touched_id.is_null()) s.clicked = ia.long_touched_id; // Rust: a long touch is also `clicked`
	s.contains_pointer = self.hits.contains_pointer;
	List{Id} hovered;
	hovered.init(self.frame_alloc);
	if (!ia.long_touched_id.is_null())
	{
		// While long-touching, only that widget is hovered.
		hovered.push(ia.long_touched_id);
		s.hovered = hovered.array_view();
		return s;
	}
	foreach (id : self.hits.hovered) hovered.push(id);
	s.hovered = hovered.array_view();
	return s;
}

// ---------------------------------------------------------------------------
// Debug text

<* An entry of `debug_text`. *>
struct DebugText
{
	String location; // "file:line" of the call
	String text; // the text
}

<*
 Print this text next to the pointer at the end of the pass. Rust: `Context::debug_text`.

 If you call this multiple times, the texts are stacked.

 This only works in safe/debug builds.

 This is just a convenience for calling `debug_text::print`.
*>
fn void Context.debug_text(&self, String text, String file = $$FILE, uint line = $$LINE)
	=> debug_text::print(self, text, file, line);

<*
 A plugin for easily showing debug-text on-screen: it paints the `debug_text` entries.
 Rust: `egui::debug_text::DebugTextPlugin`.

 This is a built-in plugin in egui, registered on first use.
*>
struct DebugTextPlugin (Plugin)
{
	List{DebugText} entries; // refilled every pass (texts in the frame allocator)
}

<* Rust: `Plugin::debug_name`. *>
fn String DebugTextPlugin.debug_name(&self) @dynamic => "DebugTextPlugin";

<* Paint the entries next to the pointer, then forget them. *>
fn void DebugTextPlugin.on_end_pass(&self, Ui* ui) @dynamic
{
	if (!self.entries.len()) return;
	Context* ctx = ui.ctx;
	Pos2 pos = (ctx.input_.pointer.latest_pos() ?? ctx.content_rect().center()) + (Vec2){ 0, 8 };
	Painter painter = ctx.debug_painter();
	sz bg = painter.add_placeholder();
	Rect bounding = rect::from_pos(pos);
	Color32 color = color32::GRAY;
	FontId font_id = font_id::proportional(10.0f);
	foreach (e : self.entries)
	{
		Galley* loc = ctx.layout_no_wrap(e.location, font_id, color);
		Rect loc_rect = emath::RIGHT_TOP.anchor_size(pos - (Vec2){ 4, 0 }, loc.size());
		painter.galley(loc_rect.min, loc, color);
		bounding = bounding.union_(loc_rect);
		Galley* g = ctx.layout(e.text, font_id, color, 500.0f);
		Rect text_rect = emath::LEFT_TOP.anchor_size(pos, g.size());
		painter.galley(text_rect.min, g, color);
		bounding = bounding.union_(text_rect);
		pos.y = bounding.max.y + 4.0f;
	}
	painter.set(bg, shape::rect_filled(bounding.expand(4.0f), corner_radius::same(2), color32::from_black_alpha(192)));
	self.entries.clear();
}

<* Free the list. *>
fn void DebugTextPlugin.free(&self) => self.entries.free();

<* `debug_text::print` (Rust: `egui::debug_text`). *>
module egui::debug_text;
import emath, ecolor, epaint, std::collections::list, std::collections::map, std::math @norecurse, std::io, egui;

<* Print this text next to the pointer at the end of the pass. Only in safe/debug builds. Rust: `egui::debug_text::print`. *>
fn void print(Context* ctx, String text, String file = $$FILE, uint line = $$LINE)
{
	if (!env::COMPILER_SAFE_MODE) return;
	DebugTextPlugin* p = ctx.plugin_or_default(DebugTextPlugin);
	if (!p.entries.allocator) p.entries.init(ctx.allocator);
	p.entries.push({ string::format(ctx.frame_alloc, "%s:%d", file, line), text.copy(ctx.frame_alloc) });
}

module egui;
import emath, ecolor, epaint, std::collections::list, std::collections::map, std::math @norecurse, std::io;

<* Format modifiers for humans, e.g. "Ctrl+Shift" (⌃⇧ on Mac when the font has the symbols). Rust: `Context::format_modifiers`. *>
fn String Context.format_modifiers(&self, Modifiers modifiers)
{
	bool is_mac = self.os_.is_mac();
	ModifierNames names = is_mac && self.can_show_modifier_symbols() ? modifier_names::SYMBOLS : modifier_names::NAMES;
	return names.format(modifiers, is_mac, self.frame_alloc);
}

<*
 Format the given shortcut in a human-readable way (e.g. `Ctrl+Shift+X`). Rust: `Context::format_shortcut`.

 Can be used to get the text for `Button.shortcut_text`.
*>
fn String Context.format_shortcut(&self, KeyboardShortcut shortcut)
{
	bool is_mac = self.os_.is_mac();
	ModifierNames names = is_mac && self.can_show_modifier_symbols() ? modifier_names::SYMBOLS : modifier_names::NAMES;
	return shortcut.format(&names, is_mac, self.frame_alloc);
}

<* Does the body font have the Mac modifier symbols? *>
fn bool Context.can_show_modifier_symbols(&self)
{
	if (!self.has_fonts) return false;
	FontId font_id = self.style.text_style_font(BODY);
	foreach (sym : (String[]){ "⌥", "⌃", "⇧", "⌘" })
	{
		if (!self.fonts_.has_glyphs(font_id, sym)) return false;
	}
	return true;
}

// ---------------------------------------------------------------------------
// Output commands

<*
 Send a command to the integration (copy text or an image, open a url). Its text or image is copied; a command
 sent between passes is kept until the next pass, whose output delivers it. Rust: `Context::send_cmd`.
*>
fn void Context.send_cmd(&self, OutputCommand cmd)
{
	if (!self.in_pass)
	{
		// Between passes there is no frame allocator to copy into: keep an owned copy for the next pass.
		if (!self.pending_commands.is_initialized()) self.pending_commands.init(self.allocator ?: mem, 0);
		self.pending_commands.push(cmd.copy(self.pending_commands.allocator));
		return;
	}
	if (!self.output_.commands.allocator) self.output_.commands.init(self.frame_alloc);
	cmd = cmd.copy(self.frame_alloc);
	switch (cmd.kind)
	{
		case COPY_TEXT: self.output_.copied_text = cmd.text; // the older field the backends of this port read
		case OPEN_URL: self.output_.open_url = cmd.open_url.url; // the older field the backends of this port read
		default: break;
	}
	self.output_.commands.push(cmd);
}

<*
 Copy the given text to the system clipboard at the end of the pass. Rust: `Context::copy_text`.

 Note that in web applications, the clipboard is only accessible in secure contexts (e.g.,
 HTTPS or localhost). If this method is used outside of a secure context, it will log an
 error and do nothing.
*>
fn void Context.copy_text(&self, String text) => self.send_cmd(output_command::copy_text(text));

<*
 Copy the given image to the system clipboard at the end of the pass (the pixels are copied).
 Rust: `Context::copy_image`.

 Note that in web applications, the clipboard is only accessible in secure contexts (e.g.,
 HTTPS or localhost). If this method is used outside of a secure context, it will log an
 error and do nothing.
*>
fn void Context.copy_image(&self, ColorImage image) => self.send_cmd(output_command::copy_image(image));

<* Open a url: a `String` (same tab) or an `OpenUrl`. Rust: `Context::open_url`. *>
macro void Context.open_url(&self, open_url)
{
	$if $Typeof(open_url)::typeid == OpenUrl::typeid:
		self.send_cmd(output_command::open_url(open_url));
	$else
		self.send_cmd(output_command::open_url(open_url::same_tab(open_url)));
	$endif
}

<* Set the mouse cursor for this pass. Rust: `Context::set_cursor_icon`. *>
fn void Context.set_cursor_icon(&self, CursorIcon icon) => self.output_.cursor_icon = icon;

<*
 Request that the integration display this RGBA bitmap as the OS cursor for the next frame, instead of the
 standard `cursor_icon` (its pixels must stay valid until the integration used them). Rust:
 `Context::set_cursor_image`.
 Backends that don't support custom cursors silently fall back to the icon.

 Pass `null` (Rust: `None`) to clear and revert to `cursor_icon` selection.

 @param image : "the cursor bitmap, or null"
*>
fn void Context.set_cursor_image(&self, CustomCursorImage* image)
{
	self.output_.has_cursor_image = image != null;
	if (image) self.output_.cursor_image = *image;
}

// ---------------------------------------------------------------------------
// Viewports
//
// Integrations that support several native windows register an immediate viewport renderer
// (`set_immediate_viewport_renderer`) and call `set_embed_viewports(false)`; then `show_viewport_deferred` and
// `show_viewport_immediate` create real viewports (see `FullOutput.viewport_outputs`). Otherwise (the default,
// as in Rust) the viewport's ui is shown in an egui Window inside the current viewport, and its callback is told
// `ViewportClass.EMBEDDED_WINDOW`.

<* A viewport's ui: `class` tells how it is shown (Rust: `FnMut(&mut Ui, ViewportClass)`). *>
alias ViewportUiFn = fn void(Ui* ui, ViewportClass class, void* user);

<*
 Return the `ViewportId` of the current viewport. Rust: `Context::viewport_id`.

 If this is the root viewport, this will return `viewport_id::ROOT`.

 Don't use this outside of `Context.run`, or after `Context.end_pass` (it is then the root).
*>
fn ViewportId Context.viewport_id(&self) => self.viewport_stack.len() ? self.viewport_stack[^1].ids.this : viewport_id::ROOT;
<*
 Return the `ViewportId` of the current viewport's parent. Rust: `Context::parent_viewport_id`.

 If this is the root viewport, this will return `viewport_id::ROOT`.

 Don't use this outside of `Context.run`, or after `Context.end_pass`.
*>
fn ViewportId Context.parent_viewport_id(&self)
{
	ViewportState* s = self.find_viewport(self.viewport_id());
	return s ? s.ids.parent : viewport_id::ROOT;
}

<*
 The window info of a viewport: that of its latest pass (`RawInput.viewport`). Rust: `Context::viewport_for`
 (which reads the `ViewportState`; see also `Context.viewport_state_for`).

 For the current viewport this is `input().viewport()`; for the others a copy kept by the Context (title and
 events owned by it, valid until that viewport's next pass).
 An unknown viewport gets a default state (as in Rust), which is dropped at the end of its parent's pass.
*>
fn ViewportInfo* Context.viewport_for(&self, ViewportId viewport_id)
{
	ViewportState* s = self.viewport_state_for(viewport_id);
	return s == self.vp ? self.input_.viewport() : &s.info;
}

<*
 If `true`, `Context.show_viewport_deferred` and `Context.show_viewport_immediate` will
 embed the new viewports inside the existing one, instead of spawning a new native window.
 Rust: `Context::embed_viewports`.

 `eframe` sets this to `false` on supported platforms, but the default value is `true`.
*>
fn bool Context.embed_viewports(&self) => self.embed_viewports_;
<*
 If `true`, `Context.show_viewport_deferred` and `Context.show_viewport_immediate` will
 embed the new viewports inside the existing one, instead of spawning a new native window.
 Rust: `Context::set_embed_viewports`.

 `eframe` sets this to `false` on supported platforms, but the default value is `true`.
*>
fn void Context.set_embed_viewports(&self, bool value) => self.embed_viewports_ = value;

<*
 For integrations: Set this to render a sync viewport. Rust: `Context::set_immediate_viewport_renderer`
 (which sets it for the current thread; here it is per Context).

 When an immediate viewport is created with `Context.show_viewport_immediate` it will be rendered by this
 function. Without one, immediate and deferred viewports are embedded (`ViewportClass.EMBEDDED_WINDOW`).

 When called, the integration needs to:
 * Check if there already is a window for this viewport id (`viewport.ids.this`), and if not open one
 * Set the window attributes (position, size, ...) based on `ImmediateViewport.builder`.
 * Call `Context.run_ui` with `raw.viewport_id = viewport.ids.this` and `ImmediateViewport.viewport_ui_cb` /
   `ImmediateViewport.user` (a pass nested in the parent's pass).
 * Handle the output from `Context.run_ui`, including rendering

 @param callback : "the renderer; null removes it"
 @param user : "passed to the callback"
*>
fn void Context.set_immediate_viewport_renderer(&self, ImmediateViewportRendererCallback callback, void* user = null)
{
	self.immediate_viewport_renderer = callback;
	self.immediate_viewport_renderer_user = user;
}

<*
 Send a command to a specific viewport. Rust: `Context::send_viewport_cmd_to`.

 This lets you affect another viewport, e.g. resizing its window.
 The command is queued on that viewport (its `ViewportOutput.commands` when the outermost pass ends), and that
 viewport is repainted (and the current viewport's parent too, if the command `requires_parent_repaint`).
*>
fn void Context.send_viewport_cmd_to(&self, ViewportId id, ViewportCommand command)
{
	self.request_repaint_of(id);
	if (command.requires_parent_repaint()) self.request_repaint_of(self.parent_viewport_id());
	self.viewport_state_for(id).push_command(command);
}

<* A viewport's ui callback and its user pointer, passed through a UiFn. *>
struct ViewportUiCapture @private
{
	ViewportUiFn f;
	void* user;
	bool called;
}

<* Show a viewport embedded as an egui Window (Rust: `show_embedded_viewport` / `Window::from_viewport`). *>
fn void Context.show_embedded_viewport(&self, ViewportId new_viewport_id, ViewportBuilder builder, ViewportUiFn viewport_ui_cb, void* user)
{
	ViewportUiCapture cap = { viewport_ui_cb, user, false };
	Window w = window::new(builder.has_title ? builder.title : "").id((Id)(ulong)new_viewport_id | 1).collapsible(false);
	if (builder.has_inner_size) w = w.default_size(builder.inner_size);
	if (builder.has_position) w = w.default_pos(builder.position);
	if (builder.has_resizable) w = w.resizable(builder.resizable);
	(void)w.show(self, fn (Ui* ui, void* cap) {
		ViewportUiCapture* c = cap;
		c.f(ui, EMBEDDED_WINDOW, c.user);
	}, &cap);
}

<*
 Show an immediate viewport, creating a new native window, if possible. Rust: `Context::show_viewport_immediate`.

 This is the easier type of viewport to use, but it is less performant
 as it requires both parent and child to repaint if any one of them needs repainting,
 which effectively produce double work for two viewports, and triple work for three viewports, etc.
 To avoid this, use `Context.show_viewport_deferred` instead.

 The given id must be unique for each viewport.

 You need to call this each pass when the child viewport should exist.

 You can check if the user wants to close the viewport by checking the
 `ViewportInfo.close_requested` flags found in `InputState.viewport`.

 The given ui function will be called immediately (return values travel through `user`).
 This may only be called on the main thread.
 This call will pause the current viewport and render the child viewport in its own window
 (the integration's immediate viewport renderer runs a pass of the child, nested in this one).
 This means that the child viewport will not be repainted when the parent viewport is repainted, and vice versa.

 If `Context.embed_viewports` is `true` (e.g. if the current egui
 backend does not support multiple viewports), or no immediate viewport renderer was registered,
 the given callback will be called immediately, embedding the new viewport in the current one,
 inside of a `Window`. You can know by checking for `ViewportClass.EMBEDDED_WINDOW`.

 See viewport.c3 for more information about viewports.

 @param new_viewport_id : "unique id of the viewport"
 @param builder : "title, size and position of the window"
 @param viewport_ui_cb : "the ui of the viewport"
 @param user : "passed to `viewport_ui_cb`"
*>
fn void Context.show_viewport_immediate(&self, ViewportId new_viewport_id, ViewportBuilder builder, ViewportUiFn viewport_ui_cb, void* user = null)
{
	if (self.embed_viewports() || !self.immediate_viewport_renderer)
	{
		// This egui backend does not support multiple viewports.
		self.show_embedded_viewport(new_viewport_id, builder, viewport_ui_cb, user);
		return;
	}
	ViewportId parent_viewport_id = self.viewport_id();
	ViewportState* viewport = self.viewport_state_for(new_viewport_id);
	viewport.ids = { new_viewport_id, parent_viewport_id };
	viewport.class = IMMEDIATE;
	viewport.set_builder(builder);
	viewport.used = true;
	viewport.viewport_ui_cb = null; // it is immediate
	viewport.viewport_ui_user = null;

	ViewportUiCapture cap = { viewport_ui_cb, user, false };
	ImmediateViewport immediate = {
		.ids = viewport.ids,
		.builder = builder,
		.viewport_ui_cb = fn (Ui* ui, void* cap) {
			ViewportUiCapture* c = cap;
			c.called = true;
			c.f(ui, IMMEDIATE, c.user);
		},
		.user = &cap,
	};
	self.immediate_viewport_renderer(self, &immediate, self.immediate_viewport_renderer_user);
	assert(cap.called, "egui backend is implemented incorrectly - the user callback was never called");
}

<*
 Show a deferred viewport, creating a new native window, if possible. Rust: `Context::show_viewport_deferred`.

 The given id must be unique for each viewport.

 You need to call this each pass when the child viewport should exist.

 You can check if the user wants to close the viewport by checking the
 `ViewportInfo.close_requested` flags found in `InputState.viewport`.

 The given callback will be called whenever the child viewport needs repainting,
 e.g. on an event or when `Context.request_repaint` is called.
 This means it may be called multiple times, for instance while the
 parent viewport (the caller) is sleeping but the child viewport is animating.
 `user` must stay valid as long as the viewport is shown.
 When this is called again with the same id the render function for that viewport will be updated.

 You can also use `Context.show_viewport_immediate`. The downside is that it will require
 the parent viewport (the caller) to repaint anytime the child is repainted, and vice versa.

 If `Context.embed_viewports` is `true` (e.g. if the current egui
 backend does not support multiple viewports), the given callback
 will be called immediately, embedding the new viewport in the current one,
 inside of a `Window`. You can know by checking for `ViewportClass.EMBEDDED_WINDOW`.

 See viewport.c3 for more information about viewports.

 @param new_viewport_id : "unique id of the viewport"
 @param builder : "title, size and position of the window"
 @param viewport_ui_cb : "the ui of the viewport"
 @param user : "passed to `viewport_ui_cb`"
*>
fn void Context.show_viewport_deferred(&self, ViewportId new_viewport_id, ViewportBuilder builder, ViewportUiFn viewport_ui_cb, void* user = null)
{
	if (self.embed_viewports())
	{
		self.show_embedded_viewport(new_viewport_id, builder, viewport_ui_cb, user);
		return;
	}
	ViewportState* viewport = self.viewport_state_for(new_viewport_id);
	viewport.ids = { new_viewport_id, self.viewport_id() };
	viewport.class = DEFERRED;
	viewport.set_builder(builder);
	viewport.used = true;
	viewport.viewport_ui_cb = viewport_ui_cb;
	viewport.viewport_ui_user = user;
}

<*
 Request a screenshot of the current viewport (the next frame). Rust: `Context::request_screenshot`.

 `callback(image, user)` is invoked once the integration has read the rendered pixels.
 This doesn't request a new frame when the data arrives. Call `Context.request_repaint` if needed.
*>
fn void Context.request_screenshot(&self, ScreenshotCallbackFn callback, void* user = null)
	=> self.send_viewport_cmd(viewport_command::screenshot(screenshot_callback::new(callback, user)));
