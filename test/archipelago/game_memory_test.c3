// Tests for goggles::platform::game_memory (src/platform/game_memory.c3): the GameData Bool table found and read and
// written in memory laid out as the game's, here a test memory of our own. Debug builds only (GOGGLES_ARCHIPELAGO).
module goggles::tests::archipelago::game_memory_test @feat(GOGGLES_ARCHIPELAGO);
import goggles::platform::game_memory, goggles::core::hash;
import std::collections::map;

<* Guest memory as a map of bytes (unwritten bytes read as 0). *>
struct TestMemory (GuestMemory)
{
	HashMap{ulong, char} bytes;
	usz writes;
}

fn void? TestMemory.read(&self, ulong guest_address, char[] buffer) @dynamic
{
	foreach (usz index, &byte : buffer) *byte = self.bytes.get(guest_address + index) ?? 0;
}

fn void? TestMemory.write(&self, ulong guest_address, char[] bytes) @dynamic
{
	foreach (usz index, byte : bytes) self.bytes.set(guest_address + index, byte);
	self.writes++;
}

fn void TestMemory.put_u64(&self, ulong address, ulong value)
{
	char[8] bytes = bitcast(value, char[8]);
	foreach (usz index, byte : bytes) self.bytes.set(address + index, byte);
}

fn void TestMemory.put_u32(&self, ulong address, uint value)
{
	char[4] bytes = bitcast(value, char[4]);
	foreach (usz index, byte : bytes) self.bytes.set(address + index, byte);
}

const ulong HOLDER = 0x9000_0000;
const ulong MANAGER = 0x9000_1000;
const ulong TABLE = 0x9001_0000;
const ulong ENTRIES = 0x9002_0000;
const uint TABLE_SIZE = 8;

<* A game whose Bools are `names` (entry i: names[i]), `on[i]` set, in a table of TABLE_SIZE slots. *>
fn void TestMemory.make_game(&self, String[] names, bool[] on)
{
	self.put_u64(game_memory::GAMEDATA_SLOT, HOLDER);
	self.put_u64(HOLDER, MANAGER);
	self.put_u32(MANAGER + 16, (uint)names.len);
	self.put_u64(MANAGER + 24, ENTRIES);
	self.put_u64(MANAGER + 32, TABLE);
	self.put_u32(MANAGER + 44, TABLE_SIZE);
	foreach (usz index, name : names)
	{
		uint key = hash::murmur3_flag_hash(name);
		uint slot = key % TABLE_SIZE;
		while (self.bytes.get(TABLE + (ulong)slot * 8) ?? 0 || self.bytes.get(TABLE + (ulong)slot * 8 + 1) ?? 0
			|| self.bytes.get(TABLE + (ulong)slot * 8 + 2) ?? 0 || self.bytes.get(TABLE + (ulong)slot * 8 + 3) ?? 0)
		{
			slot = (slot + 1) % TABLE_SIZE;
		}
		self.put_u32(TABLE + (ulong)slot * 8, key);
		self.put_u32(TABLE + (ulong)slot * 8 + 4, (uint)index);
		// the value byte's other bits are kept by a write
		self.bytes.set(ENTRIES + index * 24 + 22, 0b1010_0000 | (on[index] ? 1 : 0));
	}
}

fn void flags_are_read_and_written_by_name() @test
{
	TestMemory memory;
	memory.bytes.tinit();
	String[] names = { "Sequence_IsChildhood", "RandoAP.Recv.0123456789ab", "RandoAP.Pending", "IsGet.Item_Hookshot" };
	memory.make_game(names, { true, false, false, true });
	GameData data = game_memory::locate(&memory)!!;
	assert(data.flag("Sequence_IsChildhood")!!);
	assert(!data.flag("RandoAP.Pending")!!);
	assert(data.flag("IsGet.Item_Hookshot")!!);
	data.set_flag("RandoAP.Pending", true)!!;
	assert(data.flag("RandoAP.Pending")!!);
	assert(memory.bytes.get(ENTRIES + 2 * 24 + 22)!! == 0b1010_0001);
	data.set_flag("RandoAP.Pending", false)!!;
	assert(memory.bytes.get(ENTRIES + 2 * 24 + 22)!! == 0b1010_0000);
	// a flag the game doesn't have is never written
	usz writes = memory.writes;
	assert(@catch(data.set_flag("RandoAP.Recv.ffffffffffff", true)) == game_memory::NO_SUCH_FLAG);
	assert(memory.writes == writes);
}

fn void a_game_not_loaded_or_laid_out_otherwise_is_refused() @test
{
	TestMemory memory;
	memory.bytes.tinit();
	// nothing at the slot: the title screen
	assert(@catch(game_memory::locate(&memory)) == game_memory::GAME_DATA_NOT_READY);
	// a table without the flag every game has: another layout, never written to
	memory.make_game({ "SomethingElse" }, { false });
	assert(@catch(game_memory::locate(&memory)) == game_memory::GAME_DATA_NOT_READY);
}

fn void the_ports_programs_are_known_by_name() @test
{
	$if env::WIN32:
		assert(game_memory::is_port_program(`C:\Games\Longshot\longshot-game.exe`));
		assert(game_memory::is_port_program("D:/x/LongShot.EXE"));
		assert(!game_memory::is_port_program(`C:\Games\Longshot\longshot-launcher.exe`));
		assert(!game_memory::is_port_program("longshot.exe.bak"));
	$endif
}

<*
 Linux, the in-game overlay's reader of its own process (platform/game_memory_in_process_linux.c3): memory that isn't
 mapped (here: the game's fixed address, as this test program has no game there) is GAME_NOT_RUNNING, not a crash.
*>
fn void the_linux_in_process_reader_refuses_unmapped_memory_without_crashing() @test
{
	$if env::LINUX:
		game_memory::InProcessMemory memory = game_memory::own_game_memory();
		char[8] buffer;
		assert(@catch(memory.read(game_memory::GAMEDATA_SLOT, &buffer)) == game_memory::GAME_NOT_RUNNING);
		assert(@catch(game_memory::locate(&memory)) == game_memory::GAME_NOT_RUNNING);
	$endif
}
