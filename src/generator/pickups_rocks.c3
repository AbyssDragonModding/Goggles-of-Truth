// Rock Shuffle: brown rocks (0.9.2, written in C3: not in the Zig reference, OotrR or Clawshot). Every small rock
// holding a random item (game/world is_small_lift_rock: Obj_LiftRock_A_01) is a dark brown copy of the rock that comes
// back each time its area loads until its item is picked up, as a Potsanity gold pot does.
//
// How the rock is made. Obj_LiftRock_A_01's ActorParam names its model (ModelInfoRef: model project Obj_Rock_A, model
// Obj_LiftRock_A_01) and its broken pieces (DestructionRef: Obj_LiftRock_A_01_fracture); both models read the same
// albedo, Tex/MT_Rock_LiftRock_A_01_Alb (an ASTC texture, 341x341). No parameter holds the color.
//
// A brown rock is set up as a gold pot (pickups_gold_pots). For rock Obj_LiftRock_A_01, actor
// ActorRockShuffleRock_A_01 (named for Rock Shuffle, so the randomizer's own actor is told apart from the game's):
// - its pack: the rock's own, plus an ActorParam whose $parent is the rock's (its lifting, throwing, physics and drop
//   stay the rock's) overriding ModelInfoRef and DestructionRef, and those two files: the rock's, loading their models
//   from model project ActorRockShuffleRock instead of Obj_Rock_A;
// - its two models: the rock's model files copied under that project, with the albedo's name changed from
//   MT_Rock_LiftRock_... to MT_Rock_BrwnRock_... (the same length: nothing else moves); the normal, roughness and
//   ambient occlusion maps stay the game's;
// - that albedo: the game's own, tinted dark brown (`brown_rock_texture`: each texel BROWN_ROCK_COLOR times its
//   brightness, as the Bronze Scale is tinted), written as BC1 under the new name. Unlike the gold pot's, whose maps
//   are the artist's own (assets/gold_pot_textures.bin), the rock keeps the game's texture's detail, so it is made
//   from the player's game at seed time and no game picture is kept in this project;
// - its RSDB rows: the rock's, with its own model project (pickups_rows' walk-over copies);
// - its AI, death procedures and save setting, which keep it coming back until its item is taken
//   (`add_rock_save_parts`, the same parts as a gold pot's: pickups_pot_saves).
//
// Not tested in-game yet.
module goggles::generator::pickups;
import goggles::generator::patchset, goggles::generator::tunic_colors;
import goggles::formats::ainb, goggles::formats::bntx, goggles::formats::byml;
import goggles::core::bytes, goggles::game::world;
import std::collections::list;

<* A brown rock's name, before the part of its rock's name after "Obj_LiftRock" (Obj_LiftRock_A_01 -> ActorRockShuffleRock_A_01). *>
const String BROWN_ROCK_PREFIX = "ActorRockShuffleRock";
const String GAME_ROCK_PREFIX @local = "Obj_LiftRock";
<* The model project the brown rocks' models are loaded from (the game's rocks load from Obj_Rock_A). *>
const String BROWN_ROCK_MODEL_PROJECT = "ActorRockShuffleRock";
<* The rock's textures' names start with this; the brown albedo's with BROWN_ROCK_TEXTURE_PREFIX (the same length). *>
const String GAME_ROCK_TEXTURE_PREFIX = "MT_Rock_LiftRock_";
const String BROWN_ROCK_TEXTURE_PREFIX = "MT_Rock_BrwnRock_";
const String ROCK_ALBEDO_SUFFIX @local = "_Alb";
<*
 Dark brown, as 0-1 channels: a tinted texel is this times the texel's own brightness. Its own brightness is about
 0.39, so the rock comes out darker than the game's grey one as well as brown.
