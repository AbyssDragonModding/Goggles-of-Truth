// goggles::ui::auto_detect_box: the Auto Detect box (src/ui/pages/auto_detect.xml; Zig src/ui/AutoDetectBox.zig).
// Shown when Auto Detect, next to the output folder's Browse, finds more than one game or emulator mods folder on the
// computer (platform/modsfolders). It lists each one: the launcher, its version or profile, and the mods folder; the
// player picks the one to write seeds to.
//
// Elm split (AGENTS.md section 4):
//   Model   the found folders: the window's model (App's auto_detect_found), not kept here.
//   Update  none: the box's actions (`USE_ACTION`, `CANCEL_ACTION`) are bound once by App's bind, which reads the
//           picked row with `selected_row` and closes the box with `close`.
//   View    `row_text` is the view of one found folder (pure, tested without a window); `show` draws the box from its
//           XML with those rows. The rows are the only part made in code, because they depend on what is installed.
//
// Differences from Zig: `selected_row` returns `usz?` (fault NO_ROW_SELECTED) for Zig's `?usize`, and `show` fails
// with BOX_NOT_MADE as Zig's error.BoxNotMade (C3 allocators don't fail, so there is no OutOfMemory).
module goggles::ui::auto_detect_box;
import raven, goggles::platform::modsfolders;

<* The box's page, built into the program. *>
const String AUTO_DETECT_XML = (String)$embed("pages/auto_detect.xml");
const ZString USE_ACTION = "auto_detect.use";
const ZString CANCEL_ACTION = "auto_detect.cancel";
<* the list the rows go in (named in auto_detect.xml) *>
const ZString LIST_NAME @local = "auto_detect_list";
<* what goes between the parts of a row: "  ·  " *>
const String ROW_SEPARATOR @local = "  \u00B7  ";

<* The box couldn't be made from its XML, or its list is missing (Zig: error.BoxNotMade). *>
excuse BOX_NOT_MADE;
<* No row of the box is selected, or the sender is in no Auto Detect box (Zig: null). *>
excuse NO_ROW_SELECTED;

<*
 One row of the list: "Longshot (Nightly)  ·  profile Default  ·  nightly-978-dae49479  ·  C:\...\mods" (the profile
 and version left out when unknown). Zero-terminated for Raven, in `allocator`.
*>
fn ZString row_text(alloc::Allocator allocator, FoundModsFolder found)
{
	DString text;
	text.init(allocator);
	defer text.free();
	text.append(found.launcher.display_name());
	if (found.profile.len > 0) text.appendf("%sprofile %s", ROW_SEPARATOR, found.profile);
	if (found.version.len > 0) text.appendf("%s%s", ROW_SEPARATOR, found.version);
	text.appendf("%s%s", ROW_SEPARATOR, found.mods_folder);
	return text.copy_zstr(allocator);
}

<*
 Shows the box as a dialog of `window`, one row per entry of `found` (in that order: the row index is the index into
 `found`), the first row selected. `allocator` holds the row texts until the call returns (Raven copies them); pass a
 temporary allocator.
*>
fn void? show(alloc::Allocator allocator, Window window, FoundModsFolder[] found)
{
	Widget content = raven::widget_create_from_xml((ZString)AUTO_DETECT_XML.ptr, AUTO_DETECT_XML.len) ?? BOX_NOT_MADE~!;
	Widget list = content.find(LIST_NAME);
	if (!list.is_valid() || list.get_type() != WidgetType.LIST_VIEW)
	{
		content.destroy();
		return BOX_NOT_MADE~;
	}
	ListView list_view = (ListView)list;
	foreach (entry : found) list_view.add_item(row_text(allocator, entry));
	if (found.len > 0) list_view.set_selected(0);
	raven::dialog_open(window, content, null, null);
}

<* The row selected in the box `sender` (its button or its list) is in. *>
fn usz? selected_row(Widget sender)
{
	Widget box = box_around(sender)!;
	Widget list = box.find(LIST_NAME);
	if (!list.is_valid() || list.get_type() != WidgetType.LIST_VIEW) return NO_ROW_SELECTED~;
	CInt selected = ((ListView)list).get_selected();
	if (selected < 0) return NO_ROW_SELECTED~;
	return (usz)selected;
}

<* Closes the box `sender` is in (nothing when `sender` is no widget). *>
fn void close(Widget sender)
{
	if (sender.is_valid()) raven::dialog_close(sender, 0);
}

<* The Auto Detect box a widget is in: its nearest parent holding the list. *>
fn Widget? box_around(Widget widget) @local
{
	for (Widget candidate = widget; candidate.is_valid(); candidate = candidate.get_parent())
	{
		if (candidate.find(LIST_NAME).is_valid()) return candidate;
	}
	return NO_ROW_SELECTED~;
}
