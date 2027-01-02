// Makes the gold pots' textures (assets/gold_pot_textures.bin) from the artist's maps in models/ (Mt_Pot_A_*.png, made
// in Substance on the breakable pot's own UV layout), in the forms the game reads (formats/texture_encode). Run it
// again after changing a map, and commit the new asset; a seed only copies it into the game's files
// (generator/pickups_gold_pots).
//
// From the repo's folder:
//   c3c compile-run --output-dir build scripts/import_gold_pot_textures.c3 src/formats/texture_encode.c3
//       src/formats/png.c3 src/formats/flate.c3 src/formats/bc1.c3 src/formats/bc4.c3 src/formats/bntx.c3
//       src/core/bytes.c3
// (one line). Options: --models <folder> (default models), --out <file> (default assets/gold_pot_textures.bin).
//
// The pot's game material reads three maps, so the asset has three textures, each the size and mip count of the game's
// own pot textures (512x512 colour and roughness, 768x768 normals, 10 levels):
//   Alb: Mt_Pot_A_Base_color.png times Mt_Pot_A_Mixed_AO.png (the material has no ambient occlusion map of its own, so
//        it is shaded into the colour), BC1 sRGB;
//   Nrm: Mt_Pot_A_Normal_OpenGL.png (green pointing up the picture: the pot model's tangents put its bitangent that
//        way), BC5, X and Y in red and green;
//   Rgh: Mt_Pot_A_Specular_roughness.png, BC4.
// The metalness and height maps have no place in the pot's material and are left out. The three are made at once, one
// thread each (2048x2048 pictures: decoding and resampling them is the slow part).
module import_gold_pot_textures;
import goggles::formats::texture_encode, goggles::formats::png, goggles::formats::bntx;
import std::io, std::io::file, std::thread;

const String COLOR_FILE = "Mt_Pot_A_Base_color.png";
const String AMBIENT_OCCLUSION_FILE = "Mt_Pot_A_Mixed_AO.png";
const String NORMAL_FILE = "Mt_Pot_A_Normal_OpenGL.png";
const String ROUGHNESS_FILE = "Mt_Pot_A_Specular_roughness.png";
const uint MIP_COUNT = 10;

<* One texture's work for its thread: the artist's maps in, the encoded texture (or the fault) out. *>
struct MapWork
{
	String name;
	char[] png_file;
	<* only the colour map's: its ambient occlusion, multiplied in *>
	char[] shading_png_file;
	texture_encode::MapKind kind;
	uint format;
	uint side;
	char[4] channel_sources;
	texture_encode::EncodedTexture texture;
	fault failure;
}

fn int make_texture(void* argument)
{
	MapWork* work = argument;
	// the heap: each thread allocates on its own, and the script ends soon after
	char[][]? levels = levels_of(work);
	if (catch failure = levels)
	{
		work.failure = failure;
		return 1;
	}
	work.texture = { .name = work.name, .format = work.format, .width = work.side, .height = work.side,
		.channel_sources = work.channel_sources, .levels = levels };
	return 0;
}

fn char[][]? levels_of(MapWork* work)
{
	if (!work.shading_png_file.len) return texture_encode::levels_from_png(mem, work.png_file, work.side, MIP_COUNT, work.kind);
	png::DecodedPicture color = png::decode_any_to_rgba(mem, work.png_file)!;
	png::DecodedPicture shading = png::decode_any_to_rgba(mem, work.shading_png_file)!;
	char[] shade = texture_encode::resampled(mem, shading.pixels, shading.width, shading.height, color.width, color.height);
	for (usz at = 0; at < color.pixels.len; at += 4)
	{
		// grey: its red is its value
		uint factor = shade[at];
		for (usz channel = 0; channel < 3; channel++) color.pixels[at + channel] = (char)((color.pixels[at + channel] * factor + 127) / 255);
	}
	return texture_encode::levels_from_pixels(mem, color.pixels, color.width, color.height, work.side, MIP_COUNT, work.kind);
}

fn char[]? load_map(String folder, String name)
{
	String path = string::tformat("%s/%s", folder, name);
	char[]? bytes = file::load(mem, path);
	if (catch bytes) io::eprintfn("can't read %s", path);
	return bytes;
}

fn int main(String[] args)
{
	String models_folder = "models";
	String out_file = "assets/gold_pot_textures.bin";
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
	char[]? color = load_map(models_folder, COLOR_FILE);
	char[]? shading = load_map(models_folder, AMBIENT_OCCLUSION_FILE);
	char[]? normal = load_map(models_folder, NORMAL_FILE);
	char[]? roughness = load_map(models_folder, ROUGHNESS_FILE);
	if (catch color, shading, normal, roughness) return 1;

	MapWork[3] works = {
		{ .name = "Alb", .png_file = color, .shading_png_file = shading, .kind = ALBEDO, .format = bntx::FORMAT_BC1_SRGB,
		  .side = 512, .channel_sources = { 2, 3, 4, 5 } },
		{ .name = "Nrm", .png_file = normal, .kind = NORMAL, .format = texture_encode::FORMAT_BC5_UNORM, .side = 768,
		  .channel_sources = { 2, 3, 0, 1 } },
		{ .name = "Rgh", .png_file = roughness, .kind = GREY, .format = texture_encode::FORMAT_BC4_UNORM, .side = 512,
		  .channel_sources = { 2, 2, 2, 2 } },
	};
	Thread[works.len] threads;
	bool[works.len] started;
	// a thread the system won't start: this one makes that map itself, below
	foreach (index, &work : works) started[index] = @ok(threads[index].create(&make_texture, work));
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
			io::eprintfn("%s: %s (PNG files of grey, RGB or RGBA, 8 or 16 bits, not interlaced)", work.name, work.failure);
			return 1;
		}
		io::printfn("%s: %dx%d, %d mip levels", work.name, work.texture.width, work.texture.height, work.texture.levels.len);
	}
	texture_encode::EncodedTexture[works.len] textures;
	foreach (index, &work : works) textures[index] = work.texture;
	char[] asset = texture_encode::encode_texture_set(mem, &textures);
	if (catch failure = file::save(out_file, asset))
	{
		io::eprintfn("can't write %s (%s)", out_file, failure);
		return 1;
	}
	io::printfn("wrote %s (%d bytes)", out_file, asset.len);
	return 0;
}
