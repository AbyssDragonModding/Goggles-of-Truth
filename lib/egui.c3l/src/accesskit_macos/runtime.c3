<*
 accesskit_macos: the Objective-C runtime and AppKit functions the adapter needs beyond egui_cocoa::objc (Rust: what
 `objc2`, `objc2-foundation` and `objc2-app-kit` provide): associated objects, `object_setClass` (dynamic
 subclassing), weak references, `objc_msgSendSuper`, `NSAccessibilityPostNotification*`, the exported AppKit string
 constants, and helpers that make Foundation objects (NSArray, NSNumber, NSString).

 Like egui_cocoa, nothing is linked: everything is resolved with dlsym from the libraries egui_cocoa::objc opened.
 Everything here must be used on the main thread.
*>
module accesskit_macos @feat(MACOS);
import std::os, egui_cocoa::objc;

alias GetAssociatedObjectFn = fn ObjcId(ObjcId object, void* key);
alias SetAssociatedObjectFn = fn void(ObjcId object, void* key, ObjcId value, uptr policy);
alias ObjectSetClassFn = fn ObjcClass(ObjcId object, ObjcClass cls);
alias ObjectGetClassFn = fn ObjcClass(ObjcId object);
alias ClassGetSuperclassFn = fn ObjcClass(ObjcClass cls);
alias ClassGetNameFn = fn ZString(ObjcClass cls);
alias SelGetNameFn = fn ZString(ObjcSel sel);
alias InitWeakFn = fn ObjcId(ObjcId* location, ObjcId value);
alias LoadWeakRetainedFn = fn ObjcId(ObjcId* location);
alias DestroyWeakFn = fn void(ObjcId* location);
alias PostNotificationFn = fn void(ObjcId element, ObjcId notification);
alias PostNotificationWithUserInfoFn = fn void(ObjcId element, ObjcId notification, ObjcId user_info);

<* `OBJC_ASSOCIATION_RETAIN_NONATOMIC` *>
const uptr OBJC_ASSOCIATION_RETAIN_NONATOMIC = 1;

<* `struct objc_super`: the receiver and the class where the method search starts. *>
struct ObjcSuper
{
	ObjcId receiver;
	ObjcClass super_class;
}

// objc_msgSend / objc_msgSendSuper signatures used by the adapter (receiver, selector, arguments...)
alias MsgIdBool = fn ObjcId(ObjcId, ObjcSel, bool);
alias MsgIdFloat = fn ObjcId(ObjcId, ObjcSel, float);
alias MsgIdDouble4 = fn ObjcId(ObjcId, ObjcSel, double, double, double, double);
alias MsgPointPoint = fn NSPoint(ObjcId, ObjcSel, NSPoint);
alias MsgVoidIdId = fn void(ObjcId, ObjcSel, ObjcId, ObjcId);
alias MsgSuperId = fn ObjcId(ObjcSuper*, ObjcSel);
alias MsgSuperIdPoint = fn ObjcId(ObjcSuper*, ObjcSel, NSPoint);
alias MsgSuperVoid = fn void(ObjcSuper*, ObjcSel);

<* The extra runtime functions, loaded by `load_runtime`. *>
struct AxRuntime
{
	bool loaded;
	bool attempted;
	GetAssociatedObjectFn get_associated_object;
	SetAssociatedObjectFn set_associated_object;
	ObjectSetClassFn object_set_class;
	ObjectGetClassFn object_get_class;
	ClassGetSuperclassFn class_get_superclass;
	ClassGetNameFn class_get_name;
	SelGetNameFn sel_get_name;
	InitWeakFn init_weak;
	LoadWeakRetainedFn load_weak_retained;
	DestroyWeakFn destroy_weak;
	PostNotificationFn post_notification;
	PostNotificationWithUserInfoFn post_notification_with_user_info;
	void* msg_send_super;
}

AxRuntime g_ax @local;

<* The Objective-C runtime, AppKit or one of the functions the adapter needs is missing. *>
excuse ACCESSIBILITY_UNAVAILABLE;

<*
 Load egui_cocoa::objc and the functions above (idempotent).
 @return? ACCESSIBILITY_UNAVAILABLE
