<*
 egui_sdl3 clipboard and URL helpers. The input state itself is `egui_winit::State` (aliased as `egui_sdl3::State`):
 `Window.handle_event` turns SDL events into egui_winit WindowEvents and sends them to the attached State.

 Text arrives as SDL_EVENT_TEXT_INPUT (sent as a text-only KeyEvent, or an IME commit after SDL_EVENT_TEXT_EDITING).
 On desktops text input stays enabled; on devices with a screen keyboard it is started while egui wants the IME
 (`Window.set_ime_allowed`).
*>
module egui_sdl3 @feat(EGUI_SDL3);
import egui, emath, sdl3, sdl3::stdinc, std::io;

<* The clipboard holds no text, or SDL could not read it. *>
excuse CLIPBOARD_UNAVAILABLE;

<*
 The clipboard text, allocated with `allocator` ("" if the clipboard is empty).
 @return? CLIPBOARD_UNAVAILABLE : "if SDL could not read the clipboard"
*>
fn String? clipboard_text(Allocator allocator)
{
	ZString s = (ZString)sdl3::getClipboardText();
	if (!s) return CLIPBOARD_UNAVAILABLE~;
	defer stdinc::free(s);
	return s.str_view().copy(allocator);
}

<* Open a URL (or file) with the user's default handler (SDL_OpenURL). *>
fn void open_url(String url)
{
	@pool()
	{
		if (!sdl3::openURL(url.zstr_tcopy())) io::eprintfn("egui_sdl3: cannot open %s: %s", url, ((ZString)sdl3::getError()).str_view());
	};
}
