<*
 Resize: a region the user can resize by dragging its bottom-right corner (egui/src/containers/resize.rs).

   resize::new().default_size({ 200, 100 }).show(ui, fn (Ui* ui, void* d) { ui.label("Drag the corner!"); });
*>
module egui;
import emath, ecolor, epaint, std::math @norecurse;

<* Persistent state of a `Resize` container. Rust: `resize::State` (pub(crate)). *>
struct ResizeState
{
	<*
	 This is the size that the user has picked by dragging the resize handles (or the default); the outer size
	 of the contents. This may be smaller and/or larger than the actual size. For instance, the user may have
	 tried to shrink too much (not fitting the contents), or the user requested a large area, but the content
	 doesn't need that much space.
	*>
	Vec2 desired_size;
	<* Actual size of content last frame. *>
	Vec2 last_content_size;
	bool has_requested_size;  // is `requested_size` set
	<* Externally requested size (e.g. by Window) for the next frame. *>
	Vec2 requested_size;
	bool has_min_content_width;  // is `min_content_width` set
	<*
	 Minimum content width measured by a sizing pass at the start of the current / interactive resize. We clamp
	 `desired_size.x` against this for the rest of the drag so the user can't shrink the window past what the
	 content actually needs. Reset (`has_min_content_width`) whenever a drag is not in progress.
	*>
	float min_content_width;
}

<* A region that can be resized by dragging the bottom right corner. Rust: `egui::Resize`. *>
struct Resize
{
	bool has_id;  // is `id_` set
	Id id_;
	bool has_id_salt;  // is `id_salt_` set
	String id_salt_;
	<* Which axes the user can resize (false on both: resizing is not enabled). *>
	Vec2b resizable_;
	Vec2 min_size_;  // smallest size of the contents
	Vec2 max_size_;  // largest size of the contents
	Vec2 default_size_;  // initial size of the contents
	bool with_stroke_;  // paint a frame around the resizable area
}

<* Assign an explicit and globally unique id. Rust: `Resize::id`. *>
fn Resize Resize.id(self, Id id) { self.has_id = true; self.id_ = id; return self; }
<* A source for the unique `Id`, e.g. `.id_salt("second_resize_area")`. Rust: `Resize::id_salt`. *>
fn Resize Resize.id_salt(self, String salt) { self.has_id_salt = true; self.id_salt_ = salt; return self; }
<*
 Preferred / suggested width. Actual width will depend on contents. Rust: `Resize::default_width`.

 Examples: if the contents is text, this will decide where we break long lines; if the contents is a canvas,
 this decides the width of it; if the contents is some buttons, this is ignored and we will auto-size.
*>
fn Resize Resize.default_width(self, float width) { self.default_size_.x = width; return self; }
<*
 Preferred / suggested height. Actual height will depend on contents. Rust: `Resize::default_height`.

 Examples: if the contents is a `ScrollArea` then this decides the maximum size; if the contents is a canvas,
 this decides the height of it; if the contents is text and buttons, then the `default_height` is ignored and
 the height is picked automatically.
*>
fn Resize Resize.default_height(self, float height) { self.default_size_.y = height; return self; }
<* Preferred size of the resizable area. Rust: `Resize::default_size`. *>
fn Resize Resize.default_size(self, Vec2 size) { self.default_size_ = size; return self; }
<* Won't shrink to smaller than this. Rust: `Resize::min_size`. *>
fn Resize Resize.min_size(self, Vec2 size) { self.min_size_ = size; return self; }
<* Won't shrink to smaller than this. Rust: `Resize::min_width`. *>
fn Resize Resize.min_width(self, float w) { self.min_size_.x = w; return self; }
<* Won't shrink to smaller than this. Rust: `Resize::min_height`. *>
fn Resize Resize.min_height(self, float h) { self.min_size_.y = h; return self; }
<* Won't expand to larger than this. Rust: `Resize::max_size`. *>
fn Resize Resize.max_size(self, Vec2 size) { self.max_size_ = size; return self; }
<* Won't expand to larger than this. Rust: `Resize::max_width`. *>
fn Resize Resize.max_width(self, float w) { self.max_size_.x = w; return self; }
<* Won't expand to larger than this. Rust: `Resize::max_height`. *>
fn Resize Resize.max_height(self, float h) { self.max_size_.y = h; return self; }

<*
 Can you resize it with the mouse (by dragging its bottom-right corner)? `resizable` is a `bool` (both axes)
 or a `Vec2b` (per axis). Note that a window can still auto-resize. Default: true.
 Rust: `Resize::resizable(impl Into<Vec2b>)`.
