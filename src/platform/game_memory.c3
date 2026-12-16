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
// Where Link is, for the overlay's Map window (OotrR's LiveGameData.where): three more GameData values, each in the
// table of its type. The manager's first HEADER_AREA bytes hold one header per type (the Bool one is at +16), each:
//   +0  u32  count      +8  u64  entries      +16  u64  hash table      +28  u32  the table's size
// with the same (u32 murmur3, u32 index) table. Player_Pos_For_Map is a Vector3 (entries of 64 bytes, x y z floats at
// +36), Player_Rot_For_Map a Float (40 bytes, the value at +28: Link's facing), Sequence_CurrentBanc a String64 (264
// bytes, the text at +116: "Area/Stage", the stage being the Banc's name, KokiriForest_Child).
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
<* How far into the GameDataMgr the type headers are looked for. *>
const ulong HEADER_AREA = 0x1000;
<* The values Link's place is read from, and where each type keeps its value (see the top of the file). *>
const String PLAYER_POSITION_VALUE = "Player_Pos_For_Map";
const String PLAYER_FACING_VALUE = "Player_Rot_For_Map";
const String CURRENT_BANC_VALUE = "Sequence_CurrentBanc";
const ulong VECTOR3_ENTRY_SIZE = 64;
const ulong VECTOR3_VALUE_OFFSET = 36;
const ulong FLOAT_ENTRY_SIZE = 40;
const ulong FLOAT_VALUE_OFFSET = 28;
const ulong STRING64_ENTRY_SIZE = 264;
const ulong STRING64_VALUE_OFFSET = 116;
const usz STRING64_LENGTH = 64;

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
	<* the GameDataMgr: its type headers are searched for the values of other types *>
	ulong manager;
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
		.manager = manager,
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

<* One type's table of values: a header in the GameDataMgr (see the top of the file). *>
struct ValueTable @local
{
	ulong entries;
	uint count;
	ulong table;
	uint table_size;
}

<* The index of value `key` in `values`' table. Faults: NO_SUCH_FLAG, GAME_NOT_RUNNING. *>
fn uint? index_in(GuestMemory memory, ValueTable values, uint key) @local
{
	for (uint probe = 0; probe < values.table_size; probe++)
	{
		uint slot = (uint)(((ulong)key + probe) % values.table_size);
		uint found = read_u32(memory, values.table + (ulong)slot * 8)!;
		if (found == 0) return NO_SUCH_FLAG~;
		if (found != key) continue;
		uint index = read_u32(memory, values.table + (ulong)slot * 8 + 4)!;
		if (index >= values.count) return NO_SUCH_FLAG~;
		return index;
	}
	return NO_SUCH_FLAG~;
}

<*
 The guest address of value `name`'s data, in the table whose entries are `entry_size` bytes, the data `value_offset`
 into one: each header of the manager's first HEADER_AREA bytes that looks like a table is asked for `name`. Faults:
 NO_SUCH_FLAG (no table has it), GAME_NOT_RUNNING.
*>
fn ulong? GameData.value_of(&self, String name, ulong entry_size, ulong value_offset)
{
	uint key = hash::murmur3_flag_hash(name);
	for (ulong offset = 0; offset + 32 <= HEADER_AREA; offset += 8)
	{
		ulong header = self.manager + offset;
		ValueTable values = {
			.count = read_u32(self.memory, header)!,
			.entries = read_u64(self.memory, header + 8) ?? 0,
			.table = read_u64(self.memory, header + 16) ?? 0,
			.table_size = read_u32(self.memory, header + 28) ?? 0,
		};
		if (!values.entries || !values.table || values.count == 0 || values.count > MAX_BOOL_COUNT) continue;
		if (values.table_size == 0 || values.table_size > MAX_TABLE_SIZE) continue;
		// a header that isn't one reads as unreadable memory or no such key: the next is tried
		uint? index = index_in(self.memory, values, key);
		if (catch index) continue;
		return values.entries + (ulong)index * entry_size + value_offset;
	}
	return NO_SUCH_FLAG~;
}

<* Where Link is, as the game's own map screen knows it. *>
struct PlayerPlace
{
	<* world position (the units of the stages' Translate) *>
	float x;
	float y;
	float z;
	<* Player_Rot_For_Map as the game keeps it: Link's facing about the up axis *>
	float facing;
	bool childhood;
	<* the stage (the current Banc's name after its "/": KokiriForest_Child, InsideTheDekuTree); "" while none *>
	char[STRING64_LENGTH] stage_text;
	usz stage_length;
}

<* The stage's name (in the PlayerPlace itself). *>
fn String PlayerPlace.stage(&self) => (String)self.stage_text[:self.stage_length];

<* Where the values of Link's place are, found once (PlayerPlaceReader.find) and read every frame. *>
struct PlayerPlaceReader
{
	ulong position;
	ulong facing;
	ulong banc;
	ulong childhood;
}

<* Finds Link's place's values in `data`. Faults: NO_SUCH_FLAG (another game update), GAME_NOT_RUNNING. *>
fn PlayerPlaceReader? find_player_place(GameData* data)
{
	return {
		.position = data.value_of(PLAYER_POSITION_VALUE, VECTOR3_ENTRY_SIZE, VECTOR3_VALUE_OFFSET)!,
		.facing = data.value_of(PLAYER_FACING_VALUE, FLOAT_ENTRY_SIZE, FLOAT_VALUE_OFFSET)!,
		.banc = data.value_of(CURRENT_BANC_VALUE, STRING64_ENTRY_SIZE, STRING64_VALUE_OFFSET)!,
		.childhood = data.entry_of(PROBE_FLAG)!,
	};
}

<*
 Link's place now. Faults: GAME_NOT_RUNNING (unreadable), GAME_DATA_NOT_READY (values no place has: NaN, far out of
 any map, or a stage name that isn't text).
*>
fn PlayerPlace? PlayerPlaceReader.read(&self, GuestMemory memory)
{
	char[12] position;
	memory.read(self.position, &position)!;
	char[4] facing;
	memory.read(self.facing, &facing)!;
	char[1] childhood;
	memory.read(self.childhood, &childhood)!;
	char[STRING64_LENGTH] banc;
	memory.read(self.banc, &banc)!;
	PlayerPlace place = {
		.x = bitcast(*(char[4]*)&position[0], float),
		.y = bitcast(*(char[4]*)&position[4], float),
		.z = bitcast(*(char[4]*)&position[8], float),
		.facing = bitcast(facing, float),
		.childhood = (childhood[0] & 1) != 0,
	};
	// the game's worlds are a few thousand units across: anything else (NaN included) is not a position
	foreach (coordinate : (float[3]){ place.x, place.y, place.z, })
	{
		if (!(coordinate > -100000.0f && coordinate < 100000.0f)) return GAME_DATA_NOT_READY~;
	}
	if (!(place.facing > -100000.0f && place.facing < 100000.0f)) return GAME_DATA_NOT_READY~;
	usz length = 0;
	while (length < banc.len && banc[length] != 0) length++;
	// the stage: after the last '/'
	usz start = 0;
	for (usz index = 0; index < length; index++)
	{
		char character = banc[index];
		if (character < ' ' || character > '~') return GAME_DATA_NOT_READY~;
		if (character == '/') start = index + 1;
	}
	place.stage_length = length - start;
	place.stage_text[:place.stage_length] = banc[start:place.stage_length];
	return place;
}
