// Tests for goggles::ui::segment_button (src/ui/segment_button.c3): the button model's pure step (`after`), when a
// message is a click, and the style class each state gets. Making one needs a Raven window and isn't run here (the UI
// script's `click generate` does).
module goggles::tests::ui::segment_button;
import goggles::ui::segment_button;

fn SegmentButton button_of(SegmentLook look) @local => { .look = look, .enabled = true };

fn void letting_go_over_the_pressed_button_clicks_it() @test
{
	SegmentButton button = button_of(PLAIN).after(POINTER_ENTERED);
	assert(!button.clicks(RELEASED), "a release with no press before it clicked");
	button = button.after(PRESSED);
	assert(button.pressed);
	assert(button.clicks(RELEASED));
	assert(!button.after(RELEASED).pressed);
}

fn void leaving_the_button_while_pressed_cancels_the_click() @test
{
	SegmentButton button = button_of(PLAIN).after(POINTER_ENTERED).after(PRESSED).after(POINTER_LEFT);
	assert(!button.clicks(RELEASED));
}

fn void a_disabled_button_never_clicks() @test
{
	SegmentButton button = button_of(PRIMARY).after(DISABLED).after(POINTER_ENTERED).after(PRESSED);
	assert(!button.pressed);
	assert(!button.clicks(RELEASED));
	// disabled while pressed (Generate Mod starting its seed): the press is dropped
	SegmentButton pressed = button_of(PRIMARY).after(PRESSED).after(DISABLED);
	assert(!pressed.clicks(RELEASED));
}

fn void each_state_gets_its_style_class() @test
{
	SegmentButton plain = button_of(PLAIN);
	assert(plain.style_class() == "SegmentPlain");
	assert(plain.after(POINTER_ENTERED).style_class() == "SegmentPlainHover");
	assert(plain.after(POINTER_ENTERED).after(PRESSED).style_class() == "SegmentPlainPressed");
	SegmentButton primary = button_of(PRIMARY);
	assert(primary.style_class() == "SegmentPrimary");
	assert(primary.after(POINTER_ENTERED).after(DISABLED).style_class() == "SegmentPrimaryDisabled");
	assert(primary.after(DISABLED).after(ENABLED).style_class() == "SegmentPrimary");
}
