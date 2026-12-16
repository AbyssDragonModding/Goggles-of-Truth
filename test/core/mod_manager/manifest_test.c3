// Tests for goggles::core::mod_manager::manifest (src/core/mod_manager/manifest.c3): the Zig reference's test
// (src/core/mod_manager/manifest.zig, release 0.8.9), plus parity with the Zig code on 249 manifest.json /
// system_manifest.json texts (manifest_zig_values.c3): which are accepted, the JSON written back from what was read
// (byte for byte), and the parts of a mod record the text doesn't show.
module goggles::tests::core::mod_manager::manifest;
import goggles::core::mod_manager::manifest;
import goggles::tests::core::mod_manager::manifest_zig_values;
import goggles::core::mod_manager::diff_engine;
import std::core::mem::alloc;
import std::collections::list;
import std::io;

fn char[32] filled_digest(char byte) @local
{
	char[32] digest;
	digest[..] = byte;
	return digest;
}

fn void the_system_manifest_keeps_mods_choices_and_the_deploy_record() @test
{
	SystemManifest system;
	system.init(mem);
	defer system.free();
	system.mod_states.push({ .mod_id = dstring::new(mem, "linkle-1a2b"), .enabled = true, .priority = 2 });
	system.record_conflict_resolution(mem, "Model/Link.bfres.zs", "linkle-1a2b", "hd-3c4d");
	system.record_conflict_resolution(mem, "Model/Link.bfres.zs", "hd-3c4d", "linkle-1a2b");
	assert(system.conflict_resolutions.len() == 1);
	system.deployment.mods_folder.append("C:\\mods");
	system.deployment.files.push({ .path_in_mods_folder = dstring::new(mem, "GogglesModManager_x/romfs/a.zs"), .content_digest = filled_digest(7) });

	String json_text = system.to_json(mem);
	defer json_text.free(mem);
	SystemManifest read_back = manifest::parse_system_manifest(mem, json_text)!!;
	defer read_back.free();
	assert(read_back.mod_states.len() == 1);
	assert(read_back.mod_states[0].enabled);
	assert(read_back.chosen_winner("Model/Link.bfres.zs", "linkle-1a2b", "hd-3c4d")!! == "hd-3c4d");
	assert(read_back.deployment.mods_folder.str_view() == "C:\\mods");
	assert(read_back.deployment.files[0].content_digest[5] == 7);

	read_back.forget_resolutions_of("hd-3c4d");
	assert(read_back.conflict_resolutions.len() == 0);
}

<* What the Zig harness wrote after each accepted mod manifest: per diff "kind:is_evaluated:range count;", then
   "state:priority:is_seed:is_code_mod:is_switched_on:shown name". *>
fn String record_summary(ModManifest* mod) @local
{
	DString summary;
	summary.tinit();
	foreach (&diff : mod.diffs)
	{
		summary.appendf("%s:%s:%d;", MutationKind::names[diff.kind.ordinal].to_lower_tcopy(), diff.is_evaluated, diff.mutated_ranges.len());
	}
	summary.appendf("%s:%d:%s:%s:%s:%s", ModState::names[mod.state.ordinal].to_lower_tcopy(), mod.priority, mod.is_seed(), mod.is_code_mod(),
		mod.is_switched_on(), mod.shown_name());
	return summary.str_view();
}

fn void every_manifest_text_reads_and_writes_back_as_in_zig() @test
{
	sz failures = 0;
	foreach (index, parity_case : manifest_zig_values::MANIFEST_PARITY_CASES)
	{
		@pool()
		{
			bool accepted = false;
			String written_back = "";
			String summary = "";
			if (parity_case.is_system_manifest)
			{
				if (try system = manifest::parse_system_manifest(mem, parity_case.input))
				{
					accepted = true;
					written_back = system.to_json(tmem);
					system.free();
				}
			}
			else
			{
				if (try mod = manifest::parse_mod_manifest(mem, parity_case.input))
				{
					accepted = true;
					written_back = manifest::mod_manifest_json(tmem, &mod);
					summary = record_summary(&mod);
					mod.free();
				}
			}
			// the text Zig wrote reads in C3 and is written again unchanged
			String rewritten = parity_case.written_back;
			if (parity_case.accepted && parity_case.is_system_manifest)
			{
				SystemManifest system = manifest::parse_system_manifest(mem, parity_case.written_back)!!;
				rewritten = system.to_json(tmem);
				system.free();
			}
			else if (parity_case.accepted)
			{
				ModManifest mod = manifest::parse_mod_manifest(mem, parity_case.written_back)!!;
				rewritten = manifest::mod_manifest_json(tmem, &mod);
				mod.free();
			}
			if (accepted != parity_case.accepted || written_back != parity_case.written_back || summary != parity_case.diff_kinds
				|| rewritten != parity_case.written_back)
			{
				failures++;
				io::eprintfn("case %d differs: accepted %s (Zig %s)\n  C3:  %s\n  Zig: %s\n  C3:  %s\n  Zig: %s", index, accepted,
					parity_case.accepted, written_back, parity_case.written_back, summary, parity_case.diff_kinds);
			}
		};
	}
	assert(failures == 0, "%d of %d cases differ from Zig", failures, manifest_zig_values::MANIFEST_PARITY_CASES.len);
}

