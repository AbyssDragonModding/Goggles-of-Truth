<*
 egui_cocoa::objc - the Objective-C runtime, loaded at run time with dlopen/dlsym.

 Nothing here links against a framework: libobjc, Foundation, AppKit and QuartzCore are
 opened by `load()`, and `objc_msgSend` is always called through a function pointer cast to
 the exact C signature of the method (never variadic), which is what the Apple ABI requires.

 Message sends:
 ```
 ObjcId window = objc::msg(MsgId, objc::@class("NSWindow"), "alloc");
 objc::msg(MsgVoidBool, view, "setWantsLayer:", true);
 NSRect bounds = objc::msg_rect(view, "bounds");      // struct return: _stret on x86_64
 ```
 Only 64-bit macOS is supported (x86_64 and arm64): CGFloat = double, NSInteger = long.
*>
module egui_cocoa::objc @feat(MACOS);
import std::os;

<* Objective-C runtime types. *>
alias ObjcId = void*;
alias ObjcSel = void*;
alias ObjcClass = void*;
alias ObjcImp = void*;
alias NSInteger = long;
alias NSUInteger = ulong;
alias CGFloat = double;

<* NSPoint *>
struct NSPoint
{
	CGFloat x;
	CGFloat y;
}

<* NSSize *>
struct NSSize
{
	CGFloat width;
	CGFloat height;
}

<* NSRect *>
struct NSRect
{
	NSPoint origin;
	NSSize size;
}

<* NSRange: a range of UTF-16 code units in an NSString. *>
struct NSRange
{
	NSUInteger location;
	NSUInteger length;
}

<* NSNotFound (NSIntegerMax) *>
const NSUInteger NS_NOT_FOUND = (NSUInteger)long::max;

<* NSUTF8StringEncoding *>
const NSUInteger NS_UTF8_STRING_ENCODING = 4;

// ---- runtime entry points (C functions of libobjc)
<* Objective-C runtime function types. *>
alias GetClassFn = fn ObjcClass(ZString name);
alias RegisterSelFn = fn ObjcSel(ZString name);
alias AllocateClassPairFn = fn ObjcClass(ObjcClass superclass, ZString name, sz extra_bytes);
alias RegisterClassPairFn = fn void(ObjcClass cls);
alias AddMethodFn = fn bool(ObjcClass cls, ObjcSel name, ObjcImp imp, ZString types);
alias AddIvarFn = fn bool(ObjcClass cls, ZString name, sz size, char log2_alignment, ZString types);
alias GetInstanceVariableFn = fn void*(ObjcClass cls, ZString name);
alias IvarGetOffsetFn = fn sz(void* ivar);
alias PoolPushFn = fn void*();
alias PoolPopFn = fn void(void* pool);
alias GetProtocolFn = fn void*(ZString name);
alias AddProtocolFn = fn bool(ObjcClass cls, void* protocol);

