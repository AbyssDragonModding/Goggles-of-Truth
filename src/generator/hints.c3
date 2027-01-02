// Gossip Stone hints. Translated from src/generator/hints.zig (frozen Zig reference 0.8.9).
//
// The hint kinds, their weights, the always/sometimes lists and the wording are Clawshot's
// (https://github.com/hiKareeem/Clawshot, src/clawshot/data/hints.toml and generate/hints.py, MIT License,
// Copyright (c) 2026 Kareem Albaba and the Clawshot contributors), which follow OoT Randomizer's Hints.py (MIT).
// The method is re-done on this randomizer's logic:
//
// - Stones. Every talking stone is an Obj_GossipStone_A_01 placement whose Name (GOSSIP_<AREA>_<NN>) is also the
//   label of its line in EventFlowMsg/GossipStone.msbt (one per language archive). Changing a stone's hint is
//   changing that one message.
// - Readable. A stone is read when its area is reachable (a stone placed in a grotto also needs the area's grotto
//   requirement). With "Mask of Truth required", only as child holding the Mask of Truth, and then no hint names
//   something needed to get the mask.
// - Where it matters. A hint naming a location goes only on a stone readable with that location's item withheld, so a
//   stone never needs the item it points at. Junk lines take the unreadable stones first.
// - Way of the Hero ("woth"): a shuffled location whose item the seed can't be finished without.
// - Barren ("foolish"): an area none of whose shuffled locations holds a required or major item.
// - Item / always / sometimes / random: a location (or area) and its item. Own-dungeon keys, maps and compasses are
//   never named.
//
// Only shuffled locations are hinted. The choices use their own random stream seeded from the seed, so placements
// are never changed.
//
// Memory: pass an arena (the generation arena, or patches.allocator): stones, hints, sweeps and texts are never freed
// piece by piece, as in Zig.
module goggles::generator::hints;
import goggles::formats::byml, goggles::formats::evfl, goggles::formats::sarc, goggles::formats::msbt;
import goggles::formats::zstd;
import goggles::logic::logic;
import goggles::game::world;
import goggles::generator::fill, goggles::generator::patchset, goggles::generator::flows, goggles::generator::translations;
import goggles::core::rng, goggles::core::progress, goggles::core::bytes;
import std::collections::list, std::collections::map, std::collections::set, std::sort;

const String STONE_ACTOR @local = "Obj_GossipStone_A_01";
const String GOSSIP_FLOW = "Event/EventFlow/GossipStone.bfevfl.zs";
const String GOSSIP_MESSAGES @local = "EventFlowMsg/GossipStone.msbt";
const String MASK_OF_TRUTH_ACTOR @local = "Armor_Child_Mask_Truth";
const String STONE_LABEL_PREFIX @local = "GOSSIP_";
<* characters a row and rows a page; the game's own stone lines fit these *>
const usz HINT_WIDTH @local = 60;
const usz HINT_ROWS @local = 2;

<* Hint.location when the hint names no location (Zig: null). *>
const usz NO_LOCATION = ~(usz)0;

enum Kind : char
{
	ALWAYS,
	WOTH,
	BARREN,
	ITEM,
	SOMETIMES,
	RANDOM,
	JUNK,
}

const String[7] KIND_NAMES @local = { "always", "woth", "barren", "item", "sometimes", "random", "junk" };

<* Zig's @tagName of the kind ("woth", "barren", ...): the spoiler prints it. *>
fn String Kind.tag_name(self) => KIND_NAMES[self.ordinal];

struct Weight @local
{
	Kind kind;
	double weight;
}

struct Distribution @local
{
	Weight[] weights;
	usz dungeon_woth_limit;
	usz dungeon_barren_limit;
	bool always;
}

const Weight[5] STRONG_WEIGHTS @local = {
	{ WOTH, 3.0 }, { BARREN, 3.0 }, { ITEM, 1.0 }, { SOMETIMES, 1.65 }, { RANDOM, 2.0 },
};
const Weight[1] USELESS_WEIGHTS @local = { { JUNK, 1.0 } };
const Weight[6] BALANCED_WEIGHTS @local = {
	{ WOTH, 3.5 }, { BARREN, 2.0 }, { ITEM, 5.0 }, { SOMETIMES, 4.5 }, { RANDOM, 6.0 }, { JUNK, 3.0 },
};

<*
 OoT Randomizer data/Hints/balanced.json and strong.json (entrance hints left out), via Clawshot; "useless": every
 stone a joke. Any other name is balanced.
*>
fn Distribution distribution_named(String name) @local
{
	if (name == "strong")
	{
		return { .weights = &STRONG_WEIGHTS, .dungeon_woth_limit = 2, .dungeon_barren_limit = 1, .always = true };
	}
	if (name == "useless")
	{
		return { .weights = &USELESS_WEIGHTS, .dungeon_woth_limit = 0, .dungeon_barren_limit = 0, .always = false };
	}
	return { .weights = &BALANCED_WEIGHTS, .dungeon_woth_limit = 2, .dungeon_barren_limit = 1, .always = true };
}

<* OoT Randomizer's always / sometimes hint locations, by this randomizer's location names. *>
const String[7] ALWAYS_NAMES @local = {
	"Song from Ocarina of Time", "HF Ocarina of Time", "DMT Biggoron", "Kak 30 Gold Skulltula Reward",
	"Kak 40 Gold Skulltula Reward", "Kak 50 Gold Skulltula Reward", "ZR Frogs Song Game",
};
const String[18] SOMETIMES_NAMES @local = {
	"Song from Royal Familys Tomb", "Sheik in Forest", "Sheik at Temple", "Sheik in Crater",
	"Sheik in Ice Cavern", "Sheik in Kakariko", "Sheik at Colossus", "Market Big Poe Bottle",
	"Kak 20 Gold Skulltula Reward", "Kak Anju as Child", "GC Darunias Joy", "LW Skull Kid",
	"LW Target in Woods", "LH Lab Dive", "HC Great Fairy Reward", "OGC Great Fairy Reward",
	"ZR Frogs Bug Game", "GF Horseback Archery",
};

