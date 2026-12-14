// Tests for goggles::formats::bfres (src/formats/bfres.c3, new in 0.9.0: no Zig counterpart): half-precision floats,
// and shrinking the game's Kokiri Forest ladder (Climbing Requires the Ladder). The test that reads the game's romfs
// (GAME_ROMFS) returns early when it is missing, so the suite runs on any computer.
module goggles::tests::formats::bfres;
import goggles::formats::bfres, goggles::formats::zstd;
import goggles::core::bytes, goggles::core::fs;
import std::math;

const String GAME_ROMFS = "D:/Emulation/ROMS/Switch 2/The Legend of Zelda Ocarina of Time_extracted/romfs/";

<* The romfs file at `relative_path` (allocated with `allocator`), or an empty slice when it or the romfs is missing. *>
fn char[] read_romfs_file(Allocator allocator, String relative_path) @local
{
	String path = GAME_ROMFS.tconcat(relative_path);
	if (!fs::exists(path)) return {};
	return fs::read_all(allocator, path)!!;
}

<* A zstd-compressed romfs file, decompressed with the game's dictionaries; empty when missing. *>
fn char[] read_compressed_romfs_file(Allocator allocator, String relative_path) @local
{
	char[] dictionaries = read_romfs_file(allocator, "Pack/ZsDic.pack.zs");
	char[] compressed = read_romfs_file(allocator, relative_path);
	if (!dictionaries.ptr || !compressed.ptr) return {};
	zstd::Context context;
	context.init(allocator, dictionaries)!!;
	defer context.free();
	return context.decompress(allocator, compressed)!!.data;
}

fn void half_floats_read_and_round_like_ieee() @test
{
	assert(bfres::half_to_float(0x3C00) == 1.0f);
	assert(bfres::half_to_float(0xC000) == -2.0f);
	assert(bfres::half_to_float(0x0000) == 0.0f);
	assert(bfres::half_to_float(0x7BFF) == 65504.0f);
	// the smallest subnormal: 2^-24
	assert(bfres::half_to_float(0x0001) == 5.9604644775390625e-8f);
	assert(bfres::float_to_half(1.0f) == 0x3C00);
	assert(bfres::float_to_half(-2.0f) == 0xC000);
	assert(bfres::float_to_half(65504.0f) == 0x7BFF);
	assert(bfres::float_to_half(1.0e6f) == 0x7C00);
	assert(bfres::float_to_half(5.9604644775390625e-8f) == 0x0001);
	assert(bfres::float_to_half(1.0e-9f) == 0x0000);
	// 1 + 2^-11 is halfway between 1 and the next half (1 + 2^-10): ties go to the even one, 1
	assert(bfres::float_to_half(1.00048828125f) == 0x3C00);
	// just past halfway rounds up
	assert(bfres::float_to_half(1.0005f) == 0x3C01);
	// every half (but infinities and NaNs) comes back as itself
	for (uint half = 0; half < 0x10000; half++)
	{
		if ((half & 0x7C00) == 0x7C00) continue;
		assert(bfres::float_to_half(bfres::half_to_float((ushort)half)) == (ushort)half, "%x", half);
	}
}

<*
 The Kokiri Forest ladder (7.3 m tall: its RSDB box) shrinks by the factor given: both of its vertex buffers, every
 vertex, and the half-float w stays 1. A file of another kind is refused untouched.
*>
fn void the_kokiri_ladder_model_shrinks() @test => @pool()
{
	char[] model = read_compressed_romfs_file(tmem, "Model/Land_Kokiri_LadderWood_A.Land_Kokiri_LadderWood_A.bfres.zs");
	if (!model.ptr) return;
	float[3] game_min;
	float[3] game_max;
	usz game_vertices = position_bounds(model, &game_min, &game_max);
	assert(game_vertices == 20458 + 12638, "%d", game_vertices);
	assert(game_max[1] > 7.28f && game_max[1] < 7.30f, "%f", game_max[1]);

	char[] shrunk = alloc::clone_slice(tmem, model);
	assert(bfres::scale_vertex_positions(shrunk, 0.07f)!! == game_vertices);
	float[3] shrunk_min;
	float[3] shrunk_max;
	assert(position_bounds(shrunk, &shrunk_min, &shrunk_max) == game_vertices);
	for (usz axis = 0; axis < 3; axis++)
	{
		// half precision: within a thousandth of a metre
		assert(math::abs(shrunk_max[axis] - game_max[axis] * 0.07f) < 0.001f, "axis %d: %f", axis, shrunk_max[axis]);
		assert(math::abs(shrunk_min[axis] - game_min[axis] * 0.07f) < 0.001f, "axis %d: %f", axis, shrunk_min[axis]);
	}
	// only the positions changed: the rest of the file is the game's
	usz changed_bytes = 0;
	foreach (index, byte : model) if (shrunk[index] != byte) changed_bytes++;
	assert(changed_bytes <= game_vertices * 6, "%d", changed_bytes);

	char[] not_a_model = alloc::clone_slice(tmem, model);
	not_a_model[0] = 'X';
	assert(@catch(bfres::scale_vertex_positions(not_a_model, 0.5f)) == bytes::INVALID_DATA);
	assert(mem::equals(not_a_model[1..], model[1..]));
}

