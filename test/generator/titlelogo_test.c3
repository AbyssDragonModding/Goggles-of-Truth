// Tests for goggles::generator::titlelogo (src/generator/titlelogo.c3).
//
// The first three are titlelogo.zig's own tests. The rest compare line for line with what a throwaway program built
// from the frozen titlelogo.zig (release 0.8.9, Zig 0.17.1, ReleaseFast) printed:
// - 20 PGM files read (the real one, odd whitespace, signs, '_', overflow, wrong lengths), 13 finished-archive keys
//   (the key test's inputs plus a negative zstd level and empty texts), and the line drawn at 9 placements into the
//   test's synthetic logo texture (4 of them too far out: NO_ROOM, nothing drawn);
// - on the extracted romfs: every Layout2Archive texture archive's content identity, cache key, logo texture and the
//   archive with the line drawn; then patch_title_subtitle on a World and PatchSet with no cache, an empty file
//   cache (in a fresh temporary folder), the cache filled with stand-in finished archives, and the same with the
//   Common archive already changed by an earlier step. These return early when the romfs is missing.
module goggles::tests::generator::titlelogo;
import goggles::generator::titlelogo;
import goggles::generator::patchset;
import goggles::generator::filecache;
import goggles::game::world;
import goggles::game::gamefiles;
import goggles::formats::astc;
import goggles::formats::bntx;
import goggles::core::fs;
import goggles::core::hash;
import goggles::core::bytes;
import goggles::core::progress;
import std::io, std::time;

const String GAME_ROMFS = "D:/Emulation/ROMS/Switch 2/The Legend of Zelda Ocarina of Time_extracted/romfs";
const String COMMON_ARCHIVE = "UI/Layout2Archive/Common.Product.100.Nin_Ounce_NVN2.bntx.zs";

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

<* The test's logo texture: the English logo's size, 416 x 320 blocks (104 GOB columns of 16-byte blocks, 20 rows of 16-GOB blocks). *>
const Texture SYNTHETIC_LOGO = {
	.name = "test",
	.format = 0x2d06,
	.width = 1664,
	.height = 1280,
	.block_height_gobs = 16,
	.mip_count = 1,
	.data_offset = 0,
	.data_size = 104 * 512 * 16 * 3,
	.channel_sources = bntx::DEFAULT_CHANNEL_SOURCES,
};

<* Fills `data` with zeros and then every block of SYNTHETIC_LOGO with `clear`. *>
fn void clear_synthetic_logo(char[] data, char[astc::BLOCK_SIZE] clear) @local
{
	data[..] = 0;
	for (uint block_y = 0; block_y < 320; block_y++)
	{
		for (uint block_x = 0; block_x < 416; block_x++) *titlelogo::block_at(data, SYNTHETIC_LOGO, block_x, block_y) = clear;
	}
}

// ---------------------------------------------------------------------------------------- titlelogo.zig's tests

fn void the_lines_picture_is_a_valid_pgm_of_the_measured_size() @test
{
	Coverage picture = titlelogo::read_pgm(titlelogo::SUBTITLE_PICTURE_FILE)!!;
	assert(picture.width == 293);
	assert(picture.height == 18);
	usz inked = 0;
	foreach (coverage : picture.coverage) if (coverage >= titlelogo::MIN_COVERAGE) inked++;
	assert(inked > 1000);
	assert(@catch(titlelogo::read_pgm("P5\n2 2\n255\n\x00")) == bytes::INVALID_DATA);
}

