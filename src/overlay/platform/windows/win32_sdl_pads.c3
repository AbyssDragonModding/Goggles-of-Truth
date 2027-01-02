<*
 The controllers the game itself has open, read through the game's own SDL3 (for pad_state, win32_input.c3).

 Why: XInput only knows Xbox-style controllers, and players use PlayStation and Switch controllers too (a DualSense
 Edge and a Switch 2 Pro Controller on the test computer: neither is seen by XInput). Longshot already reads every
 controller it supports through SDL3: it loads SDL3.dll from the game's folder and opens each controller with
 SDL_OpenGamepad (its host/hos_sdl.c, nightly-1753). The overlay runs inside the game's process, so it asks that same
 SDL3 for the controllers the game has open:
   - it never loads SDL3.dll (GetModuleHandle: only when the game already has it) and never opens a controller, so it
     can't take one from the game, start SDL's controller support twice, or change a controller's state;
   - SDL_GetGamepadFromID gives the game's open SDL_Gamepad without opening it again; its state is what the game's own
     SDL_UpdateGamepads last read, so the overlay sees exactly the buttons the game sees;
   - SDL's controller functions take SDL's own joystick lock, so calling them from the overlay's drawing thread is safe.
 SDL3's gamepad buttons are named by position (SOUTH is A on an Xbox pad, Cross on a PlayStation pad, B on a Switch
 pad), so "A" in the overlay's settings means the bottom face button on every controller.
 A game without SDL3 (another Longshot version, Triforce): nothing here, and XInput still reads Xbox controllers.
*>
module goggles::overlay::overlay_platform @feat(GOGGLES_OVERLAY_LAYER & WIN32);

alias SdlGetGamepadsFunction @local = fn uint*(CInt* count);
alias SdlGetGamepadFromIdFunction @local = fn void*(uint instance_id);
alias SdlGetGamepadButtonFunction @local = fn bool(void* gamepad, CInt button);
alias SdlGetGamepadAxisFunction @local = fn short(void* gamepad, CInt axis);
alias SdlFreeFunction @local = fn void(void* memory);

extern fn void* win32_get_module_handle_w(WString module_name) @cname("GetModuleHandleW") @local;

<* SDL3's functions, once the game has SDL3.dll loaded (all found, or none used). *>
struct SdlGamepadFunctions @local
{
	SdlGetGamepadsFunction get_gamepads;
	SdlGetGamepadFromIdFunction get_gamepad_from_id;
	SdlGetGamepadButtonFunction get_gamepad_button;
	SdlGetGamepadAxisFunction get_gamepad_axis;
	SdlFreeFunction free;
}

SdlGamepadFunctions sdl_functions @local;
bool sdl_functions_found @local;
<* pad_state calls since SDL3 was last looked for: looked for again every SDL_LOOK_AGAIN_CALLS (the game loads it
   early, but the overlay can start first) *>
uint sdl_calls_since_looked @local;
const uint SDL_LOOK_AGAIN_CALLS @local = 120;

<* SDL3's SDL_GamepadButton for each of overlay_settings::PAD_BUTTON_NAMES, in its order (-1: the triggers, axes). *>
const CInt[*] SDL_BUTTON_OF_PAD_BUTTON @local = {
	-1, -1,      // Left Trigger, Right Trigger (axes 4 and 5)
	9, 10,       // Left Bumper, Right Bumper (SDL_GAMEPAD_BUTTON_LEFT_SHOULDER, RIGHT_SHOULDER)
	11, 12, 13, 14,  // D-pad Up, Down, Left, Right
	0, 1, 2, 3,  // A, B, X, Y: SOUTH, EAST, WEST, NORTH (by position)
	4, 6,        // Back, Start
	7, 8,        // Left Stick Click, Right Stick Click
};
const CInt SDL_AXIS_LEFT_X @local = 0;
const CInt SDL_AXIS_LEFT_Y @local = 1;
const CInt SDL_AXIS_RIGHT_X @local = 2;
const CInt SDL_AXIS_RIGHT_Y @local = 3;
const CInt SDL_AXIS_LEFT_TRIGGER @local = 4;
const CInt SDL_AXIS_RIGHT_TRIGGER @local = 5;
<* a trigger counts as held past this (of 32767): a third, as for XInput (TRIGGER_HELD_THRESHOLD) *>
const short SDL_TRIGGER_HELD_THRESHOLD @local = 10922;

