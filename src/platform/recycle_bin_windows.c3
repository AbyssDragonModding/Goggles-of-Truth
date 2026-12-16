// The Recycle Bin on Windows, for goggles::platform::recycle_bin (recycle_bin.c3): SHFileOperationW's FO_DELETE with
// FOF_ALLOWUNDO, which moves the item to the Recycle Bin instead of deleting it.
module goggles::platform::recycle_bin @feat(WIN32) @link("shell32");
import std::core::string, goggles::core::fs;

<* SHFILEOPSTRUCTW (shellapi.h; natural alignment on 64-bit Windows). *>
struct ShFileOpStructW @local
{
	void* hwnd;
	uint w_func;
	Char16* p_from;
	Char16* p_to;
	ushort f_flags;
	CInt f_any_operations_aborted;
	void* h_name_mappings;
	Char16* lpsz_progress_title;
}

const uint FO_DELETE @local = 0x0003;
const ushort FOF_SILENT @local = 0x0004;
const ushort FOF_NOCONFIRMATION @local = 0x0010;
const ushort FOF_ALLOWUNDO @local = 0x0040;
const ushort FOF_NOERRORUI @local = 0x0400;
<* asks before deleting for good an item that can't go to the Recycle Bin (overrides FOF_NOCONFIRMATION for that) *>
const ushort FOF_WANTNUKEWARNING @local = 0x4000;

extern fn CInt sh_file_operation_w(ShFileOpStructW* operation) @cname("SHFileOperationW") @local;

fn void? move_to_recycle_bin_windows(String path) @private => @pool()
{
	// why: SHFileOperationW wants a full path with backslashes, and pFrom is a list ending in two NULs (the "\0" here,
	// then the one the conversion adds)
	String windows_path = (fs::absolute(tmem, path) ?? path).treplace("/", "\\");
	WString? from = string::tformat("%s\0", windows_path).to_temp_wstring();
	if (catch from) return RECYCLE_BIN_UNAVAILABLE~;
	ShFileOpStructW operation = {
		.w_func = FO_DELETE,
		.p_from = from,
		.f_flags = FOF_ALLOWUNDO | FOF_NOCONFIRMATION | FOF_SILENT | FOF_NOERRORUI | FOF_WANTNUKEWARNING,
	};
	CInt result = sh_file_operation_w(&operation);
	if (operation.f_any_operations_aborted) return RECYCLE_CANCELLED~;
	if (result != 0) return RECYCLE_BIN_UNAVAILABLE~;
	// SHFileOperationW can report success with the item still there (a file in use is skipped quietly)
	if (fs::exists(path)) return RECYCLE_BIN_UNAVAILABLE~;
}