*>
const float[3] BROWN_ROCK_COLOR = { 0.55f, 0.35f, 0.18f };
<* The `made` kind of the brown rocks that come back until their item is taken. *>
const String SAVING_BROWN_ROCK_KIND @local = "saving brown rock";
<* A brown rock's death procedures table: this, then the rock's own table's name. *>
const String ROCK_NEVER_SAVED_TABLE_PREFIX @local = "RockShuffle_";
<*
 The death procedures a DeathParam that names none of its own reads: its $parent chain ends at the game's Default
 DeathParam (ResidentCommon), which names none, and the game's own Default table is what's left. A rock's DeathParam
 (Obj_AllowDeathDuringEventIfNotAffiliationAIGroup) is one.
*>
const String DEFAULT_DEATH_PROCEDURES = "Work/System/CombinationDataTableData/Default_game__death__DeathReasonProcedures.pp__CombinationDataTableData.gyml";

<*
 The brown copy of small rock `rock` that comes back until its item is taken, built the first time it is asked for;
 NO_NAME when `rock` isn't one of the small rocks or its files aren't as described above (logged): the caller then
 lays the item in the rock's place.

 @return? patchset::NOT_AS_EXPECTED, world::GAME_FILES, bytes::INVALID_DATA
*>
fn String? PickupCloner.saving_brown_rock_actor(&self, String rock)
{
	if (!world::is_small_lift_rock(rock)) return NO_NAME;
	String made_key = self.key_of(SAVING_BROWN_ROCK_KIND, rock);
	if (!self.made.has_key(made_key)) self.made.set(made_key, self.build_brown_rock(rock)!);
	return self.made_for(made_key);
}

<* The brown copy's name of rock `rock` (Obj_LiftRock_A_01 -> ActorRockShuffleRock_A_01). *>
fn String brown_rock_name(Allocator allocator, String rock)
{
	return string::format(allocator, "%s%s", BROWN_ROCK_PREFIX, rock[GAME_ROCK_PREFIX.len..]);
}

<* The brown albedo's name of rock texture `game_texture` (MT_Rock_LiftRock_A_01_Alb -> MT_Rock_BrwnRock_A_01_Alb). *>
fn String brown_rock_texture_name(Allocator allocator, String game_texture)
{
	return string::format(allocator, "%s%s", BROWN_ROCK_TEXTURE_PREFIX, game_texture[GAME_ROCK_TEXTURE_PREFIX.len..]);
}

