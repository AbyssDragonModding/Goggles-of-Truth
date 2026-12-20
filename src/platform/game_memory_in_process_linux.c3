// The game's memory from inside the game itself, Linux: the twin of game_memory_in_process_windows.c3, for the in-game
// overlay's Map window (where Link is). The Linux game keeps its memory at the same fixed host address as on Windows
// (HOST_BASE: checked in Longshot nightly-1747's longshot-game, December 2026).
//
// Why process_vm_readv / process_vm_writev on the overlay's own process instead of reading the pointers directly: an
// address that isn't mapped (the title screen, another game update, a pointer read mid-change) then fails with EFAULT,
// which is GAME_NOT_RUNNING here, instead of crashing the game. A process may always use them on itself (no ptrace
// permission is asked for one's own process).
//
// Linux only, with the GOGGLES_ARCHIPELAGO feature (the overlay library has it for its game_memory).
module goggles::platform::game_memory @feat(GOGGLES_ARCHIPELAGO & LINUX);

<* struct iovec (sys/uio.h) *>
struct LinuxIoVector @local
{
	void* base;
	usz length;
}

extern fn CInt linux_getpid() @cname("getpid") @local;
extern fn sz linux_process_vm_readv(CInt pid, LinuxIoVector* local_vectors, ulong local_count,
	LinuxIoVector* remote_vectors, ulong remote_count, ulong flags) @cname("process_vm_readv") @local;
extern fn sz linux_process_vm_writev(CInt pid, LinuxIoVector* local_vectors, ulong local_count,
	LinuxIoVector* remote_vectors, ulong remote_count, ulong flags) @cname("process_vm_writev") @local;

<* The game's memory, read and written from inside the game (the in-game overlay). Nothing to close. *>
struct InProcessMemory (GuestMemory)
{
	<* this process's id (the game's, as the overlay runs in it) *>
	CInt pid;
}

<* The memory of the game this code runs in. *>
fn InProcessMemory own_game_memory() => { .pid = linux_getpid() };

fn void? InProcessMemory.read(&self, ulong guest_address, char[] buffer) @dynamic
{
	LinuxIoVector local = { .base = buffer.ptr, .length = buffer.len };
	LinuxIoVector remote = { .base = (void*)(uptr)(HOST_BASE + guest_address), .length = buffer.len };
	sz read = linux_process_vm_readv(self.pid, &local, 1, &remote, 1, 0);
	if (read != (sz)buffer.len) return GAME_NOT_RUNNING~;
}

fn void? InProcessMemory.write(&self, ulong guest_address, char[] bytes) @dynamic
{
	LinuxIoVector local = { .base = bytes.ptr, .length = bytes.len };
	LinuxIoVector remote = { .base = (void*)(uptr)(HOST_BASE + guest_address), .length = bytes.len };
	sz written = linux_process_vm_writev(self.pid, &local, 1, &remote, 1, 0);
	if (written != (sz)bytes.len) return GAME_NOT_RUNNING~;
}