const Phrase[8] JUNK_LINES @local = {
	{ "They say this stone has nothing to tell you today.",
	  "Dicen que esta piedra no tiene nada que contarte hoy.",
	  "On dit que cette pierre n'a rien à vous dire aujourd'hui." },
	{ "They say a stone never forgets, but it rarely remembers anything useful.",
	  "Dicen que una piedra nunca olvida, pero rara vez recuerda algo útil.",
	  "On dit qu'une pierre n'oublie jamais, mais qu'elle se souvient rarement de quoi que ce soit d'utile." },
	{ "They say the owl knows every road, if only he would stop talking about them.",
	  "Dicen que el búho conoce todos los caminos, si tan solo dejara de hablar de ellos.",
	  "On dit que le hibou connaît tous les chemins, s'il voulait bien arrêter d'en parler." },
	{ "They say the Kokiri never grow up, but their pranks keep getting bigger.",
	  "Dicen que los kokiri nunca crecen, pero sus travesuras son cada vez más grandes.",
	  "On dit que les Kokiris ne grandissent jamais, mais que leurs farces, elles, grandissent." },
	{ "They say the cuccos remember every hero who ever struck one.",
	  "Dicen que los cucos recuerdan a cada héroe que les ha pegado.",
	  "On dit que les cocottes se souviennent de chaque héros qui en a frappé une." },
	{ "They say Song of Time blocks are patient. Very, very patient.",
	  "Dicen que los bloques de la Canción del Tiempo son pacientes. Muy, muy pacientes.",
	  "On dit que les blocs du Chant du temps sont patients. Très, très patients." },
	{ "They say a hero who reads every stone has read too many stones.",
	  "Dicen que un héroe que lee todas las piedras ha leído demasiadas piedras.",
	  "On dit qu'un héros qui lit toutes les pierres a lu trop de pierres." },
	{ "They say the Gold Skulltulas count every token you take.",
	  "Dicen que las skulltulas doradas cuentan cada símbolo que les quitas.",
	  "On dit que les Skulltulas d'or comptent chaque crâne que vous prenez." },
};

// The hint sentences: an area, a location or an item between each %s%s%s (the highlight markers around it). In
// Spanish and French an item comes after a colon, so no article has to agree with it; an area gets its article from
// AREA_ARTICLES.
const Phrase HOLDS_ITEM_SENTENCE @local = {
	"They say %s%s%s holds the %s%s%s.", "Dicen que %s%s%s guarda este objeto: %s%s%s.", "On dit que %s%s%s renferme cet objet : %s%s%s." };
const Phrase WOTH_SENTENCE @local = {
	"They say %s%s%s holds something the hero cannot do without.",
	"Dicen que %s%s%s guarda algo imprescindible para el héroe.",
	"On dit que %s%s%s renferme quelque chose d'indispensable au héros." };
const Phrase BARREN_SENTENCE @local = {
	"They say searching %s%s%s would only waste the hero's time.",
	"Dicen que registrar %s%s%s solo le haría perder el tiempo al héroe.",
	"On dit que fouiller %s%s%s ne ferait que perdre le temps du héros." };
const Phrase HIDES_ITEM_SENTENCE @local = {
	"They say %s%s%s hides the %s%s%s.", "Dicen que %s%s%s esconde este objeto: %s%s%s.", "On dit que %s%s%s cache cet objet : %s%s%s." };
const Phrase SOMEWHERE @local = { "somewhere", "algún lugar", "quelque part" };
<* the one hint area that is no region of its own *>
const Phrase OUTSIDE_GANON_CASTLE @local = {
	"outside Ganon's Castle", "los alrededores del castillo de Ganondorf", "les abords du château de Ganondorf" };

<* The article a region's Spanish or French name takes in a hint ("el Templo del Fuego"), by the name as the game's
   archives spell it (the European and the American ones). A name not listed gets none. *>
struct AreaArticle @local
{
	Language language;
	String name;
	String article;
}

const AreaArticle[*] AREA_ARTICLES @local = {
	{ SPANISH, "Castillo de Hyrule", "el " }, { SPANISH, "Fortaleza gerudo", "la " },
	{ SPANISH, "Bosque Perdido", "el " }, { SPANISH, "Coloso del desierto", "el " },
	{ SPANISH, "Cueva de los dodongos", "la " }, { SPANISH, "Llanura de Hyrule", "la " },
	{ SPANISH, "Fondo del pozo", "el " }, { SPANISH, "Cementerio", "el " },
	{ SPANISH, "Río Zora", "el " }, { SPANISH, "Desierto encantado", "el " },
	{ SPANISH, "Templo del Espíritu", "el " }, { SPANISH, "Castillo de Ganondorf", "el " },
	{ SPANISH, "Bosque Kokiri", "el " }, { SPANISH, "Fuente Zora", "la " },
	{ SPANISH, "Templo del Bosque", "el " }, { SPANISH, "Centro de entrenamiento gerudo", "el " },
	{ SPANISH, "Gran Árbol Deku", "el " }, { SPANISH, "Caverna de hielo", "la " },
	{ SPANISH, "Aldea Kakariko", "la " }, { SPANISH, "Santuario del bosque", "el " },
	{ SPANISH, "Tripa de Jabu-Jabu", "la " }, { SPANISH, "Entrañas de Jabu-Jabu", "las " },
	{ SPANISH, "Lago Hylia", "el " }, { SPANISH, "Templo del Tiempo", "el " },
	{ SPANISH, "Templo del Agua", "el " }, { SPANISH, "Interior del castillo de Ganondorf", "el " },
	{ SPANISH, "Templo del Fuego", "el " }, { SPANISH, "Valle Gerudo", "el " },
	{ SPANISH, "Ciudad Goron", "la " }, { SPANISH, "Rancho Lon Lon", "el " },
	{ SPANISH, "Ciudadela de Hyrule", "la " }, { SPANISH, "Templo de las Sombras", "el " },
	{ SPANISH, "Cráter de la Montaña de la Muerte", "el " }, { SPANISH, "Sendero de la Montaña de la Muerte", "el " },
	{ SPANISH, "Región de los zora", "la " },
	{ FRENCH, "Château d'Hyrule", "le " }, { FRENCH, "Forteresse Gerudo", "la " },
	{ FRENCH, "Bois Perdus", "les " }, { FRENCH, "Forêt des Méandres", "la " },
	{ FRENCH, "Colosse de la Déesse maléfique", "le " }, { FRENCH, "Caverne Dodongo", "la " },
	{ FRENCH, "Plaine d'Hyrule", "la " }, { FRENCH, "Fond du puits", "le " },
	{ FRENCH, "Cimetière", "le " }, { FRENCH, "Rivière Zora", "la " },
	{ FRENCH, "Désert des Mirages", "le " }, { FRENCH, "Temple de l'Esprit", "le " },
	{ FRENCH, "Château de Ganondorf", "le " }, { FRENCH, "Forêt Kokiri", "la " },
	{ FRENCH, "Fontaine Zora", "la " }, { FRENCH, "Temple de la Forêt", "le " },
	{ FRENCH, "Gymnase Gerudo", "le " }, { FRENCH, "Vénérable Arbre Mojo", "le " },
	{ FRENCH, "Caverne Polaire", "la " }, { FRENCH, "Village de Cocorico", "le " },
	{ FRENCH, "Sanctuaire de la Forêt", "le " }, { FRENCH, "Ventre du grand Jabu-Jabu", "le " },
	{ FRENCH, "Lac Hylia", "le " }, { FRENCH, "Temple du Temps", "le " },
	{ FRENCH, "Temple de l'Eau", "le " }, { FRENCH, "Intérieur du château de Ganondorf", "l'" },
	{ FRENCH, "Temple du Feu", "le " }, { FRENCH, "Vallée Gerudo", "la " },
	{ FRENCH, "Village Goron", "le " }, { FRENCH, "Ranch Lon Lon", "le " },
	{ FRENCH, "Citadelle d'Hyrule", "la " }, { FRENCH, "Temple de l'Ombre", "le " },
	{ FRENCH, "Montagne de la Mort - Cratère", "la " }, { FRENCH, "Montagne de la Mort - Sentier", "la " },
	{ FRENCH, "Cratère du mont de la Mort", "le " }, { FRENCH, "Chemin du mont de la Mort", "le " },
	{ FRENCH, "Domaine Zora", "le " }, { FRENCH, "Domaine des Zoras", "le " },
};