<* Builds saving_brown_rock_actor's copy of `rock` (see the top of this file); NO_NAME, logged, when it can't. *>
fn String? PickupCloner.build_brown_rock(&self, String rock) @private
{
	Allocator a = self.patches.allocator;
	String rock_pack = pack_of(a, rock);
	if (!self.world.files.exists(rock_pack)) return self.brown_rock_skipped(rock, "has no pack");
	Latest raw = self.patches.read(rock_pack)!;
	PackFiles files = list_pack_files(a, raw.data)!;
	String rock_param_path = param_of(a, rock);
	char[]? rock_param_bytes = files.get(rock_param_path);
	if (catch rock_param_bytes) return self.brown_rock_skipped(rock, "has no ActorParam");
	Dict* components = resolved_components(a, files, rock_param_path)!;
	String? model_info_ref = components.get_string("ModelInfoRef");
	String? destruction_ref = components.get_string("DestructionRef");
	if (catch model_info_ref) return self.brown_rock_skipped(rock, "has no ModelInfo");
	if (catch destruction_ref) return self.brown_rock_skipped(rock, "has no DestructionParam");
	String model_info_path = ref_file(model_info_ref);
	String destruction_path = ref_file(destruction_ref);
	char[]? model_info_bytes = files.get(model_info_path);
	char[]? destruction_bytes = files.get(destruction_path);
	if (catch model_info_bytes) return self.brown_rock_skipped(rock, "has no ModelInfo file");
	if (catch destruction_bytes) return self.brown_rock_skipped(rock, "has no DestructionParam file");
	Dict* model_info = byml::load_dict(a, model_info_bytes)!;
	Dict* destruction = byml::load_dict(a, destruction_bytes)!;
	String? model_project = model_info.get_string("ModelProjectName");
	String? model_name = model_info.get_string("FmdbName");
	String? fracture_project = destruction.get_string("ModelProjectName");
	String? fracture_name = destruction.get_string("FmdbName");
	if (catch model_project, model_name, fracture_project, fracture_name) return self.brown_rock_skipped(rock, "names no model");

	// the two models, loaded from the brown project, naming the brown albedo; and that albedo
	String model_albedo = self.brown_rock_model(model_project, model_name)!;
	if (model_albedo.ptr == null) return self.brown_rock_skipped(rock, "has no single rock albedo in its model");
	String fracture_albedo = self.brown_rock_model(fracture_project, fracture_name)!;
	if (fracture_albedo != model_albedo) return self.brown_rock_skipped(rock, "has broken pieces textured unlike its model");
	if (!self.brown_rock_texture(model_albedo)!) return self.brown_rock_skipped(rock, "has an albedo that couldn't be tinted");

	String brown = brown_rock_name(self.allocator, rock);
	NewFileList add;
	add.init(a);
	SizeEntryList entries;
	entries.init(a);
	// the ModelInfo and DestructionParam: the rock's, loading from the brown project
	model_info.put("ModelProjectName", byml::string_value(BROWN_ROCK_MODEL_PROJECT));
	destruction.put("ModelProjectName", byml::string_value(BROWN_ROCK_MODEL_PROJECT));
	String brown_model_info_path = string::format(a, "Component/ModelInfo/%s.engine__component__ModelInfo.bgyml", brown);
	String brown_destruction_path = string::format(a, "Destruction/%s.engine__component__DestructionParam.bgyml", brown);
	char[] brown_model_info = dump_like(a, model_info, model_info_bytes)!;
	char[] brown_destruction = dump_like(a, destruction, destruction_bytes)!;
	add.push({ .name = brown_model_info_path, .data = brown_model_info });
	add.push({ .name = brown_destruction_path, .data = brown_destruction });
	entries.push({ .path = brown_model_info_path, .size = self.new_param_size(brown_model_info_path, model_info_path, brown_model_info.len, model_info_bytes.len) });
	entries.push({ .path = brown_destruction_path, .size = self.new_param_size(brown_destruction_path, destruction_path, brown_destruction.len, destruction_bytes.len) });
	// the ActorParam: the rock's as its parent, with those two
	Dict* brown_param = byml::dict_create(a);
	brown_param.put("$parent", byml::string_value(string::format(a, "Work/Actor/%s.engine__actor__ActorParam.gyml", rock)));
	Dict* brown_components = brown_param.ensure_dict("Components");
	brown_components.put("DestructionRef", byml::string_value(string::format(a, "?%s", brown_destruction_path)));
	brown_components.put("ModelInfoRef", byml::string_value(string::format(a, "?%s", brown_model_info_path)));
	// and the parts that keep it coming back until its item is taken: without them a brown rock would keep the
	// rock's own behaviour (gone for a while once broken, its item with it), so none is made
	if (!self.add_rock_save_parts(&add, &entries, files, components, brown_components, rock, brown)!) return NO_NAME;
	char[] brown_param_bytes = dump_like(a, brown_param, rock_param_bytes)!;
	String brown_param_path = param_of(a, brown);
	add.push({ .name = brown_param_path, .data = brown_param_bytes });
	entries.push({ .path = brown_param_path, .size = self.new_param_size(brown_param_path, rock_param_path, brown_param_bytes.len, rock_param_bytes.len) });

	char[] data = rebuild_with(a, raw.data, {}, add.array_view())!;
	self.patches.emit(pack_of(a, brown), raw.data, data, raw.dictionary, true)!;
	String brown_key = pack_key(a, brown);
	entries.push({ .path = brown_key, .size = self.new_size(brown_key, pack_key(a, rock), length_delta(data.len, raw.data.len)) });
	self.set_sizes(entries.array_view(), false);
	// its RSDB rows: the rock's, with its own model project
	self.auto_rows.push({ .clone = brown, .src = self.keep_text(rock) });
	self.model_projects.set(brown, self.keep_text(BROWN_ROCK_MODEL_PROJECT));
	return brown;
}

