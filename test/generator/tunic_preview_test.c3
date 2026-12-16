// Tests for goggles::generator::tunic_preview (src/generator/tunic_preview.c3).
//
// The first three are tunic_preview.zig's own tests, then its compile-time checks (as tests). The rest compare line
// for line with what a throwaway program built from the frozen tunic_preview.zig (release 0.8.9, Zig 0.17.1,
// ReleaseFast) printed: every color option's preview and tile, and on the extracted romfs every tile's loaded
// picture (size, texels, see-through texels, alpha) and every tile blended in each of the three blend modes with
// four sets of colors (all chosen, two random halves, none), loaded on one thread and on several. The romfs test
// returns early when the romfs is missing.
module goggles::tests::generator::tunic_preview;
import goggles::generator::tunic_preview;
import goggles::generator::tunic_colors;
import goggles::settings::cosmetics;
import goggles::formats::bc1;
import goggles::core::fs;
import goggles::core::threads;
import std::io, std::time;

const String GAME_ROMFS = "D:/Emulation/ROMS/Switch 2/The Legend of Zelda Ocarina of Time_extracted/romfs";

fn ulong fnv_of(char[] data) @local
{
	ulong digest = 0xcbf29ce484222325;
	foreach (byte : data)
	{
		digest ^= byte;
		digest *= 0x100000001b3;
	}
	return digest;
}

// ------------------------------------------------------------------------------------ tunic_preview.zig's tests

fn void every_tunic_color_option_has_a_preview_and_navis_and_the_huds_have_none() @test
{
	foreach (spec : cosmetics::COLOR_OPTION_SPECS)
	{
		bool is_tunic = spec.group == "Tunics";
		bool has_preview = @ok(tunic_preview::preview_index_of_option(spec.key));
		assert(is_tunic == has_preview, "%s", spec.key.toml_key);
	}
}

fn void every_tunic_color_option_shows_the_one_texture_it_changes() @test
{
	foreach (spec : cosmetics::COLOR_OPTION_SPECS)
	{
		usz? preview_index = tunic_preview::preview_index_of_option(spec.key);
		if (catch preview_index) continue;
		assert(@ok(tunic_preview::tile_index_of_option(preview_index, spec.key)), "%s", spec.key.toml_key);
	}
	// the Goron cloth and its gold threading are one texture: both colors show it
	usz goron_index = tunic_preview::preview_index_of_option(GORON_TUNIC_CLOTH)!!;
	assert(tunic_preview::tile_index_of_option(goron_index, GORON_TUNIC_CLOTH)!! == tunic_preview::tile_index_of_option(goron_index, GORON_TUNIC_THREADING)!!);
	// the Kokiri Leather swatch shows the vest, not the cloth
	usz kokiri_index = tunic_preview::preview_index_of_option(KOKIRI_TUNIC)!!;
	assert(tunic_preview::TUNIC_PREVIEWS[kokiri_index].tiles[tunic_preview::tile_index_of_option(kokiri_index, KOKIRI_TUNIC)!!].label == "Leather");
}

fn void a_preview_tile_is_blended_with_the_chosen_color_and_mode_and_a_part_at_the_game_color_keeps_it() @test
{
	PreviewPictures previews;
	previews.init(mem);
	defer previews.free();
	// the Goron cloth tile: a red cloth texel and a gold threading one
	usz goron_index = tunic_preview::preview_index_of_option(GORON_TUNIC_CLOTH)!!;
	Rgb8[2] texels = { { 140, 30, 35 }, { 138, 112, 71 } };
	previews.pictures[goron_index][1] = { .width = 2, .height = 1, .texels = &texels };
	previews.has_picture[goron_index][1] = true;
	Cosmetics chosen = cosmetics::GAME_DEFAULTS;
	chosen.choose_color(GORON_TUNIC_CLOTH, { .red = 40, .green = 60, .blue = 200 });
	chosen.tunic_blend_mode = MULTIPLY;
	RgbaTile tile = previews.blended_tile(mem, goron_index, 1, &chosen)!!;
	defer free(tile.pixels);
	assert(tile.width == 2);
	// the red texel multiplied by the blue, the gold one (threading, at the game's color) as it was, both opaque
	char[4] red_multiplied = { 22, 7, 27, 255 };
	char[4] gold_kept = { 138, 112, 71, 255 };
	assert(tile.pixels[0:4] == red_multiplied[..]);
	assert(tile.pixels[4:4] == gold_kept[..]);
	// the cached picture itself is unchanged
	Rgb8 red = { 140, 30, 35 };
	assert(texels[0] == red);
	// a tile whose texture couldn't be read has nothing to show
	assert(@catch(previews.blended_tile(mem, goron_index, 0, &chosen)) == tunic_preview::NO_PICTURE);
}

