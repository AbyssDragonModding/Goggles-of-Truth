// Makes the Archipelago item's asset (assets/archipelago_item.bin) from the artist's files in models/: the mesh of
// ArchipelagoItem.fbx and its texture maps, in the forms the game reads (archipelago/item_model says how). Run it again
// after changing the model or a map, and commit the new asset; a seed only copies it into the game's files.
//
// From the repo's folder:
//   c3c compile-run -D GOGGLES_ARCHIPELAGO --output-dir build scripts/import_archipelago_model.c3
//       src/archipelago/item_model.c3 src/formats/texture_encode.c3 src/formats/fbx.c3 src/formats/png.c3 src/formats/flate.c3 src/formats/bc1.c3
//       src/formats/bc4.c3 src/formats/bntx.c3 src/formats/bfres.c3 src/core/bytes.c3
// (one line). Options: --models <folder> (default models), --out <file> (default assets/archipelago_item.bin).
//
// The five texture maps are made at once, one thread each (2048x2048 pictures: decoding and resampling them is the
// slow part).
module import_archipelago_model;
import goggles::archipelago::item_model, goggles::formats::fbx;
import std::io, std::io::file, std::thread;

const String MODEL_FILE = "ArchipelagoItem.fbx";

<* One texture map's work for its thread: the artist's file in, the encoded texture (or the fault) out. *>
struct MapWork
{
	char[] png_file;
	item_model::TextureMap map;
	item_model::ItemTexture texture;
	fault failure;
}

fn int make_texture(void* argument)
{
	MapWork* work = argument;
	// the heap: each thread allocates on its own, and the script ends soon after
	item_model::ItemTexture? texture = item_model::texture_from_png(mem, work.png_file, work.map);
	if (catch failure = texture)
	{
		work.failure = failure;
		return 1;
	}
	work.texture = texture;
	return 0;
}

fn int main(String[] args)
{
	String models_folder = "models";
	String out_file = "assets/archipelago_item.bin";
	for (usz index = 1; index + 1 < args.len; index += 2)
	{
		switch (args[index])
		{
			case "--models": models_folder = args[index + 1];
			case "--out": out_file = args[index + 1];
			default:
				io::eprintfn("unknown option %s (options: --models <folder>, --out <file>)", args[index]);
				return 1;
		}
	}

	String model_path = string::tformat("%s/%s", models_folder, MODEL_FILE);
	char[]? model_bytes = file::load(mem, model_path);
	if (catch model_bytes)
	{
		io::eprintfn("can't read %s", model_path);
		return 1;
	}
	fbx::Document? document = fbx::parse(mem, model_bytes);
	if (catch failure = document)
	{
		io::eprintfn("%s is not a binary FBX file this importer reads (%s): export it from Blender as FBX, binary", model_path, failure);
		return 1;
	}
	item_model::ItemModel? model = item_model::mesh_from_fbx(mem, &document);
	if (catch failure = model)
	{
		io::eprintfn("%s: no usable mesh (%s): it needs one mesh with normals and one UV map, at most 65535 corners", model_path, failure);
		return 1;
	}
	io::printfn("mesh: %d vertices, %d triangles, %.3f x %.3f x %.3f m", model.vertex_count, model.index_count / 3,
		model.box_half_size[0] * 2, model.box_half_size[1] * 2, model.box_half_size[2] * 2);

	MapWork[item_model::TEXTURE_MAPS.len] works;
	Thread[item_model::TEXTURE_MAPS.len] threads;
	bool[item_model::TEXTURE_MAPS.len] started;
	foreach (index, map : item_model::TEXTURE_MAPS)
	{
		String map_path = string::tformat("%s/%s", models_folder, map.artist_file);
		char[]? png_file = file::load(mem, map_path);
		if (catch png_file)
		{
			io::eprintfn("can't read %s", map_path);
			return 1;
		}
		works[index] = { .png_file = png_file, .map = map };
		// a thread the system won't start: this one makes that map itself, below
		started[index] = @ok(threads[index].create(&make_texture, &works[index]));
	}
	foreach (index, &work : works)
	{
		if (started[index])
		{
			(void)threads[index].join();
		}
		else
		{
			make_texture(work);
		}
		if (work.failure)
		{
			io::eprintfn("%s/%s: %s (a PNG file of grey, RGB or RGBA, 8 or 16 bits, not interlaced)", models_folder,
				work.map.artist_file, work.failure);
			return 1;
		}
		io::printfn("%s: %s, %dx%d, %d mip levels", work.map.name, work.map.artist_file, work.texture.width,
			work.texture.height, work.texture.levels.len);
	}
	item_model::ItemTexture[item_model::TEXTURE_MAPS.len] textures;
	foreach (index, &work : works) textures[index] = work.texture;
	model.textures = &textures;

	char[] asset = item_model::encode_asset(mem, &model);
	if (catch failure = file::save(out_file, asset))
	{
		io::eprintfn("can't write %s (%s)", out_file, failure);
		return 1;
	}
	io::printfn("wrote %s (%d bytes)", out_file, asset.len);
	return 0;
}