<* Logs why rock `rock` gets no brown copy, and returns NO_NAME. *>
fn String PickupCloner.brown_rock_skipped(&self, String rock, String why) @private
{
	self.progress.log("warning: no brown rock for %s: it %s; its item lies in its place instead", rock, why);
	return NO_NAME;
}

<*
 Model `model` of project `project` copied under BROWN_ROCK_MODEL_PROJECT (once), with its rock albedo's name changed
 to the brown one's. Returns the game albedo's name (`rock_albedo_named_in`), or NO_NAME when the model names no
 single rock albedo.

 @return? world::GAME_FILES, bytes::INVALID_DATA
*>
fn String? PickupCloner.brown_rock_model(&self, String project, String model) @private
{
	Allocator a = self.patches.allocator;
	String game_file = string::format(a, "Model/%s.%s.bfres.zs", project, model);
	Latest original = self.patches.read(game_file)!;
	String albedo = rock_albedo_named_in(a, original.data);
	if (albedo.ptr == null) return NO_NAME;
	String brown_file = string::format(a, "Model/%s.%s.bfres.zs", BROWN_ROCK_MODEL_PROJECT, model);
	if (self.patches.current.has_key(brown_file)) return albedo;
	char[] renamed = alloc::clone_slice(a, original.data);
	if (rename_whole_rock_name(a, renamed, albedo, brown_rock_texture_name(a, albedo)) == 0) return NO_NAME;
	self.patches.emit(brown_file, original.data, renamed, original.dictionary, true)!;
	String brown_key = rock_size_key_of(brown_file);
	SizeEntry[1] entry = { { .path = brown_key, .size = self.new_size(brown_key, rock_size_key_of(game_file), 0) } };
	self.set_sizes(&entry, false);
	return albedo;
}

<*
 The brown albedo for rock texture `game_texture` (Tex/<name>.bntx.zs), written once: the game's texture tinted
 (`brown_rock_texture_data`) and renamed. False when the game has no such texture or it can't be tinted.

 @return? world::GAME_FILES
*>
fn bool? PickupCloner.brown_rock_texture(&self, String game_texture) @private
{
	Allocator a = self.patches.allocator;
	String game_file = string::format(a, "Tex/%s.bntx.zs", game_texture);
	String brown_texture = brown_rock_texture_name(a, game_texture);
	String brown_file = string::format(a, "Tex/%s.bntx.zs", brown_texture);
	if (self.patches.current.has_key(brown_file)) return true;
	if (!self.world.files.exists(game_file)) return false;
	Latest original = self.patches.read(game_file)!;
	char[]? brown = brown_rock_texture_data(a, original.data);
	if (catch brown) return false;
	if (rename_whole_rock_name(a, brown, game_texture, brown_texture) == 0) return false;
	self.patches.emit(brown_file, original.data, brown, original.dictionary, true)!;
	SizeEntry[1] entry = { { .path = rock_size_key_of(brown_file),
		.size = self.new_size(rock_size_key_of(brown_file), rock_size_key_of(game_file), length_delta(brown.len, original.data.len)) } };
	self.set_sizes(&entry, false);
	return true;
}

