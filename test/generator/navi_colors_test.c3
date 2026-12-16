// Tests for goggles::generator::navi_colors (src/generator/navi_colors.c3).
//
// Zig's two tests (navi_colors.zig, release 0.8.9) come first. The last test runs patch_navi_colors on the extracted
// romfs (skipped when it is missing, so the suite runs on any computer) for 24 cosmetics cases and compares every
// log line, emitted file length, original length, dictionary and SHA-256 with what a throwaway program built from the
// frozen navi_colors.zig printed for the same cases (navi_colors-parity-harness.zig in the translation thread notes).
module goggles::tests::generator::navi_colors;
import goggles::generator::navi_colors;
import goggles::generator::patchset;
import goggles::settings::cosmetics;
import goggles::game::world;
import goggles::core::bytes;
import goggles::core::fs;
import goggles::core::hash;
import goggles::core::progress;
import std::io, std::core::bitorder, std::collections::list;

const String GAME_ROMFS = "D:/Emulation/ROMS/Switch 2/The Legend of Zelda Ocarina of Time_extracted/romfs";

<* A run of pairs as the game's file has it. *>
fn void append_color_run(List{char}* out, uint[4] color_bits) @local
{
	foreach (usz channel_index, channel_bits : color_bits)
	{
		char[8] pair;
		bitorder::write((uint)channel_index * 4, pair[0:4], UIntLE);
		bitorder::write(channel_bits, pair[4:4], UIntLE);
		foreach (byte : pair) out.push(byte);
	}
}

fn uint word_at(char[] data, usz position) @local => bitorder::read(data[position:4], UIntLE);

fn void the_usual_glows_runs_get_the_chosen_color_and_the_red_glows_stay() @test
{
	List{char} animation;
	animation.init(mem);
	defer animation.free();
	uint[4] white_bits = { 0x3f800000, 0x3f800000, 0x3f800000, 0x3f800000 };
	for (usz index = 0; index < 16; index++) animation.push(0xAB);
	append_color_run(&animation, navi_colors::game_color_bits(NAVI_GLOW)!!);
	append_color_run(&animation, white_bits);
	append_color_run(&animation, navi_colors::game_color_bits(NAVI_RED_GLOW)!!);
	append_color_run(&animation, navi_colors::game_color_bits(NAVI_GLOW)!!);
	char[] animation_bytes = animation.array_view();
	usz changed = navi_colors::recolor_color_runs(animation_bytes, NAVI_GLOW, { .red = 0, .green = 255, .blue = 0 });
	assert(changed == 2);
	// the first run now holds (0, 1, 0) with the game's alpha
	char[] first_run = animation_bytes[16..];
	assert(word_at(first_run, 4) == 0);
	assert(word_at(first_run, 12) == 0x3f800000);
	assert(word_at(first_run, 20) == 0);
	assert(word_at(first_run, 28) == 0x3f800000);
	// the red glow is left for its own option
	assert(navi_colors::holds_color_run(animation_bytes, 16 + 2 * navi_colors::COLOR_RUN_LENGTH,
		navi_colors::game_color_bits(NAVI_RED_GLOW)!!));
	// a second pass finds nothing left to change
	assert(navi_colors::recolor_color_runs(animation_bytes, NAVI_GLOW, { .red = 1, .green = 2, .blue = 3 }) == 0);
}

fn void navis_effects_are_sorted_into_the_usual_glow_and_the_enemy_glow() @test
{
	assert(navi_colors::glow_option_of_effect("Npc_Navi_Wait_00")!! == NAVI_GLOW);
	assert(navi_colors::glow_option_of_effect("Npc_Navi_SlowGlow_Demo_00")!! == NAVI_GLOW);
	assert(navi_colors::glow_option_of_effect("Npc_Navi_LockOn_Enemy_01")!! == NAVI_RED_GLOW);
	assert(@catch(navi_colors::glow_option_of_effect("Npc_Navi_WaterSplash_SSSS_00")) == navi_colors::NOT_A_GLOW_EFFECT);
}

// ------------------------------------------------------------------------------------------------- C3 only

fn void only_navis_options_have_game_color_runs() @test
{
	assert(@catch(navi_colors::game_color_bits(KOKIRI_TUNIC)) == navi_colors::NOT_A_NAVI_OPTION);
	char[64] animation_bytes;
	assert(navi_colors::recolor_color_runs(&animation_bytes, HEARTS, { .red = 1, .green = 2, .blue = 3 }) == 0);
	// a run cut off by the end of the bytes is not a run
	assert(!navi_colors::holds_color_run(animation_bytes[:31], 0, navi_colors::game_color_bits(NAVI_GLOW)!!));
}

