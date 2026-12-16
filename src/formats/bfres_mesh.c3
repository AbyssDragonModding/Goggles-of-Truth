// goggles::formats::bfres_mesh: a copy of a one-mesh model file (BFRES v10, as the remake's Model/*.bfres) with
// another mesh in place of its own: the Archipelago item's in the Ocarina of Time's model (archipelago/
// archipelago_item). Written in C3 for 0.9 (not in the Zig reference); formats/bfres edits meshes in place, this one
// grows or shrinks the file.
//
// Read from the Ocarina's model (one model, one vertex buffer, one shape whose three meshes are its levels of detail):
//   - the header: the relocation table's place (0x18) and the file's size (0x1C), the model array (0x28), the memory
//     pool's place (0xA8) and the buffer info's (0xB0): {u32, the GPU buffer's size, its place (u64)}. The GPU buffer
//     runs from its place to the memory pool: index data first, then vertex data;
//   - the model (FMDL): its vertex buffer array (0x20), shape array (0x28), and their counts (u16 at 0x68 and 0x6A);
//   - the vertex buffer (FVTX): attribute array (0x08, count byte 0x4C), buffer count (byte 0x4D), its data's size
//     record (0x30) and stride record (0x38), the data's place in the GPU buffer (u32 0x48), the vertex count (0x50);
//     each attribute is {name, u32 format, u16 offset, u16 buffer};
//   - the shape (FSHP): its mesh array (0x18, 0x38 bytes each, count byte 0x5B), its bounding boxes (0x38: a centre
//     and a half size per sub-mesh and per mesh) and bounding sphere (0x40: a centre and a radius);
//   - a mesh: sub-mesh array (0x00), index data size record (0x18), place in the GPU buffer (u32 0x20), primitive
//     (0x24, 3 = triangles), index format (0x28, 1 = u16), index count (0x2C), first vertex (0x30), sub-mesh count
//     (u16 0x34); a sub-mesh is {u32 first index byte, u32 index count}.
//   - the relocation table ("_RLT"): its own place (u32 4), its section count (u32 8), sections of 0x18 bytes {u64,
//     u32 place, u32 size, u32 first entry, u32 entry count}, then entries of 8 bytes {u32 place, u16 struct count,
//     u8 pointers per struct, u8 words skipped after each struct}, each a run of pointers (u64 file offsets) to fix
//     when the file is loaded. Two sections cover the GPU buffer (its index part, then its vertex part).
// The new file is the old one up to the GPU buffer, a new GPU buffer (the new indices at its start, the vertices at
// the next 0x100 bytes, the whole padded to 0x1000), then the old file's rest (the memory pool, the relocation
// table), moved by the difference in size. Every pointer to the moved part, the sections after the buffer, the
// buffer's two sections and the header's sizes follow it. Every level of detail draws the new mesh.
//
// Only in builds with the GOGGLES_ARCHIPELAGO feature, as everything Archipelago.
module goggles::formats::bfres_mesh @feat(GOGGLES_ARCHIPELAGO);
import goggles::core::bytes;
import std::math;