// ---- objc_msgSend signatures (receiver, selector, arguments...)
<* objc_msgSend cast to the signature of each message used. *>
alias MsgId = fn ObjcId(ObjcId, ObjcSel);
alias MsgIdId = fn ObjcId(ObjcId, ObjcSel, ObjcId);
alias MsgIdIdId = fn ObjcId(ObjcId, ObjcSel, ObjcId, ObjcId);
alias MsgIdIdSelId = fn ObjcId(ObjcId, ObjcSel, ObjcId, ObjcSel, ObjcId);
alias MsgIdLong = fn ObjcId(ObjcId, ObjcSel, NSInteger);
alias MsgIdDouble = fn ObjcId(ObjcId, ObjcSel, double);
alias MsgIdZString = fn ObjcId(ObjcId, ObjcSel, ZString);
alias MsgIdRect = fn ObjcId(ObjcId, ObjcSel, NSRect);
alias MsgIdBytes = fn ObjcId(ObjcId, ObjcSel, void*, NSUInteger, NSUInteger);
alias MsgIdInitWindow = fn ObjcId(ObjcId, ObjcSel, NSRect, NSUInteger, NSUInteger, bool);
alias MsgIdInitTracking = fn ObjcId(ObjcId, ObjcSel, NSRect, NSUInteger, ObjcId, ObjcId);
alias MsgIdNextEvent = fn ObjcId(ObjcId, ObjcSel, NSUInteger, ObjcId, ObjcId, bool);
alias MsgIdOtherEvent = fn ObjcId(ObjcId, ObjcSel, NSUInteger, NSPoint, NSUInteger, double, NSInteger, ObjcId, short, NSInteger, NSInteger);
alias MsgVoid = fn void(ObjcId, ObjcSel);
alias MsgVoidId = fn void(ObjcId, ObjcSel, ObjcId);
alias MsgVoidIdBool = fn void(ObjcId, ObjcSel, ObjcId, bool);
alias MsgVoidBool = fn void(ObjcId, ObjcSel, bool);
alias MsgVoidDouble = fn void(ObjcId, ObjcSel, double);
alias MsgVoidSize = fn void(ObjcId, ObjcSel, NSSize);
alias MsgVoidPoint = fn void(ObjcId, ObjcSel, NSPoint);
alias MsgBool = fn bool(ObjcId, ObjcSel);
alias MsgBoolId = fn bool(ObjcId, ObjcSel, ObjcId);
alias MsgBoolSel = fn bool(ObjcId, ObjcSel, ObjcSel);
alias MsgBoolLong = fn bool(ObjcId, ObjcSel, NSInteger);
alias MsgBoolIdId = fn bool(ObjcId, ObjcSel, ObjcId, ObjcId);
alias MsgDouble = fn double(ObjcId, ObjcSel);
alias MsgULong = fn NSUInteger(ObjcId, ObjcSel);
alias MsgLong = fn NSInteger(ObjcId, ObjcSel);
alias MsgUShort = fn ushort(ObjcId, ObjcSel);
alias MsgZString = fn ZString(ObjcId, ObjcSel);
alias MsgPoint = fn NSPoint(ObjcId, ObjcSel);
alias MsgPointPointId = fn NSPoint(ObjcId, ObjcSel, NSPoint, ObjcId);
alias MsgRect = fn NSRect(ObjcId, ObjcSel);
alias MsgRectRect = fn NSRect(ObjcId, ObjcSel, NSRect);
alias MsgRectRectId = fn NSRect(ObjcId, ObjcSel, NSRect, ObjcId);
alias MsgPtr = fn void*(ObjcId, ObjcSel);
alias MsgIdULong = fn ObjcId(ObjcId, ObjcSel, NSUInteger);
alias MsgIdSize = fn ObjcId(ObjcId, ObjcSel, NSSize);
alias MsgIdIdPoint = fn ObjcId(ObjcId, ObjcSel, ObjcId, NSPoint);
alias MsgIdPtrULong = fn ObjcId(ObjcId, ObjcSel, void*, NSUInteger);
alias MsgIdULongId = fn ObjcId(ObjcId, ObjcSel, NSUInteger, ObjcId);
alias MsgULongULong = fn NSUInteger(ObjcId, ObjcSel, NSUInteger);
<* NSBitmapImageRep initWithBitmapDataPlanes:pixelsWide:pixelsHigh:bitsPerSample:samplesPerPixel:hasAlpha:isPlanar:colorSpaceName:bytesPerRow:bitsPerPixel: *>
alias MsgIdBitmapRep = fn ObjcId(ObjcId, ObjcSel, char**, NSInteger, NSInteger, NSInteger, NSInteger, bool, bool, ObjcId, NSInteger, NSInteger);

