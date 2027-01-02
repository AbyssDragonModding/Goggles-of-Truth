<*
 Trait for tab-viewing types (egui_dock/src/widgets/tab_viewer.rs).

 `TabViewer{Tab}` is Rust's `trait TabViewer { type Tab; ... }`: implement it with
 `struct MyViewer (TabViewer{MyTab}) { ... }` and `@dynamic` methods. Only `id`, `title` and `ui` are required; the
 others are `@optional`, and `DockArea` calls them through the `call_*` methods below, which apply Rust's default
 bodies when a viewer does not implement them.

 ```c3
 struct MyViewer (TabViewer{MyTab}) { MyApp* app; }
 fn Id MyViewer.id(&self, MyTab* tab) @dynamic => egui::id::new((ulong)*tab + 1);
 fn WidgetText MyViewer.title(&self, MyTab* tab) @dynamic => widget_text::from_str(tab_name(*tab));
 fn void MyViewer.ui(&self, Ui* ui, MyTab* tab) @dynamic { ui.label("content"); }
 ```
*>
module egui_dock::dock_state <Tab>;
import egui_dock, egui;

<* Defines how a tab should behave and be rendered inside a `Tree`. *>
interface TabViewer
{
	<*
	 Unique ID for this tab.

	 If tab titles are guaranteed to be unique, one could also implement this as an id of the title text.
	*>
	fn Id id(Tab* tab);

	<* The title to be displayed in the tab bar (its text must stay alive for the frame: use the frame allocator). *>
	fn WidgetText title(Tab* tab);

	<* Actual tab content. *>
	fn void ui(Ui* ui, Tab* tab);

	<*
	 Content inside the context menu shown when the tab is right-clicked.

	 `path` specifies which `Surface` and `Node` that this particular context menu belongs to.
	 Default: nothing.
	*>
	fn void context_menu(Ui* ui, Tab* tab, NodePath path) @optional;

	<* Called after each tab button is shown, so you can add a tooltip, check for clicks, etc. Default: nothing. *>
	fn void on_tab_button(Tab* tab, Response* response) @optional;

	<*
	 This is called when the `tab` gets closed by the user.

	 Returns an `OnCloseResponse` which determines what happens to the tab after this function gets called.
	 Default: `CLOSE`.
	*>
	fn OnCloseResponse on_close(Tab* tab) @optional;

	<*
	 Returns `true` if the user of your app should be able to close a given `tab`.

	 By default, `true` is always returned.
	*>
	fn bool is_closeable(Tab* tab) @optional;

	<*
	 Returns `true` if the user of your app should be able to close a given `tab`.

	 By default, `true` is always returned. Deprecated in Rust: use `is_closeable` instead.
	*>
	fn bool closeable(Tab* tab) @optional;

	<*
	 This is called every frame after `ui` is called, if the `tab` is active.

	 Returns `true` if the tab should be forced to close, `false` otherwise.

	 In the event this function returns true the tab will be removed without calling `on_close`.
	 Default: `false`.
	*>
	fn bool force_close(Tab* tab) @optional;

	<*
	 This is called when the add button is pressed.

	 `path` specifies which `Surface` and on which `Node` this particular add button was pressed.
	 Default: nothing.
	*>
	fn void on_add(NodePath path) @optional;

	<*
	 Called when the rectangle of the tab content changes.

	 This can happen when the window is resized, panels are docked or undocked,
	 or when the layout of the dock area is changed in any way that affects
	 the available space for the tab content.

	 This is useful for tabs that need to adjust their content based on the
	 available space. Default: nothing.
	*>
	fn void on_rect_changed(Tab* tab) @optional;

	<*
	 Content of the popup under the add button. Useful for selecting what type of tab to add.

	 This requires that `DockArea.show_add_buttons` and `DockArea.show_add_popup` are set to `true`.
	 Default: nothing.
	*>
	fn void add_popup(Ui* ui, NodePath path) @optional;

	<* Sets custom style for given tab; fail (any fault) to use `global_style` (Rust: `None`, the default). *>
	fn TabStyle? tab_style_override(Tab* tab, TabStyle* global_style) @optional;

	<*
	 Specifies a tab's ability to be shown in a window.

	 Returns `false` if this tab should never be turned into a window. Default: `true`.
	*>
	fn bool allowed_in_windows(Tab* tab) @optional;

	<* Whether the tab body will be cleared with the color specified in `TabBarStyle.bg_fill`. Default: `true`. *>
	fn bool clear_background(Tab* tab) @optional;

	<*
	 Returns `true` if the horizontal and vertical scroll bars will be shown for `tab`.

	 By default, both scroll bars are shown.
	*>
	fn bool[2] scroll_bars(Tab* tab) @optional;
}

<* `context_menu`, or nothing if the viewer does not implement it. *>
fn void TabViewer.call_context_menu(self, Ui* ui, Tab* tab, NodePath path)
{
	if (&self.context_menu) self.context_menu(ui, tab, path);
}

<* `on_tab_button`, or nothing if the viewer does not implement it. *>
fn void TabViewer.call_on_tab_button(self, Tab* tab, Response* response)
{
	if (&self.on_tab_button) self.on_tab_button(tab, response);
}

<* `on_close`, or `CLOSE` if the viewer does not implement it. *>
fn OnCloseResponse TabViewer.call_on_close(self, Tab* tab) => &self.on_close ? self.on_close(tab) : CLOSE;

<* `is_closeable`, or `true` if the viewer does not implement it. *>
fn bool TabViewer.call_is_closeable(self, Tab* tab) => &self.is_closeable ? self.is_closeable(tab) : true;

<* The deprecated `closeable`, or `true` if the viewer does not implement it. *>
fn bool TabViewer.call_closeable(self, Tab* tab) => &self.closeable ? self.closeable(tab) : true;

<* `force_close`, or `false` if the viewer does not implement it. *>
fn bool TabViewer.call_force_close(self, Tab* tab) => &self.force_close ? self.force_close(tab) : false;

<* `on_add`, or nothing if the viewer does not implement it. *>
fn void TabViewer.call_on_add(self, NodePath path)
{
	if (&self.on_add) self.on_add(path);
}

<* `on_rect_changed`, or nothing if the viewer does not implement it. *>
fn void TabViewer.call_on_rect_changed(self, Tab* tab)
{
	if (&self.on_rect_changed) self.on_rect_changed(tab);
}

<* `add_popup`, or nothing if the viewer does not implement it. *>
fn void TabViewer.call_add_popup(self, Ui* ui, NodePath path)
{
	if (&self.add_popup) self.add_popup(ui, path);
}

<* `tab_style_override`, or `NOT_FOUND` (use the global style) if the viewer does not implement it. *>
fn TabStyle? TabViewer.call_tab_style_override(self, Tab* tab, TabStyle* global_style)
{
	if (&self.tab_style_override) return self.tab_style_override(tab, global_style);
	return egui_dock::NOT_FOUND~;
}

<* `allowed_in_windows`, or `true` if the viewer does not implement it. *>
fn bool TabViewer.call_allowed_in_windows(self, Tab* tab) => &self.allowed_in_windows ? self.allowed_in_windows(tab) : true;

<* `clear_background`, or `true` if the viewer does not implement it. *>
fn bool TabViewer.call_clear_background(self, Tab* tab) => &self.clear_background ? self.clear_background(tab) : true;

<* `scroll_bars`, or `{ true, true }` if the viewer does not implement it. *>
fn bool[2] TabViewer.call_scroll_bars(self, Tab* tab)
{
	if (&self.scroll_bars) return self.scroll_bars(tab);
	return { true, true };
}
