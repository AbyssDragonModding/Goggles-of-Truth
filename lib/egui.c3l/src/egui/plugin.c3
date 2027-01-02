<*
 Plugins: extensions of egui that hook into each pass (egui/src/plugin.rs and the plugin API of context.rs).

 Rust hands out `TypedPluginHandle` / `TypedPluginGuard` (an `Arc<Mutex<..>>` and its lock guard) because its
 Context is shared between threads. This port's Context is single-threaded, so `Context.plugin($Type)` returns the
 plugin pointer itself. The two types are still available (`Context.typed_plugin($Type)`, module
 `egui::typed_plugin`) for code written against Rust's API; their `lock` does not need to block.
*>
module egui;
import emath, ecolor, epaint, std::collections::list, std::collections::map, std::math @norecurse, std::io;

<*
 A plugin to extend egui (Rust: `egui::Plugin`). Add plugins with `Context.add_plugin`. Only `debug_name` is
 required; the other hooks are optional. Plugins should not keep a pointer to the Context.
*>
interface Plugin
{
	<* Plugin name, used when profiling. *>
	fn String debug_name();
	<* Called once, when the plugin is registered. Useful to e.g. register image loaders. *>
	fn void setup(Context* ctx) @optional;
	<*
	 Called once when the integration is shutting down.

	 This is called before `Context.memory` is persisted and while integration resources are
	 still available. Plugins may use this to store state in persistent egui `Memory`.
	*>
	fn void on_exit(Context* ctx) @optional;
	<* Called at the start of each pass. Can be used to show ui, e.g. a `Window` or `Panel`. *>
	fn void on_begin_pass(Ui* ui) @optional;
	<* Called at the end of each pass. Can be used to show ui, e.g. a `Window`. *>
	fn void on_end_pass(Ui* ui) @optional;
	<*
	 Called just before the input is processed. Useful to inspect or modify the input.
	 Since this is called outside a pass, don't show ui here. Using `Context.debug_painter` is fine though.
	*>
	fn void input_hook(Context* ctx, RawInput* input) @optional;
	<*
	 Called just before the output is passed to the backend. Useful to inspect or modify the output.
	 Since this is called outside a pass, don't show ui here. Using `Context.debug_painter` is fine though.
	*>
	fn void output_hook(Context* ctx, FullOutput* output) @optional;
	<*
	 Called when a widget is created and is under the pointer.

	 Useful for capturing a stack trace so that widgets can be mapped back to their source code.
	 Since this is called outside a pass, don't show ui here. Using `Context.debug_painter` is fine though.
	*>
	fn void on_widget_under_pointer(Context* ctx, WidgetRect* widget) @optional;
}

<* A registered plugin: the heap copy made by `add_plugin`, and how to free it. *>
struct PluginHandle
{
	Plugin plugin; // the plugin
	IdTypeDropFn drop; // calls the type's `free`, if it has one (Rust: `Drop`)
	Allocator allocator; // the plugin's memory was allocated with this
}

<* The plugin as its interface. Rust: `PluginHandle::dyn_plugin_mut`. *>
fn Plugin PluginHandle.dyn_plugin_mut(&self) => self.plugin;
<* The plugin as its type, or null if it is another type. Rust: `PluginHandle::typed_plugin_mut`. *>
macro PluginHandle.typed_plugin_mut(&self, $Type) => self.plugin.type == $Type::typeid ? ($Type*)self.plugin.ptr : null;

<* Release the plugin. *>
fn void PluginHandle.free(&self)
{
	if (self.drop) self.drop(self.plugin.ptr);
	alloc::free(self.allocator ?: mem, self.plugin.ptr);
}

<* User-registered plugins, in registration order; at most one per type (crate-private in Rust: `Plugins`). *>
struct Plugins
{
	List{PluginHandle} plugins;
	bool called_on_exit; // `Context.on_exit` runs the plugins' `on_exit` only once (Rust: `ContextImpl::called_on_exit`)
	Allocator allocator; // owns the list and the plugin copies
}

<* Set up an empty list; the plugins are copied into `allocator`. *>
fn void Plugins.init(&self, Allocator allocator = mem)
{
	self.allocator = allocator;
	self.plugins.init(allocator);
}

<* Free all plugins. *>
fn void Plugins.free(&self)
{
	foreach (&h : self.plugins) h.free();
	self.plugins.free();
}

<* The plugins in registration order. Rust: `Plugins::ordered_plugins`. *>
fn PluginHandle[] Plugins.ordered_plugins(&self) => self.plugins.array_view();

<*
 Will not add the plugin if a plugin of the same type already exists.
 Returns `false` if the plugin was not added, `true` if it was added. Rust: `Plugins::add`.

 Remember to call `setup` on the plugin after adding it.