*>
macro Resize Resize.resizable(self, resizable)
{
	$if $Typeof(resizable)::typeid == bool::typeid:
		self.resizable_ = vec2b::splat(resizable);
	$else
		self.resizable_ = (Vec2b)resizable;
	$endif
	return self;
}

<* Which axes the user can resize. Rust: `Resize::is_resizable`. *>
fn Vec2b Resize.is_resizable(&self) => self.resizable_;

<*
 Not manually resizable, just takes the size of its contents.
 Text will not wrap, but will instead make your window width expand. Rust: `Resize::auto_sized`.
*>
fn Resize Resize.auto_sized(self)
{
	self.min_size_ = vec2::ZERO;
	self.default_size_ = vec2::splat(float::inf);
	self.resizable_ = vec2b::FALSE;
	return self;
}

<* A fixed size: not resizable, ignoring the contents' size. Rust: `Resize::fixed_size`. *>
fn Resize Resize.fixed_size(self, Vec2 size)
{
	self.default_size_ = size;
	self.min_size_ = size;
	self.max_size_ = size;
	self.resizable_ = vec2b::FALSE;
	return self;
}

<* Paint a frame around the resizable area (default: true). Rust: `Resize::with_stroke`. *>
fn Resize Resize.with_stroke(self, bool with_stroke) { self.with_stroke_ = with_stroke; return self; }

<* A Resize whose contents are being added. Rust: `resize::Prepared` (private). *>
struct ResizePrepared @private
{
	Id id;
	bool has_corner;  // is `corner_id` set (the area is resizable)
	Id corner_id;
	ResizeState state;
	Ui content_ui;
	bool sizing_pass;
}

<* The id of the Resize state. *>
fn Id Resize.state_id(&self, Ui* ui) @private
{
	if (self.has_id) return self.id_;
	return ui.make_persistent_id(self.has_id_salt ? self.id_salt_ : "resize");
}

fn ResizePrepared Resize.begin(&self, Ui* ui) @private
{
	Context* ctx = ui.ctx;
	Pos2 position = ui.available_rect_before_wrap().min;
	Id id = self.state_id(ui);

	ResizeState? loaded = resize_state_load(ctx, id);
	ResizeState state;
	if (catch loaded)
	{
		ctx.request_repaint();  // counter frame delay
		Vec2 default_size = math::max(self.default_size_, self.min_size_);
		default_size = math::min(default_size, self.max_size_);
		default_size = math::min(default_size, ctx.content_rect().size() - ui.style.spacing.window_margin.sum());  // hack for windows
		state = { .desired_size = default_size.round_ui() };
	}
	else
	{
		state = loaded;
	}
	state.desired_size = math::min(math::max(state.desired_size, self.min_size_), self.max_size_).round_ui();

	bool has_user_size = state.has_requested_size;
	Vec2 user_requested_size = state.requested_size;
	state.has_requested_size = false;

	bool has_corner = self.resizable_.any_();
	Id corner_id = id.with("__resize_corner");
	if (has_corner)
	{
		if (try corner = ctx.read_response(corner_id))
		{
			// `get_response` does not fill in the interaction position: use the pointer while it is pressed on the corner.
			Pos2? pointer_pos = corner.interact_pointer_pos();
			if (catch pointer_pos)
			{
				if (corner.dragged() || corner.is_pointer_button_down_on()) pointer_pos = ctx.input().pointer.latest_pos();
			}
			if (try pointer_pos)
			{
				has_user_size = true;
				user_requested_size = pointer_pos - position + corner.rect.size() * 0.5f;
			}
		}
	}

	bool needs_sizing_pass = has_user_size && !state.has_min_content_width;
	if (has_user_size)
	{
		if (state.has_min_content_width) user_requested_size.x = math::max(user_requested_size.x, state.min_content_width);
		state.desired_size = user_requested_size;
	}
	else
	{
		state.desired_size = math::max(state.desired_size, state.last_content_size);
		state.has_min_content_width = false;
	}
	state.desired_size = math::min(math::max(state.desired_size, self.min_size_), self.max_size_);

	Rect inner_rect;
	if (needs_sizing_pass)
	{
		ctx.request_discard("Resize sizing pass");
		inner_rect = rect::from_min_size(position, { self.min_size_.x, state.desired_size.y });
	}
	else
	{
		inner_rect = rect::from_min_size(position, state.desired_size);
	}

	Rect content_clip_rect = inner_rect;
	content_clip_rect.max = math::max(content_clip_rect.max, inner_rect.min + state.last_content_size);
	content_clip_rect = content_clip_rect.intersect(ui.clip_rect());  // respect the parent region

	UiBuilder builder = ui_builder::new().ui_stack_info(ui_stack_info::new(RESIZE)).max_rect(inner_rect);
	if (needs_sizing_pass) builder = builder.sizing_pass();
	Ui content_ui = ui.new_child(builder);
	content_ui.set_clip_rect(content_clip_rect);
	return { id, has_corner, corner_id, state, content_ui, needs_sizing_pass };
}

