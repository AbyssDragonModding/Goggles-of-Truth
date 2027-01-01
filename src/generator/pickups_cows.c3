// Cowsanity's cow actors (0.9.2, written in C3: not in the Zig reference, OotrR or Clawshot). Every plain cow
// (Animal_Cow) placement holding a random item becomes an actor of its own, so its Epona's Song event can be its own
// (generator/patches_cows says why and how).
//
// A cow's own actor, for the cow placed as hash H, is Animal_Cow_Rando_H, made the way the game made its Link's house
// cow (dump: Pack/Actor/Animal_Cow_LinkHouse.pack):
// - its pack: Animal_Cow's own, plus an ActorParam whose $parent is Animal_Cow's (everything else is the cow's: its
//   AI, model, talk and schedule) overriding GameParameterTableRef;
// - that GameParameterTable: Animal_Cow's as its $parent and its components, with a ReplaceEventParam of its own;
// - that ReplaceEventParam: the EventSetting row `event_row` (which patches_cows adds), the event playing the ocarina
//   next to the cow starts;
// - its RSDB rows: Animal_Cow's (pickups_rows' walk-over copies).
//
// Not tested in-game yet.
module goggles::generator::pickups;
import goggles::formats::byml;
import goggles::game::cow_spots, goggles::game::world;
import goggles::core::bytes;
import goggles::generator::patchset;

<* The game's plain cow, which every shuffled plain cow's own actor is made from. *>
const String PLAIN_COW_ACTOR = "Animal_Cow";
<* A shuffled plain cow's own actor's name, before its placement hash in decimal. *>
const String RANDO_COW_PREFIX = "Animal_Cow_Rando_";

<* The name of the own actor of the plain cow placed as `placement_hash`. *>
fn String rando_cow_actor_name(Allocator allocator, ulong placement_hash)
{
	return string::format(allocator, "%s%d", RANDO_COW_PREFIX, placement_hash);
}

<* The `made` kind of the cows' own actors. *>
const String RANDO_COW_KIND @local = "cow";

<*
 The own actor of the plain cow placed as `placement_hash` (see the top of this file), whose ReplaceEventParam starts
 EventSetting row `event_row`, built the first time it is asked for. NO_NAME when Animal_Cow's files aren't as
 described above (logged): the cow then stays as it is.

 @return? patchset::NOT_AS_EXPECTED, world::GAME_FILES, bytes::INVALID_DATA
*>
fn String? PickupCloner.rando_cow_actor(&self, ulong placement_hash, String event_row)
{
	String cow = rando_cow_actor_name(self.allocator, placement_hash);
	String made_key = self.key_of(RANDO_COW_KIND, cow);
	if (!self.made.has_key(made_key)) self.made.set(made_key, self.build_rando_cow(cow, event_row)!);
	return self.made_for(made_key);
}

