<*
 egui_cocoa input constants. The input state itself is `egui_winit::State` (aliased as `egui_cocoa::State`):
 the event pump turns NSEvents into egui_winit WindowEvents (window.c3) and sends them to the attached State.
*>
module egui_cocoa @feat(MACOS);
import egui_cocoa::objc;

// ---- NSEventType values handled here
<* NSEventType values. *>
const NSUInteger EV_LEFT_MOUSE_DOWN = 1;
const NSUInteger EV_LEFT_MOUSE_UP = 2;
const NSUInteger EV_RIGHT_MOUSE_DOWN = 3;
const NSUInteger EV_RIGHT_MOUSE_UP = 4;
const NSUInteger EV_MOUSE_MOVED = 5;
const NSUInteger EV_LEFT_MOUSE_DRAGGED = 6;
const NSUInteger EV_RIGHT_MOUSE_DRAGGED = 7;
const NSUInteger EV_KEY_DOWN = 10;
const NSUInteger EV_KEY_UP = 11;
const NSUInteger EV_SCROLL_WHEEL = 22;
const NSUInteger EV_OTHER_MOUSE_DOWN = 25;
const NSUInteger EV_OTHER_MOUSE_UP = 26;
const NSUInteger EV_OTHER_MOUSE_DRAGGED = 27;
const NSUInteger EV_MAGNIFY = 30;

