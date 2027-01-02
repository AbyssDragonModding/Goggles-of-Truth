// Tests for the Spanish and French texts (src/generator/translations.c3 and the writers that use it: textpatches,
// hints, keyitems). The first tests need no game files; the last ones read the Spanish and French message archives of
// the real game package (a .nup holds all 16 languages) and return early when it is missing.
module goggles::tests::generator::translations_test;
import goggles::generator::translations, goggles::generator::textpatches, goggles::generator::hints;
import goggles::generator::keyitems, goggles::generator::fill;
import goggles::game::world, goggles::logic::logic;
import goggles::formats::zstd, goggles::formats::sarc, goggles::formats::msbt;
import goggles::settings::settings;
import goggles::core::progress, goggles::core::fs;
import std::io;

const String GAME_PACKAGE @local = "D:/Emulation/ROMS/Switch 2/The Legend of Zelda Ocarina of TIme.nup";
const String COLOR_ON @local = "\x0e\x00\x00\x03\x00\x02\x00\x00\x00";
const String COLOR_OFF @local = "\x0e\x00\x00\x03\x00\x02\x00\xff\xff";

// ------------------------------------------------------------------------------------------- without game files

fn void an_archive_name_says_its_language() @test
{
	assert(translations::language_of_archive("USes.Product.110.sarc.zs") == SPANISH);
	assert(translations::language_of_archive("EUes.Product.110.sarc.zs") == SPANISH);
	assert(translations::language_of_archive("EUfr.Product.110.sarc.zs") == FRENCH);
	assert(translations::language_of_archive("USfr.Product.110.sarc.zs") == FRENCH);
	assert(translations::language_of_archive("USen.Product.110.sarc.zs") == ENGLISH);
	// a language without its own wording gets the English texts
	assert(translations::language_of_archive("EUde.Product.110.sarc.zs") == ENGLISH);
	assert(translations::language_of_archive("JPja.Product.110.sarc.zs") == ENGLISH);
	assert(translations::language_of_archive("es") == ENGLISH);
}

fn void a_phrase_has_a_wording_per_language() @test
{
	assert(translations::LADDER_NAME.in(ENGLISH) == "Ladder");
	assert(translations::LADDER_NAME.in(SPANISH) == "Escalera");
	assert(translations::LADDER_NAME.in(FRENCH) == "Échelle");
}

<* A Spanish or French LanguageText with just these region names (no archive read). *>
fn LanguageText regions_only(Language language, String folder, String name) @local
{
	LanguageText text = { .language = language };
	text.item_names.init(tmem);
	text.region_names.init(tmem);
	text.region_names.set(folder, name);
	return text;
}

fn void the_altar_speaks_spanish_and_french() @test => @pool()
{
	Settings vanilla_settings = settings::defaults();
	vanilla_settings.set(RAINBOW_BRIDGE, settings::choice_value("vanilla"));
	String spanish = (String)textpatches::bridge_message_in(tmem, &vanilla_settings, {}, SPANISH);
	assert(spanish == COLOR_ON +++ "Puente arcoíris al castillo de Ganondorf" +++ COLOR_OFF +++ "\n"
		"Supera los templos de las Sombras y del Espíritu\ny vuelve aquí para recibir las flechas de luz.\x00");
	// the barren dungeons get their page title in French, named as the caller names them
	String french = (String)textpatches::bridge_message_in(tmem, &vanilla_settings, { "Temple du Feu" }, FRENCH);
	assert(french.contains("Donjon inutile"));
	assert(french.ends_with("\nTemple du Feu\x00"));
	// English stays what it was
	String english = (String)textpatches::bridge_message(tmem, &vanilla_settings, {});
	assert(english.contains("Rainbow Bridge to Ganon's Castle"));
}

fn void a_spanish_hint_names_its_area_with_the_games_name_and_an_article() @test => @pool()
{
	LanguageText spanish = regions_only(SPANISH, "FireTemple", "Templo del Fuego");
	Hint woth = { .label = "GOSSIP_X_01", .kind = WOTH, .area = "FireTemple", .location = hints::NO_LOCATION, .item = fill::NO_ITEM };
	assert(hints::text_in(tmem, null, &spanish, woth, false) == "Dicen que el Templo del Fuego guarda algo imprescindible para el héroe.");
	assert(hints::text_in(tmem, null, &spanish, woth, true) == "Dicen que \x01el Templo del Fuego\x02 guarda algo imprescindible para el héroe.");
	// English is the English sentence
	LanguageText english = translations::english();
	assert(hints::text_in(tmem, null, &english, woth, false) == "They say the Fire Temple holds something the hero cannot do without.");
}