fn void a_table_that_isnt_an_effect_link_table_is_invalid_data() @test
{
	Cosmetics chosen_cosmetics = cosmetics::GAME_DEFAULTS;
	chosen_cosmetics.choose_color(NAVI_GLOW, { .red = 1, .green = 2, .blue = 3 });
	char[256] not_a_table;
	assert(@catch(navi_colors::tint_navi_glow_effects(mem, &not_a_table, &chosen_cosmetics)) == bytes::INVALID_DATA);
}

// ------------------------------------------------------------------------------------------ with the game

<* navi_glow, navi_red_glow, kokiri_tunic: a hex code, or "-" for the game's own color (the harness's cases). *>
const String[3][*] COSMETICS_CASES @local = {
	{ "-", "-", "-" },
	{ "-", "-", "#FF0000" },
	{ "#00FF00", "-", "-" },
	{ "-", "#0000FF", "-" },
	{ "#000000", "#FFFFFF", "-" },
	{ "#FFFFFF", "#000000", "#123456" },
	{ "#123456", "#FEDCBA", "-" },
	{ "#BAAD99", "-", "-" },
	{ "#BAAD99", "#FF0707", "-" },
	{ "#BAAD98", "#FF0706", "-" },
	{ "#808080", "#7F7F7F", "-" },
	{ "#010203", "#FDFEFF", "-" },
	{ "#FF8800", "#00FFCC", "#00FF00" },
	{ "#4B0082", "-", "-" },
	{ "-", "#EE82EE", "-" },
	{ "#1E90FF", "#DC143C", "-" },
	{ "#ADFF2F", "#FF4500", "-" },
	{ "#03FC0A", "#FC030A", "-" },
	{ "#333333", "#CCCCCC", "-" },
	{ "#40E0D0", "#8B0000", "-" },
	{ "#F0E68C", "#2F4F4F", "-" },
	{ "#7B68EE", "#FFD700", "-" },
	{ "#0D0D0D", "#F2F2F2", "-" },
	{ "#FA8072", "#20B2AA", "-" },
};

fn void collect_line(void* context, String line) @local
{
	List{String}* lines = context;
	lines.push(string::format(mem, "LOG %s", line));
}

fn void patching_the_games_files_matches_zig() @test
{
	if (!fs::exists(GAME_ROMFS))
	{
		io::printn("navi_colors_test: extracted romfs not found, skipped");
		return;
	}
	Progress quiet = progress::silent();
	World* game_world = world::init(mem, GAME_ROMFS, &quiet)!!;
	defer game_world.free();
	List{String} lines;
	lines.init(mem);
	defer lines.free();
	defer foreach (line : lines) alloc::free(mem, line.ptr);

	ColorOptionKey[3] case_keys = { NAVI_GLOW, NAVI_RED_GLOW, KOKIRI_TUNIC };
	foreach (usz case_index, cosmetics_case : COSMETICS_CASES)
	{
		DynamicArenaAllocator keep_arena;
		keep_arena.init(mem, 1024 * 1024);
		defer keep_arena.free();
		ScratchArena scratch;
		scratch.init(mem);
		defer scratch.free();
		PatchSet patches;
		patches.init(&keep_arena, &scratch, game_world);
		defer patches.free();

		Cosmetics chosen_cosmetics = cosmetics::GAME_DEFAULTS;
		foreach (usz key_index, hex_code : cosmetics_case)
		{
			if (mem::equals(hex_code, "-")) continue;
			chosen_cosmetics.choose_color(case_keys[key_index], cosmetics::parse_hex_code(hex_code)!!);
		}
		List{String} case_lines;
		case_lines.init(mem);
		defer case_lines.free();
		Progress collecting = { .context = &case_lines, .write_fn = &collect_line };
		navi_colors::patch_navi_colors(&patches, &chosen_cosmetics, &collecting)!!;
		// the last case runs twice: the second pass reads the first one's files
		if (case_index == COSMETICS_CASES.len - 1)
		{
			patches.end_step();
			chosen_cosmetics.choose_color(NAVI_GLOW, { .red = 1, .green = 2, .blue = 3 });
			navi_colors::patch_navi_colors(&patches, &chosen_cosmetics, &collecting)!!;
		}
		lines.push(string::format(mem, "CASE %d", case_index));
		foreach (line : case_lines) lines.push(line);
		@pool()
		{
			foreach (rel : patches.sorted_paths(tmem))
			{
				Patched patched = patches.current.get(rel)!!;
				char[64] digest_hex = hash::hex_lower(hash::sha256_digest(patched.data));
				lines.push(string::format(mem, "P %s len=%d original=%d dict=%s sha=%s", rel, patched.data.len,
					patches.original_length.get(rel)!!, patched.dictionary.ptr == null ? "-null-" : patched.dictionary,
					(String)digest_hex[..]));
			}
		};
	}

	bool all_match = lines.len() == (sz)ZIG_NAVI_DUMP.len;
	foreach (sz index, expected : ZIG_NAVI_DUMP)
	{
		if (index >= lines.len()) break;
		if (!mem::equals(lines[index], expected))
		{
			io::printfn("line %d differs:\n  C3:  %s\n  Zig: %s", index, lines[index], expected);
			all_match = false;
		}
	}
	if (lines.len() != (sz)ZIG_NAVI_DUMP.len) io::printfn("C3 printed %d lines, Zig %d", lines.len(), ZIG_NAVI_DUMP.len);
	assert(all_match);
}

