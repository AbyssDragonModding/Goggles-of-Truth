// BFRES (the game's model files, Model/*.bfres): cutting a model off above a height and scaling its vertex positions.
// New in 0.9.0, written in C3 (the Zig reference doesn't read model files). Used by Climbing Requires the Ladder
// (generator/ladder) to keep the bottom rungs of a Kokiri Forest ladder, about 7 m tall, and shrink them to an item
// Link can hold up.
//
// The parts read, as the game's version 10 files lay them out (0.9.0 research on Land_Kokiri_LadderWood_A and
// Item_Scale_Silver; every offset below is absolute, from the file's start):
//
//   header           "FRES", the version at 0x08 (its third byte: 10), the model array at 0x28, the model dictionary
//                    at 0x30 (its count at +4), the buffer info at 0xB0 (where the vertex data starts: +8)
//   model (FMDL)     0x78 each: its vertex buffer array at +0x20, its shape array at +0x28, how many vertex
//                    buffers at +0x68, how many shapes at +0x6A
//   shape (FSHP)     0x60 each: its vertex buffer at +0x10, its mesh array at +0x18 (the levels of detail, the most
//                    detailed first), how many meshes at +0x5B
//   mesh             0x38 each: its indices' offset past the vertex data's start at +0x20 (the indices sit in the same
//                    block, before the vertices), the primitive at +0x24 (3: triangles), the index format at +0x28
//                    (1: 16-bit, 2: 32-bit), the index count at +0x2C, the vertex its indices count from at +0x30
//   vertex buffer    (FVTX) 0x58 each: its attribute array at +0x08, its buffers' strides at +0x38 (0x10 each), the
//                    data's offset past the vertex data's start at +0x48, its attribute count at +0x4C, its vertex
//                    count at +0x50
//   attribute        0x10 each: its name at +0 (a pool string: a 16-bit length, then the text), its format at +8, its
//                    place in the vertex at +0x0C, its buffer at +0x0E
//
// The position attribute is "_p0". Only the format the game's static models use is read: four half-precision
// floats (format 0x1505: x, y, z and a w of 1); the fourth is left as it is. Everything else (the bounding boxes of the
// shapes, the skeleton) is left untouched: the model's boxes then stay the bigger ones, which only means the game culls
// it a little later.
//
// Cutting keeps the file's size and layout: a triangle wholly above the height becomes an empty one (its three indices
// the same vertex, which draws nothing), and every vertex above the height is lowered onto it, so a triangle crossing
// the height (a ladder's rail) ends flat there. Cut between two rungs, so no rung is flattened.
module goggles::formats::bfres;
import goggles::core::bytes;
import std::collections::list;

const String FILE_MAGIC @local = "FRES";
const String MODEL_MAGIC @local = "FMDL";
const String VERTEX_BUFFER_MAGIC @local = "FVTX";
<* The file version's major number (the byte at 0x0A) this code reads. *>
const char SUPPORTED_MAJOR_VERSION @local = 10;

const sz VERSION_MAJOR_FIELD @local = 0x0A;
const sz MODEL_ARRAY_FIELD @local = 0x28;
const sz MODEL_DICTIONARY_FIELD @local = 0x30;
const sz DICTIONARY_COUNT_FIELD @local = 0x04;
const sz BUFFER_INFO_FIELD @local = 0xB0;
const sz BUFFER_DATA_START_FIELD @local = 0x08;

const sz MODEL_SIZE @local = 0x78;
const sz MODEL_VERTEX_BUFFERS_FIELD @local = 0x20;
const sz MODEL_VERTEX_BUFFER_COUNT_FIELD @local = 0x68;
const sz MODEL_SHAPES_FIELD @local = 0x28;
const sz MODEL_SHAPE_COUNT_FIELD @local = 0x6A;

const String SHAPE_MAGIC @local = "FSHP";
const sz SHAPE_SIZE @local = 0x60;
const sz SHAPE_VERTEX_BUFFER_FIELD @local = 0x10;
const sz SHAPE_MESHES_FIELD @local = 0x18;
const sz SHAPE_MESH_COUNT_FIELD @local = 0x5B;