<* The Objective-C runtime and frameworks, loaded at runtime. *>
struct Runtime
{
	bool loaded;
	bool attempted;
	DylibHandle libobjc;
	DylibHandle foundation;
	DylibHandle appkit;
	DylibHandle quartz_core;
	GetClassFn get_class;
	RegisterSelFn register_sel;
	AllocateClassPairFn allocate_class_pair;
	RegisterClassPairFn register_class_pair;
	AddMethodFn add_method;
	AddIvarFn add_ivar;
	GetInstanceVariableFn get_instance_variable;
	IvarGetOffsetFn ivar_get_offset;
	PoolPushFn pool_push;
	PoolPopFn pool_pop;
	GetProtocolFn get_protocol; // objc_getProtocol (optional)
	AddProtocolFn add_protocol; // class_addProtocol (optional)
	void* msg_send;
	void* msg_send_stret;     // x86_64 only (struct returns > 16 bytes)
	ObjcId default_run_loop_mode; // NSDefaultRunLoopMode
	ObjcId pasteboard_type_string; // NSPasteboardTypeString (null: use the UTI literal)
}

<* The loaded runtime. *>
Runtime g_rt;

<* libobjc or a framework could not be loaded, or misses a required symbol. *>
excuse OBJC_RUNTIME_UNAVAILABLE;
<* An Objective-C class could not be created or lacks its ivar. *>
excuse CLASS_DEFINITION_FAILED;

<*
 Open libobjc and the frameworks and resolve every runtime function. Idempotent; fails
 (also on later calls) if anything is missing.
 @return? OBJC_RUNTIME_UNAVAILABLE
*>
fn void? load()
{
	if (g_rt.loaded) return;
	if (g_rt.attempted) return OBJC_RUNTIME_UNAVAILABLE~;
	g_rt.attempted = true;

	g_rt.libobjc = os::dlopen("/usr/lib/libobjc.A.dylib");
	g_rt.foundation = os::dlopen("/System/Library/Frameworks/Foundation.framework/Foundation");
	g_rt.appkit = os::dlopen("/System/Library/Frameworks/AppKit.framework/AppKit");
	g_rt.quartz_core = os::dlopen("/System/Library/Frameworks/QuartzCore.framework/QuartzCore");
	if (!g_rt.libobjc || !g_rt.foundation || !g_rt.appkit || !g_rt.quartz_core) return OBJC_RUNTIME_UNAVAILABLE~;

	DylibHandle o = g_rt.libobjc;
	g_rt.get_class = (GetClassFn)os::dlsym(o, "objc_getClass");
	g_rt.register_sel = (RegisterSelFn)os::dlsym(o, "sel_registerName");
	g_rt.allocate_class_pair = (AllocateClassPairFn)os::dlsym(o, "objc_allocateClassPair");
	g_rt.register_class_pair = (RegisterClassPairFn)os::dlsym(o, "objc_registerClassPair");
	g_rt.add_method = (AddMethodFn)os::dlsym(o, "class_addMethod");
	g_rt.add_ivar = (AddIvarFn)os::dlsym(o, "class_addIvar");
	g_rt.get_instance_variable = (GetInstanceVariableFn)os::dlsym(o, "class_getInstanceVariable");
	g_rt.ivar_get_offset = (IvarGetOffsetFn)os::dlsym(o, "ivar_getOffset");
	g_rt.pool_push = (PoolPushFn)os::dlsym(o, "objc_autoreleasePoolPush");
	g_rt.pool_pop = (PoolPopFn)os::dlsym(o, "objc_autoreleasePoolPop");
	g_rt.msg_send = os::dlsym(o, "objc_msgSend");
	g_rt.get_protocol = (GetProtocolFn)os::dlsym(o, "objc_getProtocol");
	g_rt.add_protocol = (AddProtocolFn)os::dlsym(o, "class_addProtocol");
	if (!g_rt.get_class || !g_rt.register_sel || !g_rt.allocate_class_pair || !g_rt.register_class_pair
	    || !g_rt.add_method || !g_rt.add_ivar || !g_rt.get_instance_variable || !g_rt.ivar_get_offset
	    || !g_rt.pool_push || !g_rt.pool_pop || !g_rt.msg_send) return OBJC_RUNTIME_UNAVAILABLE~;
	$if env::X86_64:
		g_rt.msg_send_stret = os::dlsym(o, "objc_msgSend_stret");
		if (!g_rt.msg_send_stret) return OBJC_RUNTIME_UNAVAILABLE~;
	$endif

	// Exported constants are `NSString * const` variables: dlsym gives their address.
	ObjcId* mode = (ObjcId*)os::dlsym(g_rt.foundation, "NSDefaultRunLoopMode");
	if (!mode || !*mode) return OBJC_RUNTIME_UNAVAILABLE~;
	g_rt.default_run_loop_mode = *mode;
	ObjcId* pb_string = (ObjcId*)os::dlsym(g_rt.appkit, "NSPasteboardTypeString");
	if (pb_string) g_rt.pasteboard_type_string = *pb_string;

	if (!g_rt.get_class("NSApplication") || !g_rt.get_class("CAMetalLayer")) return OBJC_RUNTIME_UNAVAILABLE~;
	g_rt.loaded = true;
}