struct Pair @local
{
	String key;
	String value;
}

<*
 Hint areas: a location's dungeon, else its region (stage folder), else by its name. The remake keeps Lake Hylia in
 the Hyrule Field stages, so its stage spots are hinted as Hyrule Field. The order is the Checklist tab's area order.
*>
const Pair[35] AREA_NAMES @local = {
	{ "KokiriForest", "Kokiri Forest" }, { "LostWood", "the Lost Woods" },
	{ "SacredForestMeadow", "the Sacred Forest Meadow" }, { "HyruleField", "Hyrule Field" },
	{ "LonLonRanch", "Lon Lon Ranch" }, { "Market", "the Market" },
	{ "TimeTemple", "the Temple of Time" }, { "HyruleCastle", "Hyrule Castle" },
	{ "OutsideGanonCastle", "outside Ganon's Castle" }, { "KakarikoVillage", "Kakariko Village" },
	{ "Graveyard", "the Graveyard" }, { "DeathMountainTrail", "Death Mountain Trail" },
	{ "GoronCity", "Goron City" }, { "DeathMountainCrater", "Death Mountain Crater" },
	{ "ZoraRiver", "Zora's River" }, { "ZoraDomain", "Zora's Domain" },
	{ "ZoraFountain", "Zora's Fountain" }, { "LakeHylia", "Lake Hylia" },
	{ "GerudoValley", "Gerudo Valley" }, { "GerudoFortress", "Gerudo's Fortress" },
	{ "HountedWasteland", "the Haunted Wasteland" }, { "DesertColossus", "the Desert Colossus" },
	{ "InsideTheDekuTree", "the Deku Tree" }, { "DodongoCavern", "Dodongo's Cavern" },
	{ "InsideJabuJabuBelly", "Jabu-Jabu's Belly" }, { "ForestTemple", "the Forest Temple" },
	{ "FireTemple", "the Fire Temple" }, { "WaterTemple", "the Water Temple" },
	{ "ShadowTemple", "the Shadow Temple" }, { "SpiritTemple", "the Spirit Temple" },
	{ "BottomOfTheWell", "the Bottom of the Well" }, { "IceCavern", "the Ice Cavern" },
	{ "GerudoTrainingGround", "the Gerudo Training Ground" }, { "InsideGanonCastle", "Ganon's Castle" },
	{ "GanonCastle", "Ganon's Castle" },
};

const String[13] DUNGEON_AREAS @local = {
	"InsideTheDekuTree", "DodongoCavern", "InsideJabuJabuBelly", "ForestTemple", "FireTemple",
	"WaterTemple", "ShadowTemple", "SpiritTemple", "BottomOfTheWell", "IceCavern",
	"GerudoTrainingGround", "InsideGanonCastle", "GanonCastle",
};

<* locations without a stage (events): exact names first, then name prefixes *>
const Pair[22] NAME_AREAS @local = {
	{ "Queen Gohma (Kokiri Emerald)", "InsideTheDekuTree" }, { "King Dodongo (Goron Ruby)", "DodongoCavern" },
	{ "Barinade (Zora Sapphire)", "InsideJabuJabuBelly" }, { "Phantom Ganon (Forest Medallion)", "ForestTemple" },
	{ "Volvagia (Fire Medallion)", "FireTemple" }, { "Morpha (Water Medallion)", "WaterTemple" },
	{ "Bongo Bongo (Shadow Medallion)", "ShadowTemple" }, { "Twinrova (Spirit Medallion)", "SpiritTemple" },
	{ "Rauru (Light Medallion)", "TimeTemple" }, { "Song from Impa", "HyruleCastle" },
	{ "Song from Malon", "LonLonRanch" }, { "Song from Saria", "SacredForestMeadow" },
	{ "Song from Royal Familys Tomb", "Graveyard" }, { "Song from Windmill", "KakarikoVillage" },
	{ "Song from Ocarina of Time", "HyruleField" }, { "Sheik in Forest", "SacredForestMeadow" },
	{ "Sheik in Crater", "DeathMountainCrater" }, { "Sheik in Ice Cavern", "IceCavern" },
	{ "Sheik in Kakariko", "KakarikoVillage" }, { "Sheik at Colossus", "DesertColossus" },
	{ "Sheik at Temple", "TimeTemple" }, { "King Zora Thawed", "ZoraDomain" },
};

<* dungeon-name prefixes first, then the area prefixes *>
const Pair[30] PREFIX_AREAS @local = {
	{ "Dodongo Cavern ", "DodongoCavern" }, { "Fire Temple ", "FireTemple" },
	{ "Forest Temple ", "ForestTemple" }, { "Lord Jabu-Jabu's Belly ", "InsideJabuJabuBelly" },
	{ "Great Deku Tree ", "InsideTheDekuTree" }, { "Shadow Temple ", "ShadowTemple" },
	{ "Spirit Temple ", "SpiritTemple" }, { "Water Temple ", "WaterTemple" },
	{ "Kak ", "KakarikoVillage" }, { "DMT ", "DeathMountainTrail" },
	{ "DMC ", "DeathMountainCrater" }, { "GC ", "GoronCity" },
	{ "GF ", "GerudoFortress" }, { "Hideout ", "GerudoFortress" },
	{ "HC ", "HyruleCastle" }, { "OGC ", "OutsideGanonCastle" },
	{ "HF ", "HyruleField" }, { "LH ", "LakeHylia" },
	{ "LLR ", "LonLonRanch" }, { "LW ", "LostWood" },
	{ "Market ", "Market" }, { "ToT ", "TimeTemple" },
	{ "ZD ", "ZoraDomain" }, { "ZF ", "ZoraFountain" },
	{ "ZR ", "ZoraRiver" }, { "Graveyard ", "Graveyard" },
	{ "Colossus ", "DesertColossus" }, { "KF ", "KokiriForest" },
	{ "SFM ", "SacredForestMeadow" }, { "GV ", "GerudoValley" },
};

