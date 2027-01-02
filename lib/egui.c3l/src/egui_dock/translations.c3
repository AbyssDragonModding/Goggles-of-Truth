<*
 Specifies text displayed in different elements of the `DockArea` (egui_dock/src/dock_state/translations.rs).

 The strings are borrowed (Rust: owned `String`s): the English defaults are literals; strings you assign must stay
 alive as long as the `DockState` that holds the translations.
*>
module egui_dock;

<* Groups together labels from different elements of the `DockArea`. *>
struct Translations
{
	<* Text overrides for buttons in tab context menus. *>
	TabContextMenuTranslations tab_context_menu;
	<* Text overrides for buttons in windows. *>
	LeafTranslations leaf;
	<* Screen-reader labels for buttons without visible text. *>
	AccessibilityTranslations accessibility;
}

<* Specifies text in buttons displayed in the context menu displayed upon right-clicking on a tab. *>
struct TabContextMenuTranslations
{
	<* Button that closes the tab. *>
	String close_button;
	<* Button that undocks the tab into a new window. *>
	String eject_button;
	<* Button that hides the tab bar. *>
	String hide_tab_bar_button;
	<* Button that shows the tab bar. *>
	String show_tab_bar_button;
}

<* Specifies text displayed in the primary buttons on a tab bar. *>
struct LeafTranslations
{
	<*
	 Message in the tooltip shown while hovering over a grayed out X button of a leaf
	 containing non-closable tabs.
	*>
	String close_button_disabled_tooltip;
	<* Button that closes the entire window. *>
	String close_all_button;
	<*
	 Message in the tooltip shown while hovering over an X button of a window.
	 Used when the secondary buttons are accessible from the context menu.
	*>
	String close_all_button_menu_hint;
	<*
	 Message in the tooltip shown while hovering over an X button of a window.
	 Used when the secondary buttons are accessible using modifiers.
	*>
	String close_all_button_modifier_hint;
	<*
	 Message in the tooltip shown while hovering over an X button of a window.
	 Used when the secondary buttons are accessible using modifiers and from the context menu.
	*>
	String close_all_button_modifier_menu_hint;
	<*
	 Message in the tooltip shown while hovering over a grayed out close window button of a window
	 containing non-closable tabs.
	*>
	String close_all_button_disabled_tooltip;
	<* Button that minimizes the window. *>
	String minimize_button;
	<*
	 Message in the tooltip shown while hovering over a collapse button of a leaf.
	 Used when the secondary buttons are accessible from the context menu.
	*>
	String minimize_button_menu_hint;
	<*
	 Message in the tooltip shown while hovering over a collapse button of a leaf.
	 Used when the secondary buttons are accessible using modifiers.
	*>
	String minimize_button_modifier_hint;
	<*
	 Message in the tooltip shown while hovering over a collapse button of a leaf.
	 Used when the secondary buttons are accessible using modifiers and from the context menu.
	*>
	String minimize_button_modifier_menu_hint;
}

<* Specifies labels reported to screen readers (via AccessKit) for buttons that have no visible text. *>
struct AccessibilityTranslations
{
	<* Label of the close tab button. *>
	String close_button;
	<* Label of the add tab button. *>
	String add_button;
	<* Label of the close all tabs button. *>
	String close_all_button;
	<* Label of the collapse button of a collapsed leaf. *>
	String collapse_button;
	<* Label of the expand button of a collapsed leaf. *>
	String expand_button;
	<* Label of the expand button of a collapsed window. *>
	String expand_window_button;
}

module egui_dock::translations;
import egui_dock;

<* Default English translations. *>
fn Translations english() => {
	tab_context_menu_translations::english(),
	leaf_translations::english(),
	accessibility_translations::english(),
};

<* Rust: `Default for Translations` (English). *>
fn Translations default_() => english();

module egui_dock::tab_context_menu_translations;
import egui_dock;

<* Default English translations. *>
fn TabContextMenuTranslations english() => {
	.close_button = "Close",
	.eject_button = "Eject",
	.hide_tab_bar_button = "Hide tab bar",
	.show_tab_bar_button = "Show tab bar",
};

<* Rust: `Default for TabContextMenuTranslations` (English). *>
fn TabContextMenuTranslations default_() => english();

module egui_dock::leaf_translations;
import egui_dock;

<* Default English translations. *>
fn LeafTranslations english() => {
	.close_button_disabled_tooltip = "This leaf contains non-closable tabs.",
	.close_all_button = "Close window",
	.close_all_button_menu_hint = "Right click to close this window.",
	.close_all_button_modifier_hint = "Press modifier keys (Shift by default) to close this window.",
	.close_all_button_modifier_menu_hint = "Press modifier keys (Shift by default) or right click to close this window.",
	.close_all_button_disabled_tooltip = "This window contains non-closable tabs.",
	.minimize_button = "Minimize window",
	.minimize_button_menu_hint = "Right click to minimize this window.",
	.minimize_button_modifier_hint = "Press modifier keys (Shift by default) to minimize this window.",
	.minimize_button_modifier_menu_hint = "Press modifier keys (Shift by default) or right click to minimize this window.",
};

<* Rust: `Default for LeafTranslations` (English). *>
fn LeafTranslations default_() => english();

module egui_dock::accessibility_translations;
import egui_dock;

<* Default English translations. *>
fn AccessibilityTranslations english() => {
	.close_button = "Close tab",
	.add_button = "Add tab",
	.close_all_button = "Close all tabs",
	.collapse_button = "Collapse leaf",
	.expand_button = "Expand leaf",
	.expand_window_button = "Expand window",
};

<* Rust: `Default for AccessibilityTranslations` (English). *>
fn AccessibilityTranslations default_() => english();
