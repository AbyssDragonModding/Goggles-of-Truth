<*
 egui_x11::xlib - the slice of Xlib that egui_x11 uses, loaded at runtime from libX11.so.6
 (dlopen, so building needs no X11 development package), plus the few libc calls the
 backend needs (poll, pipe, fcntl).

 Struct layouts follow <X11/Xlib.h> / <X11/Xutil.h> on LP64 Linux (long = 8 bytes):
 C3 lays structs out with the same natural alignment as C, so the padding after the
 `int` members before `unsigned long` / pointer members matches.
*>
module egui_x11::xlib @feat(LINUX);
import std::os, libc;

<* X11 handle and integer types. *>
alias Xid = ulong;
alias XWindow = ulong;
alias Atom = ulong;
alias Time = ulong;
alias KeySym = ulong;
alias Cursor = ulong;
alias Pixmap = ulong;
alias XBool = CInt;

// ---------------------------------------------------------------------------------------------
// Constants (X.h, Xatom.h, Xutil.h, cursorfont.h)
// ---------------------------------------------------------------------------------------------

<* Common X11 constants. *>
const Atom NONE = 0;
const Time CURRENT_TIME = 0;
const Atom ANY_PROPERTY_TYPE = 0;
const Atom XA_PRIMARY = 1;
const Atom XA_ATOM = 4;
const Atom XA_CARDINAL = 6;
<* GrabModeAsync *>
const CInt GRAB_MODE_ASYNC = 1;
const Atom XA_STRING = 31;
const Atom XA_WM_NAME = 39;
const Atom XA_WM_ICON_NAME = 37;
const Atom XA_WM_CLASS = 67;

// event types
<* Event types. *>
const CInt KEY_PRESS = 2;
const CInt KEY_RELEASE = 3;
const CInt BUTTON_PRESS = 4;
const CInt BUTTON_RELEASE = 5;
const CInt MOTION_NOTIFY = 6;
const CInt ENTER_NOTIFY = 7;
const CInt LEAVE_NOTIFY = 8;
const CInt FOCUS_IN = 9;
const CInt FOCUS_OUT = 10;
const CInt EXPOSE = 12;
const CInt DESTROY_NOTIFY = 17;
const CInt UNMAP_NOTIFY = 18;
const CInt MAP_NOTIFY = 19;
const CInt CONFIGURE_NOTIFY = 22;
const CInt PROPERTY_NOTIFY = 28;
const CInt SELECTION_CLEAR = 29;
const CInt SELECTION_REQUEST = 30;
const CInt SELECTION_NOTIFY = 31;
const CInt CLIENT_MESSAGE = 33;
<* GenericEvent (XInput2 and other extensions; read with XGetEventData). *>
const CInt GENERIC_EVENT = 35;
<* XPropertyEvent.state *>
const CInt PROPERTY_NEW_VALUE = 0;
const CInt PROPERTY_DELETE = 1;

// event masks
<* Event masks. *>
const long KEY_PRESS_MASK = 1 << 0;
const long KEY_RELEASE_MASK = 1 << 1;
const long BUTTON_PRESS_MASK = 1 << 2;
const long BUTTON_RELEASE_MASK = 1 << 3;
const long ENTER_WINDOW_MASK = 1 << 4;
const long LEAVE_WINDOW_MASK = 1 << 5;
const long POINTER_MOTION_MASK = 1 << 6;
const long EXPOSURE_MASK = 1 << 15;
const long STRUCTURE_NOTIFY_MASK = 1 << 17;
const long SUBSTRUCTURE_NOTIFY_MASK = 1 << 19;
const long SUBSTRUCTURE_REDIRECT_MASK = 1 << 20;
const long FOCUS_CHANGE_MASK = 1 << 21;
const long PROPERTY_CHANGE_MASK = 1 << 22;

// key/button state masks
<* Modifier state bits. *>
const uint SHIFT_MASK = 1 << 0;
const uint LOCK_MASK = 1 << 1;
const uint CONTROL_MASK = 1 << 2;
const uint MOD1_MASK = 1 << 3;  // alt
const uint MOD4_MASK = 1 << 6;  // super

// crossing / focus modes
<* Focus and crossing notify modes. *>
const CInt NOTIFY_NORMAL = 0;
const CInt NOTIFY_GRAB = 1;
const CInt NOTIFY_UNGRAB = 2;
const CInt NOTIFY_WHILE_GRABBED = 3;
const CInt NOTIFY_POINTER = 5;   // focus detail

