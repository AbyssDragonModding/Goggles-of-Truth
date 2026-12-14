// The running PC port's memory on Windows, for game_memory.c3: the process is found by its program's name (OotrR's
// pc_port.py KNOWN_EXES: Longshot 4 runs the game as longshot-game.exe, older ports as longshot.exe, hookshot.exe,
// impshot.exe) and a first read of GAMEDATA_SLOT, which only the game process (not its launcher) can answer. Reads
// with ReadProcessMemory, writes one flag byte at a time with WriteProcessMemory.
//
// Debug builds only (the GOGGLES_ARCHIPELAGO feature), Windows only.
module goggles::platform::game_memory @feat(GOGGLES_ARCHIPELAGO) @if(env::WIN32);

<* The port's program names, lower case. *>
const String[] PORT_PROGRAM_NAMES = { "longshot-game.exe", "longshot.exe", "hookshot.exe", "impshot.exe" };

const uint PROCESS_VM_READ = 0x0010;
const uint PROCESS_VM_WRITE = 0x0020;
const uint PROCESS_VM_OPERATION = 0x0008;
const uint PROCESS_QUERY_LIMITED_INFORMATION = 0x1000;

extern fn CInt win32_enum_processes(uint* process_ids, uint bytes, uint* bytes_returned) @cname("K32EnumProcesses") @local;
extern fn void* win32_open_process(uint access, CInt inherit, uint process_id) @cname("OpenProcess") @local;
extern fn CInt win32_close(void* handle) @cname("CloseHandle") @local;
extern fn CInt win32_query_image_name(void* process, uint flags, Char16* name, uint* size)
	@cname("QueryFullProcessImageNameW") @local;
extern fn CInt win32_read_process_memory(void* process, void* address, void* buffer, usz size, usz* read)
	@cname("ReadProcessMemory") @local;
extern fn CInt win32_write_process_memory(void* process, void* address, void* buffer, usz size, usz* written)
	@cname("WriteProcessMemory") @local;

<* The port's game process, open for reading and writing its memory. `close()` it. *>
struct PortProcess (GuestMemory)
{
	void* handle;
	uint process_id;
}

fn void? PortProcess.read(&self, ulong guest_address, char[] buffer) @dynamic
{
	usz read;
	void* address = (void*)(uptr)(HOST_BASE + guest_address);
	if (!win32_read_process_memory(self.handle, address, buffer.ptr, buffer.len, &read) || read != buffer.len)
	{
		return GAME_NOT_RUNNING~;
	}
}

fn void? PortProcess.write(&self, ulong guest_address, char[] bytes) @dynamic
{
	usz written;
	void* address = (void*)(uptr)(HOST_BASE + guest_address);
	if (!win32_write_process_memory(self.handle, address, bytes.ptr, bytes.len, &written) || written != bytes.len)
	{
		return GAME_NOT_RUNNING~;
	}
}

fn void PortProcess.close(&self)
{
	if (self.handle) win32_close(self.handle);
	self.handle = null;
}

<* Does `path` (a program's full path) end in one of the port's program names? *>
fn bool is_port_program(String path)
{
	usz start = 0;
	foreach (usz index, c : path) if (c == '\\' || c == '/') start = index + 1;
	String name = path[start..];
	foreach (known : PORT_PROGRAM_NAMES)
	{
		if (name.len != known.len) continue;
		bool same = true;
		foreach (usz index, c : name) if (c.to_lower() != known[index]) same = false;
		if (same) return true;
	}
	return false;
}

<* The running port's game process. Faults: GAME_NOT_RUNNING (none, or it can't be opened for writing). *>
fn PortProcess? attach() => @pool()
{
	uint[4096] process_ids;
	uint bytes_returned;
	if (!win32_enum_processes(&process_ids, (uint)(process_ids.len * 4), &bytes_returned)) return GAME_NOT_RUNNING~;
	usz process_count = bytes_returned / 4;
	for (usz index = 0; index < process_count; index++)
	{
		uint process_id = process_ids[index];
		if (process_id == 0) continue;
		void* handle = win32_open_process(PROCESS_VM_READ | PROCESS_VM_WRITE | PROCESS_VM_OPERATION
			| PROCESS_QUERY_LIMITED_INFORMATION, 0, process_id);
		if (!handle) continue;
		Char16[1024] name_buffer;
		uint name_length = (uint)name_buffer.len;
		bool is_port = false;
		if (win32_query_image_name(handle, 0, &name_buffer, &name_length))
		{
			if (try name = string::from_utf16(tmem, name_buffer[:name_length])) is_port = is_port_program(name);
		}
		if (!is_port)
		{
			win32_close(handle);
			continue;
		}
		PortProcess process = { .handle = handle, .process_id = process_id };
		// only the game process has the game's memory (Longshot 4's launcher has the same name's sibling)
		char[8] probe;
		if (catch process.read(GAMEDATA_SLOT, &probe))
		{
			process.close();
			continue;
		}
		return process;
	}
	return GAME_NOT_RUNNING~;
}
