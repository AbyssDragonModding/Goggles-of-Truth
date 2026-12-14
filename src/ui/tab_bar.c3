// goggles::ui::tab_bar: the window's own tabs, in place of Raven's TabView (whose tabs can't have corners of their
// own). A tab bar is a row of TabButtons (src/ui/widgets.xml: a Border with a label) over a Switcher that shows one
// page at a time: the Nth button opens the Switcher's Nth page. The window's tabs (main.xml) are rounded at their top
// corners; the tabs of a grouped tab (Randomizer, Debug) hang under them, rounded at their bottom corners.
//
// A button with no page after it (the Debug tab of a release build, the Archipelago tab without its feature) is
// hidden, so the bar's XML can list them all.
//
// In the Elm split: the model is the open tab and the tab under the mouse, `update` changes them from a message (a
// click, the mouse coming or going), and `view` puts them into the widgets (the page shown, each tab's style class).
// The look of each class is the theme's (src/ui/themes.c3: TabButton, TabButtonHover, TabButtonActive, TabRule).
module goggles::ui::tab_bar;
import raven;

<* No such tab bar or Switcher in the window, or a page not in this bar. *>
excuse TAB_BAR_NOT_FOUND;

<* Which corners of each tab are round. *>
enum TabCorners
{
	<* the window's tabs: the top corners, as a folder's tabs *>
	ROUND_TOP,
	<* a grouped tab's own tabs, hanging under the window's: the bottom corners *>
	ROUND_BOTTOM,
}

const float TAB_CORNER_RADIUS = 9;
<* More tabs than any bar has; a bar with more fails to start, so nobody adds one unnoticed. *>
const usz MAX_TABS = 16;
const usz NO_TAB = ~(usz)0;

<* Called when another tab was opened (by a click or by `select`). *>
alias TabChangedListener = fn void(TabBar* bar, usz index, void* context);

enum TabMessageKind
{
	<* open tab `index` (a click on it, or the program showing one of its pages) *>
	SELECT,
	<* the mouse came onto tab `index` *>
	POINTER_ENTERED,
	<* the mouse left tab `index` *>
	POINTER_LEFT,
}

struct TabMessage
{
	TabMessageKind kind;
	usz index;
}

<* What a tab's mouse events need: its bar and its place in it. *>
struct TabButtonContext @local
{
	TabBar* bar;
	usz index;
}

struct TabBar
{
	Widget buttons_row;
	Switcher pages;
	TabCorners corners;
	<* the buttons that have a page, in order *>
	Widget[MAX_TABS] buttons;
	TabButtonContext[MAX_TABS] contexts;
	usz tab_count;
	// the model
	usz active;
	usz hovered;
	TabChangedListener on_change;
	void* listener_context;
}

<*
 Finds the bar's buttons row and Switcher by name and makes the buttons into tabs. `self` must stay where it is from
 now on (the buttons' events point at it). TAB_BAR_NOT_FOUND when either isn't in the window (the Debug bar of a
 release build).
*>
fn void? TabBar.init(&self, Widget root, ZString buttons_row_name, ZString pages_name, TabCorners corners)
{
	Widget buttons_row = root.find(buttons_row_name);
	Widget pages = root.find(pages_name);
	if (!buttons_row.is_valid() || !pages.is_valid() || pages.get_type() != SWITCHER) return TAB_BAR_NOT_FOUND~;
	*self = {
		.buttons_row = buttons_row,
		.pages = (Switcher)pages,
		.corners = corners,
		.hovered = NO_TAB,
	};
	CInt page_count = pages.get_child_count();
	CInt button_count = buttons_row.get_child_count();
	if ((usz)page_count > MAX_TABS) return TAB_BAR_NOT_FOUND~;
	float top = corners == ROUND_TOP ? TAB_CORNER_RADIUS : 0;
	float bottom = corners == ROUND_TOP ? 0 : TAB_CORNER_RADIUS;
	for (CInt index = 0; index < button_count; index++)
	{
		Widget button = buttons_row.get_child(index);
		if (index >= page_count)
		{
			// its page isn't in this build
			button.set_visibility(Visibility.COLLAPSED);
			continue;
		}
		usz tab = self.tab_count++;
		self.buttons[tab] = button;
		self.contexts[tab] = { .bar = self, .index = tab };
		((Border)button).set_corner_radius(top, top, bottom, bottom);
		button.set_cursor(Cursor.HAND);
		button.set_event_callback(&on_tab_event, &self.contexts[tab]);
	}
	self.view();
}

<* Calls `listener` whenever another tab is opened. *>
fn void TabBar.listen(&self, TabChangedListener listener, void* context)
{
	self.on_change = listener;
	self.listener_context = context;
}

<* The model after `message` (pure: no widget is touched). *>
fn TabBar TabBar.after(&self, TabMessage message)
{
	TabBar next = *self;
	switch (message.kind)
	{
		case SELECT:
			if (message.index < self.tab_count) next.active = message.index;
		case POINTER_ENTERED:
			next.hovered = message.index;
		case POINTER_LEFT:
			if (self.hovered == message.index) next.hovered = NO_TAB;
	}
	return next;
}

fn void TabBar.update(&self, TabMessage message)
{
	usz was_active = self.active;
	*self = self.after(message);
	self.view();
	if (self.active != was_active && self.on_change) self.on_change(self, self.active, self.listener_context);
}

<* The style class of tab `index` for the model: open, under the mouse, or neither. *>
fn ZString TabBar.tab_class(&self, usz index)
{
	if (index == self.active) return "TabButtonActive";
	if (index == self.hovered) return "TabButtonHover";
	return "TabButton";
}

fn void TabBar.view(&self)
{
	self.pages.set_index((CInt)self.active);
	for (usz index = 0; index < self.tab_count; index++) self.buttons[index].set_class(self.tab_class(index));
}

<* Opens tab `index`. *>
fn void TabBar.select(&self, usz index) => self.update({ .kind = SELECT, .index = index });

<* The tab of `page` (a page of this bar's Switcher); TAB_BAR_NOT_FOUND when it isn't one. *>
fn usz? TabBar.index_of_page(&self, Widget page)
{
	for (usz index = 0; index < self.tab_count; index++)
	{
		if (self.pages.get_child((CInt)index) == page) return index;
	}
	return TAB_BAR_NOT_FOUND~;
}

<* Whether `page` is the page shown. *>
fn bool TabBar.shows(&self, Widget page)
{
	if (try index = self.index_of_page(page)) return index == self.active;
	return false;
}

fn CInt on_tab_event(Id widget, Event* event, void* user_data) @local
{
	TabButtonContext* context = user_data;
	switch (event.type)
	{
		case EventType.MOUSE_DOWN:
			if (event.button != MouseButton.LEFT) return raven::FALSE;
			context.bar.update({ .kind = SELECT, .index = context.index });
			return raven::TRUE;
		case EventType.MOUSE_ENTER:
			context.bar.update({ .kind = POINTER_ENTERED, .index = context.index });
		case EventType.MOUSE_LEAVE:
			context.bar.update({ .kind = POINTER_LEFT, .index = context.index });
		default:
			break;
	}
	return raven::FALSE;
}
