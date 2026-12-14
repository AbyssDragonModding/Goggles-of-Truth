// Tests for goggles::ui::tab_bar (src/ui/tab_bar.c3): the tab model's pure step (`after`) and the style class each tab
// gets. Opening a bar needs a Raven window and isn't run here (the UI script's `tab` steps do).
module goggles::tests::ui::tab_bar;
import goggles::ui::tab_bar;

fn TabBar bar_of(usz tab_count) @local
{
	return { .tab_count = tab_count, .active = 0, .hovered = tab_bar::NO_TAB };
}

fn void selecting_a_tab_opens_it() @test
{
	TabBar bar = bar_of(5);
	TabBar next = bar.after({ .kind = SELECT, .index = 3 });
	assert(next.active == 3);
	assert(bar.active == 0, "after changed the model it was given");
}

fn void selecting_a_tab_the_bar_has_not_keeps_the_open_one() @test
{
	TabBar bar = bar_of(2);
	assert(bar.after({ .kind = SELECT, .index = 2 }).active == 0);
}

fn void the_mouse_leaving_another_tab_keeps_the_hovered_one() @test
{
	TabBar bar = bar_of(4).after({ .kind = POINTER_ENTERED, .index = 2 });
	assert(bar.hovered == 2);
	// the mouse goes from tab 1 to tab 2: tab 2's enter may come before tab 1's leave
	assert(bar.after({ .kind = POINTER_LEFT, .index = 1 }).hovered == 2);
	assert(bar.after({ .kind = POINTER_LEFT, .index = 2 }).hovered == tab_bar::NO_TAB);
}

fn void each_tab_gets_the_class_of_its_state() @test
{
	TabBar bar = bar_of(3).after({ .kind = SELECT, .index = 1 }).after({ .kind = POINTER_ENTERED, .index = 2 });
	assert(bar.tab_class(0) == "TabButton");
	assert(bar.tab_class(1) == "TabButtonActive");
	assert(bar.tab_class(2) == "TabButtonHover");
	// the open tab under the mouse stays the open one
	assert(bar.after({ .kind = POINTER_ENTERED, .index = 1 }).tab_class(1) == "TabButtonActive");
}
