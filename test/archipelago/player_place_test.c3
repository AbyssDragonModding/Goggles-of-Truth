// Tests for Link's place in goggles::platform::game_memory (src/platform/game_memory.c3): the Vector3, Float and
// String64 values the game's own map screen keeps, found in their types' tables and read, in a test memory laid out
// as the game's (game_memory_test's TestMemory). Debug builds only (GOGGLES_ARCHIPELAGO).
module goggles::tests::archipelago::player_place @feat(GOGGLES_ARCHIPELAGO);
import goggles::platform::game_memory, goggles::core::hash;
import goggles::tests::archipelago::game_memory_test;

const ulong VECTOR3_HEADER = game_memory_test::MANAGER + 0x200;
const ulong FLOAT_HEADER = game_memory_test::MANAGER + 0x300;
const ulong STRING64_HEADER = game_memory_test::MANAGER + 0x400;

<* One type's table holding value `name` as its entry `index` of `count`, the table at `table`, entries at `entries`. *>
fn void put_value_table(TestMemory* memory, ulong header, String name, uint index, uint count, ulong table, ulong entries)
{
	memory.put_u32(header, count);
	memory.put_u64(header + 8, entries);
	memory.put_u64(header + 16, table);
	memory.put_u32(header + 28, 4);
	uint key = hash::murmur3_flag_hash(name);
	memory.put_u32(table + (ulong)(key % 4) * 8, key);
	memory.put_u32(table + (ulong)(key % 4) * 8 + 4, index);
}

fn void put_float(TestMemory* memory, ulong address, float value) => memory.put_u32(address, bitcast(value, uint));

fn void put_text(TestMemory* memory, ulong address, String text)
{
	foreach (usz index, character : text) memory.bytes.set(address + index, character);
}

fn void the_names_are_the_ones_ootrr_reads() @test
{
	// OotrR's live_memory.py keeps these keys: the same names hashed as every GameData name
	assert(hash::murmur3_flag_hash(game_memory::PLAYER_POSITION_VALUE) == 0x960AD56A);
	assert(hash::murmur3_flag_hash(game_memory::PLAYER_FACING_VALUE) == 0xA4AEE8CD);
	assert(hash::murmur3_flag_hash(game_memory::CURRENT_BANC_VALUE) == 0x1D6189DA);
}

fn void links_place_is_found_in_its_types_tables_and_read() @test
{
	TestMemory memory;
	memory.bytes.tinit();
	memory.make_game({ game_memory::PROBE_FLAG }, { true });
	// each value the second entry of its type's table
	put_value_table(&memory, VECTOR3_HEADER, game_memory::PLAYER_POSITION_VALUE, 1, 2, 0x9100_0000, 0x9110_0000);
	put_value_table(&memory, FLOAT_HEADER, game_memory::PLAYER_FACING_VALUE, 1, 2, 0x9200_0000, 0x9210_0000);
	put_value_table(&memory, STRING64_HEADER, game_memory::CURRENT_BANC_VALUE, 1, 2, 0x9300_0000, 0x9310_0000);
	ulong position = 0x9110_0000 + game_memory::VECTOR3_ENTRY_SIZE + game_memory::VECTOR3_VALUE_OFFSET;
	put_float(&memory, position, -12.5f);
	put_float(&memory, position + 4, 101.0f);
	put_float(&memory, position + 8, 40.25f);
	put_float(&memory, 0x9210_0000 + game_memory::FLOAT_ENTRY_SIZE + game_memory::FLOAT_VALUE_OFFSET, 1.5f);
	put_text(&memory, 0x9310_0000 + game_memory::STRING64_ENTRY_SIZE + game_memory::STRING64_VALUE_OFFSET, "Dungeon/InsideTheDekuTree");

	GameData data = game_memory::locate(&memory)!!;
	PlayerPlaceReader reader = game_memory::find_player_place(&data)!!;
	PlayerPlace place = reader.read(&memory)!!;
	assert(place.x == -12.5f && place.y == 101.0f && place.z == 40.25f && place.facing == 1.5f);
	assert(place.childhood);
	assert(place.stage() == "InsideTheDekuTree");

	// a position that is no position (NaN), or a stage name that isn't text, is refused
	memory.put_u32(position, 0x7FC0_0000);
	assert(@catch(reader.read(&memory)) == game_memory::GAME_DATA_NOT_READY);
	put_float(&memory, position, 3.0f);
	memory.bytes.set(0x9310_0000 + game_memory::STRING64_ENTRY_SIZE + game_memory::STRING64_VALUE_OFFSET, 7);
	assert(@catch(reader.read(&memory)) == game_memory::GAME_DATA_NOT_READY);
}

fn void a_game_without_the_values_has_no_place() @test
{
	TestMemory memory;
	memory.bytes.tinit();
	memory.make_game({ game_memory::PROBE_FLAG }, { false });
	GameData data = game_memory::locate(&memory)!!;
	assert(@catch(game_memory::find_player_place(&data)) == game_memory::NO_SUCH_FLAG);
}