<* True once the runtime has been loaded. *>
fn bool is_loaded() => g_rt.loaded;

<* The selector for `$name`, registered once per call site. *>
macro ObjcSel @sel(ZString $name)
{
	static ObjcSel s;
	if (!s) s = g_rt.register_sel($name);
	return s;
}

<* The class named `$name`, looked up once per call site (null if it does not exist). *>
macro ObjcClass @class(ZString $name)
{
	static ObjcClass c;
	if (!c) c = g_rt.get_class($name);
	return c;
}

<* The selector for `name` (sel_registerName). *>
fn ObjcSel sel(ZString name) => g_rt.register_sel(name);
<* The class called `name` (objc_getClass). *>
fn ObjcClass class_named(ZString name) => g_rt.get_class(name);

<* Send `$sel` to `obj` through objc_msgSend cast to `$Fn` (one of the Msg* aliases). *>
macro msg($Fn, obj, ZString $sel, ...) => (($Fn)g_rt.msg_send)((ObjcId)obj, @sel($sel), ...$vaarg);

<*
 Send a message that returns an NSRect (32 bytes): objc_msgSend_stret on x86_64, plain
 objc_msgSend on arm64. `obj` must not be nil.
*>
macro NSRect msg_rect(obj, ZString $sel)
{
	$if env::X86_64:
		return ((MsgRect)g_rt.msg_send_stret)((ObjcId)obj, @sel($sel));
	$else
		return ((MsgRect)g_rt.msg_send)((ObjcId)obj, @sel($sel));
	$endif
}

<*
 Send a message that returns an NSRect and takes arguments (`$Fn`: MsgRectRect, MsgRectRectId, ...):
 objc_msgSend_stret on x86_64, objc_msgSend on arm64. `obj` must not be nil.
*>
macro NSRect msg_rect_args($Fn, obj, ZString $sel, ...)
{
	$if env::X86_64:
		return (($Fn)g_rt.msg_send_stret)((ObjcId)obj, @sel($sel), ...$vaarg);
	$else
		return (($Fn)g_rt.msg_send)((ObjcId)obj, @sel($sel), ...$vaarg);
	$endif
}

<* Make the class being built conform to the protocol `name` (a no-op if the runtime has no such protocol). *>
fn void add_protocol(ObjcClass cls, ZString name)
{
	if (!g_rt.get_protocol || !g_rt.add_protocol) return;
	void* protocol = g_rt.get_protocol(name);
	if (protocol) g_rt.add_protocol(cls, protocol);
}

<* An NSString's length in UTF-8 bytes of its first `utf16_units` UTF-16 code units (clamped to its length). *>
fn usz utf8_offset_of(ObjcId ns, NSUInteger utf16_units)
{
	if (!ns) return 0;
	NSUInteger len = msg(MsgULong, ns, "length");
	if (utf16_units > len) utf16_units = len;
	ObjcId prefix = msg(MsgIdULong, ns, "substringToIndex:", utf16_units);
	return prefix ? (usz)msg(MsgULongULong, prefix, "lengthOfBytesUsingEncoding:", NS_UTF8_STRING_ENCODING) : 0;
}