// ---------------------------------------------------------------------- tunic_preview.zig's compile-time checks

fn void every_preview_fits_names_a_color_row_and_shows_tunic_textures() @test
{
	foreach (preview : tunic_preview::TUNIC_PREVIEWS)
	{
		assert(preview.tiles.len <= tunic_preview::MAX_TILES);
		assert(@ok(cosmetics::color_row_index(preview.row_id)), "tunic preview %s names no color row", preview.row_id);
		foreach (tile : preview.tiles)
		{
			assert(@ok(tunic_preview::tunic_texture_of_file(tile.file)), "tunic preview texture %s is not in TUNIC_TEXTURES", tile.file);
		}
	}
}

// ------------------------------------------------------------------------------ the Zig harness's lines, again

ulong split_state @local = 11;

fn ulong next_random() @local
{
	split_state += 0x9E3779B97F4A7C15;
	ulong z = split_state;
	z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9;
	z = (z ^ (z >> 27)) * 0x94D049BB133111EB;
	return z ^ (z >> 31);
}

<* The harness's I lines. *>
fn void dump_index_lines(DString* out) @local
{
	foreach (spec : cosmetics::COLOR_OPTION_SPECS)
	{
		usz? preview_index = tunic_preview::preview_index_of_option(spec.key);
		if (catch preview_index)
		{
			out.appendf("I %s none\n", spec.key.toml_key);
			continue;
		}
		usz? tile_index = tunic_preview::tile_index_of_option(preview_index, spec.key);
		if (catch tile_index)
		{
			out.appendf("I %s preview=%d tile=null\n", spec.key.toml_key, preview_index);
			continue;
		}
		out.appendf("I %s preview=%d tile=%d\n", spec.key.toml_key, preview_index, tile_index);
	}
}

<* The harness's T and B lines. *>
fn void dump_previews(DString* out, PreviewPictures* previews) @local
{
	foreach (usz preview_index, preview : tunic_preview::TUNIC_PREVIEWS)
	{
		for (usz tile_index = 0; tile_index < preview.tiles.len; tile_index++)
		{
			if (!previews.has_picture[preview_index][tile_index])
			{
				out.appendf("T %d %d none\n", preview_index, tile_index);
				continue;
			}
			Picture picture = previews.pictures[preview_index][tile_index];
			char[] texel_bytes = ((char*)picture.texels.ptr)[:picture.texels.len * 3];
			ulong transparent_digest = picture.has_transparency ? fnv_of((char[])((char*)picture.transparent.ptr)[:picture.transparent.len]) : 0;
			ulong alpha_digest = picture.has_alpha ? fnv_of(picture.alpha) : 0;
			out.appendf("T %d %d %dx%d texels=%x tr=%x al=%x\n", preview_index, tile_index, picture.width, picture.height,
				fnv_of(texel_bytes), transparent_digest, alpha_digest);
		}
	}
	split_state = 11;
	TunicBlendMode[3] modes = { MULTIPLY, OVERLAY, HUE };
	foreach (mode : modes)
	{
		for (int set = 0; set < 4; set++)
		{
			Cosmetics chosen = cosmetics::GAME_DEFAULTS;
			chosen.tunic_blend_mode = mode;
			foreach (spec : cosmetics::COLOR_OPTION_SPECS)
			{
				ulong random = next_random();
				bool is_chosen = set == 0 || ((set == 1 || set == 2) && (random & 1) == 1);
				if (is_chosen) chosen.choose_color(spec.key, { .red = (char)(random >> 8), .green = (char)(random >> 16), .blue = (char)(random >> 24) });
			}
			foreach (usz preview_index, preview : tunic_preview::TUNIC_PREVIEWS)
			{
				for (usz tile_index = 0; tile_index < preview.tiles.len; tile_index++)
				{
					RgbaTile? tile = previews.blended_tile(mem, preview_index, tile_index, &chosen);
					if (catch tile)
					{
						out.appendf("B %s %d %d %d none\n", mode.toml_key, set, preview_index, tile_index);
						continue;
					}
					defer free(tile.pixels);
					out.appendf("B %s %d %d %d %dx%d %x\n", mode.toml_key, set, preview_index, tile_index, tile.width,
						tile.height, fnv_of(tile.pixels));
				}
			}
		}
	}
}

