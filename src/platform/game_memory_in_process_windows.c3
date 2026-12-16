// The game's memory from inside the game itself, for game_memory.c3: what the in-game overlay (which the game loads,
// src/overlay) reads and writes the game's flags with when it hands the game Archipelago items. No other process is
// opened: the overlay is in the game's own address space.
//
// Why ReadProcessMemory / WriteProcessMemory on the overlay's own process instead of reading the pointers directly:
// an address that isn't mapped (the title screen, another game update, a pointer read mid-change) then fails with
// GAME_NOT_RUNNING instead of crashing the game.
//
// Windows only, with the GOGGLES_ARCHIPELAGO feature (the window's builds and the overlay library).
module goggles::platform::game_memory @feat(GOGGLES_ARCHIPELAGO & WIN32);

extern fn void* win32_current_process() @cname("GetCurrentProcess") @local;
extern fn CInt win32_read_own_memory(void* process, void* address, void* buffer, usz size, usz* read)
	@cname("ReadProcessMemory") @local;
extern fn CInt win32_write_own_memory(void* process, void* address, void* buffer, usz size, usz* written)
	@cname("WriteProcessMemory") @local;

<* The game's memory, read and written from inside the game (the in-game overlay). Nothing to close. *>
struct InProcessMemory (GuestMemory)
{
	<* GetCurrentProcess's pseudo handle: always valid, never closed *>
	void* process;
}

<* The memory of the game this code runs in. *>
fn InProcessMemory own_game_memory() => { .process = win32_current_process() };

fn void? InProcessMemory.read(&self, ulong guest_address, char[] buffer) @dynamic
{
	usz read;
	void* address = (void*)(uptr)(HOST_BASE + guest_address);
	if (!win32_read_own_memory(self.process, address, buffer.ptr, buffer.len, &read) || read != buffer.len)
	{
		return GAME_NOT_RUNNING~;
	}
}

fn void? InProcessMemory.write(&self, ulong guest_address, char[] bytes) @dynamic
{
	usz written;
	void* address = (void*)(uptr)(HOST_BASE + guest_address);
	if (!win32_write_own_memory(self.process, address, bytes.ptr, bytes.len, &written) || written != bytes.len)
	{
		return GAME_NOT_RUNNING~;
	}
}