*>
fn bool Plugins.add(&self, PluginHandle handle)
{
	foreach (h : self.plugins) if (h.plugin.type == handle.plugin.type) return false;
	self.plugins.push(handle);
	return true;
}

<*
 The plugin of a type.
 @return? NOT_FOUND
*>
fn PluginHandle*? Plugins.get(&self, typeid type)
{
	foreach (&h : self.plugins) if (h.plugin.type == type) return h;
	return NOT_FOUND~;
}

<* Call `on_begin_pass` of all plugins. Rust: `PluginsOrdered::on_begin_pass`. *>
fn void Plugins.on_begin_pass(&self, Ui* ui)
{
	for (sz i = 0; i < self.plugins.len(); i++)
	{
		Plugin p = self.plugins[i].plugin;
		if (&p.on_begin_pass) p.on_begin_pass(ui);
	}
}
<* Call `on_end_pass` of all plugins. Rust: `PluginsOrdered::on_end_pass`. *>
fn void Plugins.on_end_pass(&self, Ui* ui)
{
	for (sz i = 0; i < self.plugins.len(); i++)
	{
		Plugin p = self.plugins[i].plugin;
		if (&p.on_end_pass) p.on_end_pass(ui);
	}
}
<* Call `input_hook` of all plugins. Rust: `PluginsOrdered::on_input`. *>
fn void Plugins.on_input(&self, Context* ctx, RawInput* input)
{
	for (sz i = 0; i < self.plugins.len(); i++)
	{
		Plugin p = self.plugins[i].plugin;
		if (&p.input_hook) p.input_hook(ctx, input);
	}
}
<* Call `output_hook` of all plugins. Rust: `PluginsOrdered::on_output`. *>
fn void Plugins.on_output(&self, Context* ctx, FullOutput* output)
{
	for (sz i = 0; i < self.plugins.len(); i++)
	{
		Plugin p = self.plugins[i].plugin;
		if (&p.output_hook) p.output_hook(ctx, output);
	}
}
<* Call `on_exit` of all plugins. Rust: `PluginsOrdered::on_exit`. *>
fn void Plugins.on_exit(&self, Context* ctx)
{
	for (sz i = 0; i < self.plugins.len(); i++)
	{
		Plugin p = self.plugins[i].plugin;
		if (&p.on_exit) p.on_exit(ctx);
	}
}
<* Call `on_widget_under_pointer` of all plugins. Rust: `PluginsOrdered::on_widget_under_pointer`. *>
fn void Plugins.on_widget_under_pointer(&self, Context* ctx, WidgetRect* widget)
{
	for (sz i = 0; i < self.plugins.len(); i++)
	{
		Plugin p = self.plugins[i].plugin;
		if (&p.on_widget_under_pointer) p.on_widget_under_pointer(ctx, widget);
	}
}

<* A callback run at the start or end of each pass with the pass's root Ui. Rust: `egui::plugin::ContextCallback`. *>
alias ContextCallback = UiFn;

<* A named callback with its captures. *>
struct NamedCallback @private
{
	String debug_name;
	ContextCallback cb;
	void* user;
}

<* The plugin behind `Context.on_begin_pass` / `on_end_pass` (crate-private in Rust: `CallbackPlugin`). *>
struct CallbackPlugin (Plugin)
{
	List{NamedCallback} on_begin_plugins;
	List{NamedCallback} on_end_plugins;
}

<* Rust: `Plugin::debug_name`. *>
fn String CallbackPlugin.debug_name(&self) @dynamic => "CallbackPlugins";
<* Run the begin-pass callbacks. *>
fn void CallbackPlugin.on_begin_pass(&self, Ui* ui) @dynamic
{
	foreach (c : self.on_begin_plugins) c.cb(ui, c.user);
}
<* Run the end-pass callbacks. *>
fn void CallbackPlugin.on_end_pass(&self, Ui* ui) @dynamic
{
	foreach (c : self.on_end_plugins) c.cb(ui, c.user);
}
<* Free the lists. *>
fn void CallbackPlugin.free(&self)
{
	self.on_begin_plugins.free();
	self.on_end_plugins.free();
}

// ---------------------------------------------------------------------------
// Context API

<*
 Register a plugin; it is copied to the heap and owned (and freed, with its `free` method if it has one) by the
 Context. Its `setup` is called. Rust: `Context::add_plugin`.

 Plugins are called in the order they are added.

 A plugin of the same type can only be added once (further calls with the same type will be ignored).
 This way it's convenient to add plugins in `eframe::run_simple_native`.
