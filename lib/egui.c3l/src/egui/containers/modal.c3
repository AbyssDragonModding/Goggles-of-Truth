<*
 Modal (egui/src/containers/modal.rs): a centered area over a backdrop that blocks the rest of the UI.

   ModalResponse r = modal::new(id::new("confirm")).show(ctx, fn (Ui* ui, void* app) {
       ui.label("Are you sure?");
       if (ui.button("Yes").clicked()) ui.close();
   }, app);
   if (r.should_close()) app.show_modal = false;
*>
module egui;
import emath, ecolor, epaint;

<*
 A modal dialog. Rust: `egui::Modal`.

 Similar to a `Window` but centered and with a backdrop that blocks input to the rest of the UI.

 You can show multiple modals on top of each other. The topmost modal will always be the most recently
 shown one. If multiple modals are newly shown in the same frame, the order of the modals is undefined
 (either first or second could be top).
*>
struct Modal
{
	Area area_;  // the area of the dialog (Rust: pub field `area`)
	Color32 backdrop_color_;  // painted over the rest of the UI (Rust: pub field `backdrop_color`)
	bool has_frame;  // is `frame_` set (else `frame::popup`)
	Frame frame_;  // the frame of the dialog (Rust: pub field `frame`)
}

<* Set the frame of the modal. Default is `frame::popup`. Rust: `Modal::frame`. *>
fn Modal Modal.frame(self, Frame frame) { self.has_frame = true; self.frame_ = frame; return self; }
<* Set the backdrop color of the modal (painted over the rest of the UI). Default is `color32::from_black_alpha(100)`. Rust: `Modal::backdrop_color`. *>
fn Modal Modal.backdrop_color(self, Color32 color) { self.backdrop_color_ = color; return self; }
<* Set the area of the modal. Default is `modal::default_area`. Rust: `Modal::area`. *>
fn Modal Modal.area(self, Area area) { self.area_ = area; return self; }

struct ModalCall @private
{
	Modal* modal;
	UiFn add_contents;
	void* user;
	Response backdrop_response;
}

<* Show the modal; `inner` of the result is `user`. Rust: `Modal::show`. *>
fn ModalResponse Modal.show(&self, Context* ctx, UiFn add_contents, void* user = null)
{
	LayerId layer = self.area_.layer();
	Memory* memory = ctx.memory();
	memory.set_modal_layer(layer);
	bool is_top_modal = false;
	if (try top = memory.top_modal_layer()) is_top_modal = top.eq(layer);
	bool any_popup_open = popup::is_any_open(ctx);
	ModalCall call = { self, add_contents, user, {} };
	InnerResponse r = self.area_.show(ctx, fn (Ui* ui, void* data) {
		ModalCall* c = data;
		Rect bg_rect = ui.ctx.content_rect();
		Ui backdrop = ui.new_child(ui_builder::new().sense(SENSE_CLICK_AND_DRAG).max_rect(bg_rect));
		backdrop.set_min_size(bg_rect.size());
		// Styling framework (null without a stylesheet): `modal_backdrop` replaces the backdrop color.
		WidgetVisuals wv = { .bg_fill = c.modal.backdrop_color_, .weak_bg_fill = c.modal.backdrop_color_ };
		WidgetLook* look = ui.style_look(MODAL_BACKDROP, ui.id.with("__backdrop"), &wv);
		if (look)
		{
			ui.paint_look(look, bg_rect);
		}
		else
		{
			ui.painter.rect_filled(bg_rect, corner_radius::ZERO, c.modal.backdrop_color_);
		}
		c.backdrop_response = backdrop.remember_min_rect();
		// The scope is a `modal` too, so the dialog's frame is themed by `modal` rules (`container_kind_of`).
		ui.scope_builder(ui_builder::new().sense(SENSE_CLICK_AND_DRAG).ui_stack_info(ui_stack_info::new(MODAL)), fn (Ui* ui, void* data) {
			ModalCall* c = data;
			Frame f = c.modal.has_frame ? c.modal.frame_ : frame::popup(&ui.style);
			f.show(ui, c.add_contents, c.user);
		}, c);
	}, &call);
	return { r.response, call.backdrop_response, user, is_top_modal, any_popup_open };
}

<* The response of a modal dialog (what `Modal.show` returns). Rust: `egui::ModalResponse`. *>
struct ModalResponse
{
	<* The response of the modal contents (the dialog's area). *>
	Response response;
	<*
	 The response of the modal backdrop.
	 A click on this means the user clicked outside the modal, in which case you might want to close the modal.
	*>
	Response backdrop_response;
	<* The inner response from the content closure: here its `user` pointer (see `InnerResponse`). *>
	void* inner;
	<* Is this the topmost modal (the one Escape closes)? *>
	bool is_top_modal;
	<*
	 Is there any popup open?
	 We need to check this before the modal contents are shown, so we can know if any popup was open when
	 checking if the escape key was clicked (then Escape closes the popup).
	*>
	bool any_popup_open;
}

<*
 Should the modal close: the backdrop was clicked, `ui.close()` was called, or Escape was pressed (top modal,
 no popup open; the key is consumed). Rust: `ModalResponse::should_close`.
*>
fn bool ModalResponse.should_close(&self)
{
	if (self.backdrop_response.clicked() || self.response.should_close()) return true;
	return self.is_top_modal && !self.any_popup_open && self.response.ctx.input().consume_key({}, ESCAPE);
}

<* Constructors of `Modal`. *>
module egui::modal;
import egui, emath, ecolor;

<* Create a new Modal, centered, with a translucent black backdrop. The id is passed to the area. Rust: `Modal::new`. *>
fn Modal new(Id id) => { .area_ = default_area(id), .backdrop_color_ = color32::from_black_alpha(100) };

<*
 Returns an area customized for a modal: sense hover, anchored at the center, foreground order,
 kind MODAL. Rust: `Modal::default_area`.
*>
fn Area default_area(Id id)
	=> area::new(id).kind(MODAL).sense(egui::SENSE_HOVER).anchor(emath::CENTER_CENTER, vec2::ZERO).order(FOREGROUND).interactable(true);
