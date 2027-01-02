<*
 eframe::custom_window_frame - draw your own window frame with egui, like Rust egui's
 `examples/custom_window_frame`. Open the window without native decorations and wrap your UI:

   eframe::NativeOptions options = eframe::DEFAULT_NATIVE_OPTIONS;
   options.decorations = false;   // no native title bar
   options.transparent = true;    // so the rounded corners show the desktop (if supported)

   fn void MyApp.update(&self, Context* ctx, eframe::Frame* frame) @dynamic
   {
       eframe::custom_window_frame(ctx, "My app", fn (Ui* ui, void* user) {
           ui.label("This is just the contents of the window.");
       }, self);
   }

 The title bar is 32 points high: the title is centered, double-clicking it maximizes or
 restores the window, dragging it moves the window (ViewportCommand START_DRAG), and the
 buttons on the right close, maximize/restore and minimize it. Dragging within
 RESIZE_MARGIN of the window edge resizes it (BEGIN_RESIZE; macOS resizes natively).

 On the web (eframe::WebRunner) there is no OS window: the frame is drawn inside the canvas,
 WEB_MARGIN points from its edges, so the rounded corners show the clear color around it
 (override App.clear_color, e.g. with `visuals.extreme_bg_color`). The title bar stays, but
 dragging and double-clicking it do nothing, the minimize and maximize buttons are hidden and
 there are no resize edges. A page can not be closed by its app, so the close button is hidden
 too, unless `web_close_button` is set: then it sends ViewportCommand CLOSE, which makes the
 WebRunner stop the app (App.on_exit runs and the canvas stops updating).
*>
module eframe;
import egui, emath, ecolor, epaint;

<* Height of the title bar drawn by `custom_window_frame`, in points. *>
const float TITLE_BAR_HEIGHT = 32.0f;
<* How close to the window edge (points) the pointer must be to resize an undecorated window. *>
const float RESIZE_MARGIN = 6.0f;
<* On the web: the space (points) between the canvas edge and the frame drawn by `custom_window_frame`. *>
const float WEB_MARGIN = 8.0f;

<*
 A window frame drawn by egui (see the module docs), as a builder. `custom_window_frame` is the
 plain version; the builder adds what Rust's example does not have: a collapse ▼ on the left of
 the title bar and extra title-bar buttons (e.g. `egui::global_theme_preference_switch`):

   custom_frame::new("🗄 Widget Gallery")
       .collapsible(true)
       .title_bar_buttons(fn (Ui* ui, void* user) { egui::global_theme_preference_switch(ui); })
       .show(ctx, &gallery_ui, app);
*>
struct CustomWindowFrame
{
	String title_;  // centered in the title bar
	bool web_close_button_;  // show the close button on the web too
	bool collapsible_;  // show the collapse ▼
	UiFn title_bar_buttons_;  // extra title-bar buttons (null: none)
	void* title_bar_buttons_user;
}

<* Persistent state of a collapsible custom frame (egui memory). *>
struct CustomFrameState @local
{
	bool collapsed;  // only the title bar is shown
	float expanded_height;  // window height (points) to restore when expanding
}

<* Show the close button on the web too; clicking it stops the WebRunner (see the module docs). *>
fn CustomWindowFrame CustomWindowFrame.web_close_button(self, bool show) { self.web_close_button_ = show; return self; }

<*
 Show a ▼ on the left of the title bar that collapses the window to its title bar
 (ViewportCommand INNER_SIZE; on the web only the contents are hidden) and expands it again.
 Not in Rust's custom_window_frame: it mirrors egui::Window's collapse button.
*>
fn CustomWindowFrame CustomWindowFrame.collapsible(self, bool c) { self.collapsible_ = c; return self; }

<*
 Extra buttons in the title bar, to the left of the window buttons (close / maximize /
 minimize). `add_buttons` gets a right-to-left Ui over the title bar, so the first widget it
 adds is the rightmost. Mirrors egui's `Window.title_bar_buttons`; not in Rust.
*>
fn CustomWindowFrame CustomWindowFrame.title_bar_buttons(self, UiFn add_buttons, void* user = null)
{
	self.title_bar_buttons_ = add_buttons;
	self.title_bar_buttons_user = user;
	return self;
}

struct CustomFrameData @local
{
	CustomWindowFrame* frame;
	UiFn add_contents;
	void* user;
	CustomFrameState* state;
}

<*
 Fill the window with a rounded panel holding the custom title bar, and run `add_contents`
 below it (unless collapsed). Rust: `custom_window_frame(ctx, title, add_contents)`.