// XCreateWindow
<* Window classes and attribute masks. *>
const CInt INPUT_OUTPUT = 1;
<* InputOnly: an invisible window that only takes part in input (used to lock the pointer in place). *>
const CInt INPUT_ONLY = 2;
const ulong CW_BACK_PIXMAP = 1 << 0;
const ulong CW_BACK_PIXEL = 1 << 1;
const ulong CW_BORDER_PIXEL = 1 << 3;
const ulong CW_BIT_GRAVITY = 1 << 4;
const ulong CW_EVENT_MASK = 1 << 11;
const ulong CW_COLORMAP = 1 << 13;
const CInt NORTH_WEST_GRAVITY = 1;

// XChangeProperty modes
<* Property modes. *>
const CInt PROP_MODE_REPLACE = 0;

// XSizeHints.flags
<* XSizeHints flags. *>
const long P_SIZE = 1 << 3;
const long P_MIN_SIZE = 1 << 4;
const long P_MAX_SIZE = 1 << 5;
const long P_RESIZE_INC = 1 << 6;
const long P_BASE_SIZE = 1 << 8;

// WM_STATE values
<* WM_STATE values. *>
const long WM_STATE_WITHDRAWN = 0;
const long WM_STATE_NORMAL = 1;
const long WM_STATE_ICONIC = 3;

// cursorfont.h shapes
<* Cursor font shapes (XC_*). *>
const uint XC_X_CURSOR = 0;
const uint XC_BOTTOM_LEFT_CORNER = 12;
const uint XC_BOTTOM_RIGHT_CORNER = 14;
const uint XC_BOTTOM_SIDE = 16;
const uint XC_CIRCLE = 24;
const uint XC_CROSSHAIR = 34;
const uint XC_EXCHANGE = 50;
const uint XC_FLEUR = 52;
const uint XC_HAND1 = 58;
const uint XC_HAND2 = 60;
const uint XC_LEFT_PTR = 68;
const uint XC_LEFT_SIDE = 70;
const uint XC_PLUS = 90;
const uint XC_QUESTION_ARROW = 92;
const uint XC_RIGHT_PTR = 94;
const uint XC_RIGHT_SIDE = 96;
const uint XC_SB_H_DOUBLE_ARROW = 108;
const uint XC_SB_V_DOUBLE_ARROW = 116;
const uint XC_TOP_LEFT_CORNER = 134;
const uint XC_TOP_RIGHT_CORNER = 136;
const uint XC_TARGET = 128;
const uint XC_TOP_SIDE = 138;
const uint XC_WATCH = 150;
const uint XC_XTERM = 152;

// keysymdef.h (the ones egui_x11 maps)
<* Key symbols (XK_*). *>
const KeySym XK_BACKSPACE = 0xff08;
const KeySym XK_TAB = 0xff09;
const KeySym XK_RETURN = 0xff0d;
const KeySym XK_ESCAPE = 0xff1b;
const KeySym XK_DELETE = 0xffff;
const KeySym XK_HOME = 0xff50;
const KeySym XK_LEFT = 0xff51;
const KeySym XK_UP = 0xff52;
const KeySym XK_RIGHT = 0xff53;
const KeySym XK_DOWN = 0xff54;
const KeySym XK_PAGE_UP = 0xff55;
const KeySym XK_PAGE_DOWN = 0xff56;
const KeySym XK_END = 0xff57;
const KeySym XK_INSERT = 0xff63;
const KeySym XK_ISO_LEFT_TAB = 0xfe20;
const KeySym XK_KP_SPACE = 0xff80;
const KeySym XK_KP_TAB = 0xff89;
const KeySym XK_KP_ENTER = 0xff8d;
const KeySym XK_KP_HOME = 0xff95;
const KeySym XK_KP_LEFT = 0xff96;
const KeySym XK_KP_UP = 0xff97;
const KeySym XK_KP_RIGHT = 0xff98;
const KeySym XK_KP_DOWN = 0xff99;
const KeySym XK_KP_PAGE_UP = 0xff9a;
const KeySym XK_KP_PAGE_DOWN = 0xff9b;
const KeySym XK_KP_END = 0xff9c;
const KeySym XK_KP_INSERT = 0xff9e;
const KeySym XK_KP_DELETE = 0xff9f;
const KeySym XK_KP_EQUAL = 0xffbd;
const KeySym XK_KP_MULTIPLY = 0xffaa;
const KeySym XK_KP_ADD = 0xffab;
const KeySym XK_KP_SEPARATOR = 0xffac;
const KeySym XK_KP_SUBTRACT = 0xffad;
const KeySym XK_KP_DECIMAL = 0xffae;
const KeySym XK_KP_DIVIDE = 0xffaf;
const KeySym XK_KP_0 = 0xffb0;
const KeySym XK_KP_9 = 0xffb9;
const KeySym XK_F1 = 0xffbe;
const KeySym XK_F12 = 0xffc9;
const KeySym XK_SHIFT_L = 0xffe1;
const KeySym XK_SHIFT_R = 0xffe2;
const KeySym XK_CONTROL_L = 0xffe3;
const KeySym XK_CONTROL_R = 0xffe4;
const KeySym XK_META_L = 0xffe7;
const KeySym XK_META_R = 0xffe8;
const KeySym XK_ALT_L = 0xffe9;
const KeySym XK_ALT_R = 0xffea;

