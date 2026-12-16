// Loads the Archipelago client library (goggles_archipelago.dll, and the APCpp.dll it needs) from a folder of our
// choosing before anything calls it: for the in-game overlay, which runs inside the game program.
//
// Why: the library is delay-loaded (vendor/archipelago.c3l: loaded at the first call into it), and Windows looks
// for a delay-loaded DLL next to the *program*: inside the game that is the game's folder, not the overlay's. A first
// call that finds no library there stops the program, the game included. So the overlay loads it by its full path
// first (LOAD_WITH_ALTERED_SEARCH_PATH also finds APCpp.dll next to it); the delay-load then finds the library
// already loaded by its name, and when this load fails the overlay never calls the library at all.
//
// The window needs none of this: its libraries sit next to it (platform/runtime_libraries.c3).
// With the GOGGLES_ARCHIPELAGO feature; Windows only (elsewhere nothing loads, as platform/archipelago.c3 does nothing).
module goggles::platform::archipelago_preload @feat(GOGGLES_ARCHIPELAGO);
import goggles::core::fs;

<* The library's files, in the order they must load. *>
const String CLIENT_LIBRARY_FILE_NAME = "goggles_archipelago.dll";
const String NETWORK_LIBRARY_FILE_NAME = "APCpp.dll";

const uint LOAD_WITH_ALTERED_SEARCH_PATH @local = 0x0000_0008;
extern fn void* win32_load_library_ex(WString file_name, void* reserved, uint flags) @cname("LoadLibraryExW") @local @feat(WIN32);

<* Loads the client library from `folder`. True when it is loaded (then platform/archipelago may be called). *>
fn bool load_from_folder(String folder) => @pool()
{
	$if env::WIN32:
		String path = fs::join(tmem, folder, CLIENT_LIBRARY_FILE_NAME);
		if (!fs::is_file(path)) return false;
		WString? wide = path.to_temp_wstring();
		if (catch wide) return false;
		return win32_load_library_ex(wide, null, LOAD_WITH_ALTERED_SEARCH_PATH) != null;
	$else
		return false;
	$endif
}