fn void the_subtitle_is_drawn_at_its_placement_inked_blocks_only() @test
{
	char[] data = mem::new_array(char, SYNTHETIC_LOGO.data_size);
	defer free(data);
	char[astc::BLOCK_SIZE] clear = astc::solid_block({ .r = 255, .g = 255, .b = 255, .a = 0 });
	clear_synthetic_logo(data, clear);
	titlelogo::draw_subtitle(data, SYNTHETIC_LOGO, titlelogo::subtitle_picture(), titlelogo::ENGLISH_LOGO_PLACEMENT)!!;
	usz written = 0;
	usz opaque_blocks = 0;
	uint min_x = 416;
	uint max_x = 0;
	for (uint block_y = 0; block_y < 320; block_y++)
	{
		for (uint block_x = 0; block_x < 416; block_x++)
		{
			char[astc::BLOCK_SIZE]* block = titlelogo::block_at(data, SYNTHETIC_LOGO, block_x, block_y);
			if (*block == clear) continue;
			written++;
			min_x = min(min_x, block_x);
			max_x = max(max_x, block_x);
			astc::Rgba color = astc::solid_color(block)!!;
			assert(color.r == titlelogo::SUBTITLE_COLOR.r);
			assert(color.a >= titlelogo::MIN_COVERAGE);
			if (color.a == 255) opaque_blocks++;
			// only in the placement's rows
			assert(block_y >= 282 && block_y < 282 + 18);
		}
	}
	assert(written > 1000 && opaque_blocks > 300);
	// right of the sword's blade (column 24 at its tip, about 65 at row 282) and inside the picture
	assert(min_x > 65 && max_x < 416);

	// a placement past the picture's edge: nothing is drawn
	Placement too_low = { .top_block = 310, .center_block = 220 };
	assert(@catch(titlelogo::draw_subtitle(data, SYNTHETIC_LOGO, titlelogo::subtitle_picture(), too_low)) == titlelogo::NO_ROOM);
}

fn FinishedArchiveInputs base_inputs() @local
{
	ContentIdentity original = { .digest_kind = BLAKE3, .size = 67_000_000 };
	original.digest[..] = 7;
	return {
		.archive = "UI/Layout2Archive/Common.Product.bntx.zs",
		.original = original,
		.dictionaries_digest = 0x1234,
		.picture_file = titlelogo::SUBTITLE_PICTURE_FILE,
		.placement = titlelogo::ENGLISH_LOGO_PLACEMENT,
		.color = titlelogo::SUBTITLE_COLOR,
		.min_coverage = titlelogo::MIN_COVERAGE,
		.zstd_level = 16,
		.zstd_library_version = 10507,
	};
}

<* The key test's inputs, then (not in the Zig test, but in the harness) a negative level and empty texts. *>
fn FinishedArchiveInputs[13] changed_inputs() @local
{
	FinishedArchiveInputs[13] changed;
	foreach (&inputs : changed) *inputs = base_inputs();
	changed[1].archive = "UI/Layout2Archive/Title.Product.bntx.zs";
	changed[2].original.size += 1;
	changed[3].original.digest[31] ^= 1;
	changed[4].original.digest_kind = SHA256;
	changed[5].dictionaries_digest += 1;
	changed[6].picture_file = "P5\n1 1\n255\n\xff";
	changed[7].placement.top_block += 1;
	changed[8].color.g += 1;
	changed[9].min_coverage += 1;
	changed[10].zstd_level = -5;
	changed[11].zstd_library_version = 10508;
	changed[12].archive = "";
	changed[12].picture_file = "";
	return changed;
}

fn void the_finished_archives_key_changes_with_each_thing_that_decides_the_archive() @test
{
	CacheKey base_key = titlelogo::finished_archive_key(base_inputs());
	assert(base_key == titlelogo::finished_archive_key(base_inputs()));
	FinishedArchiveInputs[13] changed = changed_inputs();
	// the Zig test's eleven changes (the harness's 1..11)
	for (usz index = 1; index <= 11; index++)
	{
		assert(titlelogo::finished_archive_key(changed[index]) != base_key, "change %d left the key the same", index);
	}
}

// ------------------------------------------------------------------------------ the Zig harness's lines, again

const String[20] PGM_CASES = {
	"",  // the real file, set in dump_synthetic
	"P5\n2 2\n255\n\x00",
	"P5\n2 1\n255\n\x01\x02",
	"P5 +2 1 255 \x01\x02",
	"P5\n1_0 1\n255\n0123456789",
	"P5\n-0 3\n255\n",
	"P5\n-1 1\n255\n\x00",
	"P6\n1 1\n255\n\x00",
	"P5\n1 1\n65535\n\x00",
	"P5\t1\r1\x0b255\x0c\x07",
	"P5\n4294967296 0\n255\n",
	"P5\n4294967295 0\n255\n",
	"",
	"P5\n1 1\n255",
	"P5\n_1 1\n255\n\x00",
	"P5\n1 1\n255\n\x00\x00",
	"P5\n0x1 1\n255\n\x00",
	"P5\n1__2 1\n255\n0123456789AB",
	"  P5 1 1 255\n\x09",
	"P5\n1 1\n255\n",
};

