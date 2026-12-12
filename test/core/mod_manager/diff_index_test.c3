// Tests for goggles::core::mod_manager::diff_index (src/core/mod_manager/diff_index.c3): the Zig reference's test
// (src/core/mod_manager/diff_index.zig, release 0.8.9), plus parity with the Zig code: the bytes it writes, and a long
// run of stores, lookups and evictions whose written index (entry order included), lookups and damaged-file reads
// were pinned from the Zig reference running the same steps.
module goggles::tests::core::mod_manager::diff_index;
import goggles::core::mod_manager::diff_index;
import goggles::core::mod_manager::diff_engine;
import goggles::core::fs, goggles::core::hash;
import std::core::mem::alloc;
import std::io, std::time;

fn char[32] filled_digest(char byte) @local
{
	char[32] digest;
	digest[..] = byte;
	return digest;
}

fn void the_diff_index_survives_a_round_trip_and_drops_an_uninstalled_mod() @test
{
	DiffIndex index;
	index.init(mem);
	defer index.free();
	OffsetRange[2] ranges = { { .start = 4, .length = 2 }, { .start = 90, .length = 10 } };
	index.store("mod-a", "Model/Link.bfres.zs", { .mod_file_digest = filled_digest(1), .vanilla_key = filled_digest(2), .kind = BYTE_RANGES, .ranges = &ranges });
	index.store("mod-b", "Model/Link.bfres.zs", { .mod_file_digest = filled_digest(3), .vanilla_key = diff_index::NO_VANILLA_FILE, .kind = NEW_ASSET, .ranges = {} });

	char[] bytes = index.serialize(mem);
	defer alloc::free(mem, bytes.ptr);
	DiffIndex read_back = diff_index::deserialize(mem, bytes);
	defer read_back.free();
	CachedDiff cached = read_back.lookup("mod-a", "Model/Link.bfres.zs", filled_digest(1), filled_digest(2))!!;
	assert(cached.kind == BYTE_RANGES);
	assert(cached.ranges.len == 2 && cached.ranges[0] == ranges[0] && cached.ranges[1] == ranges[1]);
	// made against another game: not used
	assert(@catch(read_back.lookup("mod-a", "Model/Link.bfres.zs", filled_digest(1), filled_digest(9))) == diff_index::NOT_CACHED);

	read_back.evict_mod("mod-a");
	assert(read_back.entry_count() == 1);
	// damaged bytes: an empty index, never a crash
	DiffIndex damaged = diff_index::deserialize(mem, bytes[:bytes.len - 5]);
	defer damaged.free();
}

<* What the Zig reference wrote for the test's index above (both entries, in its hash map's order). *>
const String ZIG_UNIT_TEST_BYTES_HEX = "474d4449010000000200000005006d6f642d6113004d6f64656c2f4c696e6b2e62667265732e7a73"
	"0101010101010101010101010101010101010101010101010101010101010101"
	"0202020202020202020202020202020202020202020202020202020202020202"
	"0102000000040000000000000002000000000000005a000000000000000a00000000000000"
	"05006d6f642d6213004d6f64656c2f4c696e6b2e62667265732e7a73"
	"0303030303030303030303030303030303030303030303030303030303030303"
	"0000000000000000000000000000000000000000000000000000000000000000"
	"0000000000";

fn char[] bytes_from_hex(String text) @local
{
	char[] decoded = alloc::alloc_array(tmem, char, text.len / 2);
	foreach (index, &byte : decoded) *byte = hex_digit(text[2 * index]) << 4 | hex_digit(text[2 * index + 1]);
	return decoded;
}

fn char hex_digit(char character) @local => character <= '9' ? character - '0' : character - 'a' + 10;