<* Builds rando_cow_actor's actor `cow` (see the top of this file); NO_NAME, logged, when it can't. *>
fn String? PickupCloner.build_rando_cow(&self, String cow, String event_row)
{
	Allocator a = self.patches.allocator;
	String cow_pack = pack_of(a, PLAIN_COW_ACTOR);
	if (!self.world.files.exists(cow_pack)) return self.rando_cow_skipped(cow, "has no pack");
	Latest raw = self.patches.read(cow_pack)!;
	PackFiles files = list_pack_files(a, raw.data)!;
	String cow_param_path = param_of(a, PLAIN_COW_ACTOR);
	char[]? cow_param_bytes = files.get(cow_param_path);
	if (catch cow_param_bytes) return self.rando_cow_skipped(cow, "has no ActorParam");
	Dict* components = resolved_components(a, files, cow_param_path)!;
	String? table_ref = components.get_string("GameParameterTableRef");
	if (catch table_ref) return self.rando_cow_skipped(cow, "has no GameParameterTable");
	String table_path = ref_file(table_ref);
	char[]? table_bytes = files.get(table_path);
	if (catch table_bytes) return self.rando_cow_skipped(cow, "has no GameParameterTable file");
	Dict* table = byml::load_dict(a, table_bytes)!;
	Dict*? table_components = table.get_dict("Components");
	if (catch table_components) return self.rando_cow_skipped(cow, "has no GameParameterTable components");
	String? replace_ref = table_components.get_string("ReplaceEventParam");
	if (catch replace_ref) return self.rando_cow_skipped(cow, "has no ReplaceEventParam");
	String replace_path = ref_file(replace_ref);
	char[]? replace_bytes = files.get(replace_path);
	if (catch replace_bytes) return self.rando_cow_skipped(cow, "has no ReplaceEventParam file");
	Dict* replace = byml::load_dict(a, replace_bytes)!;
	if (!@ok(replace.get_string("EventName"))) return self.rando_cow_skipped(cow, "has no ReplaceEventParam event");

	NewFileList add;
	add.init(a);
	SizeEntryList entries;
	entries.init(a);
	// the ReplaceEventParam: the cow's own event
	replace.put("EventName", byml::string_value(string::format(a,
		"Work/Event/EventSetting/%s.engine__event__EventSettingParam.gyml", event_row)));
	String own_replace_path = string::format(a, "GameParameter/ReplaceEventParam/%s.game__ocarina__ReplaceEventParam.bgyml", cow);
	char[] own_replace = dump_like(a, replace, replace_bytes)!;
	add.push({ .name = own_replace_path, .data = own_replace });
	entries.push({ .path = own_replace_path, .size = self.new_param_size(own_replace_path, replace_path, own_replace.len, replace_bytes.len) });
	// the GameParameterTable: Animal_Cow's as its parent and its components (as Link's house cow's lists them), with
	// that ReplaceEventParam
	table.put("$parent", byml::string_value(work_path(a, table_path)));
	table_components.put("ReplaceEventParam", byml::string_value(string::format(a, "?%s", own_replace_path)));
	String own_table_path = string::format(a, "GameParameter/GameParameterTable/%s.engine__actor__GameParameterTable.bgyml", cow);
	char[] own_table = dump_like(a, table, table_bytes)!;
	add.push({ .name = own_table_path, .data = own_table });
	entries.push({ .path = own_table_path, .size = self.new_param_size(own_table_path, table_path, own_table.len, table_bytes.len) });
	// the ActorParam: Animal_Cow's as its parent, with that GameParameterTable (as Link's house cow's)
	Dict* own_param = byml::dict_create(a);
	own_param.put("$parent", byml::string_value(string::format(a, "Work/Actor/%s.engine__actor__ActorParam.gyml", PLAIN_COW_ACTOR)));
	Dict* own_components = own_param.ensure_dict("Components");
	own_components.put("GameParameterTableRef", byml::string_value(string::format(a, "?%s", own_table_path)));
	char[] own_param_bytes = dump_like(a, own_param, cow_param_bytes)!;
	String own_param_path = param_of(a, cow);
	add.push({ .name = own_param_path, .data = own_param_bytes });
	entries.push({ .path = own_param_path, .size = self.new_param_size(own_param_path, cow_param_path, own_param_bytes.len, cow_param_bytes.len) });

	char[] data = rebuild_with(a, raw.data, {}, add.array_view())!;
	self.patches.emit(pack_of(a, cow), raw.data, data, raw.dictionary, true)!;
	String cow_key = pack_key(a, cow);
	entries.push({ .path = cow_key, .size = self.new_size(cow_key, pack_key(a, PLAIN_COW_ACTOR), length_delta(data.len, raw.data.len)) });
	self.set_sizes(entries.array_view(), false);
	// its RSDB rows: Animal_Cow's
	self.auto_rows.push({ .clone = cow, .src = self.keep_text(PLAIN_COW_ACTOR) });
	return cow;
}

<* Logs why cow `cow` gets no actor of its own, and returns NO_NAME. *>
fn String PickupCloner.rando_cow_skipped(&self, String cow, String why)
{
	self.progress.log("warning: Cowsanity: no actor %s: %s %s; the cow stays as it is", cow, PLAIN_COW_ACTOR, why);
	return NO_NAME;
}