<* Stage folder -> area the label's middle part names *>
const Pair[18] LABEL_AREAS @local = {
	{ "DEATH_MOUNTAIN_CRATER", "DeathMountainCrater" }, { "DEATH_MOUNTAIN_TRAIL", "DeathMountainTrail" },
	{ "DESERT_COLOSSUS", "DesertColossus" }, { "DODONGO_CAVERN", "DodongoCavern" },
	{ "GERUDO_VALLEY", "GerudoValley" }, { "GORON_CITY", "GoronCity" },
	{ "GRAVEYARD", "Graveyard" }, { "HYRULE_CASTLE", "HyruleCastle" },
	{ "HYRULE_FIELD", "HyruleField" }, { "HYRULE_MARKET", "Market" },
	{ "KAKARIKO_VILLAGE", "KakarikoVillage" }, { "KOKIRI_FOREST", "KokiriForest" },
	{ "LAKE_HYLIA", "HyruleField" }, { "LOST_WOOD", "LostWood" },
	{ "SACRED_FOREST_MEADOW", "SacredForestMeadow" }, { "ZORA_DOMAIN", "ZoraDomain" },
	{ "ZORA_FOUNTAIN", "ZoraFountain" }, { "ZORA_RIVER", "ZoraRiver" },
};

<* The value of `key` in `table`, or a null String. Zig: lookup. *>
fn String lookup(Pair[] table, String key) @local
{
	foreach (pair : table) if (pair.key == key) return pair.value;
	return {};
}

<*
 Stones whose stage folder is not their area's but stand in the open (Lake Hylia is part of the Hyrule Field stages;
 the Lost Woods bridge stone is also placed in the Kokiri Forest files). Any other such stone is in a grotto.
*>
fn bool open_air_elsewhere(String folder, String middle) @local
{
	return (folder == "HyruleField" && middle == "LAKE_HYLIA") || (folder == "KokiriForest" && middle == "LOST_WOOD");
}

<* The hint area of a location (a stage folder or dungeon name), or a null String. Zig: areaOf. *>
fn String area_of(Location* loc)
{
	if (loc.has_dungeon()) return loc.dungeon;
	if (loc.has_region()) return loc.region;
	return area_of_location_name(loc.name);
}

<*
 The hint area of a location known only by its name (an event, or a spoiler log read without the scanned game):
 its exact name first, then its name's prefix ("KF ", "Fire Temple "). A null String when the name says nothing.
 Zig: areaOfLocationName.
*>
fn String area_of_location_name(String location_name)
{
	String exact = lookup(&NAME_AREAS, location_name);
	if (exact.ptr != null) return exact;
	foreach (pair : PREFIX_AREAS) if (location_name.starts_with(pair.key)) return pair.value;
	return {};
}

<*
 An area's name in a Spanish or French sentence, with its article ("el Templo del Fuego"): the region's name as
 `language`'s archive spells it. Both Ganon's Castle areas are the castle, as in English. English: area_name.
*>
fn String area_name_in(Allocator allocator, World* game_world, LanguageText* language, String area)
{
	if (language.language == ENGLISH) return area_name(area);
	if (area.ptr == null) return SOMEWHERE.in(language.language);
	if (area == "OutsideGanonCastle") return OUTSIDE_GANON_CASTLE.in(language.language);
	String folder = area == "InsideGanonCastle" ? "GanonCastle" : area;
	String? name = language.region_names.get(folder);
	if (catch name) return area_name(area);
	foreach (article : AREA_ARTICLES)
	{
		if (article.language == language.language && article.name == name) return string::format(allocator, "%s%s", article.article, name);
	}
	return name;
}

<* An area's name in a sentence ("the Lost Woods"); "somewhere" for a null String, the key itself when unknown. *>
fn String area_name(String area)
{
	if (area.ptr == null) return "somewhere";
	String name = lookup(&AREA_NAMES, area);
	return name.ptr != null ? name : area;
}

<*
 Where hint area `area` comes in the hint area table (roughly the order a run visits them); an area the table
 doesn't name comes after all of them. The Checklist tab lists its areas in this order. Zig: areaRank.
*>
fn usz area_rank(String area)
{
	foreach (usz index, pair : AREA_NAMES) if (pair.key == area) return index;
	return AREA_NAMES.len;
}

fn bool is_dungeon_area(String area) @local => flows::contains(&DUNGEON_AREAS, area);

// ------------------------------------------------------------------------------------------------- stones

struct StoneFolder @local
{
	String folder;
	Ages ages;
}

struct Stone @local
{
	String label;
	<* stage folder -> the ages it is placed for *>
	List{StoneFolder} folders;
}

fn int compare_stone(Stone x, Stone y) @local => fill::compare_bytes(x.label, y.label);

<*
 Every talking stone, by label, sorted by label. Zig: scanStones.

 @return? world::GAME_FILES, bytes::INVALID_DATA
*>
fn Stone[]? scan_stones(Allocator allocator, World* game_world) @local
{
	List{Stone} stones;
	stones.init(allocator);
	String[]? banc = game_world.files.list_dir(allocator, "Banc");
	if (catch banc) return world::GAME_FILES~;
	foreach (folder : banc)
	{
		String sub = string::format(allocator, "Banc/%s", folder);
		if (!game_world.files.is_dir(sub)) continue;
		String[]? names = game_world.files.list_dir(allocator, sub);
		if (catch names) return world::GAME_FILES~;
		foreach (file_name : names)
		{
			if (!file_name.ends_with(".bcett.byml.zs")) continue;
			// one stage file at a time: its bytes and parsed tree are scratch (Zig reset an arena per file)
			@pool()
			{
				String rel = string::tformat("Banc/%s/%s", folder, file_name);
				zstd::Decompressed decompressed = game_world.read_zs(tmem, rel)!;
				if (!((String)decompressed.data).contains(STONE_ACTOR)) continue;
				Ages ages;
				if (file_name.contains("_Child_"))
				{
					ages = { .child = true };
				}
				else if (file_name.contains("_Adult_"))
				{
					ages = { .adult = true };
				}
				else
				{
					ages = { .child = true, .adult = true };
				}
				Dict* root = byml::load_dict(tmem, decompressed.data)!;
				byml::Array*? actors = root.get_array("Actors");
				if (catch actors) continue;
				foreach (value : actors.items)
				{
					Dict*? actor = value.as_dict();
					if (catch actor) continue;
					if ((actor.get_string("Gyaml") ?? "") != STONE_ACTOR) continue;
					String? label_text = actor.get_string("Name");
					if (catch label_text) continue;
					if (label_text.len == 0) continue;
					Stone* stone = null;
					foreach (&existing : stones) if (existing.label == label_text) stone = existing;
					if (stone == null)
					{
						Stone fresh = { .label = label_text.copy(allocator) };
						fresh.folders.init(allocator);
						stones.push(fresh);
						stone = &stones[stones.len() - 1];
					}
					bool found = false;
					foreach (&placed : stone.folders)
					{
						if (placed.folder == folder)
						{
							placed.ages.child = placed.ages.child || ages.child;
							placed.ages.adult = placed.ages.adult || ages.adult;
							found = true;
						}
					}
					if (!found) stone.folders.push({ .folder = folder, .ages = ages });
				}
			};
		}
	}
	mergesort(stones.array_view(), &compare_stone, buffer_allocator: allocator);
	return stones.array_view();
}