fn void writes_the_zig_bytes_and_reads_a_zig_written_index() @test => @pool()
{
	char[] zig_bytes = bytes_from_hex(ZIG_UNIT_TEST_BYTES_HEX);
	DiffIndex index;
	index.init(mem);
	defer index.free();
	OffsetRange[2] ranges = { { .start = 4, .length = 2 }, { .start = 90, .length = 10 } };
	index.store("mod-a", "Model/Link.bfres.zs", { .mod_file_digest = filled_digest(1), .vanilla_key = filled_digest(2), .kind = BYTE_RANGES, .ranges = &ranges });
	index.store("mod-b", "Model/Link.bfres.zs", { .mod_file_digest = filled_digest(3), .vanilla_key = diff_index::NO_VANILLA_FILE, .kind = NEW_ASSET, .ranges = {} });
	char[] bytes = index.serialize(tmem);
	assert(mem::equals(bytes, zig_bytes));

	DiffIndex from_zig = diff_index::deserialize(mem, zig_bytes);
	defer from_zig.free();
	assert(from_zig.entry_count() == 2 && !from_zig.changed);
	CachedDiff new_asset = from_zig.lookup("mod-b", "Model/Link.bfres.zs", filled_digest(3), diff_index::NO_VANILLA_FILE)!!;
	assert(new_asset.kind == NEW_ASSET && new_asset.ranges.len == 0);
	assert(from_zig.lookup_any_vanilla("mod-a", "Model/Link.bfres.zs", filled_digest(1))!!.ranges.len == 2);
	assert(@catch(from_zig.lookup_any_vanilla("mod-a", "Model/Link.bfres.zs", filled_digest(3))) == diff_index::NOT_CACHED);
	assert(@catch(from_zig.lookup("mod-c", "Model/Link.bfres.zs", filled_digest(1), filled_digest(2))) == diff_index::NOT_CACHED);

	// Zig kept the entries read before the damage, and so marked the index changed
	DiffIndex damaged = diff_index::deserialize(mem, zig_bytes[:zig_bytes.len - 5]);
	defer damaged.free();
	assert(damaged.entry_count() == 1 && damaged.changed);
}

// ------------------------------------------------------------------------------- the long run, pinned from Zig

<* The xorshift64 the Zig harness drew its steps from. *>
struct StepSource @local
{
	ulong state;
}

fn ulong StepSource.next(&self)
{
	self.state ^= self.state << 13;
	self.state ^= self.state >> 7;
	self.state ^= self.state << 17;
	return self.state;
}

<* "count=.. changed=.. len=.. blake3=.." of the index's written bytes, as the Zig harness printed it. *>
fn String report(DiffIndex* index) @local
{
	char[] bytes = index.serialize(tmem);
	return string::tformat("count=%d changed=%s len=%d blake3=%s", index.entry_count(), index.changed, bytes.len,
		(String)&&hash::hex_lower(hash::blake3_digest(bytes)));
}

fn void check_report(DiffIndex* index, String expected) @local
{
	String reported = report(index);
	if (!mem::equals(reported, expected)) io::printfn("diff_index parity: got %s, Zig %s", reported, expected);
	assert(mem::equals(reported, expected));
}

