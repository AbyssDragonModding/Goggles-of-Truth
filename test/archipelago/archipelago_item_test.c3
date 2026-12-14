// Tests for the Archipelago item's model: the FBX reader (formats/fbx), the BC4/BC5 encoder (formats/bc4), the wider
// PNG reader, the model asset (archipelago/item_model: the committed assets/archipelago_item.bin is what the importer
// makes of models/) and the model copy with the new mesh (formats/bfres_mesh, on the game's Ocarina of Time model).
// The game itself is not run here: how the item looks in-game still needs a test. Debug builds only
// (GOGGLES_ARCHIPELAGO).
module goggles::tests::archipelago::archipelago_item_test @feat(GOGGLES_ARCHIPELAGO);
import goggles::archipelago::item_model, goggles::archipelago::archipelago_item;
import goggles::formats::fbx, goggles::formats::bc4, goggles::formats::png, goggles::formats::bfres_mesh;
import goggles::formats::bfres, goggles::game::world;
import goggles::core::fs, goggles::core::progress, goggles::core::bytes;
import std::io, std::math;

const String GAME_ROMFS = "D:/Emulation/ROMS/Switch 2/The Legend of Zelda Ocarina of Time_extracted/romfs/";
const String MODELS = "models";

fn void bc4_blocks_decode_close_to_their_texels() @test
{
	char[16] texels;
	foreach (usz index, &value : texels) *value = (char)(40 + index * 11);
	char[bc4::BLOCK_SIZE] block = bc4::encode_block(&texels);
	char[16] decoded = bc4::decode_block(&block);
	// at most half a step of the palette (a seventh of the range) off
	uint range = 15 * 11;
	foreach (usz index, value : decoded) assert(math::abs((int)value - texels[index]) <= (int)(range / 14 + 1), "texel %d: %d, was %d", index, value, texels[index]);
	// all alike: exact
	char[16] flat;
	flat[..] = 77;
	char[16] flat_decoded = bc4::decode_block(&&bc4::encode_block(&flat));
	foreach (value : flat_decoded) assert(value == 77);
}

fn void the_artists_maps_read_at_16_bits_and_in_grey() @test
{
	String normal_path = fs::join(tmem, MODELS, "ArchipelagoItem_Normal.png");
	if (!fs::exists(normal_path))
	{
		io::printn("archipelago_item_test: models/ not found, skipped");
		return;
	}
	@pool()
	{
		// 16-bit RGB: a flat normal map, about (128, 128, 255)
		png::DecodedPicture normal = png::decode_any_to_rgba(tmem, fs::read_all(tmem, normal_path)!!)!!;
		assert(normal.width == 2048 && normal.height == 2048);
		assert(math::abs((int)normal.pixels[0] - 128) <= 2 && normal.pixels[2] >= 250 && normal.pixels[3] == 255);
		// 8-bit grey: red, green and blue alike
		png::DecodedPicture metal = png::decode_any_to_rgba(tmem, fs::read_all(tmem, fs::join(tmem, MODELS, "ArchipelagoItem_Base_metalness.png"))!!)!!;
		for (usz pixel = 0; pixel < 2048 * 2048; pixel += 4099)
		{
			assert(metal.pixels[pixel * 4] == metal.pixels[pixel * 4 + 1] && metal.pixels[pixel * 4] == metal.pixels[pixel * 4 + 2]);
		}
		// the strict reader still refuses them, as Zig's did
		assert(@catch(png::decode_rgba(tmem, fs::read_all(tmem, normal_path)!!)) == png::UNSUPPORTED_PNG);
	};
}