<* Is stone `stone` readable in state `s`? Zig: stoneReadable. *>
fn bool stone_readable(Stone* stone, State* s, bool mask) @local
{
	if (mask && !(s.is(HF_CHILD) && logic::mask_shop_lends_mask_of_truth(s))) return false;
	String after = stone.label[STONE_LABEL_PREFIX.len..];
	String middle = after;
	if (try underscore = after.rindex_of_char('_')) middle = after[:underscore];
	foreach (&placed : stone.folders)
	{
		if (placed.folder == "DodongoCavern")
		{
			if ((s.is(DMT_CHILD) || s.is(ADULT)) && (logic::bombs(s) || s.has(HAMMER))) return true;
			continue;
		}
		Region? region = logic::region_by_name(placed.folder);
		if (catch region) continue;
		String label_area = lookup(&LABEL_AREAS, middle);
		bool grotto = !(label_area.ptr != null && label_area == placed.folder) && !open_air_elsewhere(placed.folder, middle);
		if (placed.ages.child && logic::region_access(s, region, CHILD) && (!grotto || logic::region_extra(s, region, CHILD))) return true;
		if (placed.ages.adult && logic::region_access(s, region, ADULT) && (!grotto || logic::region_extra(s, region, ADULT))) return true;
	}
	return false;
}

// -------------------------------------------------------------------------------------------------- choosing

struct Hint
{
	String label;
	Kind kind;
	<* the hint area (a null String: none) *>
	String area;
	<* index into world.locations (NO_LOCATION: none) *>
	usz location;
	<* the item named (fill::NO_ITEM: none) *>
	ItemId item;
	<* the junk line (JUNK hints) *>
	usz line;
}

<* A hint with Zig's field defaults: no area, location or item, line 0. *>
fn Hint new_hint(String label, Kind kind) @local
{
	return { .label = label, .kind = kind, .location = NO_LOCATION, .item = fill::NO_ITEM };
}

const usz NONE_KEY @local = ~(usz)0;

<* Sweeps of the seed's placements, each with at most one location's item withheld (cached). Zig: Searches. *>
struct Searches @local
{
	Allocator allocator;
	Filler* filler;
	ItemId[] contents;
	<*
	 Each state has an allocation of its own: callers keep the pointer `get` returns (Chooser.full) while later
	 searches add entries, and a map growing moves the values it holds.
	*>
	HashMap{usz, State*} cache;
}

fn State* Searches.get(&self, usz without)
{
	usz key = NONE_KEY;
	if (without != NO_LOCATION)
	{
		ItemId item = self.contents[without];
		if (item != fill::NO_ITEM && logic::is_progression(item)) key = without;
	}
	if (try found = self.cache.get(key)) return found;
	ItemId[] items = alloc::clone_slice(self.allocator, self.contents);
	if (key != NONE_KEY) items[key] = fill::NO_ITEM;
	Sweep result = self.filler.sweep({}, items);
	State* state = alloc::new(self.allocator, State);
	*state = result.state;
	self.cache.set(key, state);
	return state;
}

fn bool Searches.won(&self, usz without) => self.get(without).is(WIN);

fn bool is_major(World* game_world, ItemId item) @local
{
	String name = game_world.items.name(item);
	return logic::is_progression(item) && !name.contains_char('@') && name != "Token_Gold";
}

fn bool worth_naming(World* game_world, ItemId item) @local
{
	String name = game_world.items.name(item);
	return !name.contains_char('@') && name != "Token_Gold" && (logic::is_progression(item) || name.starts_with("Heart_"));
}

struct AreaLocations @local
{
	String area;
	List{usz} locations;
}

fn int compare_area_locations(AreaLocations x, AreaLocations y) @local => fill::compare_bytes(x.area, y.area);

struct Chooser @local
{
	Allocator allocator;
	World* world;
	Stone[] stones;
	bool mask;
	Rng rng;
	Searches searches;
	State* full;
	List{usz} free;
	List{Hint} hints;
	<* per location: its hint area (null String: none or not a placed shuffled location) *>
	String[] area;
	HashSet{usz} hinted_locations;
	HashSet{String} hinted_areas;
	HashSet{ItemId} hinted_items;
	usz dungeon_woth;
	usz dungeon_barren;
	Distribution limits;
	List{usz} required;
	List{AreaLocations} by_area;
	usz[JUNK_LINES.len] junk_order;
}

fn ItemId Chooser.contents(&self, usz loc) => self.searches.contents[loc];

<* Puts a hint on the first free stone readable with `location`'s item withheld (or the full state). *>
fn bool Chooser.place(&self, Kind kind, usz location, String area)
{
	State* state = location != NO_LOCATION ? self.searches.get(location) : self.full;
	foreach (usz k, stone : self.free)
	{
		if (stone_readable(&self.stones[stone], state, self.mask))
		{
			self.free.remove_at((sz)k);
			Hint hint = new_hint(self.stones[stone].label, kind);
			hint.area = area;
			hint.location = location;
			if (location != NO_LOCATION) hint.item = self.contents(location);
			self.hints.push(hint);
			return true;
		}
	}
	return false;
}

<* Removes and returns a random entry of `candidates` (Zig: orderedRemove(rng.below(len))). *>
fn usz Chooser.take_random(&self, List{usz}* candidates)
{
	usz pick = self.rng.below((usz)candidates.len());
	usz taken = (*candidates)[(sz)pick];
	candidates.remove_at((sz)pick);
	return taken;
}

fn bool Chooser.location_hint(&self, Kind kind, usz[] candidates_in)
{
	List{usz} candidates;
	candidates.init(self.allocator);
	foreach (l : candidates_in)
	{
		if (self.hinted_locations.contains(l)) continue;
		if (kind == ITEM && self.hinted_items.contains(self.contents(l))) continue;
		candidates.push(l);
	}
	while (candidates.len() > 0)
	{
		usz l = self.take_random(&candidates);
		self.hinted_locations.add(l);
		if (self.place(kind, l, self.area[l]))
		{
			if (kind == ITEM) self.hinted_items.add(self.contents(l));
			return true;
		}
	}
	return false;
}