const Placement[9] PLACEMENTS = {
	{ 282, 220 }, { 310, 220 }, { 282, 100 }, { 282, 146 }, { 282, 270 }, { 282, 269 }, { 302, 220 }, { 303, 220 }, { 0, 147 },
};

<* The harness's G, K and D lines. *>
fn void dump_synthetic(DString* out) @local
{
	foreach (index, file : PGM_CASES)
	{
		char[] pgm = index == 0 ? titlelogo::SUBTITLE_PICTURE_FILE : (char[])file;
		Coverage? picture = titlelogo::read_pgm(pgm);
		if (catch picture)
		{
			out.appendf("G %d InvalidData\n", index);
			continue;
		}
		usz inked = 0;
		foreach (coverage : picture.coverage) if (coverage >= titlelogo::MIN_COVERAGE) inked++;
		out.appendf("G %d ok %dx%d fnv=%x inked=%d\n", index, picture.width, picture.height, fnv_of(picture.coverage), inked);
	}
	foreach (index, inputs : changed_inputs())
	{
		out.appendf("K %d %s\n", index, (String)&&hash::hex_lower(titlelogo::finished_archive_key(inputs)));
	}
	char[] data = mem::new_array(char, SYNTHETIC_LOGO.data_size);
	defer free(data);
	char[astc::BLOCK_SIZE] clear = astc::solid_block({ .r = 255, .g = 255, .b = 255, .a = 0 });
	foreach (placement : PLACEMENTS)
	{
		clear_synthetic_logo(data, clear);
		if (catch titlelogo::draw_subtitle(data, SYNTHETIC_LOGO, titlelogo::subtitle_picture(), placement))
		{
			out.appendf("D %d,%d NoRoom fnv=%x\n", placement.top_block, placement.center_block, fnv_of(data));
		}
		else
		{
			out.appendf("D %d,%d ok fnv=%x\n", placement.top_block, placement.center_block, fnv_of(data));
		}
	}
}

fn void collect_log_line(void* context, String line) @local
{
	DString* out = context;
	out.appendf("LOG %s\n", line);
}

fn void dump_patched(DString* out, PatchSet* patches) @local
{
	String[] paths = patches.sorted_paths(mem);
	defer free(paths);
	foreach (rel : paths)
	{
		patchset::Patched patched = patches.current.get(rel)!!;
		out.appendf("P %s len=%d original=%d dict=%s compressed=%s fnv=%x", rel, patched.data.len,
			patches.original_length.get(rel)!!, patched.dictionary.ptr == null ? "-null-" : patched.dictionary,
			patched.compressed, fnv_of(patched.data));
		if (patched.has_finished)
		{
			out.appendf(" finished=%d,%d,%x", patched.finished.unpacked_length, patched.finished.original_unpacked_length,
				fnv_of(patched.finished.compressed));
		}
		if (patched.has_store_finished_as) out.appendf(" store=%s", (String)&&hash::hex_lower(patched.store_finished_as));
		out.append("\n");
	}
}