<* The committed asset's mesh is the one the importer makes of models/ArchipelagoItem.fbx now. *>
fn void the_asset_holds_the_artists_mesh() @test
{
	String model_path = fs::join(tmem, MODELS, "ArchipelagoItem.fbx");
	if (!fs::exists(model_path))
	{
		io::printn("archipelago_item_test: models/ not found, skipped");
		return;
	}
	@pool()
	{
		fbx::Document document = fbx::parse(tmem, fs::read_all(tmem, model_path)!!)!!;
		assert(document.version == 7400);
		ItemModel made = item_model::mesh_from_fbx(tmem, &document)!!;
		ItemModel committed = item_model::decode_asset(tmem, archipelago_item::ASSET)!!;
		assert(made.vertex_count == committed.vertex_count && made.index_count == committed.index_count,
			"the asset is out of date: run scripts/import_archipelago_model.c3");
		assert(made.vertices == committed.vertices && made.indices == committed.indices,
			"the asset is out of date: run scripts/import_archipelago_model.c3");
		assert(made.index_count % 3 == 0);
		for (usz index = 0; index < made.index_count; index++)
		{
			assert(bytes::u16_at(made.indices, (sz)index * 2)!! < made.vertex_count);
		}
		// standing on y = 0, centred on x and z, about 0.3 m across
		assert(math::abs(made.box_center[1] - made.box_half_size[1]) < 1e-4f);
		assert(math::abs(made.box_center[0]) < 1e-4f && math::abs(made.box_center[2]) < 1e-4f);
		assert(made.box_half_size[0] > 0.1f && made.box_half_size[0] < 0.2f);
		// every normal about a unit long
		for (usz vertex = 0; vertex < made.vertex_count; vertex++)
		{
			uint packed = bytes::u32_at(made.vertices, (sz)(vertex * item_model::VERTEX_STRIDE + 8))!!;
			float length_squared = 0;
			for (usz axis = 0; axis < 3; axis++)
			{
				int value = (int)((packed >> (10 * axis)) & 0x3FF);
				if (value >= 512) value -= 1024;
				length_squared += ((float)value / 511) * ((float)value / 511);
			}
			assert(math::abs(length_squared - 1.0f) < 0.02f, "vertex %d: normal length^2 %f", vertex, length_squared);
		}
	};
}

fn void the_asset_has_every_texture_the_ocarina_does() @test
{
	@pool()
	{
		ItemModel committed = item_model::decode_asset(tmem, archipelago_item::ASSET)!!;
		assert(committed.textures.len == item_model::TEXTURE_MAPS.len);
		foreach (index, map : item_model::TEXTURE_MAPS)
		{
			ItemTexture* texture = &committed.textures[index];
			assert(texture.name == map.name && texture.format == map.format && texture.width == map.side);
			assert(texture.levels.len == map.mip_count && texture.channel_sources == map.channel_sources);
			foreach (level : texture.levels) assert(level.len > 0 && level.len % 512 == 0, "%s: whole GOBs", map.name);
		}
		assert(@catch(item_model::decode_asset(tmem, archipelago_item::ASSET[:100])) == item_model::BROKEN_ASSET);
	};
}