fn bool Chooser.woth(&self)
{
	List{usz} candidates;
	candidates.init(self.allocator);
	foreach (l : self.required)
	{
		String a = self.area[l];
		if (a.ptr == null) continue;
		if (self.hinted_areas.contains(a)) continue;
		if (is_dungeon_area(a) && self.dungeon_woth >= self.limits.dungeon_woth_limit) continue;
		candidates.push(l);
	}
	while (candidates.len() > 0)
	{
		usz l = self.take_random(&candidates);
		if (self.place(WOTH, l, self.area[l]))
		{
			self.hinted_locations.add(l);
			self.hinted_areas.add(self.area[l]);
			if (is_dungeon_area(self.area[l])) self.dungeon_woth++;
			return true;
		}
	}
	return false;
}

fn bool contains_index(usz[] values, usz value) @local
{
	foreach (v : values) if (v == value) return true;
	return false;
}

fn bool Chooser.barren(&self)
{
	List{String} areas;
	areas.init(self.allocator);
	List{double} weights;
	weights.init(self.allocator);
	foreach (&entry : self.by_area)
	{
		if (self.hinted_areas.contains(entry.area)) continue;
		if (is_dungeon_area(entry.area) && self.dungeon_barren >= self.limits.dungeon_barren_limit) continue;
		bool useful = false;
		foreach (l : entry.locations)
		{
			if (contains_index(self.required.array_view(), l) || is_major(self.world, self.contents(l))) useful = true;
		}
		if (useful) continue;
		areas.push(entry.area);
		weights.push((double)entry.locations.len());
	}
	if (areas.len() == 0) return false;
	String a = areas[(sz)self.rng.weighted(weights.array_view())];
	if (!self.place(BARREN, NO_LOCATION, a)) return false;
	self.hinted_areas.add(a);
	if (is_dungeon_area(a)) self.dungeon_barren++;
	return true;
}

fn void Chooser.junk(&self)
{
	// the unreadable stones get the jokes first
	usz pick = 0;
	foreach (usz k, stone : self.free)
	{
		if (!stone_readable(&self.stones[stone], self.full, self.mask))
		{
			pick = k;
			break;
		}
	}
	usz stone = self.free[(sz)pick];
	self.free.remove_at((sz)pick);
	usz n = 0;
	foreach (hint : self.hints) if (hint.kind == JUNK) n++;
	Hint hint = new_hint(self.stones[stone].label, JUNK);
	hint.line = self.junk_order[n % JUNK_LINES.len];
	self.hints.push(hint);
}

fn int compare_weight(Weight x, Weight y) @local => fill::compare_bytes(x.kind.tag_name(), y.kind.tag_name());
fn int compare_hint(Hint x, Hint y) @local => fill::compare_bytes(x.label, y.label);

<*
 One Hint per stone, in label order. `filler` is the seed's successful fill. Everything lives in `allocator` (an
 arena). Zig: choose.

 @return? world::GAME_FILES, bytes::INVALID_DATA
*>
fn Hint[]? choose(Allocator allocator, World* game_world, Plan* plan, Filler* filler, String seed, String distribution_name, bool mask)
{
	Distribution dist = distribution_named(distribution_name);
	Stone[] stones = scan_stones(allocator, game_world)!;
	if (stones.len == 0) return {};

	String seed_text = string::format(allocator, "ootr-remake hints %s", seed);
	Chooser c = {
		.allocator = allocator,
		.world = game_world,
		.stones = stones,
		.mask = mask,
		.rng = rng::from_text(seed_text),
		.searches = { .allocator = allocator, .filler = filler, .contents = filler.contents() },
		.area = alloc::new_array(allocator, String, game_world.locations.len()),
		.limits = dist,
	};
	c.searches.cache.init(allocator);
	c.free.init(allocator);
	c.hints.init(allocator);
	c.hinted_locations.init(allocator);
	c.hinted_areas.init(allocator);
	c.hinted_items.init(allocator);
	c.required.init(allocator);
	c.by_area.init(allocator);
	c.full = c.searches.get(NO_LOCATION);
	for (usz i = 0; i < stones.len; i++) c.free.push(i);
	c.rng.shuffle(c.free.array_view());

	// the shuffled locations that got a placement, in plan order
	List{usz} shuffled;
	shuffled.init(allocator);
	foreach (l : plan.shuffled) if (filler.placed[l] != fill::NO_ITEM) shuffled.push(l);
	foreach (l : shuffled) c.area[l] = area_of(&game_world.locations[(sz)l]);

	if (c.searches.won(NO_LOCATION))
	{
		foreach (l : shuffled)
		{
			ItemId item = c.contents(l);
			if (!logic::is_progression(item) || game_world.items.name(item).contains_char('@')) continue;
			if (!c.searches.won(l)) c.required.push(l);
		}
	}
	HashSet{usz} before_mask;
	before_mask.init(allocator);
	if (mask && logic::mask_shop_lends_mask_of_truth(c.full))
	{
		foreach (l : shuffled)
		{
			if (logic::is_progression(c.contents(l)) && !logic::mask_shop_lends_mask_of_truth(c.searches.get(l))) before_mask.add(l);
		}
		List{usz} kept;
		kept.init(allocator);
		foreach (l : c.required) if (!before_mask.contains(l)) kept.push(l);
		c.required = kept;
	}
	foreach (l : shuffled)
	{
		String a = c.area[l];
		if (a.ptr == null) continue;
		bool found = false;
		foreach (&entry : c.by_area)
		{
			if (entry.area == a)
			{
				entry.locations.push(l);
				found = true;
			}
		}
		if (!found)
		{
			AreaLocations fresh = { .area = a };
			fresh.locations.init(allocator);
			fresh.locations.push(l);
			c.by_area.push(fresh);
		}
	}
	mergesort(c.by_area.array_view(), &compare_area_locations, buffer_allocator: allocator);

	List{usz} named;
	named.init(allocator);
	foreach (l : shuffled)
	{
		if (worth_naming(game_world, c.contents(l)) && !before_mask.contains(l)) named.push(l);
	}
	List{usz} always;
	always.init(allocator);
	List{usz} sometimes;
	sometimes.init(allocator);
	List{usz} majors;
	majors.init(allocator);
	foreach (name : ALWAYS_NAMES)
	{
		foreach (l : named) if (game_world.locations[(sz)l].name == name) always.push(l);
	}
	foreach (name : SOMETIMES_NAMES)
	{
		foreach (l : named) if (game_world.locations[(sz)l].name == name) sometimes.push(l);
	}
	foreach (l : named) if (is_major(game_world, c.contents(l))) majors.push(l);
	foreach (usz i, &j : c.junk_order) *j = i;
	c.rng.shuffle(c.junk_order[..]);

	if (dist.always)
	{
		foreach (l : always)
		{
			if (c.free.len() > 0 && !c.hinted_locations.contains(l))
			{
				c.hinted_locations.add(l);
				c.place(ALWAYS, l, c.area[l]);
			}
		}
	}
	// the hint kinds by weight, in name order; a kind that runs out is dropped
	List{Weight} kinds;
	kinds.init(allocator);
	foreach (w : dist.weights) if (w.weight > 0) kinds.push(w);
	mergesort(kinds.array_view(), &compare_weight, buffer_allocator: allocator);
	while (c.free.len() > 0 && kinds.len() > 0)
	{
		List{double} weights;
		weights.init(allocator);
		foreach (k : kinds) weights.push(k.weight);
		usz pick = c.rng.weighted(weights.array_view());
		bool ok;
		switch (kinds[(sz)pick].kind)
		{
			case WOTH: ok = c.woth();
			case BARREN: ok = c.barren();
			case ITEM: ok = c.location_hint(ITEM, majors.array_view());
			case SOMETIMES: ok = c.location_hint(SOMETIMES, sometimes.array_view());
			case RANDOM: ok = c.location_hint(RANDOM, named.array_view());
			case JUNK:
				c.junk();
				ok = true;
			case ALWAYS: ok = false;
		}
		if (!ok) kinds.remove_at((sz)pick);
	}
	while (c.free.len() > 0) c.junk();

	mergesort(c.hints.array_view(), &compare_hint, buffer_allocator: allocator);
	return c.hints.array_view();
}