*>
fn void CustomWindowFrame.show(&self, Context* ctx, UiFn add_contents, void* user = null)
{
	Visuals* visuals = &ctx.style.visuals;
	egui::Frame panel_frame = frame::new()
		.fill(visuals.window_fill)
		.corner_radius(corner_radius::same(10))
		.stroke(visuals.widgets.noninteractive.fg_stroke)
		.outer_margin(margin::from(env::WASM ? WEB_MARGIN : 1.0f)); // so the stroke is within the bounds

	CustomFrameState* state = ctx.memory().data.get_or_default(id::new("__custom_frame"), CustomFrameState);
	CustomFrameData data = { self, add_contents, user, state };
	panel::central().frame(panel_frame).show(ctx, fn (Ui* ui, void* user) {
		CustomFrameData* data = user;
		Rect app_rect = ui.max_rect();

		Rect title_bar_rect = app_rect;
		title_bar_rect.max.y = title_bar_rect.min.y + TITLE_BAR_HEIGHT;
		data.frame.title_bar(ui, title_bar_rect, data.state);
		if (data.frame.collapsible_ && data.state.collapsed) return;

		// Add the contents:
		Rect content_rect = app_rect;
		content_rect.min.y = title_bar_rect.max.y;
		content_rect = content_rect.shrink(4.0f);
		Ui content_ui = ui.new_child_at(content_rect, layout::top_down(MIN), "content");
		data.add_contents(&content_ui, data.user);
	}, &data);

	resize_edges(ctx);
}

<* Internal: the title bar, plus the collapse ▼ and the extra buttons of the builder. *>
fn void CustomWindowFrame.title_bar(&self, Ui* ui, Rect title_bar_rect, CustomFrameState* state)
{
	title_bar_ui(ui, title_bar_rect, self.title_, !env::WASM || self.web_close_button_, self.title_bar_buttons_, self.title_bar_buttons_user);
	if (!self.collapsible_) return;

	// ▼ / ▶ on the left, like egui::Window's collapse button.
	Context* ctx = ui.ctx;
	float icon = ui.style.spacing.icon_width;
	Rect r = rect::from_center_size({ title_bar_rect.min.x + 8.0f + icon * 0.5f, title_bar_rect.center().y }, vec2::splat(icon));
	Response resp = ui.interact(r, id::new("__custom_frame_collapse"), egui::SENSE_CLICK);
	resp = resp.on_hover_text(state.collapsed ? "Expand" : "Collapse");
	float openness = ctx.animate_bool(id::new("__custom_frame_collapse_anim"), !state.collapsed);
	egui::paint_collapse_icon(&ui.painter, r, openness, ui.style.interact(&resp).fg_stroke.color);
	if (!resp.clicked()) return;

	state.collapsed = !state.collapsed;
	$if !env::WASM:
		// Shrink the window to its title bar, or give it back its height.
		Vec2 size = ctx.input().screen_rect.size();
		if (state.collapsed)
		{
			state.expanded_height = size.y;
			size.y = TITLE_BAR_HEIGHT + 2.0f;
		}
		else
		{
			size.y = state.expanded_height > TITLE_BAR_HEIGHT ? state.expanded_height : size.y;
		}
		ctx.send_viewport_cmd({ .kind = INNER_SIZE, .size = size });
	$endif
	ctx.request_repaint();
}

<*
 Fill the window with a rounded panel holding a custom title bar, and run `add_contents`
 below it. Rust: `custom_window_frame(ctx, title, add_contents)`.
 `web_close_button` only matters on the web: show the close button there too (see the module docs).
 For a collapse ▼ or extra title-bar buttons use the builder, `custom_frame::new(title)`.
*>
fn void custom_window_frame(Context* ctx, String title, UiFn add_contents, void* user = null, bool web_close_button = false)
{
	custom_frame::new(title).web_close_button(web_close_button).show(ctx, add_contents, user);
}

<*
 The title bar: centered title, a line below it, drag to move, double-click to maximize,
 and the close / maximize / minimize buttons on the right. Rust: `title_bar_ui`.
 On the web only the title, the line and (if `close_button`) the close button are shown.
 `extra_buttons` (optional) adds widgets left of those buttons, right to left, in the same Ui.
*>
fn void title_bar_ui(Ui* ui, Rect title_bar_rect, String title, bool close_button = true, UiFn extra_buttons = null, void* extra_user = null)
{
	Painter painter = ui.painter;
	Response title_bar_response = ui.interact(title_bar_rect, id::new("title_bar"), egui::SENSE_CLICK_AND_DRAG);

	// Paint the title:
	painter.text(title_bar_rect.center(), emath::CENTER_CENTER, title, font_id::proportional(20.0f), ui.text_color());

	// Paint the line under the title:
	painter.line_segment(title_bar_rect.left_bottom() + (Vec2){ 1.0f, 0.0f }, title_bar_rect.right_bottom() + (Vec2){ -1.0f, 0.0f },
	                     ui.visuals().widgets.noninteractive.bg_stroke);

	// Interact with the title bar (drag to move window):
	$if env::WASM:
		// A web page can not be moved, maximized or minimized by its app.
		Ui buttons = ui.new_child_at(title_bar_rect, layout::right_to_left(CENTER), "title_bar_buttons");
		buttons.style.spacing.item_spacing.x = 0.0f;
		buttons.style.visuals.button_frame = false;
		buttons.add_space(8.0f);
		if (close_button) close_button_ui(&buttons);
	$else
		if (title_bar_response.double_clicked())
		{
			bool is_maximized = ui.ctx.input().viewport().maximized;
			ui.ctx.send_viewport_cmd(viewport_command::maximized(!is_maximized));
		}
		if (title_bar_response.drag_started())
		{
			ui.ctx.send_viewport_cmd({ .kind = START_DRAG });
		}

		Ui buttons = ui.new_child_at(title_bar_rect, layout::right_to_left(CENTER), "title_bar_buttons");
		buttons.style.spacing.item_spacing.x = 0.0f;
		buttons.style.visuals.button_frame = false;
		buttons.add_space(8.0f);
		if (close_button)
		{
			close_maximize_minimize(&buttons);
		}
		else
		{
			maximize_minimize(&buttons);
		}
	$endif
	if (extra_buttons)
	{
		buttons.add_space(4.0f);
		buttons.style.spacing.item_spacing.x = ui.style.spacing.item_spacing.x;
		buttons.style.visuals.button_frame = ui.style.visuals.button_frame;
		buttons.style.override_text_style = HEADING;   // icons as large as the window buttons
		buttons.style.has_override_text_style = true;
		extra_buttons(&buttons, extra_user);
	}
}