fn void a_french_hint_takes_the_article_of_the_games_name() @test => @pool()
{
	LanguageText french = regions_only(FRENCH, "InsideGanonCastle", "Intérieur du château de Ganondorf");
	french.region_names.set("GanonCastle", "Château de Ganondorf");
	Hint barren = { .label = "GOSSIP_X_02", .kind = BARREN, .area = "InsideGanonCastle", .location = hints::NO_LOCATION, .item = fill::NO_ITEM };
	// both Ganon's Castle areas are the castle, as in English
	assert(hints::text_in(tmem, null, &french, barren, false) == "On dit que fouiller le Château de Ganondorf ne ferait que perdre le temps du héros.");
	Hint joke = { .label = "GOSSIP_X_03", .kind = JUNK, .line = 5 };
	assert(hints::text_in(tmem, null, &french, joke, false) == "On dit que les blocs du Chant du temps sont patients. Très, très patients.");
}

fn void key_items_name_their_dungeon_in_the_archives_language() @test => @pool()
{
	keyitems::KeyItem[1] ring = { { .kind = RING, .folder = "ForestTemple", .name = "Forest Temple", .keys = 5, .actor = "Item_KeyRing_ForestTemple" } };
	KeyItemTexts key_items = { .game_world = null, .items = &ring };
	LanguageText spanish = regions_only(SPANISH, "ForestTemple", "Templo del Bosque");
	msbt::NewText[] texts = keyitems::key_item_texts_in(tmem, &spanish, &key_items)!!;
	assert(texts.len == 4);
	assert((String)texts[0].label == "Item_KeyRing_ForestTemple_Name" && (String)texts[0].text == "Llavero: Templo del Bosque");
	assert((String)texts[2].label == "Item_KeyRing_ForestTemple_GetMessage" && (String)texts[2].text == "¡Has conseguido un llavero (Templo del Bosque)!");
	LanguageText english = translations::english();
	texts = keyitems::key_item_texts_in(tmem, &english, &key_items)!!;
	assert((String)texts[2].text == "You got the Forest Temple key ring!");
}

fn void a_spanish_scrub_sells_the_item_in_place_of_the_piece_of_heart() @test => @pool()
{
	// the shape of the game's Spanish line (its grammatical tag before the name included)
	String template = "Aaah, ¡una codiciada " +++ COLOR_ON +++ "\x0e\xc9\x00\x00\x00\x04\x00\x02\x01\x01\x01pieza de corazón"
		+++ COLOR_OFF +++ "!\nReluce como una joya. ¿Te la quedas, fiiib?\x00";
	String line = (String)textpatches::translated_sale_line(tmem, template, "Gancho", SPANISH)!!;
	assert(line == "Aaah, ¡" +++ COLOR_ON +++ "Gancho" +++ COLOR_OFF +++ "!\nReluce como una joya. ¿Te lo quedas, fiiib?\x00");
	// a line that isn't as expected isn't translated (the scrub then says the English line)
	assert(@catch(textpatches::translated_sale_line(tmem, "Hola" +++ COLOR_ON +++ "x" +++ COLOR_OFF, "Gancho", SPANISH)));
	assert(@catch(textpatches::translated_sale_line(tmem, template, "Gancho", ENGLISH)));
}

fn void a_names_grammatical_tag_is_not_part_of_the_name() @test
{
	// the Spanish Kokiri Emerald: its gender tag, then the name the medallions menu line spells
	char[] name = "\x0e\xc9\x00\x00\x00\x04\x00\x02\x01\x01\x01Esmeralda de los Kokiri";
	assert((String)textpatches::without_leading_tags(name) == "Esmeralda de los Kokiri");
	assert((String)textpatches::without_leading_tags("Kokiri Emerald") == "Kokiri Emerald");
	// a cut-off tag is left as it is
	assert((String)textpatches::without_leading_tags("\x0e\xc9\x00\x00\x00\x04\x00\x02") == "\x0e\xc9\x00\x00\x00\x04\x00\x02");
}

// ----------------------------------------------------------------------------------- with the real game package

fn void ignore_progress_line(void* context, String line) @local {}

<* The names of message archive `archive_name` of `game_world`. *>
fn LanguageText archive_text(World* game_world, String archive_name) @local
{
	zstd::Decompressed archive = game_world.read_zs(tmem, string::tformat("Mals/%s", archive_name))!!;
	return translations::load(tmem, archive.data, archive_name);
}