fn void a_new_mod_record_has_the_zig_defaults_and_answers_its_questions() @test
{
	ModManifest mod;
	mod.init(mem, "linkle-1a2b", "Linkle");
	defer mod.free();
	assert(mod.id_text() == "linkle-1a2b" && mod.version.str_view() == "1.0.0" && mod.kind == ARCHIVE);
	assert(mod.state == DISABLED && mod.priority == 0 && mod.diffs.len() == 0);
	assert(mod.shown_name() == "Linkle" && !mod.is_switched_on() && !mod.is_seed() && !mod.is_code_mod());
	mod.custom_name.append("My Linkle");
	mod.state = HAS_UNRESOLVED_CONFLICT;
	assert(mod.shown_name() == "My Linkle" && mod.is_switched_on());

	List{OffsetRange} ranges;
	ranges.init(mem, 0);
	ranges.push({ .start = 4, .length = 2 });
	mod.diffs.push({ .relative_path = dstring::new(mem, "Model/Link.bfres.zs"), .content_digest = filled_digest(3), .kind = BYTE_RANGES, .mutated_ranges = ranges, .is_evaluated = true });
	ModDiff* found = mod.find_diff("Model/Link.bfres.zs");
	assert(found != null && found.mutated_ranges.len() == 1);
	assert(mod.find_diff("Model/Link.bfres") == null);

	// written and read back: the evaluated diff becomes an unevaluated WHOLE_FILE record with the same digest
	String json_text = manifest::mod_manifest_json(mem, &mod);
	defer json_text.free(mem);
	ModManifest read_back = manifest::parse_mod_manifest(mem, json_text)!!;
	defer read_back.free();
	assert(read_back.custom_name.str_view() == "My Linkle" && read_back.state == DISABLED);
	assert(read_back.diffs[0].kind == WHOLE_FILE && !read_back.diffs[0].is_evaluated);
	assert(read_back.diffs[0].content_digest == filled_digest(3));
}

fn void conflict_choices_are_found_in_either_order_and_forgotten_in_order() @test
{
	SystemManifest system;
	system.init(mem);
	defer system.free();
	system.record_conflict_resolution(mem, "a.zs", "mod-a", "mod-b");
	system.record_conflict_resolution(mem, "b.zs", "mod-c", "mod-d");
	system.record_conflict_resolution(mem, "c.zs", "mod-b", "mod-e");
	system.record_conflict_resolution(mem, "d.zs", "mod-f", "mod-a");
	assert(system.chosen_winner("a.zs", "mod-b", "mod-a")!! == "mod-a");
	assert(@catch(system.chosen_winner("a.zs", "mod-a", "mod-c")) == manifest::NO_CHOICE);
	assert(@catch(system.chosen_winner("b.zs", "mod-a", "mod-b")) == manifest::NO_CHOICE);
	assert(system.find_mod_state("mod-a") == null);

	system.forget_resolutions_of("mod-a");
	assert(system.conflict_resolutions.len() == 2);
	assert(system.conflict_resolutions[0].relative_path.str_view() == "b.zs");
	assert(system.conflict_resolutions[1].relative_path.str_view() == "c.zs");
}

fn void a_seed_overlay_keeps_its_written_digest() @test
{
	SystemManifest system;
	system.init(mem);
	defer system.free();
	system.deployment.files.push({ .path_in_mods_folder = dstring::new(mem, "seed:s/romfs/a.zs"), .content_digest = filled_digest(1), .written_digest = filled_digest(0xAB) });
	system.deployment.files.push({ .path_in_mods_folder = dstring::new(mem, "Mod/romfs/b.zs"), .content_digest = filled_digest(2) });
	String json_text = system.to_json(mem);
	defer json_text.free(mem);
	SystemManifest read_back = manifest::parse_system_manifest(mem, json_text)!!;
	defer read_back.free();
	assert(read_back.deployment.files[0].written_digest == filled_digest(0xAB));
	assert(read_back.deployment.files[1].written_digest == filled_digest(0));
}