<* What the Zig harness (navi_colors-parity-harness.zig in the thread's notes) printed for the romfs. *>
const String[*] ZIG_NAVI_DUMP @local = {
	"CASE 0",
	"CASE 1",
	"CASE 2",
	"LOG Cosmetics: Navi's colors changed (46 glow effects, 1 body colors)",
	"P ELink2/elink2.Product.110.belnk.zs len=2421384 original=2418776 dict=zs.zsdic sha=60de24c62074fff4e0fdf5e23e2482032c322bdf78220eaa8dcf95ec58d608fa",
	"P Model/Npc_Navi.anim.bfres.zs len=3832 original=3832 dict=zs.zsdic sha=1ca9d6681a2ff3e019e3f514bdadc310bd6686d690f509bbc8897739b61b8c1a",
	"CASE 3",
	"LOG Cosmetics: Navi's colors changed (24 glow effects, 1 body colors)",
	"P ELink2/elink2.Product.110.belnk.zs len=2420184 original=2418776 dict=zs.zsdic sha=9968fb9051e3862aff2a09e463542ccd8529c627d5c3ae25df54405f23f1460f",
	"P Model/Npc_Navi.anim.bfres.zs len=3832 original=3832 dict=zs.zsdic sha=0f5981d87305f1fa3e004df26e4456a2e53193c7d0e0fd887c9bcdf5c8c4782c",
	"CASE 4",
	"LOG Cosmetics: Navi's colors changed (70 glow effects, 2 body colors)",
	"P ELink2/elink2.Product.110.belnk.zs len=2422792 original=2418776 dict=zs.zsdic sha=ac6cf764483ee931ddfb3a223bc64b1ea58cf60dfa49ba485fcaf13eeaa70e17",
	"P Model/Npc_Navi.anim.bfres.zs len=3832 original=3832 dict=zs.zsdic sha=88581a238db14f861e3b22fda9da6353d4ea77706b2b2c8334faf4bac10058ba",
	"CASE 5",
	"LOG Cosmetics: Navi's colors changed (70 glow effects, 2 body colors)",
	"P ELink2/elink2.Product.110.belnk.zs len=2422792 original=2418776 dict=zs.zsdic sha=ebcf0eda9afc85aaea8783129e39b1c4d2b546a0078bfb59607bdc168744ff39",
	"P Model/Npc_Navi.anim.bfres.zs len=3832 original=3832 dict=zs.zsdic sha=94b18d6dd83b34d588fe2dda9b16c058d0a6ba256b9b8a06ebbd3fab7ae5acd0",
	"CASE 6",
	"LOG Cosmetics: Navi's colors changed (70 glow effects, 2 body colors)",
	"P ELink2/elink2.Product.110.belnk.zs len=2422792 original=2418776 dict=zs.zsdic sha=5af70b29a16868ba3aa460de5288ff0d46e8961420f4ba8d3750b93f47ac82e9",
	"P Model/Npc_Navi.anim.bfres.zs len=3832 original=3832 dict=zs.zsdic sha=da59ded065a3fa059bb5dd5ae9abfcf1ea9d0e621a317b1da7b150f595488e98",
	"CASE 7",
	"CASE 8",
	"CASE 9",
	"LOG Cosmetics: Navi's colors changed (70 glow effects, 2 body colors)",
	"P ELink2/elink2.Product.110.belnk.zs len=2422792 original=2418776 dict=zs.zsdic sha=4f60b717c2aecf9a2c4e34310b2c686146fb195a555cf59a323401c9cdfb478b",
	"P Model/Npc_Navi.anim.bfres.zs len=3832 original=3832 dict=zs.zsdic sha=16d12bcf7ba5417519c1ad931ce575e11ecc2e1b4f189d674fa03aa7efa6357e",
	"CASE 10",
	"LOG Cosmetics: Navi's colors changed (70 glow effects, 2 body colors)",
	"P ELink2/elink2.Product.110.belnk.zs len=2422792 original=2418776 dict=zs.zsdic sha=9b2724ad15d18075d9a5e8343ea45c7083112b6b7b1ce650104ba3972f6b58de",
	"P Model/Npc_Navi.anim.bfres.zs len=3832 original=3832 dict=zs.zsdic sha=fb311b0007cbd9a5b7edf8951b9ea0d75178d85cd3676dcb658ce0ae57d04e0e",
	"CASE 11",
	"LOG Cosmetics: Navi's colors changed (70 glow effects, 2 body colors)",
	"P ELink2/elink2.Product.110.belnk.zs len=2422792 original=2418776 dict=zs.zsdic sha=b004aa357b21401819cefd0999fe3b9479f642d0827f12bb57fa92212ac49430",
	"P Model/Npc_Navi.anim.bfres.zs len=3832 original=3832 dict=zs.zsdic sha=60f193a4e5beef52247cce4089e40ac9c610d5cf6dc309962190f0ab5abfb06c",
	"CASE 12",
	"LOG Cosmetics: Navi's colors changed (70 glow effects, 2 body colors)",
	"P ELink2/elink2.Product.110.belnk.zs len=2422792 original=2418776 dict=zs.zsdic sha=20dbd8053357ed5adec5d06d2df93feb8962de268ec140b5247e271e19565df5",
	"P Model/Npc_Navi.anim.bfres.zs len=3832 original=3832 dict=zs.zsdic sha=0c23bc1cdbf8eca03ca2ebb30c0e9f1c69ac9fb4d0814d302d7e5fab7b0de470",
	"CASE 13",
	"LOG Cosmetics: Navi's colors changed (46 glow effects, 1 body colors)",
	"P ELink2/elink2.Product.110.belnk.zs len=2421384 original=2418776 dict=zs.zsdic sha=d2cdc9d3447351e54d78e797d7a53f93642414d7051dc0d9d825a49fb5896b6f",
	"P Model/Npc_Navi.anim.bfres.zs len=3832 original=3832 dict=zs.zsdic sha=3c9f2021cb0ee46793b89de9fc382b259ed45ae67b4caeb119013726a957f3ac",
	"CASE 14",
	"LOG Cosmetics: Navi's colors changed (24 glow effects, 1 body colors)",
	"P ELink2/elink2.Product.110.belnk.zs len=2420184 original=2418776 dict=zs.zsdic sha=5859a869240f490e34509866e615e3207c19c00032faf0b7013ff43abe96e566",
	"P Model/Npc_Navi.anim.bfres.zs len=3832 original=3832 dict=zs.zsdic sha=38b6d61c6196378ea7042ebbcda98d773ad31b3d7f720f643d4e64141df9bc9d",
	"CASE 15",
	"LOG Cosmetics: Navi's colors changed (70 glow effects, 2 body colors)",
	"P ELink2/elink2.Product.110.belnk.zs len=2422792 original=2418776 dict=zs.zsdic sha=0f1f90730e07464296a7a1207f9e37d45d6f22d7996eb0ac4705bb9477b05054",
	"P Model/Npc_Navi.anim.bfres.zs len=3832 original=3832 dict=zs.zsdic sha=a96feecf71424292ee8d1322f8ae11b4c0c0b6f0ece55154fe0147fca38785d9",
	"CASE 16",
	"LOG Cosmetics: Navi's colors changed (70 glow effects, 2 body colors)",
	"P ELink2/elink2.Product.110.belnk.zs len=2422792 original=2418776 dict=zs.zsdic sha=8630ef8b8c42f2e0214d74c3193e29930b55da85070a8661ce3aa95af68e6e79",
	"P Model/Npc_Navi.anim.bfres.zs len=3832 original=3832 dict=zs.zsdic sha=a65bddf5f034970a3ae38e66f523e09a70abe500b23f4b9687a113bdd80aa7d6",
	"CASE 17",
	"LOG Cosmetics: Navi's colors changed (70 glow effects, 2 body colors)",
	"P ELink2/elink2.Product.110.belnk.zs len=2422792 original=2418776 dict=zs.zsdic sha=c8e0094f15471d70fa675cdbb020f97c25a0fd52505b0cf7259d215456c0270e",
	"P Model/Npc_Navi.anim.bfres.zs len=3832 original=3832 dict=zs.zsdic sha=f9d1bfa1f36d107eb2dfe20c8eb651effb88214ef1b1a05ece67fedfc4838c41",
	"CASE 18",
	"LOG Cosmetics: Navi's colors changed (70 glow effects, 2 body colors)",
	"P ELink2/elink2.Product.110.belnk.zs len=2422792 original=2418776 dict=zs.zsdic sha=54fafc33fbb4bdc86d6d2571340df4d2f290a272cc897fa8ec4152b6a02bd70a",
	"P Model/Npc_Navi.anim.bfres.zs len=3832 original=3832 dict=zs.zsdic sha=697bf20a7168c057e21e6b943c6a60448d0494f4b38f8d9d738677569b62cb99",
	"CASE 19",
	"LOG Cosmetics: Navi's colors changed (70 glow effects, 2 body colors)",
	"P ELink2/elink2.Product.110.belnk.zs len=2422792 original=2418776 dict=zs.zsdic sha=2c7f1412bc2511a50d2057a1677f641fb5e600f3bcee9928bc670e7a1eae5aa0",
	"P Model/Npc_Navi.anim.bfres.zs len=3832 original=3832 dict=zs.zsdic sha=8f3731b9466519711e0cde6c90e2f4eb34f3beb60a82a56f5d67d35506a54de4",
	"CASE 20",
	"LOG Cosmetics: Navi's colors changed (70 glow effects, 2 body colors)",
	"P ELink2/elink2.Product.110.belnk.zs len=2422792 original=2418776 dict=zs.zsdic sha=dfdd56bbaf33fd87601b066c298135c4ba8e6e82eac39a0131d667f7fa973cea",
	"P Model/Npc_Navi.anim.bfres.zs len=3832 original=3832 dict=zs.zsdic sha=364bfd465f1a860f08a11fce888690fae80aee2e87edb1d067127f802da10b1c",
	"CASE 21",
	"LOG Cosmetics: Navi's colors changed (70 glow effects, 2 body colors)",
	"P ELink2/elink2.Product.110.belnk.zs len=2422792 original=2418776 dict=zs.zsdic sha=9c7cc7e2f93400af09167a9edf51373ff9859451cc05b6003e9c6dfb5b8fdcce",
	"P Model/Npc_Navi.anim.bfres.zs len=3832 original=3832 dict=zs.zsdic sha=c2dd148bc281fc1833925de1fb87fc3eb15491e4c88ecc5aaaafbb5dc78a32c4",
	"CASE 22",
	"LOG Cosmetics: Navi's colors changed (70 glow effects, 2 body colors)",
	"P ELink2/elink2.Product.110.belnk.zs len=2422792 original=2418776 dict=zs.zsdic sha=77c7256a3ba1cc8a56d66e0fcdb145eaa1d75fb583b0b75639ecc10e8d74df6d",
	"P Model/Npc_Navi.anim.bfres.zs len=3832 original=3832 dict=zs.zsdic sha=4974831e020b9098e3232ce62d728b9ccdd3090042d781f720d3883691d7bf67",
	"CASE 23",
	"LOG Cosmetics: Navi's colors changed (70 glow effects, 2 body colors)",
	"LOG warning: Navi's colors: Glow found 0 times in Model/Npc_Navi.anim.bfres.zs (expected 2)",
	"LOG warning: Navi's colors: Enemy Glow found 0 times in Model/Npc_Navi.anim.bfres.zs (expected 2)",
	"LOG Cosmetics: Navi's colors changed (70 glow effects, 0 body colors)",
	"P ELink2/elink2.Product.110.belnk.zs len=2426808 original=2418776 dict=zs.zsdic sha=ad2a798a0ca7cff55aba51979ca286eb7158bce13298959de27af3e8950634f0",
	"P Model/Npc_Navi.anim.bfres.zs len=3832 original=3832 dict=zs.zsdic sha=423b477be4dccbe1027d8fe074e87aa76edaad77d54a0be0c8d8f31f0c792854",
};