<* Fails at the first line of `got` that isn't `wanted`'s. *>
fn void assert_same_lines(String got, String wanted, String what) @local => @pool()
{
	String[] got_lines = got.tsplit("\n");
	String[] wanted_lines = wanted.tsplit("\n");
	for (usz index = 0; index < (usz)min(got_lines.len, wanted_lines.len); index++)
	{
		assert(got_lines[index] == wanted_lines[index], "%s line %d: got '%s', Zig printed '%s'", what, index + 1,
			got_lines[index], wanted_lines[index]);
	}
	assert(got_lines.len == wanted_lines.len, "%s: %d lines, Zig printed %d", what, got_lines.len, wanted_lines.len);
}

fn void the_previews_and_tiles_of_every_option_match_zig() @test
{
	DString out;
	out.init(mem);
	defer out.free();
	dump_index_lines(&out);
	assert_same_lines(out.str_view(), ZIG_INDEX_LINES, "index");
}

fn void a_path_that_isnt_a_game_is_no_game() @test => @pool()
{
	PreviewPictures previews;
	assert(@catch(previews.load(mem, "C:/nonexistent_goggles_preview_test")) == tunic_preview::NO_GAME);
	Path temporary_root = path::temp_directory(tmem)!!;
	String empty_folder = fs::join(tmem, (String)temporary_root, string::tformat("goggles_tunic_preview_test_%d", (long)time::now()));
	fs::make_path(empty_folder)!!;
	defer (void)fs::delete_tree(empty_folder);
	assert(@catch(previews.load(mem, empty_folder)) == tunic_preview::NO_GAME);
}

fn void the_loaded_and_blended_tiles_match_zig_on_one_thread_and_on_several() @test
{
	if (!fs::exists(GAME_ROMFS))
	{
		io::printn("tunic_preview_test: extracted romfs not found, skipped");
		return;
	}
	usz[2] thread_counts = { 1, max(threads::target_thread_count(), (usz)4) };
	foreach (thread_count : thread_counts)
	{
		PreviewPictures previews;
		previews.load_on_threads(mem, GAME_ROMFS, thread_count)!!;
		defer previews.free();
		DString out;
		out.init(mem);
		defer out.free();
		dump_previews(&out, &previews);
		assert_same_lines(out.str_view(), ZIG_PREVIEW_LINES, thread_count == 1 ? "previews on one thread" : "previews on several threads");
	}
}

// ------------------------------------------------------------------- the Zig harness's output, as printed

// tunic_preview_dump <extracted romfs>: the I lines
const String ZIG_INDEX_LINES = `I navi_glow none
I navi_red_glow none
I kokiri_tunic preview=0 tile=0
I kokiri_tunic_cloth preview=0 tile=1
I kokiri_tunic_threading preview=0 tile=2
I kokiri_tunic_linens preview=0 tile=3
I goron_tunic preview=1 tile=0
I goron_tunic_cloth preview=1 tile=1
I goron_tunic_threading preview=1 tile=1
I goron_tunic_linens preview=1 tile=2
I zora_tunic preview=2 tile=0
I zora_tunic_cloth preview=2 tile=1
I zora_tunic_threading preview=2 tile=2
I zora_tunic_linens preview=2 tile=3
I hearts none
I magic_meter none
`;