// ---------------------------------------------------------------------------------------------
// Structs
// ---------------------------------------------------------------------------------------------

<* XAnyEvent *>
struct XAnyEvent
{
	CInt type;
	CULong serial;
	XBool send_event;
	void* display;
	XWindow window;
}

<* XKeyEvent; XButtonEvent and XMotionEvent share the layout (keycode = button / is_hint). *>
struct XKeyEvent
{
	CInt type;
	CULong serial;
	XBool send_event;
	void* display;
	XWindow window;
	XWindow root;
	XWindow subwindow;
	Time time;
	CInt x;
	CInt y;
	CInt x_root;
	CInt y_root;
	CUInt state;
	CUInt keycode;
	XBool same_screen;
}

<* XButtonEvent / XKeyEvent layout. *>
struct XButtonEvent
{
	CInt type;
	CULong serial;
	XBool send_event;
	void* display;
	XWindow window;
	XWindow root;
	XWindow subwindow;
	Time time;
	CInt x;
	CInt y;
	CInt x_root;
	CInt y_root;
	CUInt state;
	CUInt button;
	XBool same_screen;
}

<* XMotionEvent *>
struct XMotionEvent
{
	CInt type;
	CULong serial;
	XBool send_event;
	void* display;
	XWindow window;
	XWindow root;
	XWindow subwindow;
	Time time;
	CInt x;
	CInt y;
	CInt x_root;
	CInt y_root;
	CUInt state;
	char is_hint;
	XBool same_screen;
}

<* XCrossingEvent *>
struct XCrossingEvent
{
	CInt type;
	CULong serial;
	XBool send_event;
	void* display;
	XWindow window;
	XWindow root;
	XWindow subwindow;
	Time time;
	CInt x;
	CInt y;
	CInt x_root;
	CInt y_root;
	CInt mode;
	CInt detail;
	XBool same_screen;
	XBool focus;
	CUInt state;
}

<* XFocusChangeEvent *>
struct XFocusChangeEvent
{
	CInt type;
	CULong serial;
	XBool send_event;
	void* display;
	XWindow window;
	CInt mode;
	CInt detail;
}

<* XExposeEvent *>
struct XExposeEvent
{
	CInt type;
	CULong serial;
	XBool send_event;
	void* display;
	XWindow window;
	CInt x;
	CInt y;
	CInt width;
	CInt height;
	CInt count;
}

<* XConfigureEvent *>
struct XConfigureEvent
{
	CInt type;
	CULong serial;
	XBool send_event;
	void* display;
	XWindow event;
	XWindow window;
	CInt x;
	CInt y;
	CInt width;
	CInt height;
	CInt border_width;
	XWindow above;
	XBool override_redirect;
}

<* XMapEvent / XUnmapEvent (only the shared prefix is read). *>
struct XMapEvent
{
	CInt type;
	CULong serial;
	XBool send_event;
	void* display;
	XWindow event;
	XWindow window;
	XBool override_redirect;
}

<* XPropertyEvent *>
struct XPropertyEvent
{
	CInt type;
	CULong serial;
	XBool send_event;
	void* display;
	XWindow window;
	Atom atom;
	Time time;
	CInt state;
}

<* XClientMessageEvent *>
struct XClientMessageEvent
{
	CInt type;
	CULong serial;
	XBool send_event;
	void* display;
	XWindow window;
	Atom message_type;
	CInt format;
	CLong[5] l;   // the `data` union, as longs (format 32)
}

<* XSelectionClearEvent *>
struct XSelectionClearEvent
{
	CInt type;
	CULong serial;
	XBool send_event;
	void* display;
	XWindow window;
	Atom selection;
	Time time;
}

<* XSelectionRequestEvent *>
struct XSelectionRequestEvent
{
	CInt type;
	CULong serial;
	XBool send_event;
	void* display;
	XWindow owner;
	XWindow requestor;
	Atom selection;
	Atom target;
	Atom property;
	Time time;
}

<* XSelectionEvent *>
struct XSelectionEvent
{
	CInt type;
	CULong serial;
	XBool send_event;
	void* display;
	XWindow requestor;
	Atom selection;
	Atom target;
	Atom property;
	Time time;
}