<* The harness's runCase: one patch_title_subtitle on a new PatchSet (`pre_emit`: a file emitted unchanged first). *>
fn void dump_patch_case(DString* out, World* game_world, String label, FileCache* cache, String pre_emit) @local
{
	DynamicArenaAllocator keep;
	keep.init(mem, 1024 * 1024);
	defer keep.free();
	ScratchArena scratch;
	scratch.init(mem);
	defer scratch.free();
	PatchSet patches;
	patches.init(&keep, &scratch, game_world);
	defer patches.free();
	if (pre_emit.ptr != null)
	{
		patchset::Latest original = patches.read(pre_emit)!!;
		patches.emit_zs(pre_emit, original, original.data)!!;
		patches.end_step();
	}
	DString log_lines;
	log_lines.init(mem);
	defer log_lines.free();
	Progress collecting = { .context = &log_lines, .write_fn = &collect_log_line };
	titlelogo::patch_title_subtitle(game_world, &patches, cache, &collecting)!!;
	out.appendf("CASE %s\n%s", label, log_lines.str_view());
	dump_patched(out, &patches);
	if (cache == null) return;
	out.appendf("CACHE reused=%d stored=%d\n", cache.finished_reused, cache.finished_stored);
	// what the generator does once the archives are compressed: here a stand-in compressed file
	@pool()
	{
		foreach (rel : patches.sorted_paths(tmem))
		{
			patchset::Patched patched = patches.current.get(rel)!!;
			if (!patched.has_store_finished_as) continue;
			String stand_in = string::tformat("stand-in for %s", rel);
			cache.store_finished(tmem, patched.store_finished_as, {
				.compressed = stand_in,
				.unpacked_length = patched.data.len,
				.original_unpacked_length = patches.original_length.get(rel)!!,
			});
		}
	};
	out.appendf("CACHE after store reused=%d stored=%d\n", cache.finished_reused, cache.finished_stored);
}

