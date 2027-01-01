// A location's logic rule as one line of text, and back. The window's game scan works each check's rule out
// (fill.location_rule_for needs the scanned game) and writes it into checklist_locations.tsv, because the in-game
// overlay can't scan the game; both then ask `check` whether the items on the tracker reach it (the Checklist's
// Reachable only switch).
//
// The text is the rule kind's name, then its payload after ":" separators, by the names this module already gives
// them:
//   special:<SPECIAL_NAMES>                  "special:song_saria"
//   dungeon:<DERIVED_NAMES>:<GS_TOOL_NAMES>[:<flags>]  "dungeon:forest_done:hookshot" (flags as overworld's: x
//                                            needs_grass_cutter; left out when none is on)
//   overworld:<REGION_NAMES>:<flags>        "overworld:KokiriForest:cg" (one letter per flag that is on, in any order:
//                                            c child, a adult, f kf_free, g is_gs, b bean_gs, s in_storms_grotto,
//                                            l needs_lens, x needs_grass_cutter, e needs_epona_song,
//                                            r needs_horse_race)
//   fountain_fairy:<FAIRY_FOUNTAIN_NAMES>:<flags>   (c child, a adult)
//   zora_domain_pool, deku_slingshot_chest, adult_only, gv_silver_boulder_chest, never   (no payload)
// Nothing here goes into a seed: placements never read it.
module goggles::logic::logic;

<* A rule text this version doesn't know (a newer window wrote it, or the file was edited). *>
excuse UNKNOWN_RULE_TEXT;

const String[9] RULE_KIND_NAMES = {
	"special", "zora_domain_pool", "deku_slingshot_chest", "adult_only", "dungeon", "overworld", "fountain_fairy",
	"gv_silver_boulder_chest", "never",
};

const String[3] GS_TOOL_NAMES = { "none", "boomerang", "hookshot" };

fn String LocationRuleKind.name(self) => RULE_KIND_NAMES[self.ordinal];

<* Appends the rule's text to `out`. *>
fn void LocationRule.append_text(&self, DString* out)
{
	out.append(self.kind.name());
	switch (self.kind)
	{
		case SPECIAL:
			out.append_char(':');
			out.append(self.special.name());
		case DUNGEON:
			out.append_char(':');
			out.append(self.dungeon.done.name());
			out.append_char(':');
			out.append(GS_TOOL_NAMES[self.dungeon.gs.ordinal]);
			if (self.dungeon.needs_grass_cutter) out.append(":x");
		case OVERWORLD:
			OverworldLocation o = self.overworld;
			out.append_char(':');
			out.append(o.region.name());
			out.append_char(':');
			if (o.child) out.append_char('c');
			if (o.adult) out.append_char('a');
			if (o.kf_free) out.append_char('f');
			if (o.is_gs) out.append_char('g');
			if (o.bean_gs) out.append_char('b');
			if (o.in_storms_grotto) out.append_char('s');
			if (o.needs_lens) out.append_char('l');
			if (o.needs_grass_cutter) out.append_char('x');
			if (o.needs_epona_song) out.append_char('e');
			if (o.needs_horse_race) out.append_char('r');
		case FOUNTAIN_FAIRY:
			FountainFairyLocation f = self.fountain_fairy;
			out.append_char(':');
			out.append(FAIRY_FOUNTAIN_NAMES[f.fountain.ordinal]);
			out.append_char(':');
			if (f.child) out.append_char('c');
			if (f.adult) out.append_char('a');
		case ZORA_DOMAIN_POOL:
		case DEKU_SLINGSHOT_CHEST:
		case ADULT_ONLY:
		case GV_SILVER_BOULDER_CHEST:
		case NEVER:
			break;
	}
}

<* The rule's text, in `allocator`. *>
fn String LocationRule.to_text(&self, Allocator allocator) => @pool()
{
	DString text = dstring::temp_with_capacity(48);
	self.append_text(&text);
	return text.copy_str(allocator);
}

<* The index of `name` in `names`, or UNKNOWN_RULE_TEXT. *>
fn usz? index_of_name(String[] names, String name) @private
{
	foreach (usz index, known : names) if (known == name) return index;
	return UNKNOWN_RULE_TEXT~;
}

<* Does `flags` hold `letter`? *>
fn bool has_flag(String flags, char letter) @private
{
	foreach (c : flags) if (c == letter) return true;
	return false;
}

<* The rule `text` names (`append_text`'s form), or UNKNOWN_RULE_TEXT. *>
fn LocationRule? rule_from_text(String text)
{
	String[4] parts;
	usz part_count = 0;
	usz part_start = 0;
	for (usz index = 0; index <= text.len; index++)
	{
		if (index < text.len && text[index] != ':') continue;
		if (part_count == parts.len) return UNKNOWN_RULE_TEXT~;
		parts[part_count++] = text[part_start:index - part_start];
		part_start = index + 1;
	}
	LocationRuleKind kind = LocationRuleKind::from_ordinal(index_of_name(RULE_KIND_NAMES[..], parts[0])!);
	switch (kind)
	{
		case SPECIAL:
			if (part_count != 2) return UNKNOWN_RULE_TEXT~;
			return special_rule(Special::from_ordinal(index_of_name(SPECIAL_NAMES[..], parts[1])!));
		case DUNGEON:
			if (part_count != 3 && part_count != 4) return UNKNOWN_RULE_TEXT~;
			Derived done = Derived::from_ordinal(index_of_name(DERIVED_NAMES[..], parts[1])!);
			GsTool gs = GsTool::from_ordinal(index_of_name(GS_TOOL_NAMES[..], parts[2])!);
			LocationRule dungeon = dungeon_location_rule(done, gs);
			if (part_count == 4) dungeon.dungeon.needs_grass_cutter = has_flag(parts[3], 'x');
			return dungeon;
		case OVERWORLD:
			if (part_count != 3) return UNKNOWN_RULE_TEXT~;
			Region region = region_by_name(parts[1])!;
			String flags = parts[2];
			return overworld_rule({
				.region = region,
				.child = has_flag(flags, 'c'),
				.adult = has_flag(flags, 'a'),
				.kf_free = has_flag(flags, 'f'),
				.is_gs = has_flag(flags, 'g'),
				.bean_gs = has_flag(flags, 'b'),
				.in_storms_grotto = has_flag(flags, 's'),
				.needs_lens = has_flag(flags, 'l'),
				.needs_grass_cutter = has_flag(flags, 'x'),
				.needs_epona_song = has_flag(flags, 'e'),
				.needs_horse_race = has_flag(flags, 'r'),
			});
		case FOUNTAIN_FAIRY:
			if (part_count != 3) return UNKNOWN_RULE_TEXT~;
			FairyFountain fountain = FairyFountain::from_ordinal(index_of_name(FAIRY_FOUNTAIN_NAMES[..], parts[1])!);
			return fountain_fairy_rule(fountain, has_flag(parts[2], 'c'), has_flag(parts[2], 'a'));
		case ZORA_DOMAIN_POOL:
		case DEKU_SLINGSHOT_CHEST:
		case ADULT_ONLY:
		case GV_SILVER_BOULDER_CHEST:
		case NEVER:
			if (part_count != 1) return UNKNOWN_RULE_TEXT~;
			return plain_rule(kind);
	}
}