*>
fn void? load_runtime()
{
	if (g_ax.loaded) return;
	if (g_ax.attempted) return ACCESSIBILITY_UNAVAILABLE~;
	g_ax.attempted = true;
	if (catch objc::load()) return ACCESSIBILITY_UNAVAILABLE~;
	DylibHandle o = objc::g_rt.libobjc;
	g_ax.get_associated_object = (GetAssociatedObjectFn)os::dlsym(o, "objc_getAssociatedObject");
	g_ax.set_associated_object = (SetAssociatedObjectFn)os::dlsym(o, "objc_setAssociatedObject");
	g_ax.object_set_class = (ObjectSetClassFn)os::dlsym(o, "object_setClass");
	g_ax.object_get_class = (ObjectGetClassFn)os::dlsym(o, "object_getClass");
	g_ax.class_get_superclass = (ClassGetSuperclassFn)os::dlsym(o, "class_getSuperclass");
	g_ax.class_get_name = (ClassGetNameFn)os::dlsym(o, "class_getName");
	g_ax.sel_get_name = (SelGetNameFn)os::dlsym(o, "sel_getName");
	g_ax.init_weak = (InitWeakFn)os::dlsym(o, "objc_initWeak");
	g_ax.load_weak_retained = (LoadWeakRetainedFn)os::dlsym(o, "objc_loadWeakRetained");
	g_ax.destroy_weak = (DestroyWeakFn)os::dlsym(o, "objc_destroyWeak");
	g_ax.msg_send_super = os::dlsym(o, "objc_msgSendSuper");
	DylibHandle appkit = objc::g_rt.appkit;
	g_ax.post_notification = (PostNotificationFn)os::dlsym(appkit, "NSAccessibilityPostNotification");
	g_ax.post_notification_with_user_info = (PostNotificationWithUserInfoFn)os::dlsym(appkit, "NSAccessibilityPostNotificationWithUserInfo");
	if (!g_ax.get_associated_object || !g_ax.set_associated_object || !g_ax.object_set_class || !g_ax.object_get_class
	    || !g_ax.class_get_superclass || !g_ax.class_get_name || !g_ax.sel_get_name || !g_ax.init_weak
	    || !g_ax.load_weak_retained || !g_ax.destroy_weak || !g_ax.msg_send_super || !g_ax.post_notification
	    || !g_ax.post_notification_with_user_info || !objc::class_named("NSAccessibilityElement"))
	{
		return ACCESSIBILITY_UNAVAILABLE~;
	}
	g_ax.loaded = true;
}

<* Send `$sel` to the implementation in `cls` (or its superclasses) for `receiver` (objc_msgSendSuper). *>
macro msg_super($Fn, ObjcId receiver, ObjcClass cls, ZString $sel, ...)
{
	ObjcSuper sup = { receiver, cls };
	return (($Fn)g_ax.msg_send_super)(&sup, objc::@sel($sel), ...$vaarg);
}