*>
macro void Context.add_plugin(&self, plugin)
{
	var $Type = $Typeof(plugin);
	Allocator allocator = self.plugins.allocator ?: mem;
	$Type* p = alloc::new(allocator, $Type, plugin);
	PluginHandle handle = { .plugin = p, .allocator = allocator };
	$if $defined(p.free):
		handle.drop = fn void(void* value) => (($Type*)value).free();
	$endif
	if (!self.plugins.add(handle))
	{
		handle.free();
		return;
	}
	if (&handle.plugin.setup) handle.plugin.setup(self);
}

<* The plugin of type `$Type`, or `NOT_FOUND`. Rust: `Context::plugin_opt`. *>
macro Context.plugin_opt(&self, $Type) => ($Type*)self.plugins.get($Type::typeid).plugin.ptr;

<* The plugin of type `$Type`, which must be registered. Rust: `Context::plugin`. *>
macro Context.plugin(&self, $Type) => self.plugin_opt($Type)!!;

<*
 A typed handle to the plugin of type `$Type`, which must be registered. Rust: `Context::plugin` (which returns a
 `TypedPluginHandle`; `Context.plugin($Type)` returns the plugin pointer directly).
*>
macro Context.typed_plugin(&self, $Type) => (typed_plugin::TypedPluginHandle{$Type}){ self.plugin($Type) };

<* The plugin of type `$Type`, registering a zero-initialized one first if needed. Rust: `Context::plugin_or_default`. *>
macro Context.plugin_or_default(&self, $Type)
{
	if (try p = self.plugin_opt($Type)) return p;
	$Type value;
	self.add_plugin(value);
	return self.plugin($Type);
}

<*
 Run `f` on the plugin of type `$Type`, if registered; returns whether it was. Rust: `Context::with_plugin`.
*>
macro bool Context.with_plugin(&self, $Type, f, void* user = null)
{
	if (try p = self.plugin_opt($Type))
	{
		f(p, user);
		return true;
	}
	return false;
}

<*
 Call the given callback `cb` (with `user`) at the start of each pass of each viewport, with the pass's root Ui.
 Rust: `Context::on_begin_pass`.

 This is a convenience wrapper around `Context.add_plugin`.
*>
fn void Context.on_begin_pass(&self, String debug_name, ContextCallback cb, void* user = null)
{
	CallbackPlugin* p = self.plugin_or_default(CallbackPlugin);
	if (!p.on_begin_plugins.allocator) p.on_begin_plugins.init(self.allocator);
	p.on_begin_plugins.push({ debug_name, cb, user });
}

<*
 Call the given callback `cb` (with `user`) at the end of each pass of each viewport, with the pass's root Ui.
 Rust: `Context::on_end_pass`.

 This is a convenience wrapper around `Context.add_plugin`.
*>
fn void Context.on_end_pass(&self, String debug_name, ContextCallback cb, void* user = null)
{
	CallbackPlugin* p = self.plugin_or_default(CallbackPlugin);
	if (!p.on_end_plugins.allocator) p.on_end_plugins.init(self.allocator);
	p.on_end_plugins.push({ debug_name, cb, user });
}

<*
 Notify all plugins that the integration is shutting down (runs their `on_exit`). Rust: `Context::on_exit`.

 Only the first call does anything. Integrations should call this before persisting `Memory` and before destroying their
 renderer and other resources.
*>
fn void Context.on_exit(&self)
{
	// Only the first call notifies the plugins, as in Rust.
	if (self.plugins.called_on_exit) return;
	self.plugins.called_on_exit = true;
	self.plugins.on_exit(self);
}

<* Register the built-in plugins (drag-and-drop); returns the drag-and-drop plugin. *>
fn DragAndDrop* Context.add_builtin_plugins(&self)
{
	DragAndDrop dnd;
	self.add_plugin(dnd);
	return self.plugin(DragAndDrop);
}

<* Typed access to a registered plugin (Rust: `TypedPluginHandle<P>` / `TypedPluginGuard<P>`). *>
module egui::typed_plugin <PluginType>;

<*
 A typed handle to a registered `Plugin`. Use `TypedPluginHandle.lock` to access the plugin.
 Get one with `Context.typed_plugin(PluginType)`. Rust: `egui::TypedPluginHandle`.
*>
struct TypedPluginHandle
{
	PluginType* plugin; // owned by the Context's plugin list
}

<*
 Lock the plugin for access. Returns a guard that dereferences to the plugin (`TypedPluginGuard.get`).
 The C3 Context is single-threaded, so this never blocks. Rust: `TypedPluginHandle::lock`.
*>
fn TypedPluginGuard TypedPluginHandle.lock(&self) => { self.plugin };

<* A guard that provides access to a `Plugin`. Rust: `egui::TypedPluginGuard`. *>
struct TypedPluginGuard
{
	PluginType* plugin;
}

<* The plugin. Rust: `Deref` / `DerefMut for TypedPluginGuard`. *>
fn PluginType* TypedPluginGuard.get(&self) => self.plugin;
