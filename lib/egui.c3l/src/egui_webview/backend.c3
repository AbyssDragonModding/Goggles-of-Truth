<*
 The two halves of a page (backend.rs): the `Backend` that the engine implements, and the egui-side `PageWidget`.
*>
module egui_webview;
import egui, emath, std::io;

<*
 Implemented by all webview implementations (Rust: `egui_webview::Backend`). `WebViewInstance` owns one and calls it
 on the egui thread. Rust's `Drop` is `destroy`.
*>
interface Backend
{
	<* A short name of the engine that shows the page, for display to the user. *>
	fn String name();
	<* Load `source`, reporting a `COMMAND_FAILED` event if the page cannot start loading. *>
	fn void load(WebViewSource* source);
	<* Run a script in the page, reporting a `COMMAND_FAILED` event if it cannot be delivered. *>
	fn void evaluate_script(JavaScript script);
	<* Reload the current page. *>
	fn void reload();
	<* Navigate back in the page history. *>
	fn void back();
	<* Navigate forward in the page history. *>
	fn void forward();
	<* Is there a page to go back to? Backends that cannot tell return true. *>
	fn bool can_go_back();
	<* Is there a page to go forward to? Backends that cannot tell return true. *>
	fn bool can_go_forward();
	<* The egui-side half of the page, requested once when the webview is created (Rust: `Arc<dyn PageWidget>`; owned by the backend). *>
	fn PageWidget widget();
	<* Position the embedded view after each root viewport pass; `output` null (Rust `None`) hides it. *>
	fn void place(Context* ctx, EmbeddedViewOutput* output);
	<* Make the page see `theme` as its `prefers-color-scheme`. *>
	fn void set_theme(Theme theme);
	<* Set a script to run at the start of every future document, replacing the previous one; null removes it. *>
	fn void set_document_start_script(JavaScript* script);
	<* Run `script` in the current document to apply the webview's page style, skipping pages scripts cannot run in. *>
	fn void apply_style(JavaScript script);
	<* Set how much the app trusts the page, reloading the current source if the backend uses trust. *>
	fn void set_trust(PageTrust trust);
	<* Give keyboard focus to the page, its first or last focusable element depending on how egui's focus arrived. *>
	fn void focus(FocusDirection direction);
	<* Return keyboard focus to egui when focus leaves the webview, unless another view holds it. *>
	fn void blur();
	<* Does the page have keyboard focus? *>
	fn bool has_focus();
	<*
	 The direction in which focus left the page on its own since the last call.
	 @return? NOT_FOUND : "it did not (Rust `None`)"
	*>
	fn FocusDirection? poll_focus_left();
	<* The events since the last call, oldest first, allocated with `allocator` (copy them to keep them). *>
	fn WebViewEvent[] take_events(Allocator allocator);
	<* Close the page and release everything (Rust: `Drop`). *>
	fn void destroy();
}

<* The egui-side half of a page (Rust: `egui_webview::PageWidget`). *>
interface PageWidget
{
	<* Allocate the page's rect in `ui`. `id` is the webview's id: use it for the widget, so egui's keyboard focus works. *>
	fn Response allocate(Ui* ui, Id id, Vec2 size);
	<*
	 Draw the page within `response.rect`. An embedded view needs nothing here; a page that egui paints itself paints
	 its texture and reads egui's input here.
	*>
	fn void show(Ui* ui, Response* response) @optional;
}

<* Call `widget.show`, if it has one (Rust: the default `PageWidget::show` does nothing). *>
fn void page_widget_show(PageWidget widget, Ui* ui, Response* response)
{
	if (&widget.show) widget.show(ui, response);
}

<*
 The `PageWidget` for a page in an embedded view (Rust: `egui_webview::EmbeddedWidget`). It reserves the page's rect
 with an `egui::EmbeddedView`, and `Backend.place` then moves the view there. The view lives in the root window, so
 show it only in the root viewport.
*>
struct EmbeddedWidget (PageWidget)
{
	<*
	 Whether the view is below egui's surface (it shows through a rect egui clears) or above it (egui leaves the rect
	 alone). Default: below.
	*>
	EmbeddedViewPlacement placement;
}

<* Allocate the page's rect with an `EmbeddedView` (Rust: `PageWidget::allocate`). *>
fn Response EmbeddedWidget.allocate(&self, Ui* ui, Id id, Vec2 size) @dynamic
{
	EmbeddedView view = embedded_view::new(id).size(size).placement(self.placement);
	return ui.add(&view);
}

<* Rust: `Debug`. *>
fn sz? EmbeddedWidget.to_format(&self, Formatter* f) @dynamic => f.printf("EmbeddedWidget { placement: %s }", self.placement);

module egui_webview::embedded_widget;
import egui_webview, egui;

<* The widget for a view below egui's surface (Rust: `EmbeddedWidget::BELOW`, the default). *>
const EmbeddedWidget BELOW = { .placement = BELOW };
<* The widget for a view above egui's surface (Rust: `EmbeddedWidget::ABOVE`). *>
const EmbeddedWidget ABOVE = { .placement = ABOVE };

<*
 A widget for a view above egui's surface if `above_egui`, otherwise below (Rust: `EmbeddedWidget::new`). A view
 above egui isn't cleared to transparent, so egui's background shows where the view is cut out or hidden.
*>
fn EmbeddedWidget new(bool above_egui) => above_egui ? ABOVE : BELOW;

module egui_webview;
import egui, emath, ecolor, epaint, std::io, std::core::string, std::collections::list;

<*
 A script that moves the focus into the page, to its first (`NEXT`) or last (`PREVIOUS`) focusable element, in an
 approximation of the browser's tab order (crate-private in Rust: `backend::focus_script`).
 @return? NOT_FOUND : "any other direction"
*>
fn JavaScript? focus_script(FocusDirection direction)
{
	switch (direction)
	{
		case NEXT: return (JavaScript)FOCUS_SCRIPT_FIRST;
		case PREVIOUS: return (JavaScript)FOCUS_SCRIPT_LAST;
		default: return NOT_FOUND~;
	}
}

const String FOCUS_SCRIPT_BODY @private = "(function(index){var all=Array.from(document.querySelectorAll('a[href],area[href],button,input,select,textarea,iframe,summary,[contenteditable],[tabindex]')).filter(function(e){if(e.disabled||e.tabIndex<0)return false;if(e.getClientRects().length===0)return false;var s=getComputedStyle(e);return s.visibility!=='hidden';});var pos=all.filter(function(e){return e.tabIndex>0;}).sort(function(a,b){return a.tabIndex-b.tabIndex;});var zero=all.filter(function(e){return e.tabIndex===0;});var order=pos.concat(zero);if(!order.length){if(document.body)document.body.focus();return;}var e=order[index<0?order.length+index:index];e.focus();})";
const String FOCUS_SCRIPT_FIRST @private = FOCUS_SCRIPT_BODY +++ "(0);";
const String FOCUS_SCRIPT_LAST @private = FOCUS_SCRIPT_BODY +++ "(-1);";

<* The script that defines `window.ipc.postMessage` on top of an engine's own message channel (`post` is its JS). *>
macro String @ipc_script(String $post)
	=> "(function(){if(window.ipc&&window.ipc.postMessage)return;Object.defineProperty(window,'ipc',{value:Object.freeze({postMessage:function(s){" +++ $post +++ "(String(s));}})});})();";