<* The hint's sentence. `marked`: names between \x01 and \x02 (shown in the highlight colour). Zig: text. *>
fn String text(Allocator allocator, World* game_world, Hint hint, bool marked)
{
	if (hint.kind == JUNK) return JUNK_LINES[hint.line].english;
	String open = marked ? "\x01" : "";
	String close = marked ? "\x02" : "";
	String area = area_name(hint.area);
	String item = hint.item != fill::NO_ITEM ? game_world.item_name_by_id(allocator, hint.item) : "";
	String location = hint.location != NO_LOCATION ? game_world.locations[(sz)hint.location].name : "";
	switch (hint.kind)
	{
		case ALWAYS:
		case SOMETIMES:
		case RANDOM:
			return string::format(allocator, "They say %s%s%s holds the %s%s%s.", open, location, close, open, item, close);
		case WOTH:
			return string::format(allocator, "They say %s%s%s holds something the hero cannot do without.", open, area, close);
		case BARREN:
			return string::format(allocator, "They say searching %s%s%s would only waste the hero's time.", open, area, close);
		case ITEM:
			return string::format(allocator, "They say %s%s%s hides the %s%s%s.", open, area, close, open, item, close);
		case JUNK:
			unreachable();
	}
}

<*
 The hint's sentence in `language` (text for English): Spanish and French name the item and the area as that
 language's archive does. A location keeps its name (the randomizer's own, as the spoiler log and the tracker use).
*>
fn String text_in(Allocator allocator, World* game_world, LanguageText* language, Hint hint, bool marked)
{
	if (language.language == ENGLISH) return text(allocator, game_world, hint, marked);
	if (hint.kind == JUNK) return JUNK_LINES[hint.line].in(language.language);
	String open = marked ? "\x01" : "";
	String close = marked ? "\x02" : "";
	String area = area_name_in(allocator, game_world, language, hint.area);
	String item = hint.item != fill::NO_ITEM ? language.item_name_by_id(allocator, game_world, hint.item) : "";
	String location = hint.location != NO_LOCATION ? game_world.locations[(sz)hint.location].name : "";
	switch (hint.kind)
	{
		case ALWAYS:
		case SOMETIMES:
		case RANDOM:
			return string::format(allocator, HOLDS_ITEM_SENTENCE.in(language.language), open, location, close, open, item, close);
		case WOTH:
			return string::format(allocator, WOTH_SENTENCE.in(language.language), open, area, close);
		case BARREN:
			return string::format(allocator, BARREN_SENTENCE.in(language.language), open, area, close);
		case ITEM:
			return string::format(allocator, HIDES_ITEM_SENTENCE.in(language.language), open, area, close, open, item, close);
		case JUNK:
			unreachable();
	}
}

// --------------------------------------------------------------------------------------------------- writing

<* A message tag: 0x0E, group, type and parameter length (little-endian), then the parameters. Zig: tag. *>
fn char[] tag(Allocator allocator, ushort group, ushort type, char[] params) @local
{
	assert(params.len <= (usz)0xFFFF);
	char[] out = alloc::new_array(allocator, char, 7 + params.len);
	out[0] = 0x0E;
	out[1] = (char)group;
	out[2] = (char)(group >> 8);
	out[3] = (char)type;
	out[4] = (char)(type >> 8);
	out[5] = (char)params.len;
	out[6] = (char)(params.len >> 8);
	out[7..] = params[..];
	return out;
}

struct LeadTags @local
{
	<* every tag the message opens with *>
	char[] lead;
	<* the group-0 ones among them (colour, size) *>
	char[] style;
}

fn ushort read_u16_le(char[] data, usz at) @local => (ushort)data[at] | (ushort)data[at + 1] << 8;

<* The tags a UTF-8 message opens with (its colour, size and voice), and the group-0 ones among them. Zig: leadTags. *>
fn LeadTags lead_tags(Allocator allocator, char[] raw) @local
{
	List{char} lead;
	lead.init(allocator);
	List{char} style;
	style.init(allocator);
	usz j = 0;
	while (j + 7 <= raw.len && raw[j] == 0x0E)
	{
		ushort group = read_u16_le(raw, j + 1);
		usz parameter_length = read_u16_le(raw, j + 5);
		usz end = min((usz)raw.len, j + 7 + parameter_length);
		lead.push_all(raw[j..end - 1]);
		if (group == 0) style.push_all(raw[j..end - 1]);
		j += 7 + parameter_length;
	}
	return { .lead = lead.array_view(), .style = style.array_view() };
}

<* Characters shown: UTF-8 continuation bytes and the \x01 / \x02 markers don't count. Zig: visibleLen. *>
fn usz visible_length(String s) @local
{
	usz n = 0;
	foreach (c : s) if (c != 0x01 && c != 0x02 && (c & 0xC0) != 0x80) n++;
	return n;
}

fn bool is_word_separator(char c) @local => c == ' ' || c == '\t' || c == '\n';

