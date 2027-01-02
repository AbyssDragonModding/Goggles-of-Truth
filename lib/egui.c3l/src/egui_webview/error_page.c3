<*
 The page shown in place of a page that failed to load or crashed (error_page.rs, crate-private in Rust).
*>
module egui_webview;
import egui, emath, epaint, std::io, std::core::string;

<* What the user asked the error page to do (crate-private in Rust: `error_page::Recovery`). *>
enum RecoveryKind : char
{
	<* Nothing (no button was clicked). *>
	NONE,
	<* Load the URL that failed again ("Try again"). *>
	LOAD,
	<* Reload the crashed page ("Reload"). *>
	RELOAD,
}

<* The result of `error_page_show` (crate-private in Rust: `error_page::Shown`). *>
struct ErrorPageShown
{
	<* The hover response of the page's rect. *>
	Response response;
	<* What the user asked for this pass. *>
	RecoveryKind recovery;
	<* The URL to load again, for `LOAD` (borrowed from the status). *>
	Url url;
}

struct ErrorPageRows @private
{
	String heading;
	String detail;
	String button;
	bool clicked;
}

<*
 Show the error page for `status` in a rect of `size` (crate-private in Rust: `error_page::show`): a heading in the
 error color, the error in weak text, and a "Try again" (failed load) or "Reload" (crash) button, centered.
 @return? NOT_FOUND : "the status is no failure, so nothing was drawn (Rust `None`)"
*>
fn ErrorPageShown? error_page_show(Ui* ui, Id id, Vec2 size, PageStatus* status)
{
	ErrorPageRows rows;
	switch (status.kind)
	{
		case LOAD_FAILED:
			rows.heading = string::tformat("Failed to load %s", status.url.serialization);
			rows.detail = string::tformat("%s", status.load_error);
			rows.button = "Try again";
		case CRASHED:
			rows.heading = "The page crashed";
			rows.detail = string::tformat("%s", status.crash_error);
			rows.button = "Reload";
		default:
			return NOT_FOUND~;
	}
	Rect rect = ui.allocate_space(size);
	Response response = ui.interact(rect, id, sense::hover());
	// There is no page to take keyboard input.
	ui.ctx.memory().surrender_focus(id);
	if (ui.is_rect_visible(rect))
	{
		Spacing* spacing = ui.spacing();
		float height = 2 * ui.text_style_height(BODY) + spacing.interact_size.y + 2 * spacing.item_spacing.y;
		float width = rect.width() - 2 * spacing.item_spacing.x;
		Rect block = rect::from_center_size(rect.center(), { width > 0 ? width : 0, height });
		Ui child = ui.new_child(ui_builder::new().max_rect(block).layout(layout::top_down(CENTER)));
		child.set_clip_rect(rect.intersect(ui.clip_rect()));
		child.add(&&label::new(rich_text::new(rows.heading).color(ui.visuals().error_fg_color)).truncate());
		child.add(&&label::new(rich_text::new(rows.detail).weak()).truncate());
		rows.clicked = child.button(rows.button).clicked();
	}
	ErrorPageShown shown = { .response = response };
	if (rows.clicked)
	{
		shown.recovery = status.kind == LOAD_FAILED ? LOAD : RELOAD;
		shown.url = status.url;
	}
	return shown;
}