<* The model file is not laid out as described above (another kind of model than the template's). *>
excuse UNEXPECTED_MODEL;

<* One attribute of the vertex buffer the new vertices are written for: its name, format word and offset. *>
struct VertexAttribute
{
	String name;
	uint format;
	ushort offset;
}

<* The new mesh: its vertices (in the template's layout), its u16 indices (triangles), and its bounds. *>
struct NewMesh
{
	char[] vertices;
	usz vertex_count;
	char[] indices;
	usz index_count;
	float[3] box_center;
	float[3] box_half_size;
	float[3] sphere_center;
	float sphere_radius;
}

const String RELOCATION_MAGIC @local = "_RLT";
const sz MESH_SIZE @local = 0x38;
const usz VERTEX_DATA_ALIGNMENT @local = 0x100;
const usz BUFFER_ALIGNMENT @local = 0x1000;
const uint TRIANGLES @local = 3;
const uint U16_INDICES @local = 1;

<*
 A copy of one-mesh model file `template` with `mesh` in place of its own, allocated with `allocator`. The template's
 vertex buffer must have exactly `attributes` and a stride of `stride` bytes.

 @return? UNEXPECTED_MODEL
*>
fn char[]? with_new_mesh(Allocator allocator, char[] template, VertexAttribute[] attributes, usz stride, NewMesh* mesh)
{
	char[]? copy = build_copy(allocator, template, attributes, stride, mesh);
	if (catch failure = copy) return failure == mem::OUT_OF_MEMORY ? failure~ : UNEXPECTED_MODEL~;
	return copy;
}

fn char[]? build_copy(Allocator allocator, char[] template, VertexAttribute[] attributes, usz stride, NewMesh* mesh) @local
{
	if (template.len < 0x100 || (String)template[:4] != "FRES") return UNEXPECTED_MODEL~;
	sz relocation_table = bytes::u32_at(template, 0x18)!;
	if (bytes::u32_at(template, 0x1C)! != template.len) return UNEXPECTED_MODEL~;
	if ((String)bytes::slice_at(template, relocation_table, relocation_table + 4)! != RELOCATION_MAGIC) return UNEXPECTED_MODEL~;
	sz memory_pool = pointer_at(template, 0xA8)!;
	sz buffer_info = pointer_at(template, 0xB0)!;
	sz old_buffer_size = bytes::u32_at(template, buffer_info + 4)!;
	sz buffer_start = pointer_at(template, buffer_info + 8)!;
	// the GPU buffer runs up to the memory pool, which the relocation table follows
	if (buffer_start + old_buffer_size != memory_pool || memory_pool > relocation_table) return UNEXPECTED_MODEL~;

	sz model = pointer_at(template, 0x28)!;
	expect_magic(template, model, "FMDL")!;
	if (bytes::u16_at(template, model + 0x68)! != 1 || bytes::u16_at(template, model + 0x6A)! != 1) return UNEXPECTED_MODEL~;
	sz vertex_buffer = pointer_at(template, model + 0x20)!;
	sz shape = pointer_at(template, model + 0x28)!;
	expect_magic(template, vertex_buffer, "FVTX")!;
	expect_magic(template, shape, "FSHP")!;
	check_attributes(template, vertex_buffer, attributes)!;
	if (bytes::u8_at(template, vertex_buffer + 0x4D)! != 1) return UNEXPECTED_MODEL~;
	sz vertex_size_record = pointer_at(template, vertex_buffer + 0x30)!;
	sz stride_record = pointer_at(template, vertex_buffer + 0x38)!;
	if (bytes::u32_at(template, stride_record)! != stride) return UNEXPECTED_MODEL~;
	sz old_vertex_place = bytes::u32_at(template, vertex_buffer + 0x48)!;

	sz meshes = pointer_at(template, shape + 0x18)!;
	usz mesh_count = bytes::u8_at(template, shape + 0x5B)!;
	usz box_count = 0;
	for (usz index = 0; index < mesh_count; index++)
	{
		sz record = meshes + (sz)index * MESH_SIZE;
		if (bytes::u32_at(template, record + 0x24)! != TRIANGLES || bytes::u32_at(template, record + 0x28)! != U16_INDICES) return UNEXPECTED_MODEL~;
		if (bytes::u16_at(template, record + 0x34)! != 1) return UNEXPECTED_MODEL~;
		box_count += 2; // its sub-mesh's and its own
	}
	if (mesh_count == 0) return UNEXPECTED_MODEL~;
	sz boxes = pointer_at(template, shape + 0x38)!;
	sz sphere = pointer_at(template, shape + 0x40)!;
	bytes::slice_at(template, boxes, boxes + (sz)box_count * 24)!;
	bytes::slice_at(template, sphere, sphere + 16)!;

	// the new GPU buffer: indices, then vertices
	sz index_bytes = (sz)mesh.index_count * 2;
	sz vertex_bytes = (sz)(mesh.vertex_count * stride);
	if (mesh.indices.len != index_bytes || mesh.vertices.len != vertex_bytes) return UNEXPECTED_MODEL~;
	sz new_vertex_place = bytes::align_up(index_bytes, (sz)VERTEX_DATA_ALIGNMENT);
	sz new_buffer_size = bytes::align_up(new_vertex_place + vertex_bytes, (sz)BUFFER_ALIGNMENT);
	sz moved_by = new_buffer_size - old_buffer_size;
	sz new_length = template.len + moved_by;
	char[] out = alloc::new_array(allocator, char, new_length);
	out[:buffer_start] = template[:buffer_start];
	out[buffer_start:index_bytes] = mesh.indices[..];
	out[buffer_start + new_vertex_place:vertex_bytes] = mesh.vertices[..];
	out[memory_pool + moved_by..] = template[memory_pool..];

	// the relocation table, moved: its pointers to the moved part, its sections, its own place
	sz new_relocation_table = relocation_table + moved_by;
	move_pointers(out, new_relocation_table, memory_pool, moved_by)!;
	move_sections(out, new_relocation_table, buffer_start, memory_pool, old_vertex_place, new_vertex_place, moved_by)!;
	bytes::put_u32(out, new_relocation_table + 4, (uint)new_relocation_table);
	bytes::put_u32(out, 0x18, (uint)new_relocation_table);
	bytes::put_u32(out, 0x1C, (uint)new_length);
	bytes::put_u32(out, buffer_info + 4, (uint)new_buffer_size);

	// the vertex buffer
	bytes::put_u32(out, vertex_buffer + 0x48, (uint)new_vertex_place);
	bytes::put_u32(out, vertex_buffer + 0x50, (uint)mesh.vertex_count);
	bytes::put_u32(out, vertex_size_record, (uint)vertex_bytes);
	// every level of detail: the whole new mesh
	for (usz index = 0; index < mesh_count; index++)
	{
		sz record = meshes + (sz)index * MESH_SIZE;
		sz sub_meshes = pointer_at(out, record)!;
		sz index_size_record = pointer_at(out, record + 0x18)!;
		bytes::put_u32(out, record + 0x20, 0);
		bytes::put_u32(out, record + 0x2C, (uint)mesh.index_count);
		bytes::put_u32(out, record + 0x30, 0);
		bytes::put_u32(out, index_size_record, (uint)index_bytes);
		bytes::put_u32(out, sub_meshes, 0);
		bytes::put_u32(out, sub_meshes + 4, (uint)mesh.index_count);
	}
	for (usz box = 0; box < box_count; box++)
	{
		for (usz axis = 0; axis < 3; axis++)
		{
			put_f32(out, boxes + (sz)(box * 24 + axis * 4), mesh.box_center[axis]);
			put_f32(out, boxes + (sz)(box * 24 + 12 + axis * 4), mesh.box_half_size[axis]);
		}
	}
	for (usz axis = 0; axis < 3; axis++) put_f32(out, sphere + (sz)(axis * 4), mesh.sphere_center[axis]);
	put_f32(out, sphere + 12, mesh.sphere_radius);
	return out;
}

<* Every pointer the relocation table at `table` (in `out`) lists that points at or past `moved_from`: moved by `moved_by`. *>
fn void? move_pointers(char[] out, sz table, sz moved_from, sz moved_by) @local
{
	uint section_count = bytes::u32_at(out, table + 8)!;
	sz entries = table + 0x10 + (sz)section_count * 0x18;
	uint entry_count = 0;
	for (uint section = 0; section < section_count; section++)
	{
		sz record = table + 0x10 + (sz)section * 0x18;
		entry_count = math::max(entry_count, bytes::u32_at(out, record + 0x10)! + bytes::u32_at(out, record + 0x14)!);
	}
	for (uint entry = 0; entry < entry_count; entry++)
	{
		sz record = entries + (sz)entry * 8;
		sz place = bytes::u32_at(out, record)!;
		usz struct_count = bytes::u16_at(out, record + 4)!;
		usz pointers_per_struct = bytes::u8_at(out, record + 6)!;
		usz skipped_words = bytes::u8_at(out, record + 7)!;
		// a pointer inside the moved part has moved itself
		if (place >= moved_from)
		{
			place += moved_by;
			bytes::put_u32(out, record, (uint)place);
		}
		for (usz struct_index = 0; struct_index < struct_count; struct_index++)
		{
			for (usz pointer = 0; pointer < pointers_per_struct; pointer++)
			{
				sz at = place + (sz)((struct_index * (pointers_per_struct + skipped_words) + pointer) * 8);
				// the old target, which may lie past the end of a file that shrank: no pointer_at check before it moves
				sz target = (sz)bytes::u64_at(out, at)!;
				if (target >= moved_from) bytes::put_u64(out, at, (ulong)(target + moved_by));
			}
		}
	}
}

<*
 The relocation table's sections: the two covering the GPU buffer get its new index part and vertex part, every one
 after it moves by `moved_by`.
*>
fn void? move_sections(char[] out, sz table, sz buffer_start, sz buffer_end, sz old_vertex_place, sz new_vertex_place, sz moved_by) @local
{
	uint section_count = bytes::u32_at(out, table + 8)!;
	bool found_index_part = false;
	bool found_vertex_part = false;
	for (uint section = 0; section < section_count; section++)
	{
		sz record = table + 0x10 + (sz)section * 0x18;
		sz place = bytes::u32_at(out, record + 8)!;
		sz size = bytes::u32_at(out, record + 12)!;
		if (place == buffer_start && place + size == buffer_start + old_vertex_place)
		{
			bytes::put_u32(out, record + 12, (uint)new_vertex_place);
			found_index_part = true;
		}
		else if (place == buffer_start + old_vertex_place && place + size == buffer_end)
		{
			bytes::put_u32(out, record + 8, (uint)(buffer_start + new_vertex_place));
			bytes::put_u32(out, record + 12, (uint)(size + moved_by + old_vertex_place - new_vertex_place));
			found_vertex_part = true;
		}
		else if (place >= buffer_end)
		{
			bytes::put_u32(out, record + 8, (uint)(place + moved_by));
		}
		else if (place + size > buffer_start)
		{
			// another section reaching into the buffer: not the layout this knows
			return UNEXPECTED_MODEL~;
		}
	}
	if (!found_index_part || !found_vertex_part) return UNEXPECTED_MODEL~;
}

<* The vertex buffer's attributes are exactly `attributes` (any order). *>
fn void? check_attributes(char[] data, sz vertex_buffer, VertexAttribute[] attributes) @local
{
	usz count = bytes::u8_at(data, vertex_buffer + 0x4C)!;
	if (count != attributes.len) return UNEXPECTED_MODEL~;
	sz array = pointer_at(data, vertex_buffer + 0x08)!;
	for (usz index = 0; index < count; index++)
	{
		sz record = array + (sz)index * 0x10;
		sz name_at = pointer_at(data, record)!;
		usz name_length = bytes::u16_at(data, name_at)!;
		String name = (String)bytes::slice_at(data, name_at + 2, name_at + 2 + (sz)name_length)!;
		uint format = bytes::u32_at(data, record + 8)!;
		ushort offset = bytes::u16_at(data, record + 0xC)!;
		bool listed = false;
		foreach (attribute : attributes)
		{
			if (attribute.name == name && attribute.format == format && attribute.offset == offset) listed = true;
		}
		if (!listed) return UNEXPECTED_MODEL~;
	}
}

fn sz? pointer_at(char[] data, sz offset) @local
{
	ulong value = bytes::u64_at(data, offset)!;
	if (value >= (ulong)data.len) return UNEXPECTED_MODEL~;
	return (sz)value;
}

fn void? expect_magic(char[] data, sz offset, String magic) @local
{
	if ((String)bytes::slice_at(data, offset, offset + 4)! != magic) return UNEXPECTED_MODEL~;
}

fn void put_f32(char[] data, sz offset, float value) @local => bytes::put_u32(data, offset, bitcast(value, uint));