<* The Ocarina's model with the item's mesh: every pointer still inside, the new mesh where the model says it is. *>
fn void the_ocarinas_model_takes_the_new_mesh() @test
{
	if (!fs::exists(GAME_ROMFS))
	{
		io::printn("archipelago_item_test: extracted romfs not found, skipped");
		return;
	}
	@pool()
	{
		Progress quiet = progress::silent();
		World* game_world = world::init(mem, GAME_ROMFS, &quiet)!!;
		defer game_world.free();
		char[] packed = fs::read_all(tmem, fs::join(tmem, GAME_ROMFS, "Model/Item_Ocarina_Time.Item_Ocarina_Time.bfres.zs"))!!;
		char[] template = game_world.zs.decompress(tmem, packed)!!.data;
		ItemModel item = item_model::decode_asset(tmem, archipelago_item::ASSET)!!;
		NewMesh mesh = {
			.vertices = item.vertices, .vertex_count = item.vertex_count,
			.indices = item.indices, .index_count = item.index_count,
			.box_center = item.box_center, .box_half_size = item.box_half_size,
			.sphere_center = item.sphere_center, .sphere_radius = item.sphere_radius,
		};
		VertexAttribute[5] attributes = {
			{ "_p0", 0x1505, 0 }, { "_n0", 0x0e02, 8 }, { "_t0", 0x0e02, 12 }, { "_u0", 0x1201, 16 }, { "_i0", 0x0203, 20 },
		};
		char[] copy = bfres_mesh::with_new_mesh(tmem, template, &attributes, item_model::VERTEX_STRIDE, &mesh)!!;
		assert(bytes::u32_at(copy, 0x1C)!! == copy.len);
		sz table = bytes::u32_at(copy, 0x18)!!;
		assert((String)copy[table:4] == "_RLT" && bytes::u32_at(copy, table + 4)!! == table);
		// every pointer the relocation table lists lies inside the file
		uint section_count = bytes::u32_at(copy, table + 8)!!;
		uint entry_count = 0;
		for (uint section = 0; section < section_count; section++)
		{
			sz record = table + 0x10 + (sz)section * 0x18;
			entry_count = math::max(entry_count, bytes::u32_at(copy, record + 0x10)!! + bytes::u32_at(copy, record + 0x14)!!);
		}
		for (uint entry = 0; entry < entry_count; entry++)
		{
			sz record = table + 0x10 + (sz)section_count * 0x18 + (sz)entry * 8;
			sz place = bytes::u32_at(copy, record)!!;
			usz structs = bytes::u16_at(copy, record + 4)!!;
			usz pointers = bytes::u8_at(copy, record + 6)!!;
			usz skipped = bytes::u8_at(copy, record + 7)!!;
			for (usz struct_index = 0; struct_index < structs; struct_index++)
			{
				for (usz pointer = 0; pointer < pointers; pointer++)
				{
					sz at = place + (sz)((struct_index * (pointers + skipped) + pointer) * 8);
					assert(bytes::u64_at(copy, at)!! < copy.len, "pointer at %x points outside", at);
				}
			}
		}
		// the memory pool pointer is the GPU buffer's end
		sz buffer_info = (sz)bytes::u64_at(copy, 0xB0)!!;
		sz buffer_start = (sz)bytes::u64_at(copy, buffer_info + 8)!!;
		assert(buffer_start + bytes::u32_at(copy, buffer_info + 4)!! == (sz)bytes::u64_at(copy, 0xA8)!!);
		// the vertex buffer names the new vertices, and the first mesh the new indices
		sz model = (sz)bytes::u64_at(copy, 0x28)!!;
		sz vertex_buffer = (sz)bytes::u64_at(copy, model + 0x20)!!;
		assert(bytes::u32_at(copy, vertex_buffer + 0x50)!! == item.vertex_count);
		sz vertices = buffer_start + bytes::u32_at(copy, vertex_buffer + 0x48)!!;
		assert(copy[vertices:item.vertices.len] == item.vertices);
		sz shape = (sz)bytes::u64_at(copy, model + 0x28)!!;
		sz first_mesh = (sz)bytes::u64_at(copy, shape + 0x18)!!;
		assert(bytes::u32_at(copy, first_mesh + 0x2C)!! == item.index_count);
		sz indices = buffer_start + bytes::u32_at(copy, first_mesh + 0x20)!!;
		assert(copy[indices:item.indices.len] == item.indices);
		// what formats/bfres reads of it: the positions, as the asset's
		bfres::scale_vertex_positions(copy, 1.0f)!!;

		// another kind of model is refused, not mangled
		char[] letter = game_world.zs.decompress(tmem, fs::read_all(tmem, fs::join(tmem, GAME_ROMFS, "Model/Item_ZeldaLetter.Item_ZeldaLetter.bfres.zs"))!!)!!.data;
		assert(@catch(bfres_mesh::with_new_mesh(tmem, letter, &attributes, item_model::VERTEX_STRIDE, &mesh)) == bfres_mesh::UNEXPECTED_MODEL);
	};
}
