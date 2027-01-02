<*
 accesskit_macos: subclass.rs (`SubclassingAdapter`) and patch.rs (`add_focus_forwarder_to_window_class`).

 `SubclassingAdapter` uses dynamic Objective-C subclassing to implement the NSView accessibility methods
 (`accessibilityChildren`, `accessibilityFocusedUIElement`, `accessibilityHitTest:`) when normal subclassing isn't an
 option: the view's class is swapped (object_setClass) for a runtime-created subclass `AccessKitSubclassOf<Class>`
 that adds those methods, and the adapter's state hangs off the view as an associated object.

 C3: the associated object is an `AccessKitSubclassAssociatedObject` (NSObject subclass) whose instance variable
 points to the `AssociatedState` the `SubclassingAdapter` owns. Rust panics when the view already has an adapter or
 is already observed with key-value observing; here those are faults.
*>
module accesskit_macos @feat(MACOS);
import accesskit, egui_cocoa::objc, std::collections::list;

alias TreeUpdate @local = accesskit::TreeUpdate;
alias ActionHandler @local = accesskit::ActionHandler;
alias ActivationHandler @local = accesskit::ActivationHandler;

<* A subclassing adapter is already installed on the view (Rust panics). *>
excuse ALREADY_INSTANTIATED;
<* The view is already observed with key-value observing: create the adapter before anything observes it (Rust panics). *>
excuse KEY_VALUE_OBSERVED;
<* The window has no content view (Rust panics). *>
excuse NO_CONTENT_VIEW;
<* A class could not be created, or a method could not be added to it (Rust panics). *>
excuse SUBCLASS_FAILED;

<* A dynamic subclass and the class it was made from. *>
struct SubclassEntry
{
	ObjcClass prev_class;
	ObjcClass subclass;
}

<* Every subclass made so far (Rust: `SUBCLASSES`); classes live as long as the process, and so does this list. *>
List{SubclassEntry} g_subclasses @local;

char g_associated_object_key @local;

<* The key of the associated object (Rust: `associated_object_key`). *>
fn void* associated_object_key() => &g_associated_object_key;

<* What the view's associated object points to (Rust: `AssociatedObjectState` + `AssociatedObjectIvars`). *>
struct AssociatedState
{
	Adapter adapter;
	ActivationHandler activation_handler;
	ObjcClass prev_class;
}

ObjcClass g_associated_class @local;
sz g_associated_ivar_offset @local;

<* The AssociatedState of a view, if a subclassing adapter is installed on it (Rust: `associated_object`). *>
fn AssociatedState* associated_state(ObjcId view) @local
{
	ObjcId associated = get_associated_object(view, associated_object_key());
	if (!associated) return null;
	return objc::get_ptr_ivar(associated, g_associated_ivar_offset);
}

// Key-value observing may have subclassed our subclass in turn.
<*
 The dynamic subclass entry of the view's class or of one of its superclasses (Rust: `installed_subclass`).
 @return? NOT_FOUND
*>
fn SubclassEntry*? installed_subclass(ObjcId view)
{
	ObjcClass cls = runtime_class(view);
	while (cls)
	{
		foreach (&entry : g_subclasses)
		{
			if (entry.subclass == cls) return entry;
		}
		cls = superclass_of(cls);
	}
	return NOT_FOUND~;
}

fn ObjcClass prev_class(ObjcId view) @local
{
	if (try entry = installed_subclass(view)) return entry.prev_class;
	return objc::class_named("NSView");
}

// Some view classes, like the one in winit 0.27, assume that they are the
// lowest subclass, and call [self superclass] to get their superclass.
// Give them the answer they need.
fn ObjcClass subclass_superclass(ObjcId this, ObjcSel cmd) @local
{
	AssociatedState* state = associated_state(this);
	ObjcClass prev = state ? state.prev_class : prev_class(this);
	return superclass_of(prev);
}

fn ObjcId subclass_children(ObjcId this, ObjcSel cmd) @local
{
	AssociatedState* state = associated_state(this);
	if (!state) return msg_super(MsgSuperId, this, prev_class(this), "accessibilityChildren");
	return state.adapter.view_children(state.activation_handler);
}

fn ObjcId subclass_focus(ObjcId this, ObjcSel cmd) @local
{
	AssociatedState* state = associated_state(this);
	if (!state) return msg_super(MsgSuperId, this, prev_class(this), "accessibilityFocusedUIElement");
	return state.adapter.focus(state.activation_handler);
}

fn ObjcId subclass_hit_test(ObjcId this, ObjcSel cmd, NSPoint point) @local
{
	AssociatedState* state = associated_state(this);
	if (!state) return msg_super(MsgSuperIdPoint, this, prev_class(this), "accessibilityHitTest:", point);
	return state.adapter.hit_test(point, state.activation_handler);
}

<*
 The dynamic subclass of `prev_class`, made on first use (Rust: `subclass_of`).
 @return? SUBCLASS_FAILED
