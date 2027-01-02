// Spanish and French for the texts the randomizer writes into the game's message archives.
//
// How the game picks a language: romfs/Mals holds one message archive per language ("USen.Product.110.sarc.zs",
// "EUes...", "USfr...", 16 in a .nup; the extracted romfs of a dump may hold only the English two). The game (and so
// Longshot, by its language setting) reads the archive of its language and nothing else. So the randomizer writes each
// archive's texts in that archive's language: its third and fourth letters name it ("es", "fr"). Spanish archives
// (EUes, USes) get Spanish, French ones (EUfr, USfr) French, every other language English, as before.
//
// Where the game has a name of its own (an item, a region), it comes from the same archive: an archive's
// ActorMsg/PouchContent.msbt names its items and LocationMsg/Location.msbt its regions, so the European and American
// wordings each stay their own ("Tripa de Jabu-Jabu" / "Entrañas de Jabu-Jabu"). Sentences the randomizer makes up are
// Phrases: one wording per language, kept next to the English they translate.
module goggles::generator::translations;
import goggles::game::world;
import goggles::formats::sarc, goggles::formats::msbt;
import goggles::logic::logic, goggles::logic::progressive;
import goggles::archipelago::archipelago_item;
import std::collections::map;

<* The languages the randomizer writes its texts in. Every other language of the game gets the English texts. *>
enum Language : char (String code)
{
	ENGLISH { "en" },
	SPANISH { "es" },
	FRENCH { "fr" },
}

<* The language of message archive `archive_name` ("USes.Product.110.sarc.zs" is Spanish); English for any other. *>
fn Language language_of_archive(String archive_name)
{
	if (archive_name.len < 4) return ENGLISH;
	String code = archive_name[2:2];
	if (code == Language.SPANISH.code) return SPANISH;
	if (code == Language.FRENCH.code) return FRENCH;
	return ENGLISH;
}

<* A sentence or name the randomizer makes up, in each language it writes. A format string when it takes values. *>
struct Phrase
{
	String english;
	String spanish;
	String french;
}

fn String Phrase.in(self, Language language)
{
	switch (language)
	{
		case ENGLISH: return self.english;
		case SPANISH: return self.spanish;
		case FRENCH: return self.french;
	}
}

// ------------------------------------------------------------------------------------- names the game doesn't have

<* The names of the items the generator makes. The English ones are world's (BRONZE_SCALE_NAME and the others). *>
const Phrase BRONZE_SCALE_NAME = { world::BRONZE_SCALE_NAME, "Escama de bronce", "Écaille de bronze" };
const Phrase LADDER_NAME = { world::LADDER_NAME, "Escalera", "Échelle" };
const Phrase ICE_TRAP_NAME = { world::ICE_TRAP_NAME, "Trampa de hielo", "Piège de glace" };
<* the English is archipelago_item::ITEM_NAME (spelled out: builds without Archipelago leave that module out) *>
const Phrase ARCHIPELAGO_ITEM_NAME = { "Archipelago Item", "Objeto de Archipelago", "Objet Archipelago" };
<* A key ring, boss key, map or compass as the hints and the scrubs name it: "Key Ring (Forest Temple)" *>
const Phrase KEY_RING_ITEM_NAME @local = { "Key Ring (%s)", "Llavero (%s)", "Trousseau de clés (%s)" };
const Phrase BOSS_KEY_ITEM_NAME @local = { "Boss Key (%s)", "Gran llave (%s)", "Grande clé (%s)" };
const Phrase MAP_ITEM_NAME @local = { "Map (%s)", "Mapa (%s)", "Carte (%s)" };
const Phrase COMPASS_ITEM_NAME @local = { "Compass (%s)", "Brújula (%s)", "Boussole (%s)" };

<* A progressive item's name, by its key (progressive.Chain.key). The English is the line's own display_name. *>
struct ProgressiveName @local
{
	String key;
	String spanish;
	String french;
}

const ProgressiveName[*] PROGRESSIVE_NAMES @local = {
	{ "Progressive_Ocarina", "Ocarina progresiva", "Ocarina progressif" },
	{ "Progressive_Hookshot", "Gancho progresivo", "Grappin progressif" },
	{ "Progressive_Strength", "Mejora de fuerza progresiva", "Amélioration de force progressive" },
	{ "Progressive_Scale", "Escama progresiva", "Écaille progressive" },
	{ "Progressive_Wallet", "Bolsa progresiva", "Bourse progressive" },
	{ "Progressive_BombBag", "Saco de bombas progresivo", "Sac de bombes progressif" },
	{ "Progressive_BulletBag", "Bolsa de semillas deku progresiva", "Sac de graines mojos progressif" },
	{ "Progressive_Quiver", "Carcaj progresivo", "Carquois progressif" },
};

<* The name of progressive line `chain` in `language`; its English display name for a line the table doesn't know. *>
fn String progressive_name(Chain* chain, Language language)
{
	foreach (name : PROGRESSIVE_NAMES)
	{
		if (name.key != chain.key) continue;
		return (Phrase){ chain.display_name, name.spanish, name.french }.in(language);
	}
	return chain.display_name;
}

// ------------------------------------------------------------------------------------------- one archive's texts

<*
 The game's own item and region names of one message archive, for the texts written into it. English archives (and
 every language without its own wording here) read nothing: their names are the World's, the American English ones,
 as they always were, so English seeds stay byte for byte the same.
