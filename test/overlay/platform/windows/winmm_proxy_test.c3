// Tests for goggles::overlay::platform::windows::winmm_proxy (src/overlay/platform/windows/winmm_proxy.c3). Zig's
// winmm_proxy.zig has no tests. The DLL itself (DllMain, the exported data and the 180 jump stubs) is only in
// `c3c build winmm` and is never loaded here; these check its sources (the stubs and winmm_proxy.def against the
// forwarded names) and run the Windows-side helpers DllMain uses, on environment variables and a folder of their own.
module goggles::tests::overlay::platform::windows::winmm_proxy @feat(WIN32);
import goggles::overlay::platform::windows::winmm_proxy, goggles::core::fs;
import std::io, std::time;

const String PROXY_SOURCE @local = $embed("../../../../src/overlay/platform/windows/winmm_proxy.c3");
const String PROXY_EXPORTS @local = $embed("../../../../src/overlay/platform/windows/winmm_proxy.def");

extern fn uint get_environment_variable_w(WString name, Char16* buffer, uint size)
	@cname("GetEnvironmentVariableW") @local;
extern fn CInt set_environment_variable_w(WString name, WString value) @cname("SetEnvironmentVariableW") @local;

<* The variable's value as UTF-8 in scratch memory, or null when it isn't set. *>
fn String? environment_value(WString name) @local
{
	Char16[4096] buffer;
	uint length = get_environment_variable_w(name, &buffer, 4096);
	if (length == 0) return NOT_FOUND~;
	return string::from_utf16(tmem, buffer[:length]);
}

fn void set_environment_value(WString name, String value) @local
{
	set_environment_variable_w(name, value.to_temp_wstring()!!);
}

fn void remove_environment_value(WString name) @local
{
	set_environment_variable_w(name, null);
}

<* A variable's value as it was before a test changed it (parameters can't be optional). *>
struct SavedEnvironmentValue @local
{
	bool was_set;
	String value;
}

fn SavedEnvironmentValue save_environment_value(WString name) @local
{
	String? value = environment_value(name);
	if (catch value) return { false, "" };
	return { true, value };
}

fn void restore_environment_value(WString name, SavedEnvironmentValue saved) @local
{
	if (saved.was_set)
	{
		set_environment_value(name, saved.value);
	}
	else
	{
		remove_environment_value(name);
	}
}

fn void forwarded_names_are_windows_winmm_names() @test
{
	assert(winmm_proxy::FORWARDED_FUNCTION_NAMES.len == 180);
	assert(winmm_proxy::FORWARDED_FUNCTION_NAMES[0].str_view() == "CloseDriver");
	assert(winmm_proxy::FORWARDED_FUNCTION_NAMES[179].str_view() == "waveOutWrite");
	foreach (index, name : winmm_proxy::FORWARDED_FUNCTION_NAMES)
	{
		for (sz other = 0; other < index; other++)
		{
			assert(winmm_proxy::FORWARDED_FUNCTION_NAMES[other].str_view() != name.str_view(), "%s twice", name);
		}
	}
}

<* Stub `index` is exported by name `index`'s name and jumps through slot `index` of the address table. *>
fn void every_jump_stub_matches_its_name() @test => @pool()
{
	foreach (index, name : winmm_proxy::FORWARDED_FUNCTION_NAMES)
	{
		String stub = string::tformat(
			"fn void forward_%s() @naked @export(\"%s\") { asm(\"jmpq *goggles_winmm_forwarded_function_addresses+%d(%%rip)\"); }\n",
			name, name, index * 8);
		assert(PROXY_SOURCE.contains(stub), "no stub for %s at slot %d", name, index);
	}
	// and no stub besides those
	usz stubs = 0;
	String rest = PROXY_SOURCE;
	while (try at = rest.index_of("@naked"))
	{
		stubs++;
		rest = rest[at + 1..];
	}
	assert(stubs == winmm_proxy::FORWARDED_FUNCTION_NAMES.len, "%d stubs", stubs);
}

<*
 winmm_proxy.def: the forwarded names in their order, and the two data exports, at the ordinals of the Zig-built
 winmm.dll (its start-up and TLS exports at 3 and 13-18 left out).
*>
fn void export_file_matches_zig_ordinals() @test => @pool()
{
	usz next_name = 0;
	int previous_ordinal = 0;
	bool marker_seen, addresses_seen;
	foreach (line_with_return : PROXY_EXPORTS.tsplit("\n"))
	{
		String line = line_with_return.trim();
		if (line.len == 0 || line == "LIBRARY winmm" || line == "EXPORTS") continue;
		String[] parts = line.tsplit(" ");
		String name = parts[0];
		int ordinal = parts[1][1..].to_int()!!;
		assert(ordinal > previous_ordinal, "%s: ordinal %d after %d", name, ordinal, previous_ordinal);
		assert(ordinal != 3 && (ordinal < 13 || ordinal > 18), "%s at a Zig start-up ordinal", name);
		previous_ordinal = ordinal;
		if (name == "goggles_overlay_loader_marker" || name == "goggles_winmm_forwarded_function_addresses")
		{
			assert(parts.len == 3 && parts[2] == "DATA", "%s is data", name);
			assert(ordinal == (name == "goggles_overlay_loader_marker" ? 25 : 26), "%s at %d", name, ordinal);
			marker_seen |= name == "goggles_overlay_loader_marker";
			addresses_seen |= name == "goggles_winmm_forwarded_function_addresses";
			continue;
		}
		assert(parts.len == 2, "%s", line);
		assert(name == winmm_proxy::FORWARDED_FUNCTION_NAMES[next_name].str_view(), "%s, expected %s", name,
			winmm_proxy::FORWARDED_FUNCTION_NAMES[next_name]);
		next_name++;
	}
	assert(next_name == 180 && marker_seen && addresses_seen && previous_ordinal == 189);
}