*>
fn ObjcClass? subclass_of(ObjcClass prev_class)
{
	foreach (&entry : g_subclasses)
	{
		if (entry.prev_class == prev_class) return entry.subclass;
	}
	@pool()
	{
		ZString name = string::tformat_zstr("AccessKitSubclassOf%s", class_name(prev_class));
		ObjcClass cls = objc::g_rt.allocate_class_pair(prev_class, name, 0);
		if (!cls) return SUBCLASS_FAILED~;
		objc::add_method(cls, "superclass", (ObjcImp)&subclass_superclass, "#@:");
		objc::add_method(cls, "accessibilityChildren", (ObjcImp)&subclass_children, "@@:");
		objc::add_method(cls, "accessibilityFocusedUIElement", (ObjcImp)&subclass_focus, "@@:");
		objc::add_method(cls, "accessibilityHitTest:", (ObjcImp)&subclass_hit_test, "@@:{CGPoint=dd}");
		objc::g_rt.register_class_pair(cls);
		if (!g_subclasses.allocator) g_subclasses.init(mem);
		g_subclasses.push({ prev_class, cls });
		return cls;
	};
}

<*
 Uses dynamic Objective-C subclassing to implement the `NSView` accessibility methods when normal subclassing isn't
 an option (Rust: `accesskit_macos::SubclassingAdapter`). Made by `subclassing_adapter::new` / `for_window`, freed
 with `free`.
*>
struct SubclassingAdapter
{
	<* The view, retained. *>
	ObjcId view;
	<* The associated object, retained. *>
	ObjcId associated;
	<* Owned; allocated with `allocator`. *>
	AssociatedState* state;
	Allocator allocator;
}

<*
 If and only if the tree has been initialized, apply `update` (borrowed). Note: If the caller's implementation of
 `ActivationHandler.request_initial_tree` initially failed (Rust: returned `None`), the update must contain a full
 tree. Rust: `SubclassingAdapter::update_if_active`.

 If a `QueuedEvents` is returned, the caller must call `QueuedEvents.raise` on it.
 @return? NOT_FOUND : "the adapter is inactive"
*>
fn QueuedEvents? SubclassingAdapter.update_if_active(&self, TreeUpdate* update) => self.state.adapter.update_if_active(update);

<*
 Update the tree state based on whether the window is focused (Rust: `SubclassingAdapter::update_view_focus_state`).

 If a `QueuedEvents` is returned, the caller must call `QueuedEvents.raise` on it.
 @return? NOT_FOUND : "the adapter is not active"
*>
fn QueuedEvents? SubclassingAdapter.update_view_focus_state(&self, bool is_focused)
	=> self.state.adapter.update_view_focus_state(is_focused);

<* Remove the adapter from the view and free it (Rust: `Drop for SubclassingAdapter`). *>
fn void SubclassingAdapter.free(&self)
{
	if (!self.view) return;
	void* pool = objc::pool_push();
	defer objc::pool_pop(pool);
	ObjcClass prev = self.state.prev_class;
	set_associated_object(self.view, associated_object_key(), null);
	// Key-value observing may have subclassed our subclass in turn
	// (AppKit observes the first responder), and resetting the class
	// would then break those observers. Our subclass is harmless
	// without the associated object.
	ObjcClass current = runtime_class(self.view);
	foreach (&entry : g_subclasses)
	{
		if (entry.subclass == current)
		{
			set_class(self.view, prev);
			break;
		}
	}
	objc::set_ptr_ivar(self.associated, g_associated_ivar_offset, null);
	self.state.adapter.free();
	alloc::free(self.allocator, self.state);
	objc::release(self.associated);
	objc::release(self.view);
	*self = {};
}

<*
 Modifies the specified class, which must be a subclass of `NSWindow`, to include an `accessibilityFocusedUIElement`
 method that calls the corresponding method on the window's content view. This is needed for windowing libraries
 such as SDL that place the keyboard focus directly on the window rather than the content view.

 The caller must ensure that the code of this module is never unloaded from the application process, since it's not
 possible to reverse this operation. Rust: `add_focus_forwarder_to_window_class`.
 @return? SUBCLASS_FAILED : "the class does not exist, or already has its own `accessibilityFocusedUIElement`"
 @return? ACCESSIBILITY_UNAVAILABLE
*>
fn void? add_focus_forwarder_to_window_class(String class_name)
{
	load_runtime()!;
	@pool()
	{
		ObjcClass cls = objc::class_named(class_name.zstr_tcopy());
		if (!cls) return SUBCLASS_FAILED~;
		if (!objc::g_rt.add_method(cls, objc::sel("accessibilityFocusedUIElement"), (ObjcImp)&focus_forwarder, "@@:")) return SUBCLASS_FAILED~;
	};
}

fn ObjcId focus_forwarder(ObjcId this, ObjcSel cmd) @local
{
	ObjcId view = objc::msg(MsgId, this, "contentView");
	return view ? objc::msg(MsgId, view, "accessibilityFocusedUIElement") : null;
}