<* Size of the title bar button glyphs, in points. *>
const float BUTTON_HEIGHT @local = 12.0f;

<* Show some close / maximize / minimize buttons for the native window. Rust: `close_maximize_minimize`. *>
fn void close_maximize_minimize(Ui* ui)
{
	close_button_ui(ui);
	maximize_minimize(ui);
}

<* The close button (❌): sends ViewportCommand CLOSE when clicked. *>
fn void close_button_ui(Ui* ui)
{
	Response close_response = ui.add(&&button::from_rich(rich_text::new("❌").size(BUTTON_HEIGHT)))
		.on_hover_text("Close the window");
	if (close_response.clicked()) ui.ctx.send_viewport_cmd({ .kind = CLOSE });
}

<* The maximize/restore (🗗) and minimize (🗕) buttons of `close_maximize_minimize`. *>
fn void maximize_minimize(Ui* ui)
{
	bool is_maximized = ui.ctx.input().viewport().maximized;
	if (is_maximized)
	{
		Response maximized_response = ui.add(&&button::from_rich(rich_text::new("🗗").size(BUTTON_HEIGHT)))
			.on_hover_text("Restore window");
		if (maximized_response.clicked()) ui.ctx.send_viewport_cmd(viewport_command::maximized(false));
	}
	else
	{
		Response maximized_response = ui.add(&&button::from_rich(rich_text::new("🗗").size(BUTTON_HEIGHT)))
			.on_hover_text("Maximize window");
		if (maximized_response.clicked()) ui.ctx.send_viewport_cmd(viewport_command::maximized(true));
	}

	Response minimized_response = ui.add(&&button::from_rich(rich_text::new("🗕").size(BUTTON_HEIGHT)))
		.on_hover_text("Minimize the window");
	if (minimized_response.clicked()) ui.ctx.send_viewport_cmd(viewport_command::minimized(true));
}

<*
 Let the user resize an undecorated window from its edges: shows a resize cursor within
 RESIZE_MARGIN points of the edge and sends BEGIN_RESIZE when the primary button goes down
 there. Does nothing for decorated or maximized windows, on macOS (native edge resizing) or on the web.
 Called by `custom_window_frame`; call it yourself (after your UI) if you draw your own frame.
*>
fn void resize_edges(Context* ctx)
{
	$if env::DARWIN || env::WASM:
		return;
	$else
		InputState* input = ctx.input();
		ViewportInfo* viewport = input.viewport();
		if (viewport.decorated || viewport.maximized || viewport.minimized) return;
		if (ctx.is_using_pointer()) return;
		Pos2? pos = input.pointer.latest_pos();
		if (catch pos) return;
		Rect r = input.screen_rect;
		bool west = pos.x < r.min.x + RESIZE_MARGIN;
		bool east = pos.x > r.max.x - RESIZE_MARGIN;
		bool north = pos.y < r.min.y + RESIZE_MARGIN;
		bool south = pos.y > r.max.y - RESIZE_MARGIN;
		ResizeDirection dir;
		CursorIcon cursor;
		switch
		{
			case north && west: dir = NORTH_WEST; cursor = RESIZE_NW_SE;
			case south && east: dir = SOUTH_EAST; cursor = RESIZE_NW_SE;
			case north && east: dir = NORTH_EAST; cursor = RESIZE_NE_SW;
			case south && west: dir = SOUTH_WEST; cursor = RESIZE_NE_SW;
			case north: dir = NORTH; cursor = RESIZE_VERTICAL;
			case south: dir = SOUTH; cursor = RESIZE_VERTICAL;
			case west: dir = WEST; cursor = RESIZE_HORIZONTAL;
			case east: dir = EAST; cursor = RESIZE_HORIZONTAL;
			default: return;
		}
		ctx.set_cursor_icon(cursor);
		if (input.pointer.primary_pressed()) ctx.send_viewport_cmd(viewport_command::begin_resize(dir));
	$endif
}

module eframe::custom_frame;
import eframe;

<* A custom window frame with this title. See `CustomWindowFrame`. *>
fn CustomWindowFrame new(String title) => { .title_ = title };