<* The sentence broken into rows of at most `width` characters (markers not counted). Zig: rows. *>
fn String[] rows(Allocator allocator, String sentence, usz width) @local
{
	List{String} out;
	out.init(allocator);
	String row = "";
	usz at = 0;
	// Zig's tokenizeAny over " \t\n": runs of separators give no empty words
	while (at < sentence.len)
	{
		while (at < sentence.len && is_word_separator(sentence[at])) at++;
		if (at == sentence.len) break;
		usz start = at;
		while (at < sentence.len && !is_word_separator(sentence[at])) at++;
		String word = sentence[start:at - start];
		String candidate = row.len > 0 ? string::format(allocator, "%s %s", row, word) : word;
		if (row.len > 0 && visible_length(candidate) > width)
		{
			out.push(row);
			candidate = word;
		}
		row = candidate;
	}
	if (row.len > 0) out.push(row);
	return out.array_view();
}

<* A UTF-8 stone message saying `sentence` in the look of the stone's original line. Zig: stoneLine. *>
fn char[] stone_line(Allocator allocator, char[] original, String sentence) @local
{
	LeadTags tags = lead_tags(allocator, original);
	char[] page_break = tag(allocator, 0, 4, "");
	char[] highlight = tag(allocator, 0, 3, "\x00\x00");
	char[] reset = tag(allocator, 0, 3, "\xff\xff");
	String[] lines = rows(allocator, sentence, HINT_WIDTH);
	List{char} out;
	out.init(allocator);
	out.push_all(tags.lead);
	for (usz i = 0; i < lines.len; i += HINT_ROWS)
	{
		if (i > 0)
		{
			out.push_all(page_break);
			out.push_all(tags.style);
		}
		usz end = min((usz)lines.len, i + HINT_ROWS);
		for (usz k = i; k < end; k++)
		{
			if (k > i) out.push('\n');
			foreach (ch : lines[k])
			{
				switch (ch)
				{
					case 0x01: out.push_all(highlight);
					case 0x02: out.push_all(reset);
					default: out.push(ch);
				}
			}
		}
	}
	out.push(0);
	return out.array_view();
}

<*
 Every language archive's stone lines: Spanish and French archives in their language (text_in), the others in
 English. Zig: writeText.

 @return? world::GAME_FILES, bytes::INVALID_DATA, patchset::NOT_AS_EXPECTED
*>
fn void? write_text(World* game_world, PatchSet* patches, Hint[] hint_list, Progress* progress)
{
	Allocator a = patches.allocator;
	usz done = 0;
	String[]? names = game_world.files.list_dir(a, "Mals");
	if (catch names) return world::GAME_FILES~;
	foreach (file_name : names)
	{
		if (!file_name.ends_with(".sarc.zs")) continue;
		// one language at a time: its archive and rebuilt copy are freed before the next (a .nup has 16 languages)
		DynamicArenaAllocator file_arena = patches.file_arena();
		defer file_arena.free();
		Allocator la = &file_arena;
		String rel = string::format(la, "Mals/%s", file_name);
		patchset::Latest original = patches.read_into(la, rel)!;
		sarc::Entry entry;
		if (!sarc::find_file(la, original.data, GOSSIP_MESSAGES, &entry)!) continue;
		if (!msbt::is_utf8(entry.data))
		{
			progress.log("warning: %s stone text is not UTF-8; hints skipped for it", file_name);
			continue;
		}
		msbt::Raw raw_messages = msbt::raw(la, entry.data)!;
		LanguageText language = translations::load(la, original.data, file_name);
		List{msbt::NewText} new_texts;
		new_texts.init(la);
		foreach (hint : hint_list)
		{
			char[]? original_text = raw_messages.text(hint.label);
			if (catch original_text) continue;
			String sentence = text_in(la, game_world, &language, hint, true);
			new_texts.push({ .label = hint.label, .text = stone_line(la, original_text, sentence) });
		}
		if (new_texts.len() == 0) continue;
		char[] messages = msbt::set_raw(la, entry.data, new_texts.array_view())!;
		sarc::NewFile[1] replaced = { { .name = GOSSIP_MESSAGES, .data = messages } };
		char[]? archive = sarc::rebuild(la, original.data, &replaced, {});
		if (catch failure = archive)
		{
			if (failure == mem::OUT_OF_MEMORY) return failure~;
			return bytes::INVALID_DATA~;
		}
		patches.emit_zs(rel, original, archive)!;
		done++;
	}
	progress.log("Hints: %d stones written in %d languages", hint_list.len, done);
}

fn int compare_text(String x, String y) @local => fill::compare_bytes(x, y);

<*
 GossipStone flow where every Mask of Truth question on the way to the stone's line sends each answer where the
 needed one went (has it, wears it), so stones speak without the mask. Zig: stonesWithoutMask.

 @return? patchset::NOT_AS_EXPECTED
*>
fn char[]? stones_without_mask(Allocator allocator, char[] data, Progress* progress)
{
	evfl::Document doc = flows::read_flow(allocator, data, "GossipStone", progress)!;
	evfl::Flowchart* flowchart = doc.flowchart;
	if (flowchart == null) return progress.fail(patchset::NOT_AS_EXPECTED, "GossipStone: no flowchart")~;
	List{ushort} gates;
	gates.init(allocator);
	List{String} queries;
	queries.init(allocator);
	foreach (usz index, &event : flowchart.events)
	{
		if (event.kind != SWITCH) continue;
		evfl::Container* params = event.switch_event.params;
		if (params == null) continue;
		bool mentions = false;
		foreach (item : params.items)
		{
			if (try value = item.value.as_string())
			{
				if (value == MASK_OF_TRUTH_ACTOR) mentions = true;
			}
		}
		if (!mentions) continue;
		assert(index <= (usz)0xFFFF);
		gates.push((ushort)index);
		queries.push(flowchart.query_name(event) ?? "");
	}
	mergesort(queries.array_view(), &compare_text, buffer_allocator: allocator);
	if (queries.len() != 2 || queries[0] != "EventQueryIsExistInPouch" || queries[1] != "EventQueryPlayerIsEquipArmor")
	{
		return progress.fail(patchset::NOT_AS_EXPECTED, "GossipStone: Mask of Truth questions not as expected")~;
	}
	foreach (gate : gates)
	{
		evfl::Event* event = flowchart.events.get_ref(gate);
		bool has_target = false;
		ushort target;
		foreach (switch_case : event.switch_event.cases)
		{
			if (switch_case.value == 0)
			{
				target = switch_case.event;
				has_target = true;
			}
		}
		if (!has_target) return progress.fail(patchset::NOT_AS_EXPECTED, "GossipStone: %s has no 'yes' case", event.name)~;
		foreach (&switch_case : event.switch_event.cases) switch_case.event = target;
	}
	return flows::write_back(allocator, &doc, "GossipStone", progress);
}