<*
 The `AccessKitSubclassAssociatedObject` class, registered on first use (Rust: `declare_class!(AssociatedObject)`).
 @return? SUBCLASS_FAILED
*>
fn ObjcClass? associated_object_class()
{
	if (g_associated_class) return g_associated_class;
	g_associated_class = (objc::define_class("NSObject", "AccessKitSubclassAssociatedObject", "accessKitState", &g_associated_ivar_offset, fn void(ObjcClass cls) {}) ?? SUBCLASS_FAILED~)!;
	return g_associated_class;
}

<* The byte offset of the associated object's instance variable. *>
fn sz associated_ivar_offset() => g_associated_ivar_offset;

module accesskit_macos::subclassing_adapter @feat(MACOS);
import accesskit_macos, accesskit, egui_cocoa::objc;

<*
 Create an adapter that dynamically subclasses the specified view (an NSView*). This must be done before the view is
 shown or focused for the first time, and before anything observes the view with key-value observing.

 The action handler will always be called on the main thread. Both handlers are borrowed: they must outlive the
 adapter. Rust: `SubclassingAdapter::new`.
 @return? accesskit_macos::ALREADY_INSTANTIATED, accesskit_macos::KEY_VALUE_OBSERVED, accesskit_macos::SUBCLASS_FAILED, accesskit_macos::ACCESSIBILITY_UNAVAILABLE, accesskit_macos::NO_CONTENT_VIEW : "`view` is null"
*>
fn SubclassingAdapter? new(ObjcId view, accesskit::ActivationHandler activation_handler, accesskit::ActionHandler action_handler,
	Allocator allocator = mem)
{
	accesskit_macos::load_runtime()!;
	if (!view) return accesskit_macos::NO_CONTENT_VIEW~;
	return new_internal(allocator, view, activation_handler, action_handler);
}

<*
 Create an adapter that dynamically subclasses the content view of the specified window (an NSWindow*).
 Rust: `SubclassingAdapter::for_window`.
 @return? accesskit_macos::NO_CONTENT_VIEW, accesskit_macos::ALREADY_INSTANTIATED, accesskit_macos::KEY_VALUE_OBSERVED, accesskit_macos::SUBCLASS_FAILED, accesskit_macos::ACCESSIBILITY_UNAVAILABLE
*>
fn SubclassingAdapter? for_window(ObjcId window, accesskit::ActivationHandler activation_handler,
	accesskit::ActionHandler action_handler, Allocator allocator = mem)
{
	accesskit_macos::load_runtime()!;
	ObjcId view = window ? objc::msg(MsgId, window, "contentView") : null;
	if (!view) return accesskit_macos::NO_CONTENT_VIEW~;
	return new_internal(allocator, view, activation_handler, action_handler);
}

fn SubclassingAdapter? new_internal(Allocator allocator, ObjcId view,
	accesskit::ActivationHandler activation_handler, accesskit::ActionHandler action_handler) @private
{
	if (accesskit_macos::get_associated_object(view, accesskit_macos::associated_object_key())) return accesskit_macos::ALREADY_INSTANTIATED~;
	// A previous adapter may have left its subclass on the view,
	// if key-value observing had subclassed it in turn.
	SubclassEntry*? installed = accesskit_macos::installed_subclass(view);
	if (catch installed)
	{
		// Key-value observing crashes when it adds or removes an observer
		// while our subclass sits on top of its own.
		ObjcClass reported_class = objc::msg(MsgId, view, "class");
		if (reported_class != accesskit_macos::runtime_class(view)) return accesskit_macos::KEY_VALUE_OBSERVED~;
	}
	ObjcClass associated_class = accesskit_macos::associated_object_class()!;
	ObjcClass prev;
	ObjcClass subclass;
	if (try installed)
	{
		prev = installed.prev_class;
		subclass = installed.subclass;
	}
	else
	{
		prev = accesskit_macos::runtime_class(view);
		subclass = accesskit_macos::subclass_of(prev)!;
	}
	Adapter adapter = adapter::new(view, false, action_handler, allocator)!;
	AssociatedState* state = alloc::new(allocator, AssociatedState);
	*state = { .adapter = adapter, .activation_handler = activation_handler, .prev_class = prev };
	ObjcId associated = objc::msg(MsgId, objc::msg(MsgId, associated_class, "alloc"), "init");
	if (!associated)
	{
		state.adapter.free();
		alloc::free(allocator, state);
		return accesskit_macos::SUBCLASS_FAILED~;
	}
	objc::set_ptr_ivar(associated, accesskit_macos::associated_ivar_offset(), state);
	accesskit_macos::set_associated_object(view, accesskit_macos::associated_object_key(), associated);
	// Changing the view's class is only safe because
	// the subclass doesn't add any instance variables;
	// it uses an associated object instead.
	if (!@ok(installed)) accesskit_macos::set_class(view, subclass);
	objc::retain(view);
	return { .view = view, .associated = associated, .state = state, .allocator = allocator };
}
