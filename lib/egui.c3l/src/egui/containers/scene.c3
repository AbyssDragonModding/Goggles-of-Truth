<*
 Scene: a pan-and-zoom canvas (egui/src/containers/scene.rs).

   Rect scene_rect = rect::NOTHING;   // kept between frames: the visible part of the scene
   scene::new().zoom_range({ 0.1f, 2.0f }).show(ui, &scene_rect, fn (Ui* ui, void* d) {
       ui.label("Drag to pan, ctrl+scroll (or pinch) to zoom");
   });
*>
module egui;
import emath, ecolor, epaint, std::math @norecurse;

<* Which pointer buttons pan a `Scene` when dragged (bit flags). Rust: `egui::containers::scene::DragPanButtons`. *>
typedef DragPanButtons @constinit = char;

<* Is `button` among the flags? Rust: `DragPanButtons::contains`. *>
fn bool DragPanButtons.contains(self, DragPanButtons button) => ((char)self & (char)button) == (char)button;

<*
 Creates a transformation that fits a given scene rectangle into the available screen size (centered, uniform
 scale within `zoom_range`). The resulting visual scene bounds can be larger, due to letterboxing.
 Returns the transformation from `scene` to `global` coordinates.
*>
fn TSTransform scene_fit_to_rect_in_scene(Rect rect_in_global, Rect rect_in_scene, Rangef zoom_range) @private
{
	float scale = (rect_in_global.size() / rect_in_scene.size()).min_elem();
	scale = zoom_range.clamp(scale);
	if (!math::is_finite(scale) || scale <= 0.0f) scale = zoom_range.clamp(1.0f);
	Vec2 center_in_global = rect_in_global.center();
	Vec2 center_scene = rect_in_scene.center();
	return ts_transform::from_translation(center_in_global - center_scene * scale) * ts_transform::from_scaling(scale);
}

<*
 A container that allows you to zoom and pan: a 2D canvas the user can pan (drag) and zoom (ctrl+scroll /
 pinch) around in. The contents are laid out in scene coordinates on their own layer, which is transformed to
 the screen. Rust: `egui::Scene`.

 This is similar to `ScrollArea` but it supports zooming, has no scroll bars and has no limits on the scrolling.
*>
struct Scene
{
	Rangef zoom_range_;  // allowed zoom (scale) factors
	Sense sense_;  // what the canvas senses (default: click and drag)
	Vec2 max_inner_size_;  // the max size of the scene's Ui, in scene coordinates
	DragPanButtons drag_pan_buttons_;  // which buttons pan when dragged
	bool scroll_zooms_;  // scrolling zooms instead of panning
}

<*
 Specify what type of input the scene should respond to (what its background senses).
 The default is `SENSE_CLICK_AND_DRAG`. Set this to `SENSE_HOVER` to disable panning via clicking and dragging.
 Rust: `Scene::sense`.
*>
fn Scene Scene.sense(self, Sense sense) { self.sense_ = sense; return self; }
<*
 Set the allowed zoom range. Rust: `Scene::zoom_range`.

 The default zoom range is about `0.0` to `1.0`, which means you can make things arbitrarily small, but you
 cannot zoom in past a `1:1` ratio. If you want to allow zooming in, you can set the upper bound to
 `float::inf`. Note that text rendering becomes blurry when you zoom in.
*>
fn Scene Scene.zoom_range(self, Rangef zoom_range) { self.zoom_range_ = zoom_range; return self; }
<* Set the maximum size of the inner `Ui` that will be created, in scene coordinates (default 1000×1000). Rust: `Scene::max_inner_size`. *>
fn Scene Scene.max_inner_size(self, Vec2 max_inner_size) { self.max_inner_size_ = max_inner_size; return self; }
<* Specify which pointer buttons can be used to pan by clicking and dragging. By default, this is all of them. Rust: `Scene::drag_pan_buttons`. *>
fn Scene Scene.drag_pan_buttons(self, DragPanButtons flags) { self.drag_pan_buttons_ = flags; return self; }
<*
 Specify whether scrolling the mousewheel without a modifier pans or zooms the Scene. Touch input is not
 affected by this setting. By default, this is `false`. Rust: `Scene::scroll_zooms`.
*>
fn Scene Scene.scroll_zooms(self, bool scroll_zooms) { self.scroll_zooms_ = scroll_zooms; return self; }

<*
 Show the scene in all the available space of `parent_ui`. `*scene_rect` contains the view bounds of the
 inner `Ui` (the part of the scene that is visible); it is mutated by any panning/zooming done by the user.
 If it is somehow invalid (e.g. `rect::NOTHING` or a zero rect), it will be reset to the inner rect of the
 inner ui. You need to store it in your state between frames. `inner` of the result is `user`; the response is that of the background. Rust: `Scene::show`.
*>
fn InnerResponse Scene.show(&self, Ui* parent_ui, Rect* scene_rect, UiFn add_contents, void* user = null)
{
	Rect outer_rect;
	parent_ui.allocate_exact_size(parent_ui.available_size_before_wrap(), SENSE_HOVER, &outer_rect);
	TSTransform to_global = scene_fit_to_rect_in_scene(outer_rect, *scene_rect, self.zoom_range_);
	bool scene_rect_was_good = to_global.is_valid() && scene_rect.is_finite() && scene_rect.size() != vec2::ZERO;
	Rect inner_rect;
	InnerResponse ret = self.show_global_transform(parent_ui, outer_rect, &to_global, add_contents, user, &inner_rect);
	if (ret.response.changed()) *scene_rect = to_global.inverse() * outer_rect;
	if (!scene_rect_was_good)
	{
		TSTransform fit = scene_fit_to_rect_in_scene(outer_rect, inner_rect, self.zoom_range_);
		*scene_rect = fit.inverse() * outer_rect;
	}
	return ret;
}