<* `objc_getAssociatedObject` *>
fn ObjcId get_associated_object(ObjcId object, void* key) => g_ax.get_associated_object(object, key);
<* `objc_setAssociatedObject` with OBJC_ASSOCIATION_RETAIN_NONATOMIC *>
fn void set_associated_object(ObjcId object, void* key, ObjcId value)
	=> g_ax.set_associated_object(object, key, value, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
<* The runtime class of an object (`object_getClass`), which sees the subclass key-value observing hides. *>
fn ObjcClass runtime_class(ObjcId object) => g_ax.object_get_class(object);
<* `object_setClass` *>
fn void set_class(ObjcId object, ObjcClass cls) => (void)g_ax.object_set_class(object, cls);
<* `class_getSuperclass` *>
fn ObjcClass superclass_of(ObjcClass cls) => cls ? g_ax.class_get_superclass(cls) : null;
<* `class_getName` *>
fn ZString class_name(ObjcClass cls) => g_ax.class_get_name(cls);
<* `objc_initWeak` *>
fn void init_weak(ObjcId* location, ObjcId obj) => (void)g_ax.init_weak(location, obj);
<* `sel_getName` *>
fn String selector_name(ObjcSel sel) => sel ? g_ax.sel_get_name(sel).str_view() : "";

<* Post an NSAccessibility notification for `element` (`notification` is an NSString). *>
fn void post_notification(ObjcId element, ObjcId notification)
{
	if (element && notification) g_ax.post_notification(element, notification);
}

<* Post an NSAccessibility notification with a user info dictionary. *>
fn void post_notification_with_user_info(ObjcId element, ObjcId notification, ObjcId user_info)
{
	if (element && notification) g_ax.post_notification_with_user_info(element, notification, user_info);
}

<*
 The value of the exported AppKit `NSString *` constant `symbol`, or an NSString with `fallback` if AppKit lacks it
 (retained forever; look it up once per call site with `@appkit_string`).
*>
fn ObjcId appkit_string(ZString symbol, String fallback)
{
	ObjcId* constant = (ObjcId*)os::dlsym(objc::g_rt.appkit, symbol);
	ObjcId value = constant && *constant ? *constant : objc::ns_string(fallback);
	objc::retain(value);
	return value;
}

<* `appkit_string`, cached per call site. *>
macro ObjcId @appkit_string(ZString $symbol, String $fallback)
{
	static ObjcId s;
	if (!s) s = appkit_string($symbol, $fallback);
	return s;
}

<* The NSString of a notification (cached). *>
fn ObjcId Notification.ns_string(self)
{
	static ObjcId[Notification::len] cache;
	if (!cache[self.ordinal]) cache[self.ordinal] = appkit_string(self.appkit_symbol, self.ns_name);
	return cache[self.ordinal];
}

<* Retain and autorelease `obj`: return a borrowed object to AppKit (Rust: `Id::autorelease_return` of a clone). *>
fn ObjcId retain_autorelease(ObjcId obj)
{
	if (!obj) return null;
	objc::msg(MsgId, obj, "retain");
	return objc::msg(MsgId, obj, "autorelease");
}

<* An autoreleased NSArray of `objects`. *>
fn ObjcId ns_array(ObjcId[] objects)
{
	return objc::msg(MsgIdPtrULong, objc::@class("NSArray"), "arrayWithObjects:count:", (void*)objects.ptr, (ulong)objects.len);
}

<* An autoreleased NSNumber with a BOOL. *>
fn ObjcId ns_number_bool(bool value) => objc::msg(MsgIdBool, objc::@class("NSNumber"), "numberWithBool:", value);
<* An autoreleased NSNumber with a double. *>
fn ObjcId ns_number_double(double value) => objc::msg(MsgIdDouble, objc::@class("NSNumber"), "numberWithDouble:", value);
<* An autoreleased NSNumber with a float. *>
fn ObjcId ns_number_float(float value) => objc::msg(MsgIdFloat, objc::@class("NSNumber"), "numberWithFloat:", value);
<* An autoreleased NSNumber with an NSInteger. *>
fn ObjcId ns_number_long(long value) => objc::msg(MsgIdLong, objc::@class("NSNumber"), "numberWithInteger:", value);

<* An autoreleased NSString, or nil for an empty optional. *>
macro ObjcId @ns_string_or_nil(#value)
{
	if (try value = #value) return objc::ns_string(value);
	return null;
}

<* `[obj isKindOfClass:cls]` *>
fn bool is_kind_of(ObjcId obj, ObjcClass cls) => obj && cls && objc::msg(MsgBoolId, obj, "isKindOfClass:", (ObjcId)cls);

// ---------------------------------------------------------------------------------------------------------------------
// WeakId

<*
 A zeroing weak reference to an Objective-C object (Rust: `objc2::rc::WeakId`). The slot lives on the heap (the
 runtime keeps its address); free with `free`.
*>
struct WeakId
{
	ObjcId* slot;
	Allocator allocator;
}


<* The object, autoreleased, or null if it was deallocated (Rust: `WeakId::load`). *>
fn ObjcId WeakId.load(&self)
{
	if (!self.slot) return null;
	ObjcId obj = g_ax.load_weak_retained(self.slot);
	return obj ? objc::msg(MsgId, obj, "autorelease") : null;
}

<* Another weak reference to the same object (Rust: `Clone for WeakId`). *>
fn WeakId WeakId.clone(&self, Allocator allocator = mem)
{
	ObjcId obj = self.slot ? g_ax.load_weak_retained(self.slot) : null;
	WeakId copy = weak_id::new(obj, allocator);
	objc::release(obj);
	return copy;
}

<* Drop the weak reference. *>
fn void WeakId.free(&self)
{
	if (!self.slot) return;
	g_ax.destroy_weak(self.slot);
	alloc::free(self.allocator, self.slot);
	self.slot = null;
}

module accesskit_macos::weak_id @feat(MACOS);
import accesskit_macos, egui_cocoa::objc;

<* A weak reference to `obj` (Rust: `WeakId::from_id`). *>
fn WeakId new(ObjcId obj, Allocator allocator = mem)
{
	WeakId weak = { alloc::new(allocator, ObjcId), allocator };
	*weak.slot = null;
	accesskit_macos::init_weak(weak.slot, obj);
	return weak;
}