fn void a_long_run_matches_the_zig_reference_byte_for_byte() @test => @pool()
{
	StepSource steps = { .state = 0x9E3779B97F4A7C15 };
	String[6] zig_checkpoints = {
		"count=43 changed=true len=5226 blake3=819cd03e3d48d93625675a2a3ba4e94aa2b7dcdcb66050b4215b4951b0910b8c",
		"count=79 changed=true len=9520 blake3=126cec0a27fe0b63a489ebfdb9169a897040c6d9e53aba945cf5995be4dd4dcc",
		"count=39 changed=true len=4727 blake3=b1da0448fa82ab6683083e7e1360f9e2319e001d99b3f718559ef5961d7c25b3",
		"count=56 changed=true len=6756 blake3=6c1d4661808888d4589e2e05bb502318baad6da1cfedf4f125201ffc07477821",
		"count=38 changed=true len=4547 blake3=ccf5af698a56f0da7b985281100b4a370cd4729f056eafbc1411aeb787088006",
		"count=52 changed=true len=6414 blake3=fa32d05775cc3df89bc9b43a1a26ac7727b712f3977c76aed69bb54f6c5c1675",
	};
	DiffIndex index;
	index.init(mem);
	defer index.free();
	sz lookup_hits;
	sz any_vanilla_hits;
	sz kind_sum;
	ulong range_sum;
	for (sz operation = 0; operation < 600; operation++)
	{
		ulong step = steps.next() % 10;
		String mod_id = string::tformat("mod-%d", steps.next() % 12);
		if (step < 6)
		{
			String path = string::tformat("Path/File%d.bfres.zs", steps.next() % 40);
			char digest_byte = (char)(steps.next() % 4);
			char vanilla_byte = (char)(steps.next() % 3);
			MutationKind kind = MutationKind::from_ordinal(steps.next() % 4);
			ulong range_count = steps.next() % 4;
			OffsetRange[4] ranges;
			for (ulong range = 0; range < range_count; range++)
			{
				ranges[range].start = steps.next() % 100000;
				ranges[range].length = steps.next() % 500 + 1;
			}
			index.store(mod_id, path, { .mod_file_digest = filled_digest(digest_byte), .vanilla_key = filled_digest(vanilla_byte), .kind = kind, .ranges = ranges[:range_count] });
		}
		else if (step < 9)
		{
			String path = string::tformat("Path/File%d.bfres.zs", steps.next() % 40);
			char digest_byte = (char)(steps.next() % 4);
			char vanilla_byte = (char)(steps.next() % 3);
			if (try cached = index.lookup(mod_id, path, filled_digest(digest_byte), filled_digest(vanilla_byte)))
			{
				lookup_hits++;
				kind_sum += cached.kind.ordinal;
				foreach (range : cached.ranges) range_sum += range.start * 31 + range.length;
			}
			if (try index.lookup_any_vanilla(mod_id, path, filled_digest(digest_byte))) any_vanilla_hits++;
		}
		else
		{
			index.evict_mod(mod_id);
		}
		if ((operation + 1) % 100 == 0) check_report(&index, zig_checkpoints[(operation + 1) / 100 - 1]);
	}
	assert(lookup_hits == 3 && any_vanilla_hits == 7 && kind_sum == 6 && range_sum == 5291605);

	// a key longer than lookup's 1024-byte buffer: stored and written, never found
	char[1100] long_path_bytes;
	long_path_bytes[..] = 'x';
	String long_path = (String)&long_path_bytes;
	index.store("mod-long", long_path, { .mod_file_digest = filled_digest(7), .vanilla_key = filled_digest(7), .kind = WHOLE_FILE, .ranges = {} });
	assert(!@ok(index.lookup("mod-long", long_path, filled_digest(7), filled_digest(7))));
	assert(!@ok(index.lookup_any_vanilla("mod-long", long_path, filled_digest(7))));
	check_report(&index, "count=53 changed=true len=7595 blake3=bf48f835bd4f0425734124341f78ba4733e5b9cd5d340ce4566ee52b0f53651f");

	char[] final_bytes = index.serialize(tmem);
	DiffIndex read_back = diff_index::deserialize(mem, final_bytes);
	check_report(&read_back, "count=53 changed=false len=7595 blake3=1d615f02d96433f11e9796087f6a1ea928435f4feaadc626ebb979db80609bd3");
	read_back.free();

	const String EMPTY_INDEX = "count=0 changed=false len=12 blake3=3171ce93c51811a054872741633e6f0460b3e479f9e57b55a5d90bda77cb6c84";
	sz[11] cuts = { 0, 3, 4, 8, 11, 12, 13, 100, final_bytes.len / 2, final_bytes.len - 16, final_bytes.len - 1 };
	String[11] zig_cut_reports = {
		EMPTY_INDEX, EMPTY_INDEX, EMPTY_INDEX, EMPTY_INDEX, EMPTY_INDEX, EMPTY_INDEX, EMPTY_INDEX, EMPTY_INDEX,
		"count=30 changed=true len=3685 blake3=2cac2db5371fe3cf64494e61582d54f5dbdcc57d1ad3b112cdb50e520d2c73c8",
		"count=52 changed=true len=7481 blake3=ff7a378a7a002347a99532e2ffa2161edb4a2e8910f97e91011e7f58be41b2d9",
		"count=52 changed=true len=7481 blake3=ff7a378a7a002347a99532e2ffa2161edb4a2e8910f97e91011e7f58be41b2d9",
	};
	foreach (index_of_cut, cut : cuts)
	{
		DiffIndex damaged = diff_index::deserialize(mem, final_bytes[:cut]);
		check_report(&damaged, zig_cut_reports[index_of_cut]);
		damaged.free();
	}

	// a bad kind byte in the first entry, a huge range count, a wrong version
	char[] copy = alloc::clone_slice(tmem, final_bytes);
	sz first_mod_length = (sz)copy[12] | (sz)copy[13] << 8;
	sz first_path_length = (sz)copy[14 + first_mod_length] | (sz)copy[15 + first_mod_length] << 8;
	sz kind_at = 12 + 2 + first_mod_length + 2 + first_path_length + 64;
	copy[kind_at] = 4;
	DiffIndex bad_kind = diff_index::deserialize(mem, copy);
	check_report(&bad_kind, EMPTY_INDEX);
	bad_kind.free();
	copy[kind_at] = 1;
	copy[kind_at + 1:4] = 0xFF;
	DiffIndex huge_ranges = diff_index::deserialize(mem, copy);
	check_report(&huge_ranges, EMPTY_INDEX);
	huge_ranges.free();
	copy[4] = 2;
	DiffIndex version_2 = diff_index::deserialize(mem, copy);
	check_report(&version_2, EMPTY_INDEX);
	version_2.free();

	// evict every mod one at a time, then store again (the tombstones are re-used)
	for (int mod_number = 0; mod_number < 12; mod_number++) index.evict_mod(string::tformat("mod-%d", mod_number));
	check_report(&index, "count=1 changed=true len=1193 blake3=37c1126cd803c2bddaadc4f8eb3c8a6dc51cd932391451155e5148e996dff4b7");
	for (int path_number = 0; path_number < 30; path_number++)
	{
		index.store("mod-again", string::tformat("Again/%d", path_number), { .mod_file_digest = filled_digest(1), .vanilla_key = diff_index::NO_VANILLA_FILE, .kind = UNCHANGED, .ranges = {} });
	}
	check_report(&index, "count=31 changed=true len=3883 blake3=2fa604a6701f5eebd5888c42f1fcbbcf0cae4c76ecd84e4710b20a893724f6f7");

	// saved through the file system and read again, as the Zig harness did
	Path temporary_root = path::temp_directory(tmem)!!;
	String folder = fs::join(tmem, (String)temporary_root, string::tformat("goggles_diff_index_test_%d", (long)time::now()));
	defer (void)fs::delete_tree(folder);
	String index_path = fs::join(tmem, folder, "cache", "diff_index.bin");
	index.save_if_changed(mem, index_path)!!;
	assert(!index.changed);
	DiffIndex loaded = diff_index::load(mem, index_path);
	defer loaded.free();
	check_report(&loaded, "count=31 changed=false len=3883 blake3=62f1885481a26ce71f6fe897486eac79331888dbca09fb7d5541fdc8e606363a");
}

