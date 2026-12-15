// The running game's GameData flags, read and written in the PC port's memory (docs/ARCHIPELAGO.md, step 7): how the
// Archipelago tab hands items to the game while it runs, and sees the goal.
//
// The layout is OotrR's (src/oot_rando/tracker/live_memory.py, MIT; taken from Hookshot v2.1.0's cheat menu): the
// game's memory sits at a fixed host address (HOST_BASE plus the guest address); GAMEDATA_SLOT holds a pointer to a
// holder whose first word is the GameDataMgr. From the manager:
//   +16  u32  Bool count                 +24  u64  Bool entries (24 bytes each; the value is bit 0 of byte 22)
//   +32  u64  Bool hash table            +44  u32  the table's size
// The table is (u32 murmur3 of the name, u32 entry index) pairs, open addressing from `hash % size`, probing on.
// Only for the game update the references target (OotrR's Bool64 note names v131072); `locate` refuses a table that
// lacks Sequence_IsChildhood, a flag every game has, so another layout is never written to.
//
// What is read and written goes through `GuestMemory`, so the tests run on memory of their own; the Longshot process
// (Windows) is game_memory_windows.c3.
//
// Only in builds with the GOGGLES_ARCHIPELAGO feature (the window's Debug and Release builds), as everything Archipelago.
module goggles::platform::game_memory @feat(GOGGLES_ARCHIPELAGO);
import goggles::core::hash;

<* Where the game's memory starts in the PC port's address space. *>
const ulong HOST_BASE = 0x1000_0000_0000;
<* The guest address of the pointer to the GameDataMgr's holder. *>
const ulong GAMEDATA_SLOT = 0x84C9_E180;
<* A flag every game has: a table without it isn't the GameData table. *>
const String PROBE_FLAG = "Sequence_IsChildhood";
<* The largest table and Bool count believed (a wrong pointer reads nonsense sizes). *>
const uint MAX_TABLE_SIZE = 1 << 20;
const uint MAX_BOOL_COUNT = 1 << 20;
const ulong BOOL_ENTRY_SIZE = 24;
const ulong BOOL_VALUE_OFFSET = 22;

<* The game isn't running, or its memory can't be read or written. *>
excuse GAME_NOT_RUNNING;
<* The game runs but its data isn't loaded yet (the title screen), or isn't laid out as expected (another update). *>
excuse GAME_DATA_NOT_READY;
<* The game has no Bool of that name (a seed without the Archipelago patch, say). *>
excuse NO_SUCH_FLAG;

<* The game's memory, by guest address. *>
interface GuestMemory
{
	<* Fills `buffer` from `guest_address`. Faults: GAME_NOT_RUNNING. *>
	fn void? read(ulong guest_address, char[] buffer);
	<* Writes `bytes` at `guest_address`. Faults: GAME_NOT_RUNNING. *>
	fn void? write(ulong guest_address, char[] bytes);
}

<* Where the game's Bool flags are, found by `locate`. *>
struct GameData
{
	GuestMemory memory;
	ulong table;
	uint table_size;
	ulong entries;
	uint count;
}

fn ulong? read_u64(GuestMemory memory, ulong guest_address) @local
{
	char[8] bytes;
	memory.read(guest_address, &bytes)!;
	return bitcast(bytes, ulong);
}

fn uint? read_u32(GuestMemory memory, ulong guest_address) @local
{
	char[4] bytes;
	memory.read(guest_address, &bytes)!;
	return bitcast(bytes, uint);
}

<* Finds the GameData Bool table in `memory`. Faults: GAME_NOT_RUNNING, GAME_DATA_NOT_READY. *>
fn GameData? locate(GuestMemory memory)
{
	ulong holder = read_u64(memory, GAMEDATA_SLOT)!;
	if (!holder) return GAME_DATA_NOT_READY~;
	ulong manager = read_u64(memory, holder)!;
	if (!manager) return GAME_DATA_NOT_READY~;
	GameData data = {
		.memory = memory,
		.table = read_u64(memory, manager + 32)!,
		.table_size = read_u32(memory, manager + 44)!,
		.entries = read_u64(memory, manager + 24)!,
		.count = read_u32(memory, manager + 16)!,
	};
	if (!data.table || !data.entries) return GAME_DATA_NOT_READY~;
	if (data.table_size == 0 || data.table_size > MAX_TABLE_SIZE) return GAME_DATA_NOT_READY~;
	if (data.count == 0 || data.count > MAX_BOOL_COUNT) return GAME_DATA_NOT_READY~;
	if (catch data.entry_of(PROBE_FLAG)) return GAME_DATA_NOT_READY~;
	return data;
}

<* The guest address of Bool `name`'s value byte. Faults: NO_SUCH_FLAG, GAME_NOT_RUNNING. *>
fn ulong? GameData.entry_of(&self, String name)
{
	uint key = hash::murmur3_flag_hash(name);
	for (uint probe = 0; probe < self.table_size; probe++)
	{
		uint slot = (uint)(((ulong)key + probe) % self.table_size);
		uint found = read_u32(self.memory, self.table + (ulong)slot * 8)!;
		if (found == 0) return NO_SUCH_FLAG~;
		if (found != key) continue;
		uint index = read_u32(self.memory, self.table + (ulong)slot * 8 + 4)!;
		if (index >= self.count) return NO_SUCH_FLAG~;
		return self.entries + (ulong)index * BOOL_ENTRY_SIZE + BOOL_VALUE_OFFSET;
	}
	return NO_SUCH_FLAG~;
}

<* Bool `name`'s value now. Faults: NO_SUCH_FLAG, GAME_NOT_RUNNING. *>
fn bool? GameData.flag(&self, String name)
{
	char[1] value;
	self.memory.read(self.entry_of(name)!, &value)!;
	return (value[0] & 1) != 0;
}

<* Sets Bool `name` to `on`, keeping the byte's other bits. Faults: NO_SUCH_FLAG, GAME_NOT_RUNNING. *>
fn void? GameData.set_flag(&self, String name, bool on)
{
	ulong address = self.entry_of(name)!;
	char[1] value;
	self.memory.read(address, &value)!;
	value[0] = (value[0] & 0xFE) | (on ? 1 : 0);
	self.memory.write(address, &value)!;
}