*>
struct LanguageText
{
	Language language;
	<* item label base ("Item_Hookshot") -> its name, whitespace runs made one space (as World.item_text) *>
	HashMap{String, String} item_names;
	<* region folder ("FireTemple") -> its name *>
	HashMap{String, String} region_names;
	<* the archive's decompressed bytes, for a text built on one of its own (empty for English) *>
	char[] archive;
}

<* The texts of English (or of a language the randomizer writes in English). Needs no freeing. *>
fn LanguageText english() => { .language = ENGLISH };

<*
 The names of the archive `archive_name` whose (decompressed) bytes are `archive`, allocated with `allocator` (an
 arena: nothing is freed piece by piece). An archive without readable names gets none: then every name falls back
 to the English one.
*>
fn LanguageText load(Allocator allocator, char[] archive, String archive_name)
{
	LanguageText text = { .language = language_of_archive(archive_name) };
	if (text.language == ENGLISH) return text;
	text.archive = archive;
	text.item_names.init(allocator);
	text.region_names.init(allocator);
	sarc::Entry pouch;
	if (sarc::find_file(allocator, archive, "ActorMsg/PouchContent.msbt", &pouch) ?? false)
	{
		if (try names = msbt::parse(allocator, pouch.data))
		{
			names.@each(; String label, String name)
			{
				if (label.ends_with("_Name") && name.len > 0)
				{
					text.item_names.set(label[:label.len - "_Name".len], collapse_whitespace(allocator, name));
				}
			};
		}
	}
	sarc::Entry locations;
	if (sarc::find_file(allocator, archive, "LocationMsg/Location.msbt", &locations) ?? false)
	{
		if (try regions = msbt::parse(allocator, locations.data))
		{
			regions.@each(; String folder, String name)
			{
				if (name.len > 0) text.region_names.set(folder, name);
			};
		}
	}
	return text;
}

<* `text` with every run of whitespace made one space (names can hold line breaks), as World.load_text does. *>
fn String collapse_whitespace(Allocator allocator, String text) @local
{
	DString collapsed;
	collapsed.init(allocator, text.len + 1);
	bool space = false;
	foreach (character : text)
	{
		if (world::is_ascii_whitespace(character))
		{
			if (!space) collapsed.append(' ');
			space = true;
		}
		else
		{
			collapsed.append(character);
			space = false;
		}
	}
	return collapsed.str_view();
}

<* The name of region folder `folder` in this language: the archive's own, else World's English one. *>
fn String LanguageText.region_name(&self, World* game_world, String folder)
{
	if (self.language != ENGLISH)
	{
		if (try name = self.region_names.get(folder)) return name;
	}
	return game_world.region_name(folder);
}

<*
 The name of item `key` in this language, allocated with `allocator`. English: World.item_name. Otherwise the same
 rules with this archive's names and the Phrases for the generator's own items; an item the archive has no name for
 gets its English one.
*>
fn String LanguageText.item_name(&self, Allocator allocator, World* game_world, String key)
{
	if (self.language == ENGLISH) return game_world.item_name(allocator, key);
	if (try key_item = logic::key_item_of(key))
	{
		Phrase kind = key_item.ring ? KEY_RING_ITEM_NAME : BOSS_KEY_ITEM_NAME;
		String dungeon = self.region_name(game_world, logic::KEY_DUNGEONS[key_item.dungeon].folder);
		return string::format(allocator, kind.in(self.language), dungeon);
	}
	if (try map_item = logic::map_item_of(key))
	{
		Phrase kind = map_item.compass ? COMPASS_ITEM_NAME : MAP_ITEM_NAME;
		String dungeon = self.region_name(game_world, logic::MAP_DUNGEONS[map_item.dungeon].folder);
		return string::format(allocator, kind.in(self.language), dungeon);
	}
	if (key == progressive::BRONZE_SCALE_KEY) return BRONZE_SCALE_NAME.in(self.language).copy(allocator);
	if (key == logic::Item.LADDER.key()) return LADDER_NAME.in(self.language).copy(allocator);
	if (key == world::ICE_TRAP_KEY) return ICE_TRAP_NAME.in(self.language).copy(allocator);
	$if $feat(GOGGLES_ARCHIPELAGO):
		if (key == archipelago_item::ITEM_KEY) return ARCHIPELAGO_ITEM_NAME.in(self.language).copy(allocator);
	$endif
	Chain* chain = game_world.chain_of_progressive_item(key);
	if (chain) return progressive_name(chain, self.language).copy(allocator);
	sz? at = key.index_of_char('@');
	String base = key;
	if (try at) base = key[:at];
	foreach (prefix : world::ITEM_NAME_PREFIXES)
	{
		String? name = self.item_names.get(string::format(allocator, "%s%s", prefix, base));
		if (catch name) continue;
		if (try at) return string::format(allocator, "%s (%s)", name, self.region_name(game_world, key[at + 1..]));
		return name.copy(allocator);
	}
	return game_world.item_name(allocator, key);
}

<* The name of item `id` in this language (item_name). *>
fn String LanguageText.item_name_by_id(&self, Allocator allocator, World* game_world, ItemId id)
	=> self.item_name(allocator, game_world, game_world.items.name(id));
