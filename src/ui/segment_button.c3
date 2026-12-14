// goggles::ui::segment_button: a button whose corners are rounded one by one, so buttons set side by side with no
// space between them make one rounded control (the title bar's Open Folder | Launch Game | Generate Mod). Raven's
// Button rounds all four corners alike, so this one is a Border with a label (src/ui/widgets.xml: SegmentButton).
//
// The XML says everything about it: its action (OnClicked, as a Button's), its look (Plain or Primary) and which
// corners are round (Left, Right, All or None), the last two as style classes (SegmentLookPrimary, SegmentRoundLeft).
// The round corners are fully round, as Raven's buttons are (half the button's height).
//
// In the Elm split: the model is whether the button is enabled, under the mouse and pressed; `after` changes it from a
// message (the mouse coming, going, pressing, letting go; the program enabling it), and `view` puts it into the widget
// (one style class per look and state: SegmentPlain, SegmentPlainHover, SegmentPlainPressed, SegmentPlainDisabled, and
// the same for Primary; their colours are src/ui/themes.c3's). A click fires the action when the button is let go
// over it, as Raven's buttons do.
module goggles::ui::segment_button;
import raven;

<* No such widget in the window, or one that isn't a SegmentButton. *>
excuse SEGMENT_BUTTON_NOT_FOUND;

enum SegmentLook
{
	PLAIN,
	<* the window's main action, in the look's accent colour *>
	PRIMARY,
}

<* Which corners are round: the left end of a row of buttons, the right end, a button alone, or one in the middle. *>
enum SegmentCorners
{
	LEFT,
	RIGHT,
	ALL,
	NONE,
}

enum SegmentMessageKind
{
	POINTER_ENTERED,
	POINTER_LEFT,
	PRESSED,
	RELEASED,
	ENABLED,
	DISABLED,
}

struct SegmentButton
{
	Border face;
	SegmentLook look;
	SegmentCorners corners;
	<* the action the XML gave it (OnClicked), taken off the widget so only this button's own click fires it *>
	char[96] action;
	// the model
	bool enabled;
	bool hovered;
	bool pressed;
}

<*
 Finds the button `name` and makes it work. `self` must stay where it is from now on (the button's events point at
 it). SEGMENT_BUTTON_NOT_FOUND when it isn't in the window or isn't a SegmentButton (src/ui/widgets.xml).
*>
fn void? SegmentButton.init(&self, Widget root, ZString name)
{
	Widget face = root.find(name);
	if (!face.is_valid() || face.get_type() != BORDER || !face.has_class("SegmentButton")) return SEGMENT_BUTTON_NOT_FOUND~;
	*self = {
		.face = (Border)face,
		.look = face.has_class("SegmentLookPrimary") ? PRIMARY : PLAIN,
		.corners = corners_of(face),
		.enabled = true,
	};
	String action = face.get_action().str_view();
	if (action.len >= self.action.len) return SEGMENT_BUTTON_NOT_FOUND~;
	self.action[:action.len] = action[..];
	// Raven would fire it too, on its own click of the Border
	face.set_action("");
	face.set_cursor(Cursor.HAND);
	face.set_event_callback(&on_segment_event, self);
	self.apply_shape();
	self.view();
}

fn SegmentCorners corners_of(Widget face) @local
{
	if (face.has_class("SegmentRoundLeft")) return LEFT;
	if (face.has_class("SegmentRoundRight")) return RIGHT;
	if (face.has_class("SegmentRoundNone")) return NONE;
	return ALL;
}

<*
 The button's height and corners: as tall as the look's buttons, with its round corners fully round. Again after the
 theme changes (another look has other button heights).
*>
fn void SegmentButton.apply_shape(&self)
{
	float height = raven::theme_get_metric(Metric.CONTROL_HEIGHT);
	self.face.set_min_size(0, height);
	self.face.set_max_size(1.0e6f, height);
	float round = height / 2.0f;
	bool left = self.corners == LEFT || self.corners == ALL;
	bool right = self.corners == RIGHT || self.corners == ALL;
	self.face.set_corner_radius(left ? round : 0, right ? round : 0, right ? round : 0, left ? round : 0);
}

<* The model after `message` (pure: no widget is touched). *>
fn SegmentButton SegmentButton.after(&self, SegmentMessageKind message)
{
	SegmentButton next = *self;
	switch (message)
	{
		case POINTER_ENTERED: next.hovered = true;
		case POINTER_LEFT:
			next.hovered = false;
			next.pressed = false;
		case PRESSED: next.pressed = self.enabled;
		case RELEASED: next.pressed = false;
		case ENABLED: next.enabled = true;
		case DISABLED:
			next.enabled = false;
			next.pressed = false;
	}
	return next;
}

<* Whether `message` on this model is a click: let go over the button it was pressed on. *>
fn bool SegmentButton.clicks(&self, SegmentMessageKind message) => message == RELEASED && self.pressed && self.enabled;

<* The style class for the model: the look, then the state. *>
fn ZString SegmentButton.style_class(&self)
{
	bool primary = self.look == PRIMARY;
	if (!self.enabled) return primary ? "SegmentPrimaryDisabled" : "SegmentPlainDisabled";
	if (self.pressed) return primary ? "SegmentPrimaryPressed" : "SegmentPlainPressed";
	if (self.hovered) return primary ? "SegmentPrimaryHover" : "SegmentPlainHover";
	return primary ? "SegmentPrimary" : "SegmentPlain";
}

fn void SegmentButton.update(&self, SegmentMessageKind message)
{
	bool clicked = self.clicks(message);
	*self = self.after(message);
	self.view();
	if (clicked) raven::action_fire((ZString)&self.action, (Id)self.face);
}

fn void SegmentButton.view(&self)
{
	// (the XML's SegmentLook... and SegmentRound... classes go: `init` has read them)
	self.face.set_class(self.style_class());
	self.face.add_class("SegmentButton");
	self.face.set_enabled(self.enabled);
}

fn void SegmentButton.set_enabled(&self, bool enabled) => self.update(enabled ? ENABLED : DISABLED);

<* Clicks the button as the mouse would (the UI script's `fire` step, and tests). *>
fn void SegmentButton.click(&self)
{
	self.update(PRESSED);
	self.update(RELEASED);
}

fn CInt on_segment_event(Id widget, Event* event, void* user_data) @local
{
	SegmentButton* self = user_data;
	switch (event.type)
	{
		case EventType.MOUSE_ENTER: self.update(POINTER_ENTERED);
		case EventType.MOUSE_LEAVE: self.update(POINTER_LEFT);
		case EventType.MOUSE_DOWN:
			if (event.button != MouseButton.LEFT) return raven::FALSE;
			self.update(PRESSED);
			return raven::TRUE;
		case EventType.MOUSE_UP:
			if (event.button != MouseButton.LEFT) return raven::FALSE;
			self.update(RELEASED);
			return raven::TRUE;
		default:
			break;
	}
	return raven::FALSE;
}