<*
 The single-texture BNTX file `original` tinted dark brown: each texel BROWN_ROCK_COLOR times its brightness (the
 Bronze Scale's tint, generator/bronze_scale), every mip level made again from it, as BC1 sRGB (tunic_colors).
 Everything, the result included, is allocated with `allocator` (an arena).

 @return? bytes::INVALID_DATA
*>
fn char[]? brown_rock_texture_data(Allocator allocator, char[] original)
{
	tunic_colors::Picture picture = tunic_colors::decode_level_zero(allocator, original)!;
	foreach (&texel : picture.texels) *texel = brown_rock_texel(*texel);
	return tunic_colors::rebuilt_with_picture(allocator, original, picture);
}

<* One texel tinted dark brown: BROWN_ROCK_COLOR times its brightness. *>
fn char[3] brown_rock_texel(char[3] texel)
{
	float[3] color = { tunic_colors::unit_of(texel[0]), tunic_colors::unit_of(texel[1]), tunic_colors::unit_of(texel[2]) };
	float brightness = tunic_colors::luminosity_of(color);
	char[3] tinted;
	for (usz channel = 0; channel < 3; channel++) tinted[channel] = tunic_colors::byte_of(BROWN_ROCK_COLOR[channel] * brightness);
	return tinted;
}

<*
 The rock albedo model file `data` names (a name starting with GAME_ROCK_TEXTURE_PREFIX and ending in _Alb before its
 zero), allocated with `allocator`; NO_NAME when it names none or two different ones.
*>
fn String rock_albedo_named_in(Allocator allocator, char[] data)
{
	String found = NO_NAME;
	char[] prefix = (char[])GAME_ROCK_TEXTURE_PREFIX;
	for (usz start = 0; start + prefix.len <= data.len; start++)
	{
		if ((String)data[start:prefix.len] != GAME_ROCK_TEXTURE_PREFIX) continue;
		// to the zero that ends it (BFRES strings have their length before them, not a zero)
		usz end = start;
		while (end < data.len && data[end] != 0) end++;
		if (end == data.len) break;
		String name = (String)data[start:end - start];
		if (!name.ends_with(ROCK_ALBEDO_SUFFIX)) continue;
		if (found.ptr != null && found != name) return NO_NAME;
		if (found.ptr == null) found = name.copy(allocator);
	}
	return found;
}

<* Overwrites every `old_name` in `data` with a zero after it with `new_name` (the same length); returns how many. *>
fn usz rename_whole_rock_name(Allocator allocator, char[] data, String old_name, String new_name) @local
{
	assert(old_name.len == new_name.len);
	char[] old_with_zero = alloc::new_array(allocator, char, old_name.len + 1);
	old_with_zero[:old_name.len] = ((char[])old_name)[..];
	char[] new_with_zero = alloc::new_array(allocator, char, new_name.len + 1);
	new_with_zero[:new_name.len] = ((char[])new_name)[..];
	return tunic_colors::rename_in_place(data, (String)old_with_zero, (String)new_with_zero);
}

<* A file's size table name: its path without the compression's ".zs". *>
fn String rock_size_key_of(String rel) @local => rel.ends_with(".zs") ? rel[:rel.len - 3] : rel;

// ------------------------------------------------------------------------------------ coming back until taken

<* The command the rock's AI starts from. *>
const String ROCK_AI_ROOT_COMMAND @local = "Root";
<* The blackboard key the Gold Skulltula hands its save key on under, which the pot drop reads (pickups_pot_saves). *>
const String ROCK_DROP_SAVE_KEY_BLACKBOARD_KEY @local = "GoldTokenGmdHash";
const String ROCK_OVERWRITE_PARAM_CLASS @local = "bb::OverwriteParam";
<* An AI node entry's flags (at this offset), and the flag of the node a command starts from (as ice_traps). *>
const char ROCK_NODE_FLAG_ROOT @local = 0x04;
const sz ROCK_NODE_ENTRY_FLAGS_OFFSET @local = 6;

<*
 Rock AI `rock_ai` (Obj_LiftRock.root) with the Gold Skulltula's three nodes that hand its save key to what it drops
 (pickups_pot_saves says how the game does it), run beside the whole AI: a new Simultaneous with the AI's root and
 the three nodes as children becomes the root of its Root command. Why there: the rock's AI has no one node that runs
 all the time, as the pot's ExecutePot does (its root is a SplitTiming). Refuses (bytes::INVALID_DATA) a file with no
 Root command, or one already changed.

 @return? bytes::INVALID_DATA
*>
fn char[]? rock_ai_handing_its_save_key_on(Allocator allocator, char[] rock_ai)
{
	uint node_total = ainb::node_count(rock_ai)!;
	for (usz node = 0; node < node_total; node++)
	{
		if (ainb::node_type_name(rock_ai, node)! == "OneShotDropSetOverWriteParam") return bytes::INVALID_DATA~;
	}
	ushort old_root = ainb::command_root_node(rock_ai, ROCK_AI_ROOT_COMMAND)!;
	if (old_root >= node_total) return bytes::INVALID_DATA~;

	ushort first = (ushort)node_total;
	ushort make_param = first;
	ushort add_save_key = first + 1;
	ushort hand_on = first + 2;
	ushort beside = first + 3;
	NewNode[4] nodes;
	nodes[0] = {
		.node_type = ainb::NODE_TYPE_USER_DEFINED,
		.type_name = "QueryGenericMakeOverwriteParam",
		.flags = ainb::NODE_FLAG_QUERY,
		.properties = { { .type = BOOL, .name = "OutputOnlyOnEnter" } },
		.outputs = { { .type = USER_DEFINED, .name = "OverwriteParam", .class_name = ROCK_OVERWRITE_PARAM_CLASS, .read = true } },
		// a pointer output names the node reading it (the game's files do)
		.plugs = { { .kind = ainb::PLUG_KIND_GENERIC, .target_node = add_save_key, .name = "OverwriteParam" } },
		.guid = rock_save_node_guid(0),
	};
	nodes[1] = {
		.node_type = ainb::NODE_TYPE_USER_DEFINED,
		.type_name = "QueryBlackboardOverwriteParamAddNoRespawnGmdHash",
		.flags = ainb::NODE_FLAG_QUERY,
		.properties = {
			{ .type = BOOL, .name = "OutputOnlyOnEnter" },
			{ .type = STRING, .name = "Key", .text = ROCK_DROP_SAVE_KEY_BLACKBOARD_KEY },
		},
		.inputs = { { .type = USER_DEFINED, .name = "OverwriteParam", .class_name = ROCK_OVERWRITE_PARAM_CLASS, .linked = true, .source_node = make_param } },
		.outputs = { { .type = USER_DEFINED, .name = "OverwriteParam", .class_name = ROCK_OVERWRITE_PARAM_CLASS, .read = true } },
		.plugs = { { .kind = ainb::PLUG_KIND_GENERIC, .target_node = hand_on, .name = "OverwriteParam" } },
		.queries = { make_param },
		.guid = rock_save_node_guid(1),
	};
	nodes[2] = {
		.node_type = ainb::NODE_TYPE_USER_DEFINED,
		.type_name = "OneShotDropSetOverWriteParam",
		.properties = { { .type = BOOL, .name = "ExecuteEveryFrame" } },
		.inputs = { { .type = USER_DEFINED, .name = "OverwriteParam", .class_name = ROCK_OVERWRITE_PARAM_CLASS, .linked = true, .source_node = add_save_key } },
		.queries = { add_save_key },
		.guid = rock_save_node_guid(2),
	};
	// Simultaneous, as the game's own (EndPolicy and ResultPolicy 0, its children's plugs unnamed), where the command
	// starts
	nodes[3] = {
		.node_type = ainb::NODE_TYPE_SIMULTANEOUS,
		.flags = ROCK_NODE_FLAG_ROOT,
		.properties = { { .type = INT, .name = "EndPolicy" }, { .type = INT, .name = "ResultPolicy" } },
		.plugs = {
			{ .kind = ainb::PLUG_KIND_CHILD, .target_node = old_root, .name = "" },
			{ .kind = ainb::PLUG_KIND_CHILD, .target_node = hand_on, .name = "" },
		},
		.guid = rock_save_node_guid(3),
	};
	char[] changed = ainb::append_nodes(allocator, rock_ai, &nodes)!;
	ainb::set_command_root_node(changed, ROCK_AI_ROOT_COMMAND, beside)!;
	// the old root is no longer where the command starts
	sz old_root_entry = ainb::node_entry_offset(changed, old_root)!;
	changed[old_root_entry + ROCK_NODE_ENTRY_FLAGS_OFFSET] &= (char)~ROCK_NODE_FLAG_ROOT;
	return changed;
}

<* Added node `place`'s GUID: "GOTRockShuffleSv", then its place + 1 in the last byte (fixed, so seeds are the same each time). *>
fn char[16] rock_save_node_guid(usz place) @local
{
	char[16] guid = { 0x47, 0x4F, 0x54, 0x52, 0x6F, 0x63, 0x6B, 0x53, 0x68, 0x75, 0x66, 0x66, 0x6C, 0x65, 0x53, 0x00 };
	guid[15] = (char)(place + 1);
	return guid;
}

<* "Work/AI/Root/X.root.ain" -> "AI/X.root.ainb" (an AIInfo's RootAIRef -> the file in the pack). *>
fn String rock_ai_file_of_root_ref(Allocator allocator, String root_ref) @local
{
	String name = root_ref;
	if (name.starts_with("Work/AI/Root/")) name = name["Work/AI/Root/".len..];
	return string::format(allocator, "AI/%sb", name);
}

<*
 The death reasons of table file `table_file` (a loose System/CombinationDataTableData file) and the tables it
 inherits from, each once, in the order first met; and its TableType (the first in the chain), into `table_type`.

 @return? world::GAME_FILES, bytes::INVALID_DATA
*>
fn String[]? PickupCloner.rock_death_reasons_of(&self, String table_file, String* table_type) @private
{
	Allocator a = self.patches.allocator;
	List{String} reasons;
	reasons.init(a);
	*table_type = "";
	String current = table_file;
	// a chain is one to three tables long; the limit only guards against a loop
	for (usz depth = 0; current.ptr != null && depth < 8; depth++)
	{
		Latest file = self.patches.read(current)!;
		Dict* table = byml::load_dict(a, file.data)!;
		if (table_type.len == 0) *table_type = table.get_string("TableType") ?? "";
		if (try cells = table.get_dict("CellList"))
		{
			foreach (entry : cells.entries)
			{
				bool known = false;
				foreach (reason : reasons) if (reason == entry.key) known = true;
				if (!known) reasons.push(entry.key);
			}
		}
		String? parent = table.get_string("$parent");
		if (catch parent) break;
		current = pack_path_of_work(a, parent);
	}
	return reasons.array_view();
}

<*
 Adds to a brown rock's pack (`add`, `entries`; the rock's files `files`, its resolved components `rock_components`)
 the parts that make it come back until its item is taken, as a gold pot's (pickups_pot_saves): its AI and AIInfo
 (`rock_ai_handing_its_save_key_on`), its DeathParam naming a death procedures table that saves nothing (written once,
 as a loose file; the rock's own DeathParam names none, so the game's Default table is the one changed), and puts them
 and the NoRespawn setting in `brown_components`. False, logged, when the rock's files aren't as described.

 @return? world::GAME_FILES, bytes::INVALID_DATA
*>
fn bool? PickupCloner.add_rock_save_parts(&self, NewFileList* add, SizeEntryList* entries, PackFiles files, Dict* rock_components,
	Dict* brown_components, String rock, String brown) @private
{
	Allocator a = self.patches.allocator;
	// the AI: the rock's, through its AIInfo
	String? ai_info_ref = rock_components.get_string("AIInfoRef");
	if (catch ai_info_ref) return self.rock_saves_skipped(rock, "has no AIInfo");
	String ai_info_path = ref_file(ai_info_ref);
	char[]? ai_info_bytes = files.get(ai_info_path);
	if (catch ai_info_bytes) return self.rock_saves_skipped(rock, "has no AIInfo file");
	Dict* ai_info = byml::load_dict(a, ai_info_bytes)!;
	String? root_ai_ref = ai_info.get_string("RootAIRef");
	if (catch root_ai_ref) return self.rock_saves_skipped(rock, "has no root AI");
	String rock_ai_path = rock_ai_file_of_root_ref(a, root_ai_ref);
	char[]? rock_ai = files.get(rock_ai_path);
	if (catch rock_ai) return self.rock_saves_skipped(rock, "has no AI file");
	char[]? brown_ai = rock_ai_handing_its_save_key_on(a, rock_ai);
	if (catch brown_ai) return self.rock_saves_skipped(rock, "has an AI laid out unlike the small rock's");
	String brown_ai_path = string::format(a, "AI/%s.root.ainb", brown);
	add.push({ .name = brown_ai_path, .data = brown_ai });
	entries.push({ .path = brown_ai_path, .size = self.new_param_size(brown_ai_path, rock_ai_path, brown_ai.len, rock_ai.len) });
	ai_info.put("RootAIRef", byml::string_value(string::format(a, "Work/AI/Root/%s.root.ain", brown)));
	char[] brown_ai_info = dump_like(a, ai_info, ai_info_bytes)!;
	String brown_ai_info_path = string::format(a, "AI/AIInfo/%s.engine__actor__AIInfo.bgyml", brown);
	add.push({ .name = brown_ai_info_path, .data = brown_ai_info });
	entries.push({ .path = brown_ai_info_path, .size = self.new_param_size(brown_ai_info_path, ai_info_path, brown_ai_info.len, ai_info_bytes.len) });

	// the death procedures: the rock's (the game's Default table when its DeathParam names none), saving nothing
	String? death_ref = rock_components.get_string("DeathRef");
	if (catch death_ref) return self.rock_saves_skipped(rock, "has no DeathParam");
	String death_path = ref_file(death_ref);
	char[]? death_bytes = files.get(death_path);
	if (catch death_bytes) return self.rock_saves_skipped(rock, "has no DeathParam file");
	Dict* death = byml::load_dict(a, death_bytes)!;
	String procedures_ref = death.get_string("DeathProcedures") ?? DEFAULT_DEATH_PROCEDURES;
	String procedures_file = pack_path_of_work(a, procedures_ref);
	if (procedures_file.ptr == null || !procedures_file.starts_with("System/CombinationDataTableData/")
		|| !self.world.files.exists(procedures_file))
	{
		return self.rock_saves_skipped(rock, "names death procedures that aren't a game table");
	}
	String table_stem = procedures_file["System/CombinationDataTableData/".len..];
	String never_saved_file = string::format(a, "System/CombinationDataTableData/%s%s", ROCK_NEVER_SAVED_TABLE_PREFIX, table_stem);
	if (!self.patches.current.has_key(never_saved_file))
	{
		String table_type;
		String[] reasons = self.rock_death_reasons_of(procedures_file, &table_type)!;
		if (!reasons.len) return self.rock_saves_skipped(rock, "has death procedures with no death reasons");
		Latest source = self.patches.read(procedures_file)!;
		char[] table = never_saved_death_procedures(a, procedures_ref, reasons, table_type, source.data)!;
		self.patches.emit(never_saved_file, source.data, table, source.dictionary, false)!;
		SizeEntry[1] table_entry = { { .path = never_saved_file, .size = self.new_param_size(never_saved_file, procedures_file, table.len, source.data.len) } };
		self.set_sizes(&table_entry, false);
	}
	death.put("DeathProcedures", byml::string_value(work_path(a, never_saved_file)));
	char[] brown_death = dump_like(a, death, death_bytes)!;
	String brown_death_path = string::format(a, "Component/DeathParam/%s.game__component__DeathParam.bgyml", brown);
	add.push({ .name = brown_death_path, .data = brown_death });
	entries.push({ .path = brown_death_path, .size = self.new_param_size(brown_death_path, death_path, brown_death.len, death_bytes.len) });

	brown_components.put("AIInfoRef", byml::string_value(string::format(a, "?%s", brown_ai_info_path)));
	brown_components.put("DeathRef", byml::string_value(string::format(a, "?%s", brown_death_path)));
	// NoRespawn, as the Gold Skulltula: what its key says is what stays (the rock's own is SupplyObject)
	brown_components.put("ActorGameDataSetting", byml::string_value(SAVED_ONCE_TAKEN_SETTING));
	return true;
}

<* Logs why rock `rock`'s brown copy can't wait for its item to be taken, and returns false. *>
fn bool PickupCloner.rock_saves_skipped(&self, String rock, String why) @private
{
	self.progress.log("warning: the brown copy of %s can't come back until its item is taken: it %s", rock, why);
	return false;
}