fn void list_entries_split_like_zig() @test
{
	Char16[] layer = winmm_proxy::LAYER_NAME;
	assert(winmm_proxy::list_holds_entry(@char16("VK_LAYER_GOGGLES_overlay"), layer));
	assert(winmm_proxy::list_holds_entry(@char16("A;VK_LAYER_GOGGLES_overlay;B"), layer));
	assert(winmm_proxy::list_holds_entry(@char16(";VK_LAYER_GOGGLES_overlay"), layer));
	assert(!winmm_proxy::list_holds_entry(@char16("vk_layer_goggles_overlay"), layer));
	assert(!winmm_proxy::list_holds_entry(@char16("VK_LAYER_GOGGLES_overlay2;A"), layer));
	assert(!winmm_proxy::list_holds_entry(@char16(" VK_LAYER_GOGGLES_overlay"), layer));
	// std.mem.splitScalar gives empty entries too
	assert(winmm_proxy::list_holds_entry(@char16("A;;B"), @char16("")));
	assert(winmm_proxy::list_holds_entry(@char16("A;"), @char16("")));
	assert(winmm_proxy::list_holds_entry(@char16(""), @char16("")));
	assert(!winmm_proxy::list_holds_entry(@char16("A;B"), @char16("")));
}

fn void append_keeps_room_for_the_closing_zero() @test
{
	Utf16Buffer buffer;
	usz length = 0;
	assert(winmm_proxy::append_utf16(&buffer, &length, @char16("ab")));
	assert(length == 2 && buffer[0] == 'a' && buffer[1] == 'b');
	Char16[winmm_proxy::MAX_PATH_UNITS] long_text;
	// fills up to MAX_PATH_UNITS - 1 units, never the last one
	assert(winmm_proxy::append_utf16(&buffer, &length, long_text[:winmm_proxy::MAX_PATH_UNITS - 3]));
	assert(length == winmm_proxy::MAX_PATH_UNITS - 1);
	assert(!winmm_proxy::append_utf16(&buffer, &length, @char16("c")));
	assert(length == winmm_proxy::MAX_PATH_UNITS - 1);
	assert(winmm_proxy::append_utf16(&buffer, &length, @char16("")));
}

fn void environment_lists_get_entries_added() @test => @pool()
{
	WString name = @wstring("GOGGLES_WINMM_PROXY_TEST_LIST");
	remove_environment_value(name);
	defer remove_environment_value(name);
	assert(!winmm_proxy::environment_list_holds(name, @char16("one")));
	winmm_proxy::add_to_environment_list(name, @char16("one"));
	assert(environment_value(name)!! == "one");
	winmm_proxy::add_to_environment_list(name, @char16("two"));
	assert(environment_value(name)!! == "one;two");
	assert(winmm_proxy::environment_list_holds(name, @char16("two")));
	assert(!winmm_proxy::environment_list_holds(name, @char16("one;two")));
}

fn void overlay_layer_is_enabled_only_beside_its_manifest() @test => @pool()
{
	WString layer_path_name = @wstring("VK_ADD_LAYER_PATH");
	WString layers_name = @wstring("VK_INSTANCE_LAYERS");
	SavedEnvironmentValue saved_layer_path = save_environment_value(layer_path_name);
	SavedEnvironmentValue saved_layers = save_environment_value(layers_name);
	defer
	{
		restore_environment_value(layer_path_name, saved_layer_path);
		restore_environment_value(layers_name, saved_layers);
	}

	Path temporary_root = path::temp_directory(tmem)!!;
	String game_folder = fs::join(tmem, (String)temporary_root,
		string::tformat("goggles_winmm_proxy_test_%d", (long)time::now()));
	fs::delete_tree(game_folder)!!;
	fs::make_path(game_folder)!!;
	defer (void)fs::delete_tree(game_folder);
	Char16[] dll_path = string::tformat("%s\\winmm.dll", game_folder).to_temp_utf16()!!;

	// no goggles_overlay folder: nothing set
	set_environment_value(layer_path_name, "C:\\other\\layers");
	remove_environment_value(layers_name);
	winmm_proxy::enable_overlay_layer_beside(dll_path);
	assert(environment_value(layer_path_name)!! == "C:\\other\\layers");
	assert(@catch(environment_value(layers_name)));

	// with the manifest: the folder after what was there, the layer alone
	String overlay_folder = fs::join(tmem, game_folder, "goggles_overlay");
	fs::make_path(overlay_folder)!!;
	fs::write_all(fs::join(tmem, overlay_folder, "goggles_overlay_layer.json"), "{}")!!;
	winmm_proxy::enable_overlay_layer_beside(dll_path);
	assert(environment_value(layer_path_name)!! == string::tformat("C:\\other\\layers;%s\\goggles_overlay", game_folder));
	assert(environment_value(layers_name)!! == "VK_LAYER_GOGGLES_overlay");

	// a path with '/' separators: the folder still ends at the last one
	remove_environment_value(layer_path_name);
	set_environment_value(layers_name, "Other_Layer");
	String forward_slashes = string::tformat("%s/winmm.dll", game_folder);
	winmm_proxy::enable_overlay_layer_beside(forward_slashes.to_temp_utf16()!!);
	assert(environment_value(layer_path_name)!! == string::tformat("%s/goggles_overlay", game_folder));
	assert(environment_value(layers_name)!! == "Other_Layer;VK_LAYER_GOGGLES_overlay");
}