<* XGenericEventCookie: a GenericEvent whose payload XGetEventData fetches. *>
struct XGenericEventCookie
{
	CInt type;
	CULong serial;
	XBool send_event;
	void* display;
	CInt extension;
	CInt evtype;
	CUInt cookie;
	void* data;
}

<* The 192-byte XEvent union (24 longs). *>
union XEvent
{
	CInt type;
	XAnyEvent any_event;
	XKeyEvent key;
	XButtonEvent button;
	XMotionEvent motion;
	XCrossingEvent crossing;
	XFocusChangeEvent focus;
	XExposeEvent expose;
	XConfigureEvent configure;
	XMapEvent map;
	XPropertyEvent property;
	XClientMessageEvent client;
	XSelectionClearEvent selection_clear;
	XSelectionRequestEvent selection_request;
	XSelectionEvent selection;
	XGenericEventCookie cookie;
	CLong[24] pad;
}

<* XErrorEvent *>
struct XErrorEvent
{
	CInt type;
	void* display;
	Xid resourceid;
	CULong serial;
	char error_code;
	char request_code;
	char minor_code;
}

<* XSetWindowAttributes *>
struct XSetWindowAttributes
{
	Pixmap background_pixmap;
	CULong background_pixel;
	Pixmap border_pixmap;
	CULong border_pixel;
	CInt bit_gravity;
	CInt win_gravity;
	CInt backing_store;
	CULong backing_planes;
	CULong backing_pixel;
	XBool save_under;
	CLong event_mask;
	CLong do_not_propagate_mask;
	XBool override_redirect;
	Xid colormap;
	Cursor cursor;
}

<* XSizeHints *>
struct XSizeHints
{
	CLong flags;
	CInt x;
	CInt y;
	CInt width;
	CInt height;
	CInt min_width;
	CInt min_height;
	CInt max_width;
	CInt max_height;
	CInt width_inc;
	CInt height_inc;
	CInt[2] min_aspect;
	CInt[2] max_aspect;
	CInt base_width;
	CInt base_height;
	CInt win_gravity;
}

<* XColor *>
struct XColor
{
	CULong pixel;
	CUShort red;
	CUShort green;
	CUShort blue;
	char flags;
	char pad;
}

// ---------------------------------------------------------------------------------------------
// Entry points (loaded by `load()`)
// ---------------------------------------------------------------------------------------------

<* Xlib error handler callback. *>
alias XErrorHandler = fn CInt(void* display, XErrorEvent* event);

<* Xlib function pointer types. *>
alias XInitThreadsFn = fn CInt();
alias XOpenDisplayFn = fn void*(ZString name);
alias XCloseDisplayFn = fn CInt(void* display);
alias XDefaultScreenFn = fn CInt(void* display);
alias XDisplaySizeFn = fn CInt(void* display, CInt screen);
alias XRootWindowFn = fn XWindow(void* display, CInt screen);
alias XConnectionNumberFn = fn CInt(void* display);
alias XCreateWindowFn = fn XWindow(void* display, XWindow parent, CInt x, CInt y, CUInt width, CUInt height,
                                   CUInt border_width, CInt depth, CUInt class, void* visual, CULong valuemask, XSetWindowAttributes* attributes);
alias XDestroyWindowFn = fn CInt(void* display, XWindow w);
alias XMapWindowFn = fn CInt(void* display, XWindow w);
alias XUnmapWindowFn = fn CInt(void* display, XWindow w);
alias XIconifyWindowFn = fn CInt(void* display, XWindow w, CInt screen);
alias XResizeWindowFn = fn CInt(void* display, XWindow w, CUInt width, CUInt height);
<* XMoveWindow *>
alias XMoveWindowFn = fn CInt(void* display, XWindow w, CInt x, CInt y);
<* XTranslateCoordinates *>
alias XTranslateCoordinatesFn = fn XBool(void* display, XWindow src, XWindow dest, CInt src_x, CInt src_y, CInt* dest_x, CInt* dest_y, XWindow* child);
alias XSelectInputFn = fn CInt(void* display, XWindow w, CLong mask);
alias XInternAtomFn = fn Atom(void* display, ZString name, XBool only_if_exists);
alias XChangePropertyFn = fn CInt(void* display, XWindow w, Atom property, Atom type, CInt format, CInt mode, void* data, CInt nelements);
alias XDeletePropertyFn = fn CInt(void* display, XWindow w, Atom property);
alias XGetWindowPropertyFn = fn CInt(void* display, XWindow w, Atom property, CLong offset, CLong length, XBool delete,
                                     Atom req_type, Atom* actual_type, CInt* actual_format, CULong* nitems, CULong* bytes_after, char** prop);