fn void saving_only_when_changed_and_loading_a_missing_file() @test => @pool()
{
	Path temporary_root = path::temp_directory(tmem)!!;
	String folder = fs::join(tmem, (String)temporary_root, string::tformat("goggles_diff_index_save_%d", (long)time::now()));
	defer (void)fs::delete_tree(folder);
	String index_path = fs::join(tmem, folder, "mods", "cache", "diff_index.bin");

	DiffIndex missing = diff_index::load(mem, index_path);
	defer missing.free();
	assert(missing.entry_count() == 0 && !missing.changed);
	missing.save_if_changed(mem, index_path)!!;
	assert(!fs::exists(index_path)); // nothing changed: nothing written

	missing.store("mod-a", "a.zs", { .mod_file_digest = filled_digest(5), .vanilla_key = diff_index::NO_VANILLA_FILE, .kind = WHOLE_FILE, .ranges = {} });
	// storing the same key again replaces the entry
	OffsetRange[1] one_range = { { .start = 8, .length = 8 } };
	missing.store("mod-a", "a.zs", { .mod_file_digest = filled_digest(6), .vanilla_key = filled_digest(1), .kind = BYTE_RANGES, .ranges = &one_range });
	assert(missing.entry_count() == 1);
	missing.save_if_changed(mem, index_path)!!;
	DiffIndex loaded = diff_index::load(mem, index_path);
	defer loaded.free();
	CachedDiff cached = loaded.lookup("mod-a", "a.zs", filled_digest(6), filled_digest(1))!!;
	assert(cached.kind == BYTE_RANGES && cached.ranges.len == 1 && cached.ranges[0] == one_range[0]);
	// evicting "mod" leaves "mod-a" alone (the id must end at the separator)
	loaded.evict_mod("mod");
	assert(loaded.entry_count() == 1 && !loaded.changed);
}