<* Finds the game's SDL3 functions, if it has SDL3.dll loaded. *>
fn bool find_sdl_functions() @local
{
	if (sdl_functions_found) return true;
	if (sdl_calls_since_looked++ % SDL_LOOK_AGAIN_CALLS != 0) return false;
	void* sdl = win32_get_module_handle_w("SDL3.dll".to_temp_wstring() ?? null);
	if (!sdl) return false;
	SdlGamepadFunctions found = {
		.get_gamepads = (SdlGetGamepadsFunction)win32_get_proc_address(sdl, "SDL_GetGamepads"),
		.get_gamepad_from_id = (SdlGetGamepadFromIdFunction)win32_get_proc_address(sdl, "SDL_GetGamepadFromID"),
		.get_gamepad_button = (SdlGetGamepadButtonFunction)win32_get_proc_address(sdl, "SDL_GetGamepadButton"),
		.get_gamepad_axis = (SdlGetGamepadAxisFunction)win32_get_proc_address(sdl, "SDL_GetGamepadAxis"),
		.free = (SdlFreeFunction)win32_get_proc_address(sdl, "SDL_free"),
	};
	if (!found.get_gamepads || !found.get_gamepad_from_id || !found.get_gamepad_button || !found.get_gamepad_axis
		|| !found.free) return false;
	sdl_functions = found;
	sdl_functions_found = true;
	return true;
}

fn float sdl_stick_axis(short value) @local => value < 0 ? (float)value / 32768.0f : (float)value / 32767.0f;

<*
 Adds the buttons and sticks of every controller the game has open through SDL3 to `result`: a button is down when
 it is down on any of them, and each stick is the one tilted furthest. Nothing when the game has no SDL3.
*>
fn void add_sdl_pads(PadState* result) @private
{
	if (!find_sdl_functions()) return;
	CInt count;
	uint* instance_ids = sdl_functions.get_gamepads(&count);
	if (!instance_ids) return;
	defer sdl_functions.free(instance_ids);
	foreach (instance_id : instance_ids[:count])
	{
		// the game's open gamepad; null when the game hasn't opened this one (nothing to read then)
		void* gamepad = sdl_functions.get_gamepad_from_id(instance_id);
		if (!gamepad) continue;
		result.connected = true;
		foreach (index, sdl_button : SDL_BUTTON_OF_PAD_BUTTON)
		{
			if (sdl_button >= 0 && sdl_functions.get_gamepad_button(gamepad, sdl_button)) result.buttons |= 1u << (uint)index;
		}
		if (sdl_functions.get_gamepad_axis(gamepad, SDL_AXIS_LEFT_TRIGGER) > SDL_TRIGGER_HELD_THRESHOLD) result.buttons |= 1 << 0;
		if (sdl_functions.get_gamepad_axis(gamepad, SDL_AXIS_RIGHT_TRIGGER) > SDL_TRIGGER_HELD_THRESHOLD) result.buttons |= 1 << 1;
		// SDL's y axes are positive downwards, as PadState's
		keep_furthest_stick(&result.left_stick_x, &result.left_stick_y,
			sdl_stick_axis(sdl_functions.get_gamepad_axis(gamepad, SDL_AXIS_LEFT_X)),
			sdl_stick_axis(sdl_functions.get_gamepad_axis(gamepad, SDL_AXIS_LEFT_Y)));
		keep_furthest_stick(&result.right_stick_x, &result.right_stick_y,
			sdl_stick_axis(sdl_functions.get_gamepad_axis(gamepad, SDL_AXIS_RIGHT_X)),
			sdl_stick_axis(sdl_functions.get_gamepad_axis(gamepad, SDL_AXIS_RIGHT_Y)));
	}
}

<* Puts stick (`x`, `y`) into (`*kept_x`, `*kept_y`) when it is tilted further. *>
fn void keep_furthest_stick(float* kept_x, float* kept_y, float x, float y) @private
{
	if (x * x + y * y <= *kept_x * *kept_x + *kept_y * *kept_y) return;
	*kept_x = x;
	*kept_y = y;
}