<* The harness's romfs lines (DICT, A, the logo lines, then the four cases). *>
fn void dump_romfs(DString* out, World* game_world, String app_folder) @local
{
	out.appendf("DICT %x\n", game_world.zs.dictionaries_digest());
	String[] names = game_world.files.list_dir(mem, "UI/Layout2Archive")!!;
	defer fs::free_names(mem, names);
	foreach (name : names)
	{
		if (!name.ends_with(".bntx.zs")) continue;
		@pool()
		{
			String rel = string::tformat("UI/Layout2Archive/%s", name);
			ContentIdentity identity = game_world.files.content_identity(tmem, rel)!!;
			CacheKey key;
			assert(titlelogo::finished_archive_key_of(game_world, tmem, rel, &key)!!);
			char[] data = game_world.read_zs(mem, rel)!!.data;
			defer free(data);
			out.appendf("A %s kind=%d size=%d digest=%s key=%s unpacked=%d fnv=%x\n", rel, (char)identity.digest_kind,
				identity.size, (String)&&hash::hex_lower(identity.digest), (String)&&hash::hex_lower(key), data.len, fnv_of(data));
			Texture logo;
			if (!(bntx::find_texture(data, "Logo_USEU_00", &logo) ?? false))
			{
				out.append("  no logo\n");
				continue;
			}
			out.appendf("  logo format=%x %dx%d mips=%d gobs=%d at=%d size=%d\n", logo.format, logo.width, logo.height,
				logo.mip_count, logo.block_height_gobs, logo.data_offset, logo.data_size);
			if (catch titlelogo::draw_subtitle(data, logo, titlelogo::subtitle_picture(), titlelogo::ENGLISH_LOGO_PLACEMENT))
			{
				out.append("  NoRoom\n");
				continue;
			}
			out.appendf("  drawn fnv=%x image=%x\n", fnv_of(data), fnv_of(data[logo.data_offset:logo.data_size]));
		};
	}
	dump_patch_case(out, game_world, "no cache", null, {});
	FileCache cache;
	cache.init(mem, app_folder)!!;
	defer cache.free();
	dump_patch_case(out, game_world, "empty cache", &cache, {});
	dump_patch_case(out, game_world, "filled cache", &cache, {});
	dump_patch_case(out, game_world, "filled cache, Common already changed", &cache, COMMON_ARCHIVE);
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

fn void reading_keys_and_drawing_match_zig() @test
{
	DString out;
	out.init(mem);
	defer out.free();
	dump_synthetic(&out);
	assert_same_lines(out.str_view(), ZIG_SYNTHETIC_LINES, "synthetic");
}

fn void the_game_archives_and_the_patch_match_zig() @test => @pool()
{
	if (!fs::exists(GAME_ROMFS))
	{
		io::printn("titlelogo_test: extracted romfs not found, skipped");
		return;
	}
	Path temporary_root = path::temp_directory(tmem)!!;
	String app_folder = fs::join(tmem, (String)temporary_root, string::tformat("goggles_titlelogo_test_%d", (long)time::now()));
	fs::delete_tree(app_folder)!!;
	fs::make_path(app_folder)!!;
	defer (void)fs::delete_tree(app_folder);
	Progress quiet = progress::silent();
	World* game_world = world::init(mem, GAME_ROMFS, &quiet)!!;
	defer game_world.free();
	DString out;
	out.init(mem);
	defer out.free();
	dump_romfs(&out, game_world, app_folder);
	assert_same_lines(out.str_view(), ZIG_ROMFS_LINES, "romfs");
}

// ------------------------------------------------------------------- the Zig harness's output, as printed

// titlelogo_dump synthetic
const String ZIG_SYNTHETIC_LINES = `G 0 ok 293x18 fnv=70dda32e1132aa0e inked=2651
G 1 InvalidData
G 2 ok 2x1 fnv=82f2407b4e8902a inked=0
G 3 ok 2x1 fnv=82f2407b4e8902a inked=0
G 4 ok 10x1 fnv=50c0aafd8b4330b2 inked=10
G 5 ok 0x3 fnv=cbf29ce484222325 inked=0
G 6 InvalidData
G 7 InvalidData
G 8 InvalidData
G 9 ok 1x1 fnv=af63ba4c8601b2c6 inked=0
G 10 InvalidData
G 11 ok 4294967295x0 fnv=cbf29ce484222325 inked=0
G 12 InvalidData
G 13 InvalidData
G 14 InvalidData
G 15 InvalidData
G 16 InvalidData
G 17 ok 12x1 fnv=74cedf9e440fe691 inked=12
G 18 ok 1x1 fnv=af63c44c8601c3c4 inked=0
G 19 InvalidData
K 0 7399ecfac6d88aca6edf006e96014d3b9219b29df79cdde7b5f8c8cc77e67bc4
K 1 d94a794c786b83ab4078a351af615b2eb3a075dd6b8eeb5e4fa124b9b5dcb385
K 2 f13683111bf06b692e48b06362cd11aca8333b2fa4b9e47d6c59e4bcf67e27d4
K 3 16d487139f1e2740850669b393eaa72942f9a42a76975fa298d5b74d36b10fdb
K 4 6bd05cb61bfade2a3e64c92e23f525e223a026df00083732fb105923c2d1466a
K 5 33976634a54715ff2d207c7ff99e7b89a3f26cc37327e26c994350596d8dc980
K 6 61f84df1534b91dcd8d78c1601810007b499c073ccbc80c598fdb4e8479845eb
K 7 d077026558310c5070eb679867929bb588238f3fdcafd8f4904249001264f238
K 8 56db14b076717a79eac7ac8859c83b8d3f4e9493043bff87cbc8a18683137cd4
K 9 ea22795f9f97adcd8ed98961737e27b4f49c81c90e8f22b17b1c68c142043d1f
K 10 4fdadd9dc3bacb2ce8733ba573e573dc5defbf74323da969fc6774aaf88eef46
K 11 a388aa11adeeedf1bb3eea5c7dd61766e9922e61a9502e55e87c1285503dbb22
K 12 fff7d251d9fe309bd71b30f19946197e6e2cfeb43849a2bfd3f890d405b0754b
D 282,220 ok fnv=12a2a1c4f729d3b
D 310,220 NoRoom fnv=b2cfbbaa2b6a325
D 282,100 NoRoom fnv=b2cfbbaa2b6a325
D 282,146 ok fnv=6fc676b614b7e4db
D 282,270 NoRoom fnv=b2cfbbaa2b6a325
D 282,269 ok fnv=2bdf825b6e2c710b
D 302,220 ok fnv=1a3b59a585d7c3db
D 303,220 NoRoom fnv=b2cfbbaa2b6a325
D 0,147 ok fnv=e769767848afce9b
`;

// titlelogo_dump romfs <extracted romfs> <empty folder>
const String ZIG_ROMFS_LINES = `DICT ca78224102677b80
A UI/Layout2Archive/Common.Product.100.Nin_Ounce_NVN2.bntx.zs kind=2 size=64862732 digest=9ec47ebf833c66b80a714a27062238d3d8bc14b85f0ee62ae1a467c3267d4208 key=0c186de1bd18c96ab41c178b2f8cf7a99327baaf0fb6d4a21e64e6f63857e3d9 unpacked=244460000 fnv=e1b89cd9c62c7827
  logo format=2d06 1664x1280 mips=1 gobs=16 at=173916672 size=2555904
  drawn fnv=927ae9cdb6616a69 image=3c9f11254edb71d1
A UI/Layout2Archive/Title.Product.100.Nin_Ounce_NVN2.bntx.zs kind=2 size=4902320 digest=c9b25da1ae94fb8044f6d216cf0d816cfa6a1b73168d2c5d609ffcbe55f59cbf key=3f2983846f6fea984755dd840fe7a691aa25d5190b4d4d3fa2a6098a37fd9f4c unpacked=30237224 fnv=605ff9a748d3bf74
  logo format=2d06 1664x1280 mips=1 gobs=16 at=27680768 size=2555904
  drawn fnv=70ddfd72cdb1b6a6 image=3c9f11254edb71d1
A UI/Layout2Archive/ZeldaNotes.Product.100.Nin_Ounce_NVN2.bntx.zs kind=2 size=15684 digest=74cd86a1b45550ca1baeb065c2285cb58b21d909afbf32ae46e8a375a8a7f7ae key=0b6232e617e7d383265e7f99d44b4d2893b06548dce51e20c8b6bdb9eb4d5582 unpacked=86240 fnv=2ef883b46075a79a
  no logo
CASE no cache
LOG Title screen: "Goggles of Truth Randomizer" under the logo (2 texture archives)
P UI/Layout2Archive/Common.Product.100.Nin_Ounce_NVN2.bntx.zs len=244460000 original=244460000 dict=-null- compressed=true fnv=927ae9cdb6616a69
P UI/Layout2Archive/Title.Product.100.Nin_Ounce_NVN2.bntx.zs len=30237224 original=30237224 dict=-null- compressed=true fnv=70ddfd72cdb1b6a6
CASE empty cache
LOG Title screen: "Goggles of Truth Randomizer" under the logo (2 texture archives)
P UI/Layout2Archive/Common.Product.100.Nin_Ounce_NVN2.bntx.zs len=244460000 original=244460000 dict=-null- compressed=true fnv=927ae9cdb6616a69 store=0c186de1bd18c96ab41c178b2f8cf7a99327baaf0fb6d4a21e64e6f63857e3d9
P UI/Layout2Archive/Title.Product.100.Nin_Ounce_NVN2.bntx.zs len=30237224 original=30237224 dict=-null- compressed=true fnv=70ddfd72cdb1b6a6 store=3f2983846f6fea984755dd840fe7a691aa25d5190b4d4d3fa2a6098a37fd9f4c
CACHE reused=0 stored=0
CACHE after store reused=0 stored=2
CASE filled cache
LOG Title screen: "Goggles of Truth Randomizer" under the logo (2 texture archives)
P UI/Layout2Archive/Common.Product.100.Nin_Ounce_NVN2.bntx.zs len=0 original=244460000 dict=-null- compressed=true fnv=cbf29ce484222325 finished=244460000,244460000,76e0ffb79d9499a7
P UI/Layout2Archive/Title.Product.100.Nin_Ounce_NVN2.bntx.zs len=0 original=30237224 dict=-null- compressed=true fnv=cbf29ce484222325 finished=30237224,30237224,a5787fef82515886
CACHE reused=2 stored=2
CACHE after store reused=2 stored=2
CASE filled cache, Common already changed
LOG Title screen: "Goggles of Truth Randomizer" under the logo (2 texture archives)
P UI/Layout2Archive/Common.Product.100.Nin_Ounce_NVN2.bntx.zs len=244460000 original=244460000 dict=-null- compressed=true fnv=927ae9cdb6616a69
P UI/Layout2Archive/Title.Product.100.Nin_Ounce_NVN2.bntx.zs len=0 original=30237224 dict=-null- compressed=true fnv=cbf29ce484222325 finished=30237224,30237224,a5787fef82515886
CACHE reused=3 stored=2
CACHE after store reused=3 stored=2
`;
