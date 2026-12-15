// Tests for goggles::core::mod_manager::diff_index (src/core/mod_manager/diff_index.c3): the Zig reference's test
// (src/core/mod_manager/diff_index.zig, release 0.8.9), plus the bytes it writes, and a long run of stores, lookups
// and evictions pinned from the Zig reference running the same steps. Since 0.9.0 the entries are written sorted by
// key rather than in Zig's hash map order: the counts, lengths and lookups still match Zig's run; the written bytes'
// BLAKE3s (and which entries a cut-off file keeps) are pinned from the sorted order.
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

<* What the Zig reference wrote for the test's index above (both entries; its hash map's order is also the sorted one). *>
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

	// as Zig: the entries read before the damage are kept, and so the index is marked changed
	DiffIndex damaged = diff_index::deserialize(mem, zig_bytes[:zig_bytes.len - 5]);
	defer damaged.free();
	assert(damaged.entry_count() == 1 && damaged.changed);
}

// ------------------------------------------------------------------- the long run (steps and counts from Zig)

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
	if (!mem::equals(reported, expected)) io::printfn("diff_index: got %s, pinned %s", reported, expected);
	assert(mem::equals(reported, expected));
}

fn void a_long_run_matches_the_zig_reference() @test => @pool()
{
	StepSource steps = { .state = 0x9E3779B97F4A7C15 };
	String[6] checkpoints = {
		"count=43 changed=true len=5226 blake3=7402a72fd4678c8473a1eb1de59d822f8debb5107aa7b6617ad280c0634b3eb1",
		"count=79 changed=true len=9520 blake3=b2228530086d80fa584d5832b6b44c1c837ff17318840c24633ef918229ab6e0",
		"count=39 changed=true len=4727 blake3=ccf987072dc4cce9e96b4630a597c741d314d95a8b4de08e653dd97caacd8e11",
		"count=56 changed=true len=6756 blake3=4e3f50569fb8cbb2148cadd8d87b1c8ec40f4237560ed9062bfd958f1204c9f4",
		"count=38 changed=true len=4547 blake3=ef2de0fa34b9de529aa5e768d29c36a363dee9fd4b21a3e761dc61902232ccf6",
		"count=52 changed=true len=6414 blake3=a6b370633520e2376349d8e00e78ce196f4f8328f4cef496e5f56fdb2d7d8546",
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
		if ((operation + 1) % 100 == 0) check_report(&index, checkpoints[(operation + 1) / 100 - 1]);
	}
	assert(lookup_hits == 3 && any_vanilla_hits == 7 && kind_sum == 6 && range_sum == 5291605);

	// a key longer than lookup's 1024-byte buffer: stored and written, never found
	char[1100] long_path_bytes;
	long_path_bytes[..] = 'x';
	String long_path = (String)&long_path_bytes;
	index.store("mod-long", long_path, { .mod_file_digest = filled_digest(7), .vanilla_key = filled_digest(7), .kind = WHOLE_FILE, .ranges = {} });
	assert(!@ok(index.lookup("mod-long", long_path, filled_digest(7), filled_digest(7))));
	assert(!@ok(index.lookup_any_vanilla("mod-long", long_path, filled_digest(7))));
	check_report(&index, "count=53 changed=true len=7595 blake3=375675839a2d19c8b286248957763c8d12f868fee6bc5d362f7f9b58a6a325d4");

	char[] final_bytes = index.serialize(tmem);
	DiffIndex read_back = diff_index::deserialize(mem, final_bytes);
	check_report(&read_back, "count=53 changed=false len=7595 blake3=375675839a2d19c8b286248957763c8d12f868fee6bc5d362f7f9b58a6a325d4");
	read_back.free();

	const String EMPTY_INDEX = "count=0 changed=false len=12 blake3=3171ce93c51811a054872741633e6f0460b3e479f9e57b55a5d90bda77cb6c84";
	sz[11] cuts = { 0, 3, 4, 8, 11, 12, 13, 100, final_bytes.len / 2, final_bytes.len - 16, final_bytes.len - 1 };
	String[11] cut_reports = {
		EMPTY_INDEX, EMPTY_INDEX, EMPTY_INDEX, EMPTY_INDEX, EMPTY_INDEX, EMPTY_INDEX, EMPTY_INDEX, EMPTY_INDEX,
		"count=30 changed=true len=3719 blake3=cb884d39fd4d3145aab7c15f6817082852abbc3ac4c65b29dad6a8a9574e7f3f",
		"count=52 changed=true len=6414 blake3=a6b370633520e2376349d8e00e78ce196f4f8328f4cef496e5f56fdb2d7d8546",
		"count=52 changed=true len=6414 blake3=a6b370633520e2376349d8e00e78ce196f4f8328f4cef496e5f56fdb2d7d8546",
	};
	foreach (index_of_cut, cut : cuts)
	{
		DiffIndex damaged = diff_index::deserialize(mem, final_bytes[:cut]);
		check_report(&damaged, cut_reports[index_of_cut]);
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
	check_report(&index, "count=31 changed=true len=3883 blake3=0cf415df6466b3eb8c08d5cc3c9634dbee7879716ff747c8504d5bde36c80929");

	// saved through the file system and read again, as the Zig harness did
	Path temporary_root = path::temp_directory(tmem)!!;
	String folder = fs::join(tmem, (String)temporary_root, string::tformat("goggles_diff_index_test_%d", (long)time::now()));
	defer (void)fs::delete_tree(folder);
	String index_path = fs::join(tmem, folder, "cache", "diff_index.bin");
	index.save_if_changed(mem, index_path)!!;
	assert(!index.changed);
	DiffIndex loaded = diff_index::load(mem, index_path);
	defer loaded.free();
	check_report(&loaded, "count=31 changed=false len=3883 blake3=0cf415df6466b3eb8c08d5cc3c9634dbee7879716ff747c8504d5bde36c80929");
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