alias XSetWMProtocolsFn = fn CInt(void* display, XWindow w, Atom* protocols, CInt count);
alias XSetWMNormalHintsFn = fn void(void* display, XWindow w, XSizeHints* hints);
alias XPendingFn = fn CInt(void* display);
alias XNextEventFn = fn CInt(void* display, XEvent* event);
alias XCheckTypedWindowEventFn = fn XBool(void* display, XWindow w, CInt type, XEvent* event);
alias XSendEventFn = fn CInt(void* display, XWindow w, XBool propagate, CLong mask, XEvent* event);
alias XFlushFn = fn CInt(void* display);
alias XSyncFn = fn CInt(void* display, XBool discard);
alias XFreeFn = fn CInt(void* data);
alias XLookupStringFn = fn CInt(XKeyEvent* event, char* buffer, CInt bytes, KeySym* keysym, void* compose_status);
alias XLookupKeysymFn = fn KeySym(XKeyEvent* event, CInt index);
alias XKeysymToKeycodeFn = fn char(void* display, KeySym keysym);
alias XkbSetDetectableAutoRepeatFn = fn XBool(void* display, XBool detectable, XBool* supported);
alias XResourceManagerStringFn = fn ZString(void* display);
alias XCreateFontCursorFn = fn Cursor(void* display, CUInt shape);
alias XDefineCursorFn = fn CInt(void* display, XWindow w, Cursor cursor);
alias XFreeCursorFn = fn CInt(void* display, Cursor cursor);
alias XCreateBitmapFromDataFn = fn Pixmap(void* display, XWindow d, char* data, CUInt width, CUInt height);
alias XCreatePixmapCursorFn = fn Cursor(void* display, Pixmap source, Pixmap mask, XColor* fg, XColor* bg, CUInt x, CUInt y);
alias XFreePixmapFn = fn CInt(void* display, Pixmap pixmap);
alias XSetSelectionOwnerFn = fn CInt(void* display, Atom selection, XWindow owner, Time time);
alias XGetSelectionOwnerFn = fn XWindow(void* display, Atom selection);
alias XConvertSelectionFn = fn CInt(void* display, Atom selection, Atom target, Atom property, XWindow requestor, Time time);
alias XSetErrorHandlerFn = fn XErrorHandler(XErrorHandler handler);
alias XQueryPointerFn = fn XBool(void* display, XWindow w, XWindow* root, XWindow* child, CInt* root_x, CInt* root_y,
                                 CInt* win_x, CInt* win_y, CUInt* mask);
alias XUngrabPointerFn = fn CInt(void* display, Time time);
alias XWarpPointerFn = fn CInt(void* display, XWindow src, XWindow dest, CInt src_x, CInt src_y, CUInt src_w, CUInt src_h, CInt dest_x, CInt dest_y);
alias XGrabPointerFn = fn CInt(void* display, XWindow grab_window, XBool owner_events, CUInt event_mask, CInt pointer_mode,
                               CInt keyboard_mode, XWindow confine_to, Cursor cursor, Time time);
alias XRaiseWindowFn = fn CInt(void* display, XWindow w);

<* XQueryExtension *>
alias XQueryExtensionFn = fn XBool(void* display, ZString name, CInt* major_opcode, CInt* first_event, CInt* first_error);
<* XGetEventData / XFreeEventData *>
alias XGetEventDataFn = fn XBool(void* display, XGenericEventCookie* cookie);
alias XFreeEventDataFn = fn void(void* display, XGenericEventCookie* cookie);
<* XMaxRequestSize / XExtendedMaxRequestSize: the largest request, in 4-byte units. *>
alias XMaxRequestSizeFn = fn CLong(void* display);

// Input methods (XIM). The XNxxx names are plain strings in Xlib.h.
<* XIM / XIC entry points; the ones taking name/value lists are C-variadic and end with a null name. *>
alias XOpenIMFn = fn void*(void* display, void* rdb, ZString res_name, ZString res_class);
alias XCloseIMFn = fn CInt(void* im);
alias XCreateICFn = fn void*(void* im, ...);
alias XDestroyICFn = fn void(void* ic);
alias XSetICFocusFn = fn void(void* ic);
alias XGetIMValuesFn = fn ZString(void* im, ...);
alias XGetICValuesFn = fn ZString(void* ic, ...);
alias XSetICValuesFn = fn ZString(void* ic, ...);
alias XVaCreateNestedListFn = fn void*(CInt unused, ...);
alias XFilterEventFn = fn XBool(XEvent* event, XWindow window);
alias Xutf8LookupStringFn = fn CInt(void* ic, XKeyEvent* event, char* buffer, CInt bytes, KeySym* keysym, CInt* status);
alias Xutf8ResetICFn = fn char*(void* ic);
alias XSetLocaleModifiersFn = fn ZString(ZString modifiers);
alias XSupportsLocaleFn = fn XBool();