// tunic_preview_dump <extracted romfs>: the T and B lines
const String ZIG_PREVIEW_LINES = `T 0 0 384x384 texels=5eecef30ab14831 tr=0 al=0
T 0 1 256x256 texels=5761cb6bf7600e38 tr=0 al=4892d110c60699c2
T 0 2 384x384 texels=87031dcbae97892d tr=8f1fcb51b44770dc al=0
T 0 3 288x288 texels=24946d6231fb28f0 tr=0 al=0
T 1 0 384x384 texels=2df3faa994fa9da4 tr=0 al=0
T 1 1 256x256 texels=9962202d6844e93e tr=0 al=0
T 1 2 384x384 texels=a621ada6be04d6e2 tr=0 al=0
T 2 0 256x256 texels=91d831dd4c99ad99 tr=0 al=0
T 2 1 384x384 texels=ea1e25823e077494 tr=0 al=0
T 2 2 384x384 texels=fa79950ed414dbf5 tr=0 al=0
T 2 3 384x384 texels=df083190c32b1882 tr=0 al=0
B multiply 0 0 0 384x384 b0dbb0adedc604d3
B multiply 0 0 1 256x256 8bc71d9726743473
B multiply 0 0 2 384x384 6ea1a1eb753adc4
B multiply 0 0 3 288x288 4d2de713bc38e3b6
B multiply 0 1 0 384x384 a246322633b2eef3
B multiply 0 1 1 256x256 966a396a612228c4
B multiply 0 1 2 384x384 baf9de5a356662bf
B multiply 0 2 0 256x256 4c10bf7d0eba2d45
B multiply 0 2 1 384x384 5dc734778648f4de
B multiply 0 2 2 384x384 30f01da913c8e47d
B multiply 0 2 3 384x384 978e98f6b48efe97
B multiply 1 0 0 384x384 11c0946ab59ce3ad
B multiply 1 0 1 256x256 b0cfc76a6be748cb
B multiply 1 0 2 384x384 ab779a5215990bd6
B multiply 1 0 3 288x288 bae6117771654b21
B multiply 1 1 0 384x384 57bc5023f800724c
B multiply 1 1 1 256x256 44c4739063a994b4
B multiply 1 1 2 384x384 51e142d1fd4bfdfe
B multiply 1 2 0 256x256 8261332f47d9d517
B multiply 1 2 1 384x384 e35a3e59e8066484
B multiply 1 2 2 384x384 cc07bfb364045889
B multiply 1 2 3 384x384 386574a28e9bd874
B multiply 2 0 0 384x384 99a0de56c53c7853
B multiply 2 0 1 256x256 c276f0e45e0ff976
B multiply 2 0 2 384x384 93e5df5816ba9448
B multiply 2 0 3 288x288 f928d0e2998538fa
B multiply 2 1 0 384x384 27f0c54dedc945cf
B multiply 2 1 1 256x256 e8554766b85b69c1
B multiply 2 1 2 384x384 6ea02ea1a4d43fcb
B multiply 2 2 0 256x256 8b351143d8a90fe4
B multiply 2 2 1 384x384 e35a3e59e8066484
B multiply 2 2 2 384x384 c2cfe07d26b7979b
B multiply 2 2 3 384x384 f70c44446480af0f
B multiply 3 0 0 384x384 99a0de56c53c7853
B multiply 3 0 1 256x256 b0cfc76a6be748cb
B multiply 3 0 2 384x384 ab779a5215990bd6
B multiply 3 0 3 288x288 f928d0e2998538fa
B multiply 3 1 0 384x384 57bc5023f800724c
B multiply 3 1 1 256x256 4e928f23094ef8a4
B multiply 3 1 2 384x384 51e142d1fd4bfdfe
B multiply 3 2 0 256x256 8261332f47d9d517
B multiply 3 2 1 384x384 e35a3e59e8066484
B multiply 3 2 2 384x384 c2cfe07d26b7979b
B multiply 3 2 3 384x384 386574a28e9bd874
B overlay 0 0 0 384x384 a8b68585305109b4
B overlay 0 0 1 256x256 2b2a4b4045fb8c4b
B overlay 0 0 2 384x384 83a99efbd0621bbe
B overlay 0 0 3 288x288 876eb3b203aaf7ac
B overlay 0 1 0 384x384 87f45127e26e0173
B overlay 0 1 1 256x256 c8e694994132495
B overlay 0 1 2 384x384 e96f2c08b18d062c
B overlay 0 2 0 256x256 128e4e23cafb5876
B overlay 0 2 1 384x384 248791fd53463c0b
B overlay 0 2 2 384x384 e2cc4c321f18d6f6
B overlay 0 2 3 384x384 596faad453b76617
B overlay 1 0 0 384x384 99a0de56c53c7853
B overlay 1 0 1 256x256 b0cfc76a6be748cb
B overlay 1 0 2 384x384 1cc92adb2bc2ddb7
B overlay 1 0 3 288x288 9a7a6ba50667ac8
B overlay 1 1 0 384x384 57bc5023f800724c
B overlay 1 1 1 256x256 3ab645c90b9152b7
B overlay 1 1 2 384x384 51e142d1fd4bfdfe
B overlay 1 2 0 256x256 a752d7e73bfca89d
B overlay 1 2 1 384x384 e35a3e59e8066484
B overlay 1 2 2 384x384 ca7d12ca31709279
B overlay 1 2 3 384x384 b57ab31937570e3e
B overlay 2 0 0 384x384 99a0de56c53c7853
B overlay 2 0 1 256x256 b0cfc76a6be748cb
B overlay 2 0 2 384x384 ab779a5215990bd6
B overlay 2 0 3 288x288 f928d0e2998538fa
B overlay 2 1 0 384x384 57bc5023f800724c
B overlay 2 1 1 256x256 1a1028ee1369f774
B overlay 2 1 2 384x384 51e142d1fd4bfdfe
B overlay 2 2 0 256x256 b345d00e33d4cdff
B overlay 2 2 1 384x384 9277449f6ecf977c
B overlay 2 2 2 384x384 c2cfe07d26b7979b
B overlay 2 2 3 384x384 386574a28e9bd874
B overlay 3 0 0 384x384 99a0de56c53c7853
B overlay 3 0 1 256x256 b0cfc76a6be748cb
B overlay 3 0 2 384x384 ab779a5215990bd6
B overlay 3 0 3 288x288 f928d0e2998538fa
B overlay 3 1 0 384x384 57bc5023f800724c
B overlay 3 1 1 256x256 4e928f23094ef8a4
B overlay 3 1 2 384x384 51e142d1fd4bfdfe
B overlay 3 2 0 256x256 8261332f47d9d517
B overlay 3 2 1 384x384 e35a3e59e8066484
B overlay 3 2 2 384x384 c2cfe07d26b7979b
B overlay 3 2 3 384x384 386574a28e9bd874
B hue 0 0 0 384x384 6200fa7df8df6086
B hue 0 0 1 256x256 47b6ce1eb2c10543
B hue 0 0 2 384x384 1dbd712e7185a5bd
B hue 0 0 3 288x288 d9444a44cab82177
B hue 0 1 0 384x384 cce3897de0f47517
B hue 0 1 1 256x256 8270982a72b5661f
B hue 0 1 2 384x384 3c86a9196c7489f8
B hue 0 2 0 256x256 ee89caa9ead3e01b
B hue 0 2 1 384x384 7ecc7d475765b1f9
B hue 0 2 2 384x384 5065cd70adc2dda4
B hue 0 2 3 384x384 1364f2737c761c3
B hue 1 0 0 384x384 63be69654a87b14f
B hue 1 0 1 256x256 def8004918974b18
B hue 1 0 2 384x384 ab779a5215990bd6
B hue 1 0 3 288x288 29a8cd7c4f5488e7
B hue 1 1 0 384x384 57bc5023f800724c
B hue 1 1 1 256x256 ab7642ac0d16ee34
B hue 1 1 2 384x384 bf7d686c7d4fcb6d
B hue 1 2 0 256x256 8261332f47d9d517
B hue 1 2 1 384x384 e35a3e59e8066484
B hue 1 2 2 384x384 e2779463dc698cfe
B hue 1 2 3 384x384 1bd0af34d0f4edb6
B hue 2 0 0 384x384 db67e8db82362c21
B hue 2 0 1 256x256 b50991a961ad46e5
B hue 2 0 2 384x384 ab779a5215990bd6
B hue 2 0 3 288x288 f928d0e2998538fa
B hue 2 1 0 384x384 ffa6ea2e0b9ed65a
B hue 2 1 1 256x256 4e928f23094ef8a4
B hue 2 1 2 384x384 3dc4c85bedb74a4b
B hue 2 2 0 256x256 5037f8519e254778
B hue 2 2 1 384x384 d4901b3e833d008
B hue 2 2 2 384x384 c2cfe07d26b7979b
B hue 2 2 3 384x384 142bae148fb10924
B hue 3 0 0 384x384 99a0de56c53c7853
B hue 3 0 1 256x256 b0cfc76a6be748cb
B hue 3 0 2 384x384 ab779a5215990bd6
B hue 3 0 3 288x288 f928d0e2998538fa
B hue 3 1 0 384x384 57bc5023f800724c
B hue 3 1 1 256x256 4e928f23094ef8a4
B hue 3 1 2 384x384 51e142d1fd4bfdfe
B hue 3 2 0 256x256 8261332f47d9d517
B hue 3 2 1 384x384 e35a3e59e8066484
B hue 3 2 2 384x384 c2cfe07d26b7979b
B hue 3 2 3 384x384 386574a28e9bd874
`;