fn InnerResponse Scene.show_global_transform(&self, Ui* parent_ui, Rect outer_rect, TSTransform* to_global,
                                             UiFn add_contents, void* user, Rect* inner_rect_out) @private
{
	Context* ctx = parent_ui.ctx;
	LayerId scene_layer_id = { parent_ui.layer_id().order, parent_ui.id.with("scene_area") };
	ctx.set_sublayer(parent_ui.layer_id(), scene_layer_id);
	Ui local_ui = parent_ui.new_child_at(rect::from_min_size({ 0, 0 }, self.max_inner_size_), parent_ui.placer.layout, "scene");
	local_ui.id = parent_ui.id.with("scene_area");
	local_ui.next_auto_id_salt = (ulong)local_ui.id.with("auto");
	local_ui.painter.layer_id = scene_layer_id;
	local_ui.set_clip_rect(to_global.inverse() * outer_rect.intersect(parent_ui.clip_rect()));
	// Rust: the response of the scene's `Ui` (built with `self.sense`), which covers the whole visible scene
	// (`force_set_min_rect`), so we catch clicks/drags/pans anywhere on the background. It is on the scene layer,
	// in scene coordinates, registered before the contents so that they are on top of it.
	Response pan_response = local_ui.interact(to_global.inverse() * outer_rect, local_ui.id.with("__pan"), self.sense_);
	// Update the `to_global` transform based on user interaction:
	self.register_pan_and_zoom(&local_ui, &pan_response, to_global);
	local_ui.set_clip_rect(to_global.inverse() * outer_rect.intersect(parent_ui.clip_rect()));
	ctx.set_transform_layer(scene_layer_id, *to_global);
	add_contents(&local_ui, user);
	parent_ui.close_menu_requested |= local_ui.close_menu_requested;
	*inner_rect_out = local_ui.min_rect();
	return { user, pan_response };
}

<*
 Helper function to handle pan and zoom interactions on a response.
 Pan and zoom `*to_global` from the user's input on `resp` (the scene background): dragging with one of the
 `drag_pan_buttons` pans, ctrl+scroll / pinch zooms around the pointer, plain scrolling pans (or zooms with
 `scroll_zooms`). Marks `resp` changed when it moved. Rust: `Scene::register_pan_and_zoom`.
*>
fn void Scene.register_pan_and_zoom(&self, Ui* ui, Response* resp, TSTransform* to_global)
{
	InputState* input = ui.ctx.input();
	bool dragged = false;
	if (resp.dragged())
	{
		PointerButton[5] buttons = { PRIMARY, SECONDARY, MIDDLE, EXTRA1, EXTRA2 };
		foreach (i, button : buttons)
		{
			if (self.drag_pan_buttons_.contains((DragPanButtons)(char)(1 << i)) && input.pointer.button_down(button))
			{
				dragged = true;
			}
		}
	}
	if (dragged)
	{
		// `drag_delta` is in the coordinates of the scene layer.
		to_global.translation += to_global.scaling * resp.drag_delta();
		resp.mark_changed();
	}
	Pos2? mouse_pos = input.pointer.latest_pos();
	if (try mouse_pos && resp.contains_pointer())
	{
		Pos2 pointer_in_scene = to_global.inverse() * mouse_pos;
		float zoom_delta = input.zoom_delta();
		Vec2 pan_delta = vec2::ZERO;
		if (self.scroll_zooms_)
		{
			zoom_delta += (input.smooth_scroll_delta.x + input.smooth_scroll_delta.y) * input.options.scroll_zoom_speed;
		}
		else
		{
			pan_delta = input.smooth_scroll_delta;
		}
		if (zoom_delta == 1.0f && pan_delta == vec2::ZERO) return;
		if (zoom_delta != 1.0f)
		{
			zoom_delta = math::clamp(zoom_delta, self.zoom_range_.min / to_global.scaling, self.zoom_range_.max / to_global.scaling);
			*to_global = *to_global * ts_transform::from_translation(pointer_in_scene) * ts_transform::from_scaling(zoom_delta)
			             * ts_transform::from_translation(-pointer_in_scene);
			to_global.scaling = self.zoom_range_.clamp(to_global.scaling);
		}
		*to_global = ts_transform::from_translation(pan_delta) * *to_global;
		resp.mark_changed();
	}
}

<* Constructors of `Scene`. *>
module egui::scene;
import egui, emath, std::math;

<* A scene with the default settings: zoom range 0..1, click-and-drag sense, all pan buttons. Rust: `Scene::new`. *>
fn Scene new() => { .zoom_range_ = { math::FLOAT_EPSILON, 1.0f }, .sense_ = egui::SENSE_CLICK_AND_DRAG, .max_inner_size_ = { 1000, 1000 },
                    .drag_pan_buttons_ = drag_pan_buttons::ALL };

<* Flags of `DragPanButtons`. *>
module egui::drag_pan_buttons;
import egui;

<* The primary (left) button. *>
const DragPanButtons PRIMARY = (DragPanButtons)1;
<* The secondary (right) button. *>
const DragPanButtons SECONDARY = (DragPanButtons)2;
<* The middle button. *>
const DragPanButtons MIDDLE = (DragPanButtons)4;
<* The first extra button. *>
const DragPanButtons EXTRA_1 = (DragPanButtons)8;
<* The second extra button. *>
const DragPanButtons EXTRA_2 = (DragPanButtons)16;
<* All buttons. Rust: `DragPanButtons::all`. *>
const DragPanButtons ALL = (DragPanButtons)31;
<* No button. Rust: `DragPanButtons::empty`. *>
const DragPanButtons EMPTY = (DragPanButtons)0;