<* XIM input style bits (XIMStyle). *>
const CULong XIM_PREEDIT_CALLBACKS = 0x0002;
const CULong XIM_PREEDIT_POSITION = 0x0004;
const CULong XIM_PREEDIT_NOTHING = 0x0008;
const CULong XIM_PREEDIT_NONE = 0x0010;
const CULong XIM_STATUS_NOTHING = 0x0400;
const CULong XIM_STATUS_NONE = 0x0800;
<* Xutf8LookupString status values. *>
const CInt XLOOKUP_NONE = 1;
const CInt XLOOKUP_CHARS = 2;
const CInt XLOOKUP_KEYSYM = 3;
const CInt XLOOKUP_BOTH = 4;
const CInt XBUFFER_OVERFLOW = -1;

<* XIMStyles: the input styles an input method supports. *>
struct XIMStyles
{
	CUShort count_styles;
	CULong* supported_styles;
}

<* XIMCallback: a callback with its client data. *>
struct XIMCallback
{
	void* client_data;
	void* callback;
}

<* XIMText: a piece of preedit text (multibyte in the locale's encoding, or wchar_t). `length` counts characters. *>
struct XIMText
{
	CUShort length;
	CULong* feedback;
	XBool encoding_is_wchar;
	void* string;
}

<* XIMPreeditDrawCallbackStruct *>
struct XIMPreeditDrawCallbackStruct
{
	CInt caret;
	CInt chg_first;
	CInt chg_length;
	XIMText* text;
}

<* XIMPreeditCaretCallbackStruct *>
struct XIMPreeditCaretCallbackStruct
{
	CInt position;
	CInt direction;
	CInt style;
}

<* XPoint *>
struct XPoint
{
	CShort x;
	CShort y;
}

<* The Xlib functions, loaded at runtime. *>
XInitThreadsFn init_threads;
XOpenDisplayFn open_display;
XCloseDisplayFn close_display;
XDefaultScreenFn default_screen;
<* XDisplayWidth / XDisplayHeight: the screen size in pixels (used by eframe to center / clamp windows). *>
XDisplaySizeFn display_width;
XDisplaySizeFn display_height;
XRootWindowFn root_window;
XConnectionNumberFn connection_number;
XCreateWindowFn create_window;
XDestroyWindowFn destroy_window;
XMapWindowFn map_window;
XUnmapWindowFn unmap_window;
XIconifyWindowFn iconify_window;
XResizeWindowFn resize_window;
XMoveWindowFn move_window;
XTranslateCoordinatesFn translate_coordinates;
XSelectInputFn select_input;
XInternAtomFn intern_atom;
XChangePropertyFn change_property;
XDeletePropertyFn delete_property;
XGetWindowPropertyFn get_window_property;
XSetWMProtocolsFn set_wm_protocols;
XSetWMNormalHintsFn set_wm_normal_hints;
XPendingFn pending;
XNextEventFn next_event;
XCheckTypedWindowEventFn check_typed_window_event;
XSendEventFn send_event;
XFlushFn flush;
XSyncFn sync;
XFreeFn x_free;
XLookupStringFn lookup_string;
XLookupKeysymFn lookup_keysym;
XKeysymToKeycodeFn keysym_to_keycode;
XkbSetDetectableAutoRepeatFn xkb_set_detectable_auto_repeat;
XResourceManagerStringFn resource_manager_string;
XCreateFontCursorFn create_font_cursor;
XDefineCursorFn define_cursor;
XFreeCursorFn free_cursor;
XCreateBitmapFromDataFn create_bitmap_from_data;
XCreatePixmapCursorFn create_pixmap_cursor;
XFreePixmapFn free_pixmap;
XSetSelectionOwnerFn set_selection_owner;
XGetSelectionOwnerFn get_selection_owner;
XConvertSelectionFn convert_selection;
XSetErrorHandlerFn set_error_handler;
XQueryPointerFn query_pointer;
XUngrabPointerFn ungrab_pointer;
<* XWarpPointer: move the mouse pointer (set_cursor_position). *>
XWarpPointerFn warp_pointer;
<* XGrabPointer: confine the pointer to a window (CursorGrab.CONFINED). *>
XGrabPointerFn grab_pointer;
<* XRaiseWindow *>
XRaiseWindowFn raise_window;
<* XQueryExtension *>
XQueryExtensionFn query_extension;
<* XGetEventData / XFreeEventData (GenericEvent payloads, e.g. XInput2 raw motion). *>
XGetEventDataFn get_event_data;
XFreeEventDataFn free_event_data;
<* XMaxRequestSize / XExtendedMaxRequestSize *>
XMaxRequestSizeFn max_request_size;
XMaxRequestSizeFn extended_max_request_size;

<* XIM entry points: optional (`im_loaded()`); a libX11 without them only loses the IME. *>
XOpenIMFn open_im;
XCloseIMFn close_im;
XCreateICFn create_ic;
XDestroyICFn destroy_ic;
XSetICFocusFn set_ic_focus;
XSetICFocusFn unset_ic_focus;
XGetIMValuesFn get_im_values;
XGetICValuesFn get_ic_values;
XSetICValuesFn set_ic_values;
XVaCreateNestedListFn va_create_nested_list;
XFilterEventFn filter_event;
Xutf8LookupStringFn utf8_lookup_string;
Xutf8ResetICFn utf8_reset_ic;
XSetLocaleModifiersFn set_locale_modifiers;
XSupportsLocaleFn supports_locale;
bool g_im_loaded @local;

<* True if libX11 has the input method functions (XOpenIM, XCreateIC, Xutf8LookupString, ...). *>
fn bool im_loaded() => g_im_loaded;

<* libX11 was not found, or misses a required function. *>
excuse LIBX11_NOT_FOUND, LIBX11_INCOMPLETE;

DylibHandle g_lib @local;
bool g_loaded @local;
int g_error_count @local;
char g_last_error_code @local;

<* Resolve one libX11 symbol into `#fn_ptr`; sets `*missing` if it is absent. *>
macro void @load_sym(#fn_ptr, ZString name, bool* missing) @local
{
	#fn_ptr = ($Typeof(#fn_ptr))os::dlsym(g_lib, name);
	if (!#fn_ptr) *missing = true;
}

<* Number of X protocol errors seen since load (they are logged-and-ignored instead of exiting). *>
fn int error_count() => g_error_count;
<* The error code of the most recent X protocol error (0 if none). *>
fn char last_error_code() => g_last_error_code;

<* XSetErrorHandler callback: records the error instead of exiting. *>
fn CInt on_x_error(void* display, XErrorEvent* event) @local
{
	g_error_count++;
	g_last_error_code = event.error_code;
	return 0;
}

<*
 Open libX11 and resolve every entry point (idempotent). Also calls XInitThreads (the
 Vulkan WSI may talk to the same connection from its own threads) and installs an error
 handler that records X errors instead of terminating the process.
 @return? LIBX11_NOT_FOUND, LIBX11_INCOMPLETE
*>
fn void? load()
{
	if (g_loaded) return;
	if (!g_lib)
	{
		DylibHandle? lib = os::dlopen_any("libX11.so.6", "libX11.so");
		if (catch lib) return LIBX11_NOT_FOUND~;
		g_lib = lib;
	}
	bool missing;
	@load_sym(init_threads, "XInitThreads", &missing);
	@load_sym(open_display, "XOpenDisplay", &missing);
	@load_sym(close_display, "XCloseDisplay", &missing);
	@load_sym(default_screen, "XDefaultScreen", &missing);
	@load_sym(display_width, "XDisplayWidth", &missing);
	@load_sym(display_height, "XDisplayHeight", &missing);
	@load_sym(root_window, "XRootWindow", &missing);
	@load_sym(connection_number, "XConnectionNumber", &missing);
	@load_sym(create_window, "XCreateWindow", &missing);
	@load_sym(destroy_window, "XDestroyWindow", &missing);
	@load_sym(map_window, "XMapWindow", &missing);
	@load_sym(unmap_window, "XUnmapWindow", &missing);
	@load_sym(iconify_window, "XIconifyWindow", &missing);
	@load_sym(resize_window, "XResizeWindow", &missing);
	@load_sym(move_window, "XMoveWindow", &missing);
	@load_sym(translate_coordinates, "XTranslateCoordinates", &missing);
	@load_sym(select_input, "XSelectInput", &missing);
	@load_sym(intern_atom, "XInternAtom", &missing);
	@load_sym(change_property, "XChangeProperty", &missing);
	@load_sym(delete_property, "XDeleteProperty", &missing);
	@load_sym(get_window_property, "XGetWindowProperty", &missing);
	@load_sym(set_wm_protocols, "XSetWMProtocols", &missing);
	@load_sym(set_wm_normal_hints, "XSetWMNormalHints", &missing);
	@load_sym(pending, "XPending", &missing);
	@load_sym(next_event, "XNextEvent", &missing);
	@load_sym(check_typed_window_event, "XCheckTypedWindowEvent", &missing);
	@load_sym(send_event, "XSendEvent", &missing);
	@load_sym(flush, "XFlush", &missing);
	@load_sym(sync, "XSync", &missing);
	@load_sym(x_free, "XFree", &missing);
	@load_sym(lookup_string, "XLookupString", &missing);
	@load_sym(lookup_keysym, "XLookupKeysym", &missing);
	@load_sym(keysym_to_keycode, "XKeysymToKeycode", &missing);
	@load_sym(xkb_set_detectable_auto_repeat, "XkbSetDetectableAutoRepeat", &missing);
	@load_sym(resource_manager_string, "XResourceManagerString", &missing);
	@load_sym(create_font_cursor, "XCreateFontCursor", &missing);
	@load_sym(define_cursor, "XDefineCursor", &missing);
	@load_sym(free_cursor, "XFreeCursor", &missing);
	@load_sym(create_bitmap_from_data, "XCreateBitmapFromData", &missing);
	@load_sym(create_pixmap_cursor, "XCreatePixmapCursor", &missing);
	@load_sym(free_pixmap, "XFreePixmap", &missing);
	@load_sym(set_selection_owner, "XSetSelectionOwner", &missing);
	@load_sym(get_selection_owner, "XGetSelectionOwner", &missing);
	@load_sym(convert_selection, "XConvertSelection", &missing);
	@load_sym(set_error_handler, "XSetErrorHandler", &missing);
	@load_sym(query_pointer, "XQueryPointer", &missing);
	@load_sym(ungrab_pointer, "XUngrabPointer", &missing);
	@load_sym(warp_pointer, "XWarpPointer", &missing);
	@load_sym(grab_pointer, "XGrabPointer", &missing);
	@load_sym(raise_window, "XRaiseWindow", &missing);
	@load_sym(query_extension, "XQueryExtension", &missing);
	@load_sym(get_event_data, "XGetEventData", &missing);
	@load_sym(free_event_data, "XFreeEventData", &missing);
	@load_sym(max_request_size, "XMaxRequestSize", &missing);
	@load_sym(extended_max_request_size, "XExtendedMaxRequestSize", &missing);
	if (missing) return LIBX11_INCOMPLETE~;
	bool im_missing;
	@load_sym(open_im, "XOpenIM", &im_missing);
	@load_sym(close_im, "XCloseIM", &im_missing);
	@load_sym(create_ic, "XCreateIC", &im_missing);
	@load_sym(destroy_ic, "XDestroyIC", &im_missing);
	@load_sym(set_ic_focus, "XSetICFocus", &im_missing);
	@load_sym(unset_ic_focus, "XUnsetICFocus", &im_missing);
	@load_sym(get_im_values, "XGetIMValues", &im_missing);
	@load_sym(get_ic_values, "XGetICValues", &im_missing);
	@load_sym(set_ic_values, "XSetICValues", &im_missing);
	@load_sym(va_create_nested_list, "XVaCreateNestedList", &im_missing);
	@load_sym(filter_event, "XFilterEvent", &im_missing);
	@load_sym(utf8_lookup_string, "Xutf8LookupString", &im_missing);
	@load_sym(utf8_reset_ic, "Xutf8ResetIC", &im_missing);
	@load_sym(set_locale_modifiers, "XSetLocaleModifiers", &im_missing);
	@load_sym(supports_locale, "XSupportsLocale", &im_missing);
	g_im_loaded = !im_missing;
	init_threads();
	set_error_handler(&on_x_error);
	g_loaded = true;
}

// ---------------------------------------------------------------------------------------------
// libc bits (poll / pipe / fcntl), declared here so nothing outside std's public API is needed
// ---------------------------------------------------------------------------------------------

<* struct pollfd *>
struct PollFd
{
	CInt fd;
	CShort events;
	CShort revents;
}

<* poll event flags. *>
const CShort POLLIN = 0x0001;
const CInt F_GETFL = 3;
const CInt F_SETFL = 4;
const CInt O_NONBLOCK = 0x800;
const CInt O_CLOEXEC = 0x80000;

<* poll(2) *>
extern fn CInt sys_poll(PollFd* fds, CULong nfds, CInt timeout_ms) @cname("poll");
extern fn CInt sys_pipe2(CInt[2]* fds, CInt flags) @cname("pipe2");
extern fn CInt sys_close(CInt fd) @cname("close");
extern fn sz sys_read(CInt fd, void* buf, usz count) @cname("read");
extern fn sz sys_write(CInt fd, void* buf, usz count) @cname("write");
<* setlocale(3): XIM needs LC_CTYPE set from the environment (winit does the same). *>
extern fn ZString sys_setlocale(CInt category, ZString locale) @cname("setlocale");
<* LC_CTYPE (glibc and musl). *>
const CInt LC_CTYPE = 0;
