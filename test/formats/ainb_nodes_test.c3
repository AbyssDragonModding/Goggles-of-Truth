// Tests for adding nodes to AINB files (src/formats/ainb_nodes.c3, new in 0.9.0: no Zig counterpart).
//
// The sweep adds two test nodes to every AINB file in the romfs' AI/, Logic/ and Sequence/ that the writer accepts,
// and checks that every old node still reads exactly as before (its plugs, inputs, outputs, properties and query
// list), that the sections after the query list kept their bytes, and that the new nodes read back as written. Its
// reading side is the module's own readers, which follow the layout the 0.9.0 research checked on all 5036 game files.
//
// Tests that read the game's romfs (GAME_ROMFS) return early when it is missing, so the suite runs on any computer.
module goggles::tests::formats::ainb_nodes;
import goggles::formats::ainb;
import goggles::core::bytes;
import goggles::core::fs;
import std::io;

const String GAME_ROMFS = "D:/Emulation/ROMS/Switch 2/The Legend of Zelda Ocarina of Time_extracted/romfs/";

<* One line per node: everything the readers see of it (pool offsets kept as they are: the pool only grows). *>
fn void describe_node(DString* out, char[] data, usz index) @local
{
	out.appendf("#%d type %d '%s'", index, ainb::node_type(data, index)!!, ainb::node_type_name(data, index)!!);
	for (char kind = 0; kind < 10; kind++)
	{
		foreach (plug : ainb::node_plugs(tmem, data, index, kind)!!) out.appendf(" P%d>%d'%s'", kind, plug.target_node, plug.name);
	}
	foreach (type : (ainb::ParamType[]){ INT, BOOL, FLOAT, STRING, VEC3, USER_DEFINED })
	{
		foreach (input : ainb::node_params(tmem, data, index, type, false)!!)
		{
			out.appendf(" I%d %s %x %x %x", type.ordinal, input.name, input.link, input.flags, input.value);
		}
		foreach (output : ainb::node_params(tmem, data, index, type, true)!!)
		{
			out.appendf(" O%d %s %x", type.ordinal, output.name, output.flags);
		}
		if (type == VEC3 || type == USER_DEFINED) continue;
		foreach (property : ainb::node_properties(tmem, data, index, type)!!)
		{
			out.appendf(" R%d %s %x %x", type.ordinal, property.name, property.flags, property.value);
		}
	}
	foreach (place : ainb::node_query_places(tmem, data, index)!!) out.appendf(" Q%d", place);
	out.append("\n");
}

<*
 The two test nodes, numbered from `first` on: a query with constants and an output, and an element reading it.
 Their lists are copied into `allocator`: literal lists here would live only until this function returns.
*>
fn ainb::NewNode[2] test_nodes(Allocator allocator, ushort first) @local
{
	return {
		{
			.node_type = ainb::NODE_TYPE_USER_DEFINED,
			.type_name = "GogglesOfTruthTestQuery",
			.flags = ainb::NODE_FLAG_QUERY,
			.properties = alloc::clone_slice(allocator, (ainb::NewProperty[]){ { .type = BOOL, .name = "TestProperty", .value = 1 } }),
			.inputs = alloc::clone_slice(allocator, (ainb::NewInput[]){
				{ .type = INT, .name = "TestInt", .flags = ainb::CONSTANT_INPUT_CHANGED, .value = 7 },
				{ .type = STRING, .name = "TestText", .flags = ainb::CONSTANT_INPUT_CHANGED, .text = "GogglesOfTruth_Test" },
			}),
			.outputs = alloc::clone_slice(allocator, (ainb::NewOutput[]){ { .type = BOOL, .name = "TestOut", .read = true } }),
		},
		{
			.node_type = ainb::NODE_TYPE_SIMULTANEOUS,
			.properties = alloc::clone_slice(allocator, (ainb::NewProperty[]){ { .type = INT, .name = "EndPolicy" }, { .type = INT, .name = "ResultPolicy" } }),
			.inputs = alloc::clone_slice(allocator, (ainb::NewInput[]){ { .type = BOOL, .name = "TestIn", .linked = true, .source_node = first } }),
			.plugs = alloc::clone_slice(allocator, (ainb::NewPlug[]){
				{ .kind = ainb::PLUG_KIND_GENERIC, .target_node = first, .name = "TestIn" },
				{ .kind = ainb::PLUG_KIND_CHILD, .target_node = 0, .name = "" },
			}),
			.queries = alloc::clone_slice(allocator, (ushort[]){ first }),
		},
	};
}

<* The bytes from the section at header field `start_field` to the string pool. *>
fn char[] tail_sections(char[] data, sz start_field) @local
{
	sz start = bytes::u32_at(data, start_field)!!;
	sz pool = bytes::u32_at(data, 0x24)!!;
	return data[start..pool - 1];
}

<*
 Adds the test nodes to `data` and checks the result (module comment). False when the writer refuses the file
 (asserted: only when can_append_nodes says so).