<* Show the contents in the resizable region; returns `user`. Rust: `Resize::show`. *>
fn void* Resize.show(&self, Ui* ui, UiFn add_contents, void* user = null)
{
	ResizePrepared prepared = self.begin(ui);
	add_contents(&prepared.content_ui, user);
	self.end(ui, &prepared);
	return user;
}

fn void Resize.end(&self, Ui* ui, ResizePrepared* prepared) @private
{
	ResizeState* state = &prepared.state;
	Ui* content_ui = &prepared.content_ui;
	ui.close_menu_requested |= content_ui.close_menu_requested;
	if (prepared.sizing_pass)
	{
		state.has_min_content_width = true;
		state.min_content_width = content_ui.min_size().x;
	}
	else
	{
		state.last_content_size = content_ui.min_size();
	}

	Vec2 size = state.last_content_size;
	for (int d = 0; d < 2; d++)
	{
		if (self.with_stroke_ || self.resizable_[d])
		{
			state.desired_size[d] = math::max(state.desired_size[d], state.last_content_size[d]);
			size[d] = state.desired_size[d];
		}
		else
		{
			size[d] = state.last_content_size[d];
		}
	}
	Pos2 left_top = content_ui.min_rect().min;
	ui.advance_cursor_after_rect(rect::from_min_size(left_top, size));

	if (prepared.has_corner)
	{
		Vec2 corner_size = vec2::splat(ui.style.visuals.resize_corner_size);
		Rect corner_rect = rect::from_min_size(left_top + size - corner_size, corner_size);
		Response corner_response = ui.interact(corner_rect, prepared.corner_id, SENSE_DRAG);
		if (self.with_stroke_)
		{
			Rect rect = rect::from_min_size(left_top, state.desired_size).expand(2.0f);  // breathing room for content
			ui.painter.rect_stroke(rect, corner_radius::from_f32(3.0f), ui.style.visuals.widgets.noninteractive.bg_stroke, INSIDE);
		}
		paint_resize_corner(ui, &corner_response);
		if (corner_response.hovered() || corner_response.dragged()) ui.ctx.set_cursor_icon(RESIZE_NW_SE);
	}
	resize_state_store(*state, ui.ctx, prepared.id);
}

fn ResizeState? resize_state_load(Context* ctx, Id id) @private
{
	ResizeState* st = ctx.memory().data.get(id, ResizeState);
	if (!st) return NOT_FOUND~;
	return *st;
}

fn void resize_state_store(ResizeState state, Context* ctx, Id id) @private
{
	*ctx.memory().data.get_or_default(id, ResizeState) = state;
}

<* Paint the resize handle in the bottom right corner of `response`. Rust: `resize::paint_resize_corner`. *>
fn void paint_resize_corner(Ui* ui, Response* response)
{
	Stroke stroke = ui.style.interact(response).fg_stroke;
	paint_resize_corner_with_style(ui, &response.rect, stroke.color, emath::RIGHT_BOTTOM);
}

<* Paint diagonal resize lines into the `corner` of `rect`. Rust: `resize::paint_resize_corner_with_style`. *>
fn void paint_resize_corner_with_style(Ui* ui, Rect* rect, Color32 color, Align2 corner)
{
	Painter* painter = &ui.painter;
	Pos2 cp = corner.pos_in_rect(rect).round_to_pixels(painter.pixels_per_point());
	Stroke stroke = { .width = 1.0f, .color = color };  // width 1 prevents overlapping
	float sx = corner.x.to_sign();
	float sy = corner.y.to_sign();
	for (float w = 2.0f; w <= rect.width() && w <= rect.height(); w += 4.0f)
	{
		painter.line_segment({ cp.x - w * sx, cp.y }, { cp.x, cp.y - w * sy }, stroke);
	}
}

module egui::resize;
import egui, emath;

<* A resizable region: default size 320x128, min 16x16, framed. Rust: `Resize::default()`. *>
fn Resize default_() => { .resizable_ = vec2b::TRUE, .min_size_ = vec2::splat(16.0f), .max_size_ = vec2::splat(float::inf),
                          .default_size_ = { 320.0f, 128.0f }, .with_stroke_ = true };
<* Same as `default_`. *>
fn Resize new() => default_();