<* Push an autorelease pool. *>
fn void* pool_push() => g_rt.pool_push();
<* Pop an autorelease pool. *>
fn void pool_pop(void* pool) => g_rt.pool_pop(pool);

<* Send `retain` to `obj`. *>
fn void retain(ObjcId obj)
{
	if (obj) msg(MsgId, obj, "retain");
}

<* Send `release` to `obj`. *>
fn void release(ObjcId obj)
{
	if (obj) msg(MsgVoid, obj, "release");
}

<* An autoreleased NSString with the UTF-8 `s` (an empty string if `s` is not valid UTF-8). *>
fn ObjcId ns_string(String s)
{
	ObjcClass ns_string_class = @class("NSString");
	char* bytes = s.len ? s.ptr : "";
	ObjcId str = msg(MsgId, ns_string_class, "alloc");
	str = msg(MsgIdBytes, str, "initWithBytes:length:encoding:", (void*)bytes, (NSUInteger)s.len, NS_UTF8_STRING_ENCODING);
	if (!str) return msg(MsgId, ns_string_class, "string");
	return msg(MsgId, str, "autorelease");
}

<*
 Copy an NSString as UTF-8 with `allocator`.
 @return? NOT_FOUND : "if `ns` is nil"
*>
fn String? string_from_ns(Allocator allocator, ObjcId ns)
{
	if (!ns) return NOT_FOUND~;
	ZString z = msg(MsgZString, ns, "UTF8String");
	if (!z) return NOT_FOUND~;
	return z.str_view().copy(allocator);
}

<*
 Create (once) an Objective-C class `name` deriving from `superclass` with a pointer-sized
 ivar `ivar_name`; `add_methods` is called before registration.
 `*ivar_offset` receives the ivar's byte offset.
 @return? CLASS_DEFINITION_FAILED : "if the superclass is missing or the class or its ivar cannot be created"
*>
fn ObjcClass? define_class(ZString superclass, ZString name, ZString ivar_name, sz* ivar_offset, ClassBuilder add_methods)
{
	ObjcClass cls = g_rt.get_class(name);
	if (!cls)
	{
		ObjcClass super_cls = g_rt.get_class(superclass);
		if (!super_cls) return CLASS_DEFINITION_FAILED~;
		cls = g_rt.allocate_class_pair(super_cls, name, 0);
		if (!cls) return CLASS_DEFINITION_FAILED~;
		if (!g_rt.add_ivar(cls, ivar_name, 8, 3, "^v")) return CLASS_DEFINITION_FAILED~;
		add_methods(cls);
		g_rt.register_class_pair(cls);
	}
	void* ivar = g_rt.get_instance_variable(cls, ivar_name);
	if (!ivar) return CLASS_DEFINITION_FAILED~;
	*ivar_offset = g_rt.ivar_get_offset(ivar);
	return cls;
}

<* Adds the methods of a class being registered. *>
alias ClassBuilder = fn void(ObjcClass cls);

<* class_addMethod *>
fn void add_method(ObjcClass cls, ZString selector, ObjcImp imp, ZString types)
{
	// class_addMethod only returns NO when the class itself already has the method; our classes
	// are built once, by define_class, so there is nothing to handle.
	(void)g_rt.add_method(cls, g_rt.register_sel(selector), imp, types);
}

<* Read the pointer ivar at `offset` of `obj`. *>
fn void* get_ptr_ivar(ObjcId obj, sz offset) => obj ? *(void**)((char*)obj + offset) : null;
<* Write the pointer ivar at `offset` of `obj`. *>
fn void set_ptr_ivar(ObjcId obj, sz offset, void* value)
{
	if (obj) *(void**)((char*)obj + offset) = value;
}