*>
fn bool grows_cleanly(String relative_path, char[] data) @local => @pool()
{
	if (!ainb::can_append_nodes(data))
	{
		assert(@catch(ainb::append_nodes(tmem, data, {})) == bytes::INVALID_DATA, "%s", relative_path);
		return false;
	}
	uint old_count = ainb::node_count(data)!!;
	uint old_queries = bytes::u32_at(data, 0x14)!!;
	DString before = dstring::temp();
	for (usz node = 0; node < old_count; node++) describe_node(&before, data, node);

	ainb::NewNode[2] nodes = test_nodes(tmem, (ushort)old_count);
	char[] grown = ainb::append_nodes(tmem, data, &nodes)!!;
	assert(ainb::node_count(grown)!! == old_count + 2, "%s", relative_path);
	assert(bytes::u32_at(grown, 0x14)!! == old_queries + 1, "%s", relative_path);
	DString after = dstring::temp();
	for (usz node = 0; node < old_count; node++) describe_node(&after, grown, node);
	assert(before.str_view() == after.str_view(), "%s: an old node changed", relative_path);
	// the sections after the query list (modules on) are only moved
	assert(mem::equals(tail_sections(data, 0x5C), tail_sections(grown, 0x5C)), "%s: the sections after the queries changed", relative_path);
	// and the pool only grew
	sz old_pool = bytes::u32_at(data, 0x24)!!;
	sz new_pool = bytes::u32_at(grown, 0x24)!!;
	assert(mem::equals(grown[new_pool:data.len - old_pool], data[old_pool..]), "%s: the pool changed", relative_path);

	DString added = dstring::temp();
	describe_node(&added, grown, old_count);
	describe_node(&added, grown, (usz)old_count + 1);
	foreach (input : ainb::node_params(tmem, grown, old_count, STRING, false)!!)
	{
		assert(ainb::pool_string(grown, input.value)!! == "GogglesOfTruth_Test", "%s", relative_path);
	}
	String[*] fragments = {
		string::tformat("#%d type 0 'GogglesOfTruthTestQuery' I0 TestInt ffff 800000 7 O1 TestOut 80000000 R1 TestProperty 0 1 I3 TestText ffff 800000 ", old_count),
		string::tformat("#%d type 3 '' P0>%d'TestIn' P2>0'' R0 EndPolicy 0 0 R0 ResultPolicy 0 0 I1 TestIn %x 0 0 Q%d\n", old_count + 1, old_count, old_count, old_queries),
	};
	foreach (fragment : fragments) assert(added.str_view().contains(fragment), "%s: %s", relative_path, added.str_view());
	return true;
}

fn void every_growable_game_ainb_keeps_its_nodes_when_nodes_are_added() @test
{
	if (!fs::is_dir(GAME_ROMFS)) return;
	usz grown_files = 0;
	usz refused_files = 0;
	foreach (folder : (String[]){ "AI", "Logic", "Sequence" })
	{
		@pool()
		{
			String folder_path = GAME_ROMFS.tconcat(folder);
			String[] names = fs::list_dir_sorted(mem, folder_path)!!;
			defer fs::free_names(mem, names);
			foreach (name : names)
			{
				if (!name.ends_with(".ainb")) continue;
				String relative_path = string::tformat("%s/%s", folder, name);
				String path = GAME_ROMFS.tconcat(relative_path);
				if (!fs::is_file(path)) continue;
				char[] data = fs::read_all(mem, path)!!;
				defer alloc::free(mem, data.ptr);
				if (grows_cleanly(relative_path, data)) { grown_files++; } else { refused_files++; }
			}
		};
	}
	io::printfn("ainb_nodes sweep: %d files grown, %d refused", grown_files, refused_files);
	assert(grown_files + refused_files == 1942, "%d files", grown_files + refused_files);
	// the writer refuses files with attachments, expressions and the other sections it doesn't move (module comment);
	// since 0.9.2 it grows files with multi links too (988 before)
	assert(grown_files == 1891 && refused_files == 51, "%d files grown, %d refused", grown_files, refused_files);
}

<* The writer and the plug and root setters refuse what doesn't exist (the writer is meant for an arena: tmem here). *>
fn void a_node_naming_a_missing_node_is_refused() @test => @pool()
{
	char[] data = fs::read_all(tmem, GAME_ROMFS.tconcat("Sequence/ShortCutPauseOff.module.ainb")) ?? (char[]){};
	if (!data.ptr) return;
	ainb::NewNode[1] bad = { { .node_type = ainb::NODE_TYPE_SIMULTANEOUS, .plugs = alloc::clone_slice(tmem, (ainb::NewPlug[]){ { .kind = ainb::PLUG_KIND_CHILD, .target_node = 500 } }) } };
	assert(@catch(ainb::append_nodes(tmem, data, &bad)) == bytes::INVALID_DATA);
	// nothing added: the same bytes
	char[] same = ainb::append_nodes(tmem, data, {})!!;
	assert(mem::equals(same, data));
	// the command root can only point at a node that exists
	uint nodes = ainb::node_count(same)!!;
	assert(@catch(ainb::set_command_root_node(same, "Root", (ushort)nodes)) == bytes::INVALID_DATA);
	// a plug target the same
	assert(@catch(ainb::set_plug_target(same, 0, ainb::PLUG_KIND_CHILD, "", nodes)) == bytes::INVALID_DATA);
}