fn void the_games_own_spanish_and_french_names_are_used() @test => @pool()
{
	if (!fs::exists(GAME_PACKAGE))
	{
		io::printfn("skipped: %s is not on this computer", GAME_PACKAGE);
		return;
	}
	Progress quiet = { .write_fn = &ignore_progress_line };
	World* game_world = world::init(mem, GAME_PACKAGE, &quiet)!!;
	defer game_world.free();
	LanguageText american_spanish = archive_text(game_world, "USes.Product.110.sarc.zs");
	LanguageText european_spanish = archive_text(game_world, "EUes.Product.110.sarc.zs");
	LanguageText french = archive_text(game_world, "EUfr.Product.110.sarc.zs");
	assert(american_spanish.item_name(tmem, game_world, "Hookshot") == "Gancho");
	assert(french.item_name(tmem, game_world, "Hookshot") == "Grappin");
	assert(american_spanish.item_name(tmem, game_world, "Stone_Forest") == "Esmeralda Kokiri");
	assert(european_spanish.item_name(tmem, game_world, "Stone_Forest") == "Esmeralda de los Kokiri");
	// the generator's own items
	assert(french.item_name(tmem, game_world, "KeyRing_ForestTemple") == "Trousseau de clés (Temple de la Forêt)");
	assert(american_spanish.item_name(tmem, game_world, "Progressive_Hookshot") == "Gancho progresivo");
	// an item of a dungeon names the dungeon as the archive does
	assert(european_spanish.item_name(tmem, game_world, "Dungeon_SmallKey@ForestTemple") == "Llave pequeña (Templo del Bosque)");
	assert(american_spanish.region_name(game_world, "InsideJabuJabuBelly") == "Entrañas de Jabu-Jabu");
	assert(european_spanish.region_name(game_world, "InsideJabuJabuBelly") == "Tripa de Jabu-Jabu");
	// English names stay the World's
	LanguageText english = archive_text(game_world, "EUen.Product.110.sarc.zs");
	assert(english.language == ENGLISH && english.item_name(tmem, game_world, "Hookshot") == "Hookshot");

	// a hint in Spanish names the item as the game does
	ItemId hookshot = game_world.items.lookup("Hookshot")!!;
	Hint item_hint = { .label = "GOSSIP_X_04", .kind = ITEM, .area = "LostWood", .location = hints::NO_LOCATION, .item = hookshot };
	assert(hints::text_in(tmem, game_world, &european_spanish, item_hint, false) == "Dicen que el Bosque Perdido esconde este objeto: Gancho.");
	// American French calls the Lost Woods another name, of another gender
	LanguageText american_french = archive_text(game_world, "USfr.Product.110.sarc.zs");
	assert(hints::text_in(tmem, game_world, &american_french, item_hint, false) == "On dit que la Forêt des Méandres cache cet objet : Grappin.");
}

fn void the_games_spanish_and_french_scrub_lines_take_another_item() @test => @pool()
{
	if (!fs::exists(GAME_PACKAGE)) return;
	Progress quiet = { .write_fn = &ignore_progress_line };
	World* game_world = world::init(mem, GAME_PACKAGE, &quiet)!!;
	defer game_world.free();
	foreach (String archive_name : (String[]){ "EUes.Product.110.sarc.zs", "USes.Product.110.sarc.zs", "EUfr.Product.110.sarc.zs", "USfr.Product.110.sarc.zs" })
	{
		LanguageText language = archive_text(game_world, archive_name);
		sarc::Entry entry;
		assert(sarc::find_file(tmem, language.archive, "EventFlowMsg/Enemy_Event.msbt", &entry)!!);
		msbt::Raw texts = msbt::raw(tmem, entry.data)!!;
		char[] template = texts.text("Enemy_Scrub_Business_Heart_01")!!;
		String item_name = language.item_name(tmem, game_world, "Hookshot");
		String line = (String)textpatches::translated_sale_line(tmem, template, item_name, language.language)!!;
		assert(line.contains(COLOR_ON +++ "Gancho" +++ COLOR_OFF) || line.contains(COLOR_ON +++ "Grappin" +++ COLOR_OFF), "%s", archive_name);
		// the price tag stays
		assert(line.contains("SimpleShop_Price"), "%s", archive_name);
		assert(!line.contains("coraz") && !line.contains("cœur"), "%s", archive_name);
	}
}