<*
 Cut at 1.6 m (between its fourth and fifth rung), the ladder keeps its size and layout: every triangle wholly above
 is emptied (all of the upper half, shape 0's detailed mesh, and the upper parts of its two lower details: 35586 in
 all, counted from the game's file), every vertex is at 1.6 m or lower, and every triangle left reaches below it.
 A file of another kind is refused untouched.
*>
fn void the_kokiri_ladder_model_cuts_off_above_its_fourth_rung() @test => @pool()
{
	char[] model = read_compressed_romfs_file(tmem, "Model/Land_Kokiri_LadderWood_A.Land_Kokiri_LadderWood_A.bfres.zs");
	if (!model.ptr) return;
	char[] cut = alloc::clone_slice(tmem, model);
	assert(bfres::cut_above(cut, 1.6f)!! == 35586);
	assert(cut.len == model.len);
	float[3] low;
	float[3] high;
	assert(position_bounds(cut, &low, &high) == 20458 + 12638);
	assert(high[1] <= 1.6f && high[1] > 1.59f, "%f", high[1]);
	assert(low[1] == bfres::half_to_float(bfres::float_to_half(-0.06988525390625f)));
	// the lower half (shape 1, one level of detail: 52356 indices at 0x29200 past the data start, its vertices at
	// 0xA6B00): every triangle left has a corner the game's file put below the cut
	usz left = 0;
	for (usz triangle = 0; triangle < 52356 / 3; triangle++)
	{
		sz first_index = (sz)(0x4000 + 0x29200 + triangle * 6);
		ushort[3] corners;
		for (sz corner = 0; corner < 3; corner++) corners[corner] = bytes::u16_at(cut, first_index + corner * 2)!!;
		if (corners[0] == corners[1] && corners[1] == corners[2]) continue;
		left++;
		bool reaches_below = false;
		foreach (vertex : corners)
		{
			float y = bfres::half_to_float(bytes::u16_at(model, (sz)(0x4000 + 0xA6B00 + (usz)vertex * 20 + 2))!!);
			if (y < 1.6f) reaches_below = true;
		}
		assert(reaches_below, "triangle %d", triangle);
	}
	assert(left == 17452 - 9780, "%d", left);

	char[] not_a_model = alloc::clone_slice(tmem, model);
	not_a_model[0] = 'X';
	assert(@catch(bfres::cut_above(not_a_model, 1.6f)) == bytes::INVALID_DATA);
	assert(mem::equals(not_a_model[1..], model[1..]));
}

<*
 The ladder model's position bounds (both buffers; their layout from the 0.9.0 research: the data starts at 0x4000,
 the buffers at 0x42C00 and 0xA6B00 past it, 20 bytes a vertex, x y z w halves first). Returns the vertex count, and
 checks every w is 1.
*>
fn usz position_bounds(char[] model, float[3]* low, float[3]* high) @local
{
	*low = { 1.0e9f, 1.0e9f, 1.0e9f };
	*high = { -1.0e9f, -1.0e9f, -1.0e9f };
	usz total = 0;
	foreach (run : (usz[2][]){ { 0x42C00, 20458 }, { 0xA6B00, 12638 } })
	{
		for (usz vertex = 0; vertex < run[1]; vertex++)
		{
			sz at = (sz)(0x4000 + run[0] + vertex * 20);
			for (sz axis = 0; axis < 3; axis++)
			{
				float coordinate = bfres::half_to_float(bytes::u16_at(model, at + axis * 2)!!);
				if (coordinate < (*low)[axis]) (*low)[axis] = coordinate;
				if (coordinate > (*high)[axis]) (*high)[axis] = coordinate;
			}
			assert(bytes::u16_at(model, at + 6)!! == 0x3C00);
			total++;
		}
	}
	return total;
}