const sz MESH_SIZE @local = 0x38;
const sz MESH_INDEX_OFFSET_FIELD @local = 0x20;
const sz MESH_PRIMITIVE_FIELD @local = 0x24;
const sz MESH_INDEX_FORMAT_FIELD @local = 0x28;
const sz MESH_INDEX_COUNT_FIELD @local = 0x2C;
const sz MESH_FIRST_VERTEX_FIELD @local = 0x30;
const uint PRIMITIVE_TRIANGLES @local = 3;
const uint INDEX_FORMAT_16 @local = 1;
const uint INDEX_FORMAT_32 @local = 2;

const sz VERTEX_BUFFER_SIZE @local = 0x58;
const sz VERTEX_ATTRIBUTES_FIELD @local = 0x08;
const sz VERTEX_STRIDES_FIELD @local = 0x38;
const sz VERTEX_DATA_OFFSET_FIELD @local = 0x48;
const sz VERTEX_ATTRIBUTE_COUNT_FIELD @local = 0x4C;
const sz VERTEX_COUNT_FIELD @local = 0x50;
const sz STRIDE_ENTRY_SIZE @local = 0x10;

const sz ATTRIBUTE_SIZE @local = 0x10;
const sz ATTRIBUTE_FORMAT_FIELD @local = 0x08;
const sz ATTRIBUTE_PLACE_FIELD @local = 0x0C;
const sz ATTRIBUTE_BUFFER_FIELD @local = 0x0E;

<* The position attribute's name, and the one format read: four half-precision floats. *>
const String POSITION_ATTRIBUTE = "_p0";
const uint FORMAT_HALF_FLOAT_4 = 0x1505;

<*
 Scales every vertex position of every model in BFRES file `data` by `factor`, in place (about the model's origin).
 Returns how many vertices were scaled. Refuses (bytes::INVALID_DATA, `data` then untouched) a file of another
 version, a position in another format or in another buffer than the vertex's first, or offsets outside the file.

 @return? bytes::INVALID_DATA
*>
fn usz? scale_vertex_positions(char[] data, float factor)
{
	// first every buffer is checked, then scaled: a refused file is left as it was
	List{PositionRun} runs;
	runs.tinit();
	@pool()
	{
		position_runs(data, &runs)!;
	};
	usz scaled = 0;
	foreach (run : runs)
	{
		for (usz vertex = 0; vertex < run.vertex_count; vertex++)
		{
			sz at = run.start + (sz)(vertex * run.stride);
			for (sz axis = 0; axis < 3; axis++)
			{
				sz offset = at + axis * 2;
				float coordinate = half_to_float(bytes::u16_at(data, offset)!);
				bytes::put_u16(data, offset, float_to_half(coordinate * factor));
			}
		}
		scaled += run.vertex_count;
	}
	return scaled;
}

<*
 Cuts every model of BFRES file `data` off above `height` (in the model's units, before any scaling), in place (see
 the module comment). Returns how many triangles were emptied. Refuses (bytes::INVALID_DATA, `data` then untouched)
 what scale_vertex_positions refuses, a mesh of anything but triangles with 16- or 32-bit indices, or an index past its
 vertex buffer.

 @return? bytes::INVALID_DATA
*>
fn usz? cut_above(char[] data, float height)
{
	// first everything is checked, then changed: a refused file is left as it was
	List{PositionRun} runs;
	runs.tinit();
	List{TriangleRun} triangles;
	triangles.tinit();
	@pool()
	{
		position_runs(data, &runs)!;
		triangle_runs(data, &triangles)!;
	};
	usz emptied = 0;
	foreach (mesh : triangles)
	{
		for (usz triangle = 0; triangle < mesh.index_count / 3; triangle++)
		{
			sz first_index = mesh.start + (sz)(triangle * 3 * mesh.index_size);
			bool above = true;
			for (sz corner = 0; corner < 3; corner++)
			{
				usz vertex = mesh.first_vertex + index_at(data, first_index + corner * (sz)mesh.index_size, mesh.index_size)!;
				float y = half_to_float(bytes::u16_at(data, mesh.positions.start + (sz)(vertex * mesh.positions.stride) + 2)!);
				if (y < height) above = false;
			}
			if (!above) continue;
			// all three corners the first one: an empty triangle
			usz keep = index_at(data, first_index, mesh.index_size)!;
			for (sz corner = 1; corner < 3; corner++) put_index(data, first_index + corner * (sz)mesh.index_size, mesh.index_size, keep);
			emptied++;
		}
	}
	ushort top = float_to_half(height);
	foreach (run : runs)
	{
		for (usz vertex = 0; vertex < run.vertex_count; vertex++)
		{
			sz y_offset = run.start + (sz)(vertex * run.stride) + 2;
			if (half_to_float(bytes::u16_at(data, y_offset)!) > height) bytes::put_u16(data, y_offset, top);
		}
	}
	return emptied;
}

<* One mesh's triangles: where its indices are, their size and count, and the positions they point at. *>
struct TriangleRun
{
	sz start;
	usz index_size;
	usz index_count;
	usz first_vertex;
	PositionRun positions;
}

<*
 The triangle runs of every mesh of every shape of `data`, appended to `triangles`: each checked to lie inside the
 file, with every index inside its vertex buffer.

 @return? bytes::INVALID_DATA
*>
fn void? triangle_runs(char[] data, List{TriangleRun}* triangles) @local
{
	sz model_array = offset_at(data, MODEL_ARRAY_FIELD)!;
	sz model_dictionary = offset_at(data, MODEL_DICTIONARY_FIELD)!;
	uint model_count = bytes::u32_at(data, model_dictionary + DICTIONARY_COUNT_FIELD)!;
	sz buffer_info = offset_at(data, BUFFER_INFO_FIELD)!;
	sz data_start = offset_at(data, buffer_info + BUFFER_DATA_START_FIELD)!;
	for (uint model_index = 0; model_index < model_count; model_index++)
	{
		sz model = model_array + (sz)model_index * MODEL_SIZE;
		sz shapes = offset_at(data, model + MODEL_SHAPES_FIELD)!;
		ushort shape_count = bytes::u16_at(data, model + MODEL_SHAPE_COUNT_FIELD)!;
		for (ushort shape_index = 0; shape_index < shape_count; shape_index++)
		{
			sz shape = shapes + (sz)shape_index * SHAPE_SIZE;
			if (!has_magic(data, shape, SHAPE_MAGIC)) return bytes::INVALID_DATA~;
			sz vertex_buffer = offset_at(data, shape + SHAPE_VERTEX_BUFFER_FIELD)!;
			if (!has_magic(data, vertex_buffer, VERTEX_BUFFER_MAGIC)) return bytes::INVALID_DATA~;
			PositionRun positions = position_run(data, vertex_buffer, data_start)!;
			sz meshes = offset_at(data, shape + SHAPE_MESHES_FIELD)!;
			char mesh_count = bytes::u8_at(data, shape + SHAPE_MESH_COUNT_FIELD)!;
			for (char mesh_index = 0; mesh_index < mesh_count; mesh_index++)
			{
				sz mesh = meshes + (sz)mesh_index * MESH_SIZE;
				if (bytes::u32_at(data, mesh + MESH_PRIMITIVE_FIELD)! != PRIMITIVE_TRIANGLES) return bytes::INVALID_DATA~;
				uint index_format = bytes::u32_at(data, mesh + MESH_INDEX_FORMAT_FIELD)!;
				usz index_size;
				switch (index_format)
				{
					case INDEX_FORMAT_16: index_size = 2;
					case INDEX_FORMAT_32: index_size = 4;
					default: return bytes::INVALID_DATA~;
				}
				TriangleRun run = {
					.start = data_start + (sz)bytes::u32_at(data, mesh + MESH_INDEX_OFFSET_FIELD)!,
					.index_size = index_size,
					.index_count = bytes::u32_at(data, mesh + MESH_INDEX_COUNT_FIELD)!,
					.first_vertex = bytes::u32_at(data, mesh + MESH_FIRST_VERTEX_FIELD)!,
					.positions = positions,
				};
				if (run.index_count % 3 != 0) return bytes::INVALID_DATA~;
				if (run.start + (sz)(run.index_count * index_size) > data.len) return bytes::INVALID_DATA~;
				for (usz index = 0; index < run.index_count; index++)
				{
					usz vertex = run.first_vertex + index_at(data, run.start + (sz)(index * index_size), index_size)!;
					if (vertex >= positions.vertex_count) return bytes::INVALID_DATA~;
				}
				triangles.push(run);
			}
		}
	}
}

<* The 16- or 32-bit index at `offset`. *>
fn usz? index_at(char[] data, sz offset, usz index_size) @local
{
	return index_size == 2 ? (usz)bytes::u16_at(data, offset)! : (usz)bytes::u32_at(data, offset)!;
}

<* Writes a 16- or 32-bit index (it fits: it was read from the same mesh). *>
fn void put_index(char[] data, sz offset, usz index_size, usz value) @local
{
	if (index_size == 2)
	{
		bytes::put_u16(data, offset, (ushort)value);
	}
	else
	{
		bytes::put_u32(data, offset, (uint)value);
	}
}

<* Where one vertex buffer's positions are: the first one's offset, how far apart, how many. *>
struct PositionRun
{
	sz start;
	usz stride;
	usz vertex_count;
}

<*
 The position runs of every vertex buffer of `data`, appended to `runs`, each checked to lie inside the file.

 @return? bytes::INVALID_DATA
*>
fn void? position_runs(char[] data, List{PositionRun}* runs) @local
{
	if (data.len < 0x100 || (String)data[:4] != FILE_MAGIC) return bytes::INVALID_DATA~;
	if (bytes::u8_at(data, VERSION_MAJOR_FIELD)! != SUPPORTED_MAJOR_VERSION) return bytes::INVALID_DATA~;
	sz model_array = offset_at(data, MODEL_ARRAY_FIELD)!;
	sz model_dictionary = offset_at(data, MODEL_DICTIONARY_FIELD)!;
	uint model_count = bytes::u32_at(data, model_dictionary + DICTIONARY_COUNT_FIELD)!;
	sz buffer_info = offset_at(data, BUFFER_INFO_FIELD)!;
	sz vertex_data_start = offset_at(data, buffer_info + BUFFER_DATA_START_FIELD)!;
	for (uint model_index = 0; model_index < model_count; model_index++)
	{
		sz model = model_array + (sz)model_index * MODEL_SIZE;
		if (!has_magic(data, model, MODEL_MAGIC)) return bytes::INVALID_DATA~;
		sz vertex_buffers = offset_at(data, model + MODEL_VERTEX_BUFFERS_FIELD)!;
		ushort vertex_buffer_count = bytes::u16_at(data, model + MODEL_VERTEX_BUFFER_COUNT_FIELD)!;
		for (ushort buffer_index = 0; buffer_index < vertex_buffer_count; buffer_index++)
		{
			sz vertex_buffer = vertex_buffers + (sz)buffer_index * VERTEX_BUFFER_SIZE;
			if (!has_magic(data, vertex_buffer, VERTEX_BUFFER_MAGIC)) return bytes::INVALID_DATA~;
			runs.push(position_run(data, vertex_buffer, vertex_data_start)!);
		}
	}
}

<*
 The position run of the vertex buffer at `vertex_buffer`, whose data starts `vertex_data_start` plus its own offset.

 @return? bytes::INVALID_DATA
*>
fn PositionRun? position_run(char[] data, sz vertex_buffer, sz vertex_data_start) @local
{
	sz attributes = offset_at(data, vertex_buffer + VERTEX_ATTRIBUTES_FIELD)!;
	char attribute_count = bytes::u8_at(data, vertex_buffer + VERTEX_ATTRIBUTE_COUNT_FIELD)!;
	for (char attribute_index = 0; attribute_index < attribute_count; attribute_index++)
	{
		sz attribute = attributes + (sz)attribute_index * ATTRIBUTE_SIZE;
		sz name = offset_at(data, attribute)!;
		ushort name_length = bytes::u16_at(data, name)!;
		String attribute_name = (String)bytes::slice_at(data, name + 2, name + 2 + name_length)!;
		if (attribute_name != POSITION_ATTRIBUTE) continue;
		if (bytes::u32_at(data, attribute + ATTRIBUTE_FORMAT_FIELD)! != FORMAT_HALF_FLOAT_4) return bytes::INVALID_DATA~;
		if (bytes::u16_at(data, attribute + ATTRIBUTE_BUFFER_FIELD)! != 0) return bytes::INVALID_DATA~;
		ushort place = bytes::u16_at(data, attribute + ATTRIBUTE_PLACE_FIELD)!;
		sz strides = offset_at(data, vertex_buffer + VERTEX_STRIDES_FIELD)!;
		uint stride = bytes::u32_at(data, strides)!;
		uint vertex_count = bytes::u32_at(data, vertex_buffer + VERTEX_COUNT_FIELD)!;
		sz start = vertex_data_start + (sz)bytes::u32_at(data, vertex_buffer + VERTEX_DATA_OFFSET_FIELD)! + (sz)place;
		// three halves per vertex, the last vertex's too
		if (stride < (uint)place + 6 || vertex_count == 0) return bytes::INVALID_DATA~;
		if (start + (sz)(vertex_count - 1) * (sz)stride + 6 > data.len) return bytes::INVALID_DATA~;
		return { .start = start, .stride = stride, .vertex_count = vertex_count };
	}
	return bytes::INVALID_DATA~;
}

<* The 64-bit offset at `field`, checked to point inside the file. *>
fn sz? offset_at(char[] data, sz field) @local
{
	ulong offset = bytes::u64_at(data, field)!;
	if (offset == 0 || offset >= data.len) return bytes::INVALID_DATA~;
	return (sz)offset;
}

<* Does `data` hold `magic` at `offset`? *>
fn bool has_magic(char[] data, sz offset, String magic) @local
{
	if (offset < 0 || offset + magic.len > data.len) return false;
	return (String)data[offset:magic.len] == magic;
}

<* A half-precision float's value. *>
fn float half_to_float(ushort half)
{
	uint sign = ((uint)half & 0x8000) << 16;
	uint exponent = ((uint)half >> 10) & 0x1F;
	uint mantissa = (uint)half & 0x3FF;
	if (exponent == 0)
	{
		// zero, or a subnormal: the mantissa times 2^-24
		float magnitude = (float)mantissa * 5.9604644775390625e-8f;
		return sign != 0 ? -magnitude : magnitude;
	}
	// infinity or not a number: the float's own, with the same mantissa bits
	if (exponent == 0x1F) return bitcast(sign | 0x7F80_0000 | (mantissa << 13), float);
	// a normal number: the exponent rebased from 15 to 127
	return bitcast(sign | ((exponent + 112) << 23) | (mantissa << 13), float);
}

<* `value` as a half-precision float, rounded to the nearest (ties to even); too big becomes infinity. *>
fn ushort float_to_half(float value)
{
	uint bits = bitcast(value, uint);
	uint sign = (bits >> 16) & 0x8000;
	uint float_exponent = (bits >> 23) & 0xFF;
	uint mantissa = bits & 0x7F_FFFF;
	if (float_exponent == 0xFF) return (ushort)(sign | 0x7C00 | (mantissa != 0 ? 0x200 : 0));
	int exponent = (int)float_exponent - 127 + 15;
	if (exponent >= 0x1F) return (ushort)(sign | 0x7C00);
	if (exponent <= 0)
	{
		// a subnormal half (or zero): the mantissa with its leading 1, shifted down to units of 2^-24
		if (exponent < -10) return (ushort)sign;
		uint full_mantissa = mantissa | 0x80_0000;
		uint shift = (uint)(14 - exponent);
		uint half_mantissa = full_mantissa >> shift;
		uint remainder = full_mantissa & ((1u << shift) - 1);
		uint halfway = 1u << (shift - 1);
		if (remainder > halfway || (remainder == halfway && (half_mantissa & 1) != 0)) half_mantissa++;
		return (ushort)(sign | half_mantissa);
	}
	uint half = sign | ((uint)exponent << 10) | (mantissa >> 13);
	uint remainder = mantissa & 0x1FFF;
	// rounding up may carry into the exponent: that is the next power of two, as it should be
	if (remainder > 0x1000 || (remainder == 0x1000 && (half & 1) != 0)) half++;
	return (ushort)half;
}
