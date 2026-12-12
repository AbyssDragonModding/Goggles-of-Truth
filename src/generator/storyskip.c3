// Skip Cutscenes (setting key skip_story_scenes; called Skip Story Scenes before 0.7.4; it took in Skip Area Intro
// Cutscenes in 0.8.0): the Temple of Time, Chamber of Sages, sage-awakening and Royal Family's Tomb scenes don't play
// (and the area intros whose arrival also advances a quest). Translated from src/generator/storyskip.zig (frozen Zig
// reference 0.8.9).
//
// Story scenes are not started by the place you are in but by a quest flow (DoorOfTime, AllSage, and the shared
// boss-reward flow Dm_SY_BancChange_EscapeDungeon), which plays them one after another with
// EventSystemActor.EventTransition and then moves Link on. Each listed transition is replaced in that quest flow by
// what the scene leaves behind, so the quest carries on as if it had played:
//
// - a timeline-only scene (a pre-recorded cinematic; nothing it does changes the save) is marked as seen
//   (HavePlayedEvent.<scene>, which the quest flows and stage logic read);
// - a flowchart scene (Rauru's talk, the medallion scenes, the Light Arrows, the child stones) is checked to do
//   nothing but talk, animate, and hand over one item through GetPouchContent:GetPouchContentByActorName (plus plain
//   save flags, which are copied). Its item, the randomized one (read from the already-patched scene), is handed over
//   directly with that same call, after the screen fades in.
//
// A scene that adds an item itself (PouchSystemActor.EventTriggerAddOrRemovePouchContent, then its item window:
// Saria's Fairy Ocarina on the forest bridge) has those two steps copied instead.
//
// Fades: a skipped scene that would open with a fade-in gets that fade-in (its colour); an item scene fades in before
// its window in its own fade colour (test seed 9: Rauru's medallion was given behind a white screen). A scene that
// directly follows another skipped scene adds no fade, so a run of skipped scenes doesn't flash.
//
// Event info: every event that has a row in RSDB/GameAnalyzedEventInfo lists there every other flow its entry calls
// (SubFlowList). A call to a flow that isn't listed stops the event (test seeds 7 and 8), so the rows of every
// changed event get the flows it now calls (update_event_info).
//
// Anything not exactly as expected is refused and that scene keeps playing.
//
// Every emitted file and log line is Zig's byte for byte (test/generator/storyskip_test.c3).
// Memory: everything lives in the step's scratch memory (patches.allocator), never freed piece by piece.
module goggles::generator::storyskip;
import goggles::formats::evfl, goggles::formats::byml;
import goggles::game::world;
import goggles::generator::patchset, goggles::generator::flows, goggles::generator::gamedata;
import goggles::core::progress, goggles::core::bytes;
import std::collections::list, std::collections::map;

const String GIFT_FLOW @local = "GetPouchContent";
const String GIFT_ENTRY @local = "GetPouchContentByActorName";

<* A quest flow and the scenes it plays that are skipped. Zig: SkipList. *>
struct SkipList
{
	String flow;
	String[] scenes;
	<* Its scenes may play an ocarina lesson (Dm_SY_Ocarina's Learning... entries: the song played for you, then
	   played along). A lesson's only gift is the vanilla song, which qol's patch_song_teaching already takes out when
	   songs are shuffled, and the song spot's item comes from the scene after it, so skipping the lesson loses
	   nothing. (Zig's default: false.) *>
	bool song_lessons;
}

<* The ocarina lessons a song scene may call when its list allows them (SkipList.song_lessons). *>
const String SONG_LESSON_FLOW @local = "Dm_SY_Ocarina";
const String SONG_LESSON_ENTRY_PREFIX @local = "LearningOcarina";

<* quest flow -> scenes it plays that are skipped. Zig: skips. *>
const SkipList[] SKIPS = {
	// Temple of Time: the door opening, Ganondorf, the Master Sword, Rauru and the Light Medallion
	{ .flow = "DoorOfTime", .scenes = { "Dm_TimeTemple_0010", "Dm_TimeTemple_0020", "Dm_TimeTemple_0040", "Dm_TimeTemple_0030", "Dm_SageRoom_0000", "Dm_SageRoom_0005" } },
	// leaving Kokiri Forest after the Deku Tree: Saria's goodbye on the bridge and her Fairy Ocarina
	{ .flow = "Goto_HyruleCastle", .scenes = { "Dm_Kokiri_0150", "Dm_Kokiri_0155" } },
	// adult Temple of Time: Sheik's first talk, the sages' talks, Zelda's reveal and the Light Arrows
	// and Sheik's Prelude of Light (Dm_MelodyGet_Shine, see sheik_song_scenes)
	{
		.flow = "AllSage",
		.scenes = {
			"Dm_TimeTemple_0050", "Dm_TimeTemple_0055", "Dm_SageRoom_0010", "Dm_TimeTemple_0090", "Dm_TimeTemple_0095",
			"Dm_TimeTemple_0110", "Dm_TimeTemple_0115", "Dm_TimeTemple_0125", "Dm_TimeTemple_0130", "Dm_TimeTemple_0135",
			"Dm_MelodyGet_Shine",
		},
		.song_lessons = true,
	},
	// after a boss: the sage's awakening talk (Dm_Awake_<sage>); the Deku Tree, Darunia and Ruto hand over the
	// stones; and the rest of each post-boss chain (each one a timeline or a talk-only flowchart).
	// The sage's reward scene (Dm_Awake_<sage>_Get) keeps playing: the boss's blue warp drops Link at the Chamber of
	// Sages' origin, below its platforms, and that scene is what warps him onto the centre platform (to 0, 100.15, 0)
	// and holds him there. With it skipped too (before 0.8.6) Link fell into the void, was put back on a platform
	// and only then got the reward (player reports). Its item is the randomized one (npc_tables.display).
	{ .flow = "Dm_SY_BancChange_EscapeDungeon", .scenes = {
		"Dm_Awake_Forest",        "Dm_Awake_Fire",          "Dm_Awake_Water",         "Dm_Awake_Shadow",
		"Dm_Awake_Spirit",        "Dm_Kokiri_0130",         "Dm_DeathMtTrail_0025",
		"Dm_ZoraFountain_0030",   "Dm_Deku_0010",           "Dm_Kokiri_0080",         "Dm_Kokiri_0090",
		"Dm_Kokiri_0095",         "Dm_Kokiri_0140",         "Dm_Kokiri_0158",         "Dm_Kokiri_0160",
		"Dm_Kokiri_0162",         "Dm_DodongoCave_0030",    "Dm_DeathMtTrail_0020",   "Dm_DeathMtTrail_0027",
		"Dm_DeathMtCrater_0010",  "Dm_InsideJabu_Jabu_0060", "Dm_ZoraFountain_0020",  "Dm_ForestTemple_0020",
		"Dm_FireTemple_0030",     "Dm_WaterTemple_0040",    "Dm_LakeHrl_0020",        "Dm_ShadowTemple_0020",
		"Dm_Graveyard_0030",      "Dm_Kakariko_0025",       "Dm_SpiritTemple_0040",   "Dm_DesertColossus_0040",
	} },
	// before each adult temple: Sheik, Mido, Ruto and Nabooru (the Forest Temple elevator and the Shadow Temple boat,
	// which move the dungeon itself, keep playing); and Sheik's Minuet of Forest, Bolero of Fire and Serenade of
	// Water (Dm_MelodyGet_Forest / _Fire / _Water, see sheik_song_scenes)
	{ .flow = "SageOfForest", .scenes = { "Dm_LostWood_0021", "Dm_LostWood_0025", "Dm_MelodyGet_Forest" }, .song_lessons = true },
	{ .flow = "SageOfFire", .scenes = { "Dm_FireTemple_0000", "Dm_MelodyGet_Fire" }, .song_lessons = true },
	{ .flow = "SageOfWater", .scenes = { "Dm_WaterTemple_0010", "Dm_WaterTemple_0015", "Dm_MelodyGet_Water" }, .song_lessons = true },
	{ .flow = "SageOfSpirit", .scenes = {
		"Dm_DesertColossus_0020", "Dm_DesertColossus_0025", "Dm_DesertColossus_0030", "Dm_SpiritTemple_0010",
		"Dm_SpiritTemple_0020",   "Dm_SpiritTemple_0030",   "Dm_TimeTemple_0086",     "Dm_TimeTemple_0087",
	} },
	// Ganon's Castle: the first visit, each trial's barrier and its sage, the tower's barrier (Ganondorf, Ganon and
	// the ending still play)
	{ .flow = "Defeat_Ganon", .scenes = {
		"Dm_InsideGanonCastle_0000", "Dm_InsideGanonCastle_0006", "Dm_InsideGanonCastle_0010", "Dm_InsideGanonCastle_0015",
		"Dm_InsideGanonCastle_0020", "Dm_InsideGanonCastle_0025", "Dm_InsideGanonCastle_0030", "Dm_InsideGanonCastle_0032",
		"Dm_InsideGanonCastle_0050", "Dm_InsideGanonCastle_0055", "Dm_InsideGanonCastle_0070", "Dm_InsideGanonCastle_0075",
		"Dm_InsideGanonCastle_0080", "Dm_InsideGanonCastle_0085", "Dm_InsideGanonCastle_0090", "Dm_InsideGanonCastle_0110",
	} },
	{ .flow = "InsideGanonCastle_CommonGimmick", .scenes = { "Dm_InsideGanonCastle_0005" } },
	// Kakariko Graveyard, the Royal Family's Tomb: Zelda's Lullaby at the gravestone (the tomb opening), and the
	// Sun's Song stone inside (its lesson, the day / night versions for each age, and the song's own scene)
	{
		.flow = "GimmickFlow_RoyalFamilyTomb",
		.scenes = {
			"Dm_Graveyard_0010",   "Dm_MelodyGet_Sun",    "Dm_MelodyGet_Sun_01", "Dm_MelodyGet_Sun_03",
			"Dm_MelodyGet_Sun_04", "Dm_MelodyGet_Sun_05", "Dm_MelodyGet_Sun_06", "Dm_MelodyGet_Sun_07",
			"Dm_MelodyGet_Sun_08", "Dm_MelodyGet_Sun_09", "Dm_MelodyGet_Sun_10",
		},
		.song_lessons = true,
	},
	// Sacred Forest Meadow: Saria's Song. Saria's stump trigger (SacredForestMeadow:SacredForestMeadow_Field_MelodyGet_Saria)
	// plays the song scene, which teaches the song (a lesson) and hands over the spot's item; Darunia's quest step
	// that follows it (Get_StoneOfFire_MelodyGet_Saria) still runs. Missing from this list before 0.8.6, so the
	// scene played even with Skip Cutscenes on.
	{ .flow = "SacredForestMeadow", .scenes = { "Dm_MelodyGet_Saria" }, .song_lessons = true },
};

<* Skip Cutscenes' area intros, for the intros whose arrival entry also advances a quest or sets flags: the intro's
   transition is replaced in its arrival flow like a story scene, so what follows it still runs; the area's name
   banner, which marks it visited, becomes its IsVisitLocation flag. Zig: area_skips. *>
const SkipList[] AREA_SKIPS = {
	{ .flow = "Dm_SY_BancChangeArrive", .scenes = {
		"Dm_Deku_0000", // inside the Deku Tree (Get_StoneOfForest MeetBoss)
		"Dm_DeathMtTrail_0000", // Death Mountain Trail from Kakariko (Get_StoneOfFire)
		"Dm_Goron_0000", // Goron City from the trail (Get_StoneOfFire)
		"Dm_Zora_0000", // Zora's Domain from the river (Get_StoneOfWater Step03)
		"Dm_DesertColossus_0000", // Desert Colossus from the wasteland (SageOfSpirit Step04)
		"Dm_HrlCastle_0005", // Castle Town (Goto_HyruleCastle EntryMarket)
		"Dm_DeathMtCrater_0000", // Death Mountain Crater from Goron City (SageOfFire)
		"Goto_SacredForest", // Sacred Forest Meadow
		"Goto_IceCave", // Ice Cavern (SageOfWater Step03)
		"Goto_ShadowTemple", // Shadow Temple entrance (SageOfShadow MeetBoss)
		"Goto_GerudoTrainingGround", // Gerudo Training Ground (SubEvent_GetIceArrow)
		// not intros: the arrival in adult Kakariko once the Forest, Fire and Water sages are done
		// (KakarikoVillage_Arrive, then the boot events KakarikoVillage_FlashbackScenes and
		// KakarikoVillage_MelodyGet_Shadow): the burning village, the flashback, then Sheik's Nocturne of Shadow. Only
		// the Nocturne was listed at first, so the village and the flashback still played (0.8.7 test FIX087NOCT).
		"Dm_Kakariko_0030",
		"Dm_Kakariko_0040",
		"Dm_MelodyGet_Shadow",
	}, .song_lessons = true },
	// Lon Lon Ranch: the entry also sets Malon's whereabouts flags
	{ .flow = "Entry_LonLonRanch", .scenes = { "Dm_LonLon_0010" } },
	// inside Ganon's Castle, the first visit (the castle's LocationArea only exists once it has played)
	{ .flow = "Defeat_Ganon", .scenes = { "Dm_InsideGanonCastle_0003" } },
};

<* Intros that are events of their own (no arrival flow): their first entry is cut down to the area's visit flag.
   Zig: area_standalone. *>
const String[] AREA_STANDALONE = { "Dm_DodongoCave_0000", "Goto_WaterTemple", "Dm_TimeTemple_0000", "Dm_TimeTemple_0065" };

<* "Event/EventFlow/<name>.bfevfl.zs", allocated with `allocator`. Zig: flowRel. *>
fn String flow_rel(Allocator allocator, String name) => string::format(allocator, "Event/EventFlow/%s.bfevfl.zs", name);

<* What a skipped flowchart scene may do besides talking and animating (rando/storyskip.py PRESENTATION): any of
   these words in the action's name, or a name ending in "Time". *>
const String[] PRESENTATION_WORDS @local = {
	"PlayAS",     "Talk",       "Warp",       "XLink",        "Sound",     "Bgm",            "BGM",       "Comment",
	"Camera",     "Fade",       "LookAt",     "Lod",          "Model",     "Particip",       "Wait",      "PostProc",
	"Dialog",     "Navi",       "Palette",    "DoF",          "Rumble",    "Caustic",        "Reflection", "Visible",
	"Show",       "Hide",       "Ducking",    "Effect",       "Light",     "Rendering",      "Nickname",  "Move",
	"Turn",       "Rotate",     "Scale",      "Emit",         "Shake",     "Anime",          "Face",      "Eye",
	"Mouth",      "Blink",      "Weather",    "Wind",         "Letterbox", "DemoProduct",    "Telop",     "Subtitle",
	"Cloth",      "Bone",       "Bind",       "Attach",       "Shadow",    "Fog",            "Voice",     "Emotion",
	"GoOffstage", "DoNothing",  "NorifyCut",  "ScreenShot",   "DoCommand", "TerrainCalc",    "Culling",   "EquipmentUserRequestChangeState",
	"BootsChange", "PerformanceImportantMenu", "DisplayGet", "Chemical", "SetTime",  "Shading",        "PlayerEventStartWith", "CloseDemoScreen",
	"Occlusion",  "SetPerformerSystem",
	// who plays the music in a song lesson (Saria in Dm_MelodyGet_Saria): only the lesson reads it
	"InstrumentPlayer",
	// a rendering setting while the scene plays (PostProcessingActor in Dm_MelodyGet_Saria)
	"DynamicResolution",
	// Link putting his sword and shield away before Sheik's song lessons (Player_Event in Dm_MelodyGet_Forest, _Fire,
	// _Shine, _Spilit; IsWaitEnd: the scene waits for the animation)
	"EventPlayerUnequip", "EventPlayerPutAway",
	// the Desert Colossus' spawned enemies (Leevers) taken away while Sheik's Requiem of Spirit scene plays; they
	// spawn again as usual afterwards (GameSystemActor in Dm_MelodyGet_Spilit)
	"AutoPlacementMgrRequestDisappearAll",
};

<* True for an action a skipped scene may play (PRESENTATION_WORDS). Zig: isPresentation. *>
fn bool is_presentation(String action)
{
	foreach (word : PRESENTATION_WORDS)
	{
		if (action.contains(word)) return true;
	}
	return action.ends_with("Time");
}

const String[] DROPPED_SUBFLOWS @local = { "Common_Camera_Pln", "NaviEventCommon" };

<* A call to another flow's entry. Zig: LineOnlyCall. *>
struct LineOnlyCall @local
{
	String flowchart;
	String entry_point;
}

<* Calls a skipped scene may make to another flow's entry because they only feed lines (0.8.7, Sheik's song
   scenes): AllSage:MeetSheik_And_Gone sets AllSage_MeetSheik_And_Gone, which only AllSage:MelodyOfShine reads, and
   that entry only chooses Navi's and Sheik's lines in the Prelude of Light scene (decoded flows; dump search: no
   stage or logic file reads the flag). SageOfWater:Dm_MelodyGet_WaterAfter is Navi's talk after the Serenade of
   Water and the Water Temple quest's progress popup, which changes nothing. *>
const LineOnlyCall[] DROPPED_LINE_ONLY_CALLS @local = {
	{ .flowchart = "AllSage", .entry_point = "MeetSheik_And_Gone" },
	{ .flowchart = "AllSage", .entry_point = "MelodyOfShine" },
	{ .flowchart = "SageOfWater", .entry_point = "Dm_MelodyGet_WaterAfter" },
	// the Requiem of Spirit's lines; on one branch they set DoorOfTime_AfterAwakeInpa, which only AllSage's own
	// Check_ShadowTempleStep reads, and that only chooses lines in these scenes
	{ .flowchart = "AllSage", .entry_point = "MelodyOfSpirit_01" },
	{ .flowchart = "AllSage", .entry_point = "MelodyOfSpirit_02" },
};

<* Zig: isDroppedLineOnlyCall. *>
fn bool is_dropped_line_only_call(String flowchart, String entry_point)
{
	foreach (call : DROPPED_LINE_ONLY_CALLS)
	{
		if (call.flowchart == flowchart && call.entry_point == entry_point) return true;
	}
	return false;
}

<* Save values a skipped scene may read and change because nothing but the scenes' own lines depends on them, so a
   skip leaves them as they are. AllSage_MeetSheikCount: how many of Sheik's song scenes have played; each one
   (Dm_MelodyGet_Forest / _Fire / _Water / _Spilit / _Shine) reads it only to choose Navi's reaction and adds 1 to
   it, and no other flow, stage or logic file reads it (dump search, 0.8.7). *>
const String[] SCENE_ONLY_GAME_DATA @local = { "AllSage_MeetSheikCount" };

fn bool names_game_data_in(evfl::Container* params, String[] names) @local
{
	if (params == null) return false;
	String? name = params.get_string("GameDataName");
	if (catch name) return false;
	return flows::contains(names, name);
}

fn bool is_scene_only_game_data(evfl::Container* params) @local => names_game_data_in(params, SCENE_ONLY_GAME_DATA);

<* Save values a skipped scene may branch on because the branch only chooses what is said (each scene's own save
   changes are its plain flags, which the skip copies whichever way it would have gone). Sheik's song scenes
   (0.8.7): the Serenade of Water's lines for whether King Zora gave his talk, the Prelude of Light's lines for
   which of the Fire and Water Temples are done. *>
const String[] LINE_CHOOSING_GAME_DATA @local = {
	"SageOfWater_KingZora_adult_Talk_Event198", "SageOfFire_IsCompleted_Exp", "SageOfWater_IsCompleted_Exp",
};

fn bool is_line_choosing_game_data(evfl::Container* params) @local => names_game_data_in(params, LINE_CHOOSING_GAME_DATA);

enum SceneItemKind : char
{
	<* a GetPouchContentByActorName call: the actor (`gift`) *>
	GIFT,
	<* a pouch add the scene makes itself (then its item window is shown too): its parameters (`add`) *>
	ADD,
}

<* Zig's union SceneItem. *>
struct SceneItem
{
	SceneItemKind kind;
	union
	{
		String gift;
		evfl::Container* add;
	}
}

struct SceneEffects
{
	SceneItem[] items;
	<* save flags the scene sets to True *>
	String[] flags;
}

alias StringList @local = List{String};
alias SceneItemList @local = List{SceneItem};
alias ContainerList @local = List{evfl::Container*};

<* "IsVisitLocation.LakeHylia" for "Work/Location/LakeHylia.game__location__Location.gyml". Zig: locationFlag. *>
fn String location_flag(Allocator allocator, String path) @local
{
	String base = path;
	if (try slash = path.rindex_of_char('/')) base = path[slash + 1..];
	String name = base;
	if (try dot = base.index_of_char('.')) name = base[:dot];
	return string::format(allocator, "IsVisitLocation.%s", name);
}

<*
 The items and flags of a skippable scene, or NOT_AS_EXPECTED (with the reason). `area_intro`: the scene may open its
 area's name banner, which marks the area as visited; that visit flag is added to the flags. Zig: sceneEffects.

 @return? patchset::NOT_AS_EXPECTED
*>
fn SceneEffects? scene_effects(Allocator allocator, evfl::Document* document, bool area_intro, bool song_lessons, Progress* progress)
{
	evfl::Flowchart* fc = document.flowchart;
	if (fc == null) return {};
	StringList gifts;
	gifts.init(allocator);
	ContainerList adds;
	adds.init(allocator);
	StringList shown;
	shown.init(allocator);
	StringList flags;
	flags.init(allocator);
	foreach (&e : fc.events)
	{
		switch (e.kind)
		{
			case SUB_FLOW:
				evfl::SubFlowEvent s = e.sub_flow;
				if (s.flowchart.len == 0) continue;
				// none when there are no parameters or no ActorName (Zig: null); a gift without one is pushed as an
				// empty String, which the check below refuses as Zig refuses null
				String actor_name = "";
				bool has_actor_name = false;
				if (s.params != null)
				{
					if (try named = s.params.get_string("ActorName"))
					{
						actor_name = named;
						has_actor_name = true;
					}
				}
				if (s.flowchart == GIFT_FLOW && s.entry_point == GIFT_ENTRY)
				{
					gifts.push(actor_name);
				}
				else if (s.flowchart == GIFT_FLOW && s.entry_point == "DisplayGetByActorName")
				{
					// the window for an item already added
					if (has_actor_name) shown.push(actor_name);
				}
				else if (song_lessons && s.flowchart == SONG_LESSON_FLOW && s.entry_point.starts_with(SONG_LESSON_ENTRY_PREFIX))
				{
					// the lesson only plays the song (SkipList.song_lessons)
				}
				else if (!flows::contains(DROPPED_SUBFLOWS, s.flowchart) && !is_dropped_line_only_call(s.flowchart, s.entry_point))
				{
					return progress.fail(patchset::NOT_AS_EXPECTED, "%s calls %s:%s", fc.name, s.flowchart, s.entry_point)~;
				}
			case SUB_FLOW_SWITCH:
			case RETURN:
				return progress.fail(patchset::NOT_AS_EXPECTED, "%s has a sub flow branch", fc.name)~;
			case SWITCH:
				evfl::SwitchEvent s = e.switch_event;
				evfl::Actor* actor = fc.actors.get_ref(s.actor);
				String what = actor.queries[s.query];
				// a branch on owning an item only picks a line (Darunia: IsGet.Item_DinFire)
				String name = "";
				if (s.params != null) name = s.params.get_string("GameDataName") ?? "";
				bool owns = what == "EventQueryIsGameDataBool" && name.starts_with("IsGet.");
				if ((actor.name == "GameDataActor" && !owns && !is_scene_only_game_data(s.params) && !is_line_choosing_game_data(s.params)) || what.contains("Challenge"))
				{
					return progress.fail(patchset::NOT_AS_EXPECTED, "%s branches on %s", fc.name, what)~;
				}
			case ACTION:
				evfl::ActionEvent x = e.action;
				evfl::Actor* actor = fc.actors.get_ref(x.actor);
				String what = actor.actions[x.action];
				if (actor.name == "GameDataActor" && is_scene_only_game_data(x.params))
				{
					// only the scenes' own lines read it (SCENE_ONLY_GAME_DATA)
				}
				else if (actor.name == "GameDataActor")
				{
					evfl::Container* p = x.params;
					if (p == null) return progress.fail(patchset::NOT_AS_EXPECTED, "%s: %s without parameters", fc.name, what)~;
					bool value_true = false;
					if (try value = p.get("Value")) value_true = value.kind == BOOL && value.boolean;
					bool index_ok = true;
					if (try index = p.get("Index")) index_ok = index.loose_equals(evfl::int_param(-1));
					if (what != "EventTriggerSetGameDataBool" || !value_true || !index_ok)
					{
						return progress.fail(patchset::NOT_AS_EXPECTED, "%s: %s sets something other than a flag", fc.name, what)~;
					}
					String? flag = p.get_string("GameDataName");
					if (catch flag) return progress.fail(patchset::NOT_AS_EXPECTED, "%s: a flag without a name", fc.name)~;
					flags.push(flag);
				}
				else if (actor.name == "PouchSystemActor" && what == "EventTriggerAddOrRemovePouchContent" && x.params != null && is_positive_int(x.params, "Num"))
				{
					// Saria hands over the Fairy Ocarina herself
					adds.push(x.params.clone(allocator));
				}
				else if (area_intro && actor.name == "UISystemActor" && what == "EventTriggerOpenLocationUI" && x.params != null
					&& (x.params.get_string("LocationName") ?? "").len > 0)
				{
					flags.push(location_flag(allocator, x.params.get_string("LocationName")!!));
				}
				else if (what.contains("Pouch") || what.contains("Challenge") || what.contains("Banc") || what == "EventTransition"
					|| actor.name == "PouchSystemActor" || actor.name == "ChallengeSystemActor")
				{
					return progress.fail(patchset::NOT_AS_EXPECTED, "%s: %s.%s", fc.name, actor.name, what)~;
				}
				else if (!is_presentation(what))
				{
					return progress.fail(patchset::NOT_AS_EXPECTED, "%s: %s.%s is not presentation", fc.name, actor.name, what)~;
				}
			case FORK:
			case JOIN:
				break;
		}
	}
	if (gifts.len() > 1 || (gifts.len() == 1 && gifts[0].len == 0) || (gifts.len() > 0 && adds.len() > 0))
	{
		return progress.fail(patchset::NOT_AS_EXPECTED, "%s hands over more than one item", fc.name)~;
	}
	foreach (p : adds)
	{
		String actor = p.get_string("Actor") ?? "";
		if (!flows::contains(shown.array_view(), actor))
		{
			return progress.fail(patchset::NOT_AS_EXPECTED, "%s adds %s without its item window", fc.name, actor)~;
		}
	}
	// an item window without a pouch add only shows something added before (the Master Sword): nothing to copy
	SceneItemList items;
	items.init(allocator);
	foreach (g : gifts) items.push({ .kind = GIFT, .gift = g });
	foreach (p : adds) items.push({ .kind = ADD, .add = p });
	String[] kept_flags = without_other_songs_owned_flags(allocator, flags.array_view(), gifts.array_view());
	return { .items = items.array_view(), .flags = kept_flags };
}

const String SONG_OWNED_FLAG_PREFIX @local = "IsGet.Item_Melody_";

<* `flags` without a song's owned flag (IsGet.Item_Melody_*) unless the scene hands over that very song. Why: Sheik's
   Bolero of Fire scene sets IsGet.Item_Melody_FireBolero itself; with songs shuffled the spot's item is another
   one, and the skip copying that flag would show Bolero as owned (Checklist tab) without it. `gifts` may hold null
   Strings (Zig: null). Zig: withoutOtherSongsOwnedFlags. *>
fn String[] without_other_songs_owned_flags(Allocator allocator, String[] flags, String[] gifts)
{
	StringList kept;
	kept.init(allocator);
	foreach (flag : flags)
	{
		if (flag.starts_with(SONG_OWNED_FLAG_PREFIX))
		{
			String song_actor = flag["IsGet.".len..];
			bool handed_over = false;
			foreach (gift : gifts)
			{
				if (gift.ptr != null) handed_over = handed_over || gift == song_actor;
			}
			if (!handed_over) continue;
		}
		kept.push(flag);
	}
	return kept.array_view();
}

<* Parameter `name` is a positive int, or true (Python's isinstance(True, int)). Zig: isPositiveInt. *>
fn bool is_positive_int(evfl::Container* params, String name) @local
{
	evfl::Param? value = params.get(name);
	if (catch value) return false;
	switch (value.kind)
	{
		case INT: return value.integer > 0;
		case BOOL: return value.boolean;
		default: return false;
	}
}

struct Fade @local
{
	bool fade_in;
	evfl::Param colour;
}

fn evfl::Param colour_of(evfl::Container* params) @local
{
	if (params == null) return evfl::int_param(0);
	return params.get("Color") ?? evfl::int_param(0);
}

<* The scene's first UISystemActor fade (`found` false: none). Timelines by start time; flowcharts in breadth-first
   order from their first entry, following calls to their own entries. Zig: firstFade. *>
fn Fade? first_fade(Allocator allocator, evfl::Document* document) @local
{
	if (document.flowchart == null)
	{
		evfl::Timeline* t = document.timeline;
		if (t == null) return evfl::NOT_FOUND~;
		evfl::Clip* best = null;
		foreach (&c : t.clips)
		{
			evfl::Actor* actor = t.actors.get_ref(c.actor);
			if (actor.name != "UISystemActor") continue;
			if (!actor.actions[c.action].contains("Fade")) continue;
			if (best == null || c.start < best.start) best = c;
		}
		if (best == null) return evfl::NOT_FOUND~;
		String what = t.actors[best.actor].actions[best.action];
		return { .fade_in = what.contains("FadeIn"), .colour = colour_of(best.params) };
	}
	evfl::Flowchart* fc = document.flowchart;
	if (fc.entry_points.len() == 0) return evfl::NOT_FOUND~;
	sz event_count = fc.events.len();
	bool[] seen = alloc::new_array(allocator, bool, event_count);
	evfl::EventIndexList queue;
	queue.init(allocator);
	queue.push(fc.entry_points[0].main_event);
	for (sz head = 0; head < queue.len(); head++)
	{
		ushort i = queue[head];
		if (i >= event_count || seen[i]) continue;
		seen[i] = true;
		evfl::Event* e = fc.events.get_ref(i);
		if (e.kind == ACTION)
		{
			evfl::Actor* a = fc.actors.get_ref(e.action.actor);
			String what = a.actions[e.action.action];
			if (a.name == "UISystemActor" && what.contains("Fade"))
			{
				return { .fade_in = what.contains("FadeIn"), .colour = colour_of(e.action.params) };
			}
		}
		if (e.kind == SUB_FLOW && e.sub_flow.flowchart.len == 0)
		{
			if (try ep = fc.entry_point(e.sub_flow.entry_point)) queue.push(ep.main_event);
		}
		e.targets(&queue, allocator);
	}
	return evfl::NOT_FOUND~;
}

<* (actor, action) of a system actor's action; a system actor the flow doesn't use yet is added with another system
   actor's parameters (they all have the same member settings). *>
const String[] SYSTEM_ACTORS @local = { "GameDataActor", "EventSystemActor", "GameSystemActor", "UISystemActor", "SoundSystemActor" };

<* Zig: systemAction. @return? patchset::NOT_AS_EXPECTED *>
fn ushort[2]? system_action(evfl::Flowchart* fc, Allocator allocator, String actor_name, String action, Progress* progress) @local
{
	if (!@ok(fc.find_actor(actor_name)) && flows::contains(SYSTEM_ACTORS, actor_name))
	{
		sz template_index = -1;
		foreach (index, a : fc.actors)
		{
			if (flows::contains(SYSTEM_ACTORS, a.name) && a.secondary_name.len == 0)
			{
				template_index = (sz)index;
				break;
			}
		}
		if (template_index >= 0)
		{
			evfl::Actor added = evfl::new_actor(actor_name);
			added.params = evfl::clone_params(allocator, fc.actors[template_index].params);
			fc.actors.push(added);
		}
	}
	return flows::require_action(fc, allocator, actor_name, action, progress);
}

struct Report @local
{
	String scene;
	<* "seen", "items ..." or "kept: <reason>" *>
	String text;
}

struct Plan @local
{
	String scene;
	ushort[] hits;
	SceneItem[] items;
	String[] flags;
	bool has_fade;
	Fade fade;
}

struct SkipResult @local
{
	char[] data;
	bool changed;
	Report[] reports;
}

<* The parameters of GameDataActor.EventTriggerSetGameDataBool {flag = true}. Zig: setFlagParams. *>
fn evfl::Container* set_flag_params(Allocator allocator, String flag)
{
	return evfl::container_from(allocator, {
		{ "GameDataName", evfl::string_param(flag) },
		{ "Index", evfl::int_param(-1) },
		{ "Value", evfl::bool_param(true) },
	});
}

fn evfl::Container* fade_params(Allocator allocator, evfl::Param colour) @local
{
	return evfl::container_from(allocator, {
		{ "Color", colour },
		{ "IsNoPlayAnime", evfl::bool_param(false) },
		{ "Length", evfl::int_param(1) },
		{ "IsWaitEnd", evfl::bool_param(true) },
	});
}

fn evfl::Container* wait_params(Allocator allocator) @local
{
	return evfl::container_from(allocator, {
		{ "Frames", evfl::int_param(1) },
		{ "IsWaitEnd", evfl::bool_param(true) },
	});
}

<* Is `event` a scene transition (EventSystemActor.EventTransition) to a scene whose own flow opens with a fade-in?
   False for anything else, and for a scene without a readable flow of its own. Zig: playedSceneOpensWithFadeIn. *>
fn bool? played_scene_opens_with_fade_in(Allocator allocator, World* game_world, PatchSet* patches, evfl::Flowchart* fc, evfl::Event* event, Progress* progress) @local
{
	if (!fc.is_action(event, "EventSystemActor", "EventTransition")) return false;
	evfl::Container* params = event.action.params;
	if (params == null) return false;
	String? scene = params.get_string("EventName");
	if (catch scene) return false;
	String scene_rel = flow_rel(allocator, scene);
	if (!game_world.files.exists(scene_rel)) return false;
	char[] scene_data = patches.read(scene_rel)!.data;
	evfl::Document? scene_doc = flows::read_flow(allocator, scene_data, scene, progress);
	if (catch failure = scene_doc)
	{
		if (failure == patchset::NOT_AS_EXPECTED) return false;
		return failure~;
	}
	Fade? fade = first_fade(allocator, &scene_doc);
	if (catch fade) return false;
	return fade.fade_in;
}

<* Adds `text` (a copy of the progress's failure message) as a "kept" report of `scene`. *>
fn void report_kept(Allocator allocator, List{Report}* reports, String scene, Progress* progress) @local
{
	reports.push({ .scene = scene, .text = string::format(allocator, "kept: %s", progress.failure_message()) });
}

<* Chains `steps` in `fc`: the first takes event `replaced`'s place, the others go at the end; the last leads to
   `after`. *>
fn void put_chain(Allocator allocator, evfl::Flowchart* fc, ushort replaced, evfl::Event[] steps, ushort after) @local
{
	ushort base = (ushort)fc.events.len();
	*fc.events.get_ref(replaced) = steps[0];
	foreach (s : steps[1..]) fc.add_event(allocator, s);
	sz count = steps.len;
	for (sz k = 0; k < count; k++)
	{
		ushort index = k == 0 ? replaced : base + (ushort)(k - 1);
		ushort next = k + 1 < count ? base + (ushort)k : after;
		*fc.events.get_ref(index).next_ref() = next;
	}
}

<*
 Quest flow `data` with each transition to one of `scenes` replaced by its effects. Zig: skipScenes.

 @return? patchset::NOT_AS_EXPECTED, bytes::INVALID_DATA, world::GAME_FILES
*>
fn SkipResult? skip_scenes(Allocator allocator, World* game_world, PatchSet* patches, char[] data, String[] scenes, bool area_intro, bool song_lessons, Progress* progress) @local
{
	evfl::Document document = flows::read_flow(allocator, data, "quest flow", progress)!;
	evfl::Flowchart* fc = document.flowchart;
	if (fc == null) return progress.fail(patchset::NOT_AS_EXPECTED, "no flowchart")~;
	List{Report} reports;
	reports.init(allocator);
	List{Plan} plans;
	plans.init(allocator);

	foreach (scene : scenes)
	{
		evfl::EventIndexList hits;
		hits.init(allocator);
		foreach (i, &e : fc.events)
		{
			if (!fc.is_action(e, "EventSystemActor", "EventTransition")) continue;
			evfl::Container* p = e.action.params;
			if (p == null) continue;
			if (p.is_string("EventName", scene)) hits.push((ushort)i);
		}
		if (hits.len() == 0)
		{
			reports.push({ .scene = scene, .text = string::format(allocator, "kept: not played by %s", fc.name) });
			continue;
		}
		String scene_rel = flow_rel(allocator, scene);
		if (!game_world.files.exists(scene_rel))
		{
			// why: a scene with no event flow of its own is a timeline played by name (Dm_MelodyGet_Sun_01: the
			// Sun's Song lesson at night), which can't change the save; only its own played flag is set
			StringList timeline_flags;
			timeline_flags.init(allocator);
			String timeline_seen = string::format(allocator, "HavePlayedEvent.%s", scene);
			if (gamedata::bool_exists(game_world, timeline_seen)!) timeline_flags.push(timeline_seen);
			plans.push({ .scene = scene, .hits = hits.array_view(), .flags = timeline_flags.array_view() });
			reports.push({ .scene = scene, .text = "seen (a timeline, no flow of its own)" });
			continue;
		}
		char[] scene_data = patches.read(scene_rel)!.data;
		evfl::Document? scene_doc = flows::read_flow(allocator, scene_data, scene, progress);
		if (catch failure = scene_doc)
		{
			if (failure != patchset::NOT_AS_EXPECTED) return failure~;
			report_kept(allocator, &reports, scene, progress);
			continue;
		}
		SceneEffects? effects = scene_effects(allocator, &scene_doc, area_intro, song_lessons, progress);
		if (catch failure = effects)
		{
			if (failure != patchset::NOT_AS_EXPECTED) return failure~;
			report_kept(allocator, &reports, scene, progress);
			continue;
		}
		// its flags (each once, in order) and its own played flag, if they are save flags
		StringList flags;
		flags.init(allocator);
		String seen = string::format(allocator, "HavePlayedEvent.%s", scene);
		foreach (f : effects.flags)
		{
			if (!flows::contains(flags.array_view(), f) && gamedata::bool_exists(game_world, f)!) flags.push(f);
		}
		if (!flows::contains(flags.array_view(), seen) && gamedata::bool_exists(game_world, seen)!) flags.push(seen);
		Plan plan = { .scene = scene, .hits = hits.array_view(), .items = effects.items, .flags = flags.array_view() };
		if (try fade = first_fade(allocator, &scene_doc))
		{
			plan.has_fade = true;
			plan.fade = fade;
		}
		plans.push(plan);

		DString text;
		text.init(allocator);
		if (effects.items.len > 0)
		{
			text.append("items ");
			foreach (k, it : effects.items)
			{
				if (k > 0) text.append(", ");
				switch (it.kind)
				{
					case GIFT: text.append(it.gift);
					case ADD: text.append(it.add.get_string("Actor") ?? "");
				}
			}
		}
		else
		{
			text.append("seen");
		}
		reports.push({ .scene = scene, .text = text.str_view() });
	}
	if (plans.len() == 0) return { .data = data, .changed = false, .reports = reports.array_view() };

	// what leads to each event, before anything changes
	sz event_count = fc.events.len();
	evfl::EventIndexList[] preds = alloc::new_array(allocator, evfl::EventIndexList, event_count);
	foreach (&p : preds) p.init(allocator);
	evfl::EventIndexList targets;
	targets.init(allocator);
	foreach (j, &e : fc.events)
	{
		targets.clear();
		e.targets(&targets, allocator);
		foreach (t : targets)
		{
			if (t < event_count) preds[t].push((ushort)j);
		}
	}
	bool[] skipped = alloc::new_array(allocator, bool, event_count);
	foreach (p : plans)
	{
		foreach (t : p.hits) skipped[t] = true;
	}

	foreach (p : plans)
	{
		foreach (t : p.hits)
		{
			ushort old_next = fc.events[t].action.next;
			// fade in where the scene would have (its colour), unless a skipped scene comes right before it
			bool after_skip = preds[t].len() > 0;
			foreach (j : preds[t])
			{
				if (!skipped[j]) after_skip = false;
			}
			// a talk-only scene followed straight by a scene that still plays and opens with a fade-in of its own: no
			// fade, the next scene fades in itself once it has placed Link (the sage's reward scene warps him onto
			// the Chamber of Sages' platform first; a fade-in before it showed Link at the warp's drop spot, below
			// the platforms)
			bool next_scene_fades_in = old_next < event_count && !skipped[old_next]
				&& played_scene_opens_with_fade_in(allocator, game_world, patches, fc, fc.events.get_ref(old_next), progress)!;
			bool has_colour = false;
			evfl::Param fade_colour;
			if (next_scene_fades_in && p.items.len == 0)
			{
				has_colour = false;
			}
			else if (!after_skip && p.has_fade && (p.fade.fade_in || p.items.len > 0))
			{
				has_colour = true;
				fade_colour = p.fade.colour;
			}
			else if (!after_skip && p.items.len > 0)
			{
				has_colour = true;
				fade_colour = evfl::int_param(0);
			}
			List{evfl::Event} steps;
			steps.init(allocator);
			foreach (f : p.flags)
			{
				ushort[2] aa = system_action(fc, allocator, "GameDataActor", "EventTriggerSetGameDataBool", progress)!;
				String name = string::format(allocator, "RandoSkip_%s_%d", p.scene, steps.len());
				steps.push(evfl::make_action(name, aa, evfl::NONE, set_flag_params(allocator, f)));
			}
			if (area_intro && !has_colour && !after_skip && (!p.has_fade || p.fade.fade_in))
			{
				// an arrival intro may be what ends the loading screen's fade: always fade in (black)
				has_colour = true;
				fade_colour = p.has_fade ? p.fade.colour : evfl::int_param(0);
			}
			if (has_colour)
			{
				ushort[2] aa = system_action(fc, allocator, "UISystemActor", "EventEventFadeIn", progress)!;
				String name = string::format(allocator, "RandoSkip_%s_Fade", p.scene);
				steps.push(evfl::make_action(name, aa, evfl::NONE, fade_params(allocator, fade_colour)));
			}
			foreach (k, it : p.items)
			{
				switch (it.kind)
				{
					case GIFT:
						String name = string::format(allocator, "RandoSkip_%s_Item%d", p.scene, k);
						steps.push(evfl::make_sub_flow(name, GIFT_FLOW, GIFT_ENTRY, evfl::NONE,
							evfl::container_from(allocator, { { "ActorName", evfl::string_param(it.gift) } })));
					case ADD:
						ushort[2] aa = flows::require_action(fc, allocator, "PouchSystemActor", "EventTriggerAddOrRemovePouchContent", progress)!;
						String add_name = string::format(allocator, "RandoSkip_%s_Add%d", p.scene, k);
						steps.push(evfl::make_action(add_name, aa, evfl::NONE, it.add.clone(allocator)));
						String show_name = string::format(allocator, "RandoSkip_%s_Show%d", p.scene, k);
						steps.push(evfl::make_sub_flow(show_name, GIFT_FLOW, "DisplayGetByActorName", evfl::NONE,
							evfl::container_from(allocator, { { "ActorName", evfl::string_param(it.add.get_string("Actor") ?? "") } })));
				}
			}
			if (steps.len() == 0)
			{
				ushort[2] aa = system_action(fc, allocator, "EventSystemActor", "EventWait", progress)!;
				String name = string::format(allocator, "RandoSkip_%s", p.scene);
				steps.push(evfl::make_action(name, aa, evfl::NONE, wait_params(allocator)));
			}
			// the first step takes the transition's place (everything pointing at it now reaches the skip)
			put_chain(allocator, fc, t, steps.array_view(), old_next);
		}
	}
	// an entry point lists the sub flow calls it reaches; a missing one hung the game (Clawshot round 13)
	flows::list_all_reached_calls(allocator, fc);
	char[] out = flows::write_back(allocator, &document, fc.name, progress)!;
	return { .data = out, .changed = true, .reports = reports.array_view() };
}

// ------------------------------------------------------------------------------------------------ event info

struct Table @local
{
	String rel;
	Latest original;
	ushort version;
	bool big_endian;
	byml::Value root;
	byml::Array* rows;
}

<* An RSDB table (its rows), or NOT_FOUND. Zig: readTable (null when missing).
   @return? evfl::NOT_FOUND, world::GAME_FILES, bytes::INVALID_DATA *>
fn Table? read_table(Allocator allocator, World* game_world, PatchSet* patches, String prefix) @local
{
	String[]? names = game_world.files.list_dir(allocator, "RSDB");
	if (catch names) return world::GAME_FILES~;
	String rel;
	foreach (n : names)
	{
		if (n.starts_with(prefix) && n.len > prefix.len && n[prefix.len] == '.')
		{
			rel = string::format(allocator, "RSDB/%s", n);
			break;
		}
	}
	if (rel.ptr == null) return evfl::NOT_FOUND~;
	Latest original = patches.read(rel)!;
	byml::Document document = byml::load(allocator, original.data)!;
	if (!document.has_root) return bytes::INVALID_DATA~;
	byml::Value root = document.root;
	byml::Array* rows;
	switch (root.kind)
	{
		case ARRAY:
			rows = root.array;
		case DICT:
			foreach (e : root.dict.entries)
			{
				if (e.value.kind == ARRAY)
				{
					rows = e.value.array;
					break;
				}
			}
			if (rows == null) rows = byml::array_create(allocator);
		default:
			return bytes::INVALID_DATA~;
	}
	return { .rel = rel, .original = original, .version = document.version, .big_endian = document.big_endian, .root = root, .rows = rows };
}

<* Other flows an entry calls (sub flow calls it reaches), each once, in event order. Zig: externalCalls. *>
fn String[] external_calls(Allocator allocator, evfl::Flowchart* fc, evfl::EntryPoint* entry) @local
{
	StringList out;
	out.init(allocator);
	// why: an event also runs the entry points of its own flow that it calls (GimmickFlow_RoyalFamilyTomb's stone
	// event calls its CheckStone_To_MelodyGet_Sun, where the skipped Sun's Song scene now hands over the item):
	// their calls to other flows count too, or the new GetPouchContent call would be missing from the event's row
	List{evfl::EntryPoint*} entries_to_visit;
	entries_to_visit.init(allocator);
	StringList visited_entries;
	visited_entries.init(allocator);
	entries_to_visit.push(entry);
	while (try current = entries_to_visit.pop())
	{
		bool[] reached = fc.reach(allocator, current.main_event);
		foreach (i, r : reached)
		{
			if (!r) continue;
			evfl::Event* e = fc.events.get_ref(i);
			String call_flowchart;
			String call_entry_point;
			switch (e.kind)
			{
				case SUB_FLOW:
					call_flowchart = e.sub_flow.flowchart;
					call_entry_point = e.sub_flow.entry_point;
				case SUB_FLOW_SWITCH:
					call_flowchart = e.sub_flow_switch.flowchart;
					call_entry_point = e.sub_flow_switch.entry_point;
				default:
					continue;
			}
			bool is_own_flow = call_flowchart.len == 0 || call_flowchart == fc.name;
			if (is_own_flow)
			{
				if (flows::contains(visited_entries.array_view(), call_entry_point)) continue;
				visited_entries.push(call_entry_point);
				if (try called = fc.entry_point(call_entry_point)) entries_to_visit.push(called);
				continue;
			}
			if (flows::contains(out.array_view(), call_flowchart)) continue;
			out.push(call_flowchart);
		}
	}
	return out.array_view();
}

<* A changed flow for update_event_info: its name (the flow file's name) and its flowchart. Zig: ChangedFlow. *>
struct ChangedFlow
{
	String name;
	evfl::Flowchart* flowchart;
}

<* "Event/EventFlow/X.bfevfl.zs" -> "X" (the part of the file name before its first dot). *>
fn String flow_name_of_file(String file) @local
{
	String base = file;
	if (try slash = file.rindex_of_char('/')) base = file[slash + 1..];
	if (try dot = base.index_of_char('.')) return base[:dot];
	return base;
}

<*
 Adds the flows each changed event now calls to its GameAnalyzedEventInfo SubFlowList. Returns the events changed
 (row ids). Zig: updateEventInfo.

 @return? patchset::NOT_AS_EXPECTED, world::GAME_FILES, bytes::INVALID_DATA
*>
fn String[]? update_event_info(Allocator allocator, World* game_world, PatchSet* patches, ChangedFlow[] changed_flows, Progress* progress)
{
	Table? setting = read_table(allocator, game_world, patches, "EventSetting");
	if (catch failure = setting)
	{
		if (failure == evfl::NOT_FOUND) return progress.fail(patchset::NOT_AS_EXPECTED, "event tables not found")~;
		return failure~;
	}
	Table? info = read_table(allocator, game_world, patches, "GameAnalyzedEventInfo");
	if (catch failure = info)
	{
		if (failure == evfl::NOT_FOUND) return progress.fail(patchset::NOT_AS_EXPECTED, "event tables not found")~;
		return failure~;
	}
	HashMap{String, byml::Dict*} by_id;
	by_id.init(allocator);
	foreach (r : info.rows.items)
	{
		byml::Dict*? d = r.as_dict();
		if (catch d) continue;
		String? row_id = d.get_string("__RowId");
		if (catch row_id) continue;
		by_id.set(row_id, d);
	}
	StringList changed;
	changed.init(allocator);
	foreach (r : setting.rows.items)
	{
		byml::Dict*? d = r.as_dict();
		if (catch d) continue;
		String flow = flow_name_of_file(d.get_string("FlowchartFileName") ?? "");
		evfl::Flowchart* fc = null;
		foreach (cf : changed_flows)
		{
			if (cf.name == flow) fc = cf.flowchart;
		}
		String? row_id = d.get_string("__RowId");
		if (catch row_id) continue;
		byml::Dict*? row = by_id.get(row_id);
		if (catch row) continue; // an event without a row may call anything
		if (fc == null) continue;
		String? entry_name = d.get_string("EntryPointName");
		if (catch entry_name) continue;
		evfl::EntryPoint*? entry = fc.entry_point(entry_name);
		if (catch entry) continue;
		bool added = false;
		foreach (call : external_calls(allocator, fc, entry))
		{
			bool present = false;
			if (try listed = row.get_array("SubFlowList"))
			{
				foreach (v : listed.items)
				{
					if (try s = v.as_string())
					{
						if (s == call) present = true;
					}
				}
			}
			if (!present)
			{
				byml::Array* listed = row.ensure_array("SubFlowList");
				listed.append(byml::string_value(call));
				added = true;
			}
		}
		if (added) changed.push(row_id);
	}
	if (changed.len() > 0)
	{
		char[] out = byml::dump(allocator, &info.root, info.version, info.big_endian)!;
		patches.emit_zs(info.rel, info.original, out)!;
	}
	return changed.array_view();
}

<* `names` joined with ", ", allocated with `allocator` (Zig: std.mem.join). *>
fn String join_names(Allocator allocator, String[] names) @local
{
	DString text;
	text.init(allocator);
	foreach (k, name : names)
	{
		if (k > 0) text.append(", ");
		text.append(name);
	}
	return text.str_view();
}

<* NOT_AS_EXPECTED and INVALID_DATA only skip a setting's scene (a warning); anything else stops the seed. *>
macro bool is_refusal(fault failure) @local => failure == patchset::NOT_AS_EXPECTED || failure == bytes::INVALID_DATA;

<*
 Applies a list of skips. Run after the item edits, so gifts are the randomized items. Zig: patchStoryScenes.

 @return? patchset::NOT_AS_EXPECTED, world::GAME_FILES, bytes::INVALID_DATA
*>
fn void? patch_story_scenes(World* game_world, PatchSet* patches, Progress* progress, SkipList[] list, String label, bool area_intro)
{
	Allocator a = patches.allocator;
	List{ChangedFlow} documents;
	documents.init(a);
	foreach (item : list)
	{
		String rel = flow_rel(a, item.flow);
		if (!game_world.files.exists(rel))
		{
			progress.log("warning: %s: %s not found; its scenes still play", label, item.flow);
			continue;
		}
		Latest orig = patches.read(rel)!;
		SkipResult? result = skip_scenes(a, game_world, patches, orig.data, item.scenes, area_intro, item.song_lessons, progress);
		if (catch failure = result)
		{
			if (!is_refusal(failure)) return failure~;
			progress.log("warning: %s: %s not changed (%s); its scenes still play", label, item.flow, progress.failure_message());
			continue;
		}
		if (result.changed && (String)result.data != (String)orig.data)
		{
			patches.emit_zs(rel, orig, result.data)!;
			evfl::Document document = evfl::read(a, result.data)!;
			documents.push({ .name = item.flow, .flowchart = document.flowchart });
		}
		DString kept_text;
		kept_text.init(a);
		usz kept = 0;
		foreach (r : result.reports)
		{
			if (!r.text.starts_with("kept")) continue;
			kept++;
			kept_text.appendf("; %s %s", r.scene, r.text);
		}
		progress.log("%s: %s: %d scenes skipped%s", label, item.flow, result.reports.len - kept, kept_text.str_view());
	}
	if (documents.len() > 0)
	{
		String[] events = update_event_info(a, game_world, patches, documents.array_view(), progress)!;
		progress.log("%s: event info updated for %d events (%s)", label, events.len, join_names(a, events));
	}
}

// ------------------------------------------------------------------------------- the first trip to adult
// The first pull of the Master Sword (DoorOfTime:DoorOfTime_Draw, before Dm_TimeTemple_0040 has played) plays
// Dm_TimeTemple_0030, then changes scenes to the Chamber of Sages with Link still a child (EventReserveBancChange,
// BootEventName SageRoom_MeetGanondorf). There SageRoom_MeetGanondorf plays Dm_TimeTemple_0040 (Ganondorf), waits
// 180 frames, adds and equips the Master Sword, swaps the equipment for adult (ReplaceEquipmentForEraChange), makes
// Link adult (Sequence_IsChildhood) and changes scenes again to the Chamber of Sages for Rauru (SageRoom_MeetRauru).
// With both scenes skipped, child Link stood alone in the Chamber for those 180 frames before the fade to adult (test
// report, 0.8.3). Now the first pull fades to black in the Temple of Time and goes straight on to the sword, the
// adult equipment and the scene change for Rauru: the same steps, without the child's stop in the Chamber.
// The entry SageRoom_MeetGanondorf itself is left as it is.

const String FIRST_PULL_DRAW_ENTRY = "DoorOfTime_Draw";
const String MEET_GANONDORF_BOOT = "SageRoom_MeetGanondorf";
const String MEET_RAURU_BOOT = "SageRoom_MeetRauru";
const String GANONDORF_SCENE_SKIP_PREFIX @local = "RandoSkip_Dm_TimeTemple_0040";

<* Zig: isBancChangeTo. *>
fn bool is_banc_change_to(evfl::Flowchart* fc, evfl::Event* e, String boot_event)
{
	if (!fc.is_action(e, "GameSystemActor", "EventReserveBancChange")) return false;
	evfl::Container* params = e.action.params;
	if (params == null) return false;
	return params.is_string("BootEventName", boot_event);
}

<*
 DoorOfTime flow `data` with the first pull going straight to adult (see above). NOT_AS_EXPECTED (with the reason)
 when the flow isn't as expected, Dm_TimeTemple_0040's skip included. Zig: firstPullStraightToAdult.

 @return? patchset::NOT_AS_EXPECTED
*>
fn char[]? first_pull_straight_to_adult(Allocator allocator, char[] data, Progress* progress)
{
	evfl::Document document = flows::read_flow(allocator, data, "DoorOfTime", progress)!;
	evfl::Flowchart* fc = flows::expect_flowchart(&document, "DoorOfTime", progress)!;

	// the first pull's scene change to the Chamber as child: reached from DoorOfTime_Draw, exactly once in the flow
	evfl::EntryPoint*? draw = fc.entry_point(FIRST_PULL_DRAW_ENTRY);
	if (catch draw) return progress.fail(patchset::NOT_AS_EXPECTED, "DoorOfTime has no %s entry", FIRST_PULL_DRAW_ENTRY)~;
	bool[] reached_from_draw = fc.reach(allocator, draw.main_event);
	bool has_child_banc_change = false;
	ushort replaced;
	foreach (i, &e : fc.events)
	{
		if (!is_banc_change_to(fc, e, MEET_GANONDORF_BOOT)) continue;
		if (has_child_banc_change) return progress.fail(patchset::NOT_AS_EXPECTED, "DoorOfTime changes scenes for %s more than once", MEET_GANONDORF_BOOT)~;
		if (!reached_from_draw[i]) return progress.fail(patchset::NOT_AS_EXPECTED, "%s doesn't reach the scene change for %s", FIRST_PULL_DRAW_ENTRY, MEET_GANONDORF_BOOT)~;
		has_child_banc_change = true;
		replaced = (ushort)i;
	}
	if (!has_child_banc_change) return progress.fail(patchset::NOT_AS_EXPECTED, "DoorOfTime has no scene change for %s", MEET_GANONDORF_BOOT)~;

	// SageRoom_MeetGanondorf, step by step: its preload, the skipped Ganondorf scene (flags kept, its fade-in
	// dropped: the screen stays black), the wait; then the sword, which the new path joins, on to the scene change
	// for Rauru
	evfl::EntryPoint*? meet_ganondorf = fc.entry_point(MEET_GANONDORF_BOOT);
	if (catch meet_ganondorf) return progress.fail(patchset::NOT_AS_EXPECTED, "DoorOfTime has no %s entry", MEET_GANONDORF_BOOT)~;
	evfl::EventIndexList flag_events;
	flag_events.init(allocator);
	bool has_sword = false;
	ushort sword;
	ushort current = meet_ganondorf.main_event;
	usz steps = 0;
	for (; current != evfl::NONE && !has_sword; steps++)
	{
		if (steps > 16) return progress.fail(patchset::NOT_AS_EXPECTED, "%s is longer than expected", MEET_GANONDORF_BOOT)~;
		evfl::Event* e = fc.events.get_ref(current);
		if (e.kind != ACTION) return progress.fail(patchset::NOT_AS_EXPECTED, "%s branches before the Master Sword", MEET_GANONDORF_BOOT)~;
		if (fc.is_action(e, "EventSystemActor", "EventTransition"))
		{
			return progress.fail(patchset::NOT_AS_EXPECTED, "%s still plays a scene (Dm_TimeTemple_0040 not skipped)", MEET_GANONDORF_BOOT)~;
		}
		if (fc.is_action(e, "PouchSystemActor", "EventTriggerAddOrRemovePouchContent"))
		{
			has_sword = true;
			sword = current;
			break;
		}
		bool is_preload = fc.is_action(e, "GameSystemActor", "EventTriggerBancRequestBeforehandLoad");
		bool is_wait = fc.is_action(e, "EventSystemActor", "EventWait");
		bool is_skip_step = e.name.starts_with(GANONDORF_SCENE_SKIP_PREFIX);
		if (!is_preload && !is_wait && !is_skip_step) return progress.fail(patchset::NOT_AS_EXPECTED, "%s: %s not expected before the Master Sword", MEET_GANONDORF_BOOT, e.name)~;
		if (is_skip_step && fc.is_action(e, "GameDataActor", "EventTriggerSetGameDataBool")) flag_events.push(current);
		current = e.action.next;
	}
	if (!has_sword) return progress.fail(patchset::NOT_AS_EXPECTED, "%s adds no Master Sword", MEET_GANONDORF_BOOT)~;
	if (flag_events.len() == 0) return progress.fail(patchset::NOT_AS_EXPECTED, "%s: Dm_TimeTemple_0040 not skipped", MEET_GANONDORF_BOOT)~;
	// and after the sword, the scene change for Rauru as adult
	bool[] after_sword = fc.reach(allocator, sword);
	bool reaches_rauru = false;
	foreach (i, &e : fc.events)
	{
		if (after_sword[i] && is_banc_change_to(fc, e, MEET_RAURU_BOOT)) reaches_rauru = true;
	}
	if (!reaches_rauru) return progress.fail(patchset::NOT_AS_EXPECTED, "%s doesn't go on to %s", MEET_GANONDORF_BOOT, MEET_RAURU_BOOT)~;

	// the new path, in the child scene change's place: fade to black (the game's own fade-out parameters,
	// DoorOfTime Event126), the Ganondorf scene's flags, then the sword
	ushort[2] fade_out_call = system_action(fc, allocator, "UISystemActor", "EventEventFadeOut", progress)!;
	List{evfl::Event} new_path;
	new_path.init(allocator);
	new_path.push(evfl::make_action("RandoFirstPull_FadeOut", fade_out_call, evfl::NONE, evfl::container_from(allocator, {
		{ "Color", evfl::int_param(0) },
		{ "IsNoPlayAnime", evfl::bool_param(false) },
		{ "Length", evfl::int_param(3) },
		{ "IsWaitEnd", evfl::bool_param(true) },
	})));
	foreach (k, flag_event : flag_events)
	{
		evfl::ActionEvent original = fc.events[flag_event].action;
		String name = string::format(allocator, "RandoFirstPull_Flag%d", k);
		new_path.push(evfl::make_action(name, { original.actor, original.action }, evfl::NONE, evfl::clone_params(allocator, original.params)));
	}
	// the first one takes the scene change's place (what led to it now leads to the fade), the others are added
	put_chain(allocator, fc, replaced, new_path.array_view(), sword);
	// DoorOfTime_Draw now calls ReplaceEquipmentForEraChange: the entries list the calls they reach
	flows::list_all_reached_calls(allocator, fc);
	return flows::write_back(allocator, &document, "DoorOfTime (first trip to adult)", progress);
}

<*
 Skip Cutscenes: the first trip to adult no longer stops in the Chamber of Sages as child (see above). Run after
 patch_story_scenes, which skips the two scenes. A flow not as expected keeps the stop, with a warning.
 Zig: patchFirstTripToAdult.

 @return? patchset::NOT_AS_EXPECTED, world::GAME_FILES, bytes::INVALID_DATA
*>
fn void? patch_first_trip_to_adult(World* game_world, PatchSet* patches, Progress* progress)
{
	Allocator a = patches.allocator;
	String rel = flow_rel(a, "DoorOfTime");
	if (!game_world.files.exists(rel))
	{
		progress.log("warning: Skip Cutscenes: DoorOfTime not found; the first trip to adult still stops in the Chamber of Sages as child");
		return;
	}
	Latest orig = patches.read(rel)!;
	char[]? new_data = first_pull_straight_to_adult(a, orig.data, progress);
	if (catch failure = new_data)
	{
		if (!is_refusal(failure)) return failure~;
		progress.log("warning: Skip Cutscenes: the first trip to adult still stops in the Chamber of Sages as child (%s)", progress.failure_message());
		return;
	}
	patches.emit_zs(rel, orig, new_data)!;
	evfl::Document document = evfl::read(a, new_data)!;
	String[] events = update_event_info(a, game_world, patches, { { .name = "DoorOfTime", .flowchart = document.flowchart } }, progress)!;
	progress.log("Skip Cutscenes: the first trip to adult goes straight from the Master Sword to Rauru (event info updated for %d events)", events.len);
}

struct FlowAndFlags @local
{
	char[] data;
	String[] flags;
}

<* `effects.flags` that are save flags, each once, then the scene's own played flag when the save has it. *>
fn StringList? saved_flags_of(Allocator allocator, World* game_world, String[] effect_flags) @local
{
	StringList flags;
	flags.init(allocator);
	foreach (f : effect_flags)
	{
		if (!flows::contains(flags.array_view(), f) && gamedata::bool_exists(game_world, f)!) flags.push(f);
	}
	return flags;
}

<*
 Standalone intro scene `data` with its first entry doing nothing but setting its flags. Zig: emptyIntro.

 @return? patchset::NOT_AS_EXPECTED, world::GAME_FILES, bytes::INVALID_DATA
*>
fn FlowAndFlags? empty_intro(Allocator allocator, World* game_world, char[] data, Progress* progress) @local
{
	evfl::Document document = flows::read_flow(allocator, data, "intro", progress)!;
	evfl::Flowchart* fc = document.flowchart;
	if (fc == null) return progress.fail(patchset::NOT_AS_EXPECTED, "no flowchart")~;
	if (fc.entry_points.len() == 0) return progress.fail(patchset::NOT_AS_EXPECTED, "no flowchart")~;
	SceneEffects effects = scene_effects(allocator, &document, true, false, progress)!;
	// its played flag too (Dodongo's Cavern's location area only exists once Dm_DodongoCave_0000 has played)
	String seen = string::format(allocator, "HavePlayedEvent.%s", fc.name);
	StringList flags = saved_flags_of(allocator, game_world, effects.flags)!;
	if (!flows::contains(flags.array_view(), seen) && gamedata::bool_exists(game_world, seen)!) flags.push(seen);

	ushort first = (ushort)fc.events.len();
	foreach (k, f : flags)
	{
		ushort[2] aa = system_action(fc, allocator, "GameDataActor", "EventTriggerSetGameDataBool", progress)!;
		String name = string::format(allocator, "RandoIntro_%d", k);
		fc.add_event(allocator, evfl::make_action(name, aa, evfl::NONE, set_flag_params(allocator, f)));
	}
	if (flags.len() == 0)
	{
		ushort[2] aa = system_action(fc, allocator, "EventSystemActor", "EventWait", progress)!;
		fc.add_event(allocator, evfl::make_action("RandoIntro_Wait", aa, evfl::NONE, wait_params(allocator)));
	}
	ushort count = (ushort)(fc.events.len() - first);
	for (ushort k = 0; k < count; k++)
	{
		fc.events.get_ref((sz)(first + k)).action.next = k + 1 < count ? (ushort)(first + k + 1) : evfl::NONE;
	}
	evfl::EntryPoint* entry = fc.entry_points.get_ref(0);
	entry.main_event = first;
	bool[] reached = fc.reach(allocator, first);
	evfl::EventIndexList keep;
	keep.init(allocator);
	foreach (i : entry.sub_flow_events)
	{
		if (i < reached.len && reached[i]) keep.push(i);
	}
	entry.sub_flow_events = keep;
	char[] out = flows::write_back(allocator, &document, fc.name, progress)!;
	return { .data = out, .flags = flags.array_view() };
}

<* Song scenes a stage trigger starts itself, with no quest flow around them to replace the scene in: Sheik's
   Requiem of Spirit (DesertColossus' EventRequestActor requests Dm_MelodyGet_Spilit; the area's logic starts it
   until HavePlayedEvent.Dm_MelodyGet_Spilit is set). Their own first entry is cut down to what the scene leaves
   behind (song_scene_cut_to_its_effects). Before 0.8.7 they played in full with Skip Cutscenes on.
   Zig: standalone_song_scenes. *>
const String[] STANDALONE_SONG_SCENES = { "Dm_MelodyGet_Spilit" };

struct StandaloneSkip @local
{
	char[] data;
	String[] flags;
	<* null: no gift *>
	String gift;
}

<*
 Song scene `data` (already patched: its gift is the spot's item) with its first entry doing only what the scene
 leaves behind, as a skipped scene in a quest flow does: the actors it sends offstage sent away
 (send_scene_actors_offstage), its flags and its own played flag set, a fade-in (its first fade's colour, else
 black), then its one item handed over. Refused (NOT_AS_EXPECTED) like any skipped scene when it does more than
 talk, animate and hand over one item (scene_effects). Zig: songSceneCutToItsEffects.

 @return? patchset::NOT_AS_EXPECTED, world::GAME_FILES, bytes::INVALID_DATA
*>
fn StandaloneSkip? song_scene_cut_to_its_effects(Allocator allocator, World* game_world, char[] data, Progress* progress) @local
{
	evfl::Document document = flows::read_flow(allocator, data, "song scene", progress)!;
	evfl::Flowchart* fc = document.flowchart;
	if (fc == null) return progress.fail(patchset::NOT_AS_EXPECTED, "no flowchart")~;
	if (fc.entry_points.len() == 0) return progress.fail(patchset::NOT_AS_EXPECTED, "%s has no entry", fc.name)~;
	SceneEffects effects = scene_effects(allocator, &document, false, true, progress)!;
	String gift;
	foreach (item : effects.items)
	{
		switch (item.kind)
		{
			case GIFT: gift = item.gift;
			case ADD: return progress.fail(patchset::NOT_AS_EXPECTED, "%s adds its item itself", fc.name)~;
		}
	}
	String seen = string::format(allocator, "HavePlayedEvent.%s", fc.name);
	StringList flags = saved_flags_of(allocator, game_world, effects.flags)!;
	if (!flows::contains(flags.array_view(), seen))
	{
		// why required: the stage starts the scene again until it is set
		if (!gamedata::bool_exists(game_world, seen)!) return progress.fail(patchset::NOT_AS_EXPECTED, "the save data has no %s", seen)~;
		flags.push(seen);
	}
	evfl::Param fade_colour = evfl::int_param(0);
	if (try fade = first_fade(allocator, &document)) fade_colour = fade.colour;

	ushort first = (ushort)fc.events.len();
	send_scene_actors_offstage(allocator, fc);
	foreach (k, flag : flags)
	{
		ushort[2] set_flag = system_action(fc, allocator, "GameDataActor", "EventTriggerSetGameDataBool", progress)!;
		String name = string::format(allocator, "RandoSkip_%s_%d", fc.name, k);
		fc.add_event(allocator, evfl::make_action(name, set_flag, evfl::NONE, set_flag_params(allocator, flag)));
	}
	ushort[2] fade_in = system_action(fc, allocator, "UISystemActor", "EventEventFadeIn", progress)!;
	String fade_name = string::format(allocator, "RandoSkip_%s_Fade", fc.name);
	fc.add_event(allocator, evfl::make_action(fade_name, fade_in, evfl::NONE, fade_params(allocator, fade_colour)));
	if (gift.ptr != null)
	{
		String gift_name = string::format(allocator, "RandoSkip_%s_Item0", fc.name);
		fc.add_event(allocator, evfl::make_sub_flow(gift_name, GIFT_FLOW, GIFT_ENTRY, evfl::NONE,
			evfl::container_from(allocator, { { "ActorName", evfl::string_param(gift) } })));
	}
	sz count = fc.events.len() - first;
	for (sz k = 0; k < count; k++)
	{
		ushort index = first + (ushort)k;
		*fc.events.get_ref(index).next_ref() = k + 1 < count ? index + 1 : evfl::NONE;
	}
	fc.entry_points.get_ref(0).main_event = first;
	// an entry point lists the sub flow calls it reaches; a missing one hung the game (Clawshot round 13)
	flows::list_all_reached_calls(allocator, fc);
	char[] out = flows::write_back(allocator, &document, fc.name, progress)!;
	return { .data = out, .flags = flags.array_view(), .gift = gift };
}

const String GO_OFFSTAGE_ACTION = "EventGoOffstageForUser";

<* Adds to the end of `fc` one copy of the scene's own EventGoOffstageForUser step for each actor it sends offstage,
   with the scene's own parameters. Why: a standalone scene still starts as an event, and the event brings in the
   actors it creates itself (Sheik and her harp at the Desert Colossus); the full scene sends them away near its
   end. Cut down without that step, Sheik stayed standing there after the item (0.8.7 test FIX087SHEIK).
   Zig: sendSceneActorsOffstage. *>
fn void send_scene_actors_offstage(Allocator allocator, evfl::Flowchart* fc)
{
	evfl::EventIndexList actors_sent;
	actors_sent.init(allocator);
	sz original_count = fc.events.len();
	for (sz index = 0; index < original_count; index++)
	{
		evfl::Event event = fc.events[index];
		if (event.kind != ACTION) continue;
		evfl::ActionEvent action = event.action;
		String? action_name = fc.action_name(&event);
		if (catch action_name) continue;
		if (action_name != GO_OFFSTAGE_ACTION) continue;
		if (actors_sent.contains(action.actor)) continue;
		actors_sent.push(action.actor);
		String name = string::format(allocator, "RandoSkip_%s_Offstage%d", fc.name, actors_sent.len() - 1);
		evfl::Container* params = evfl::clone_params(allocator, action.params);
		fc.add_event(allocator, evfl::make_action(name, { action.actor, action.action }, evfl::NONE, params));
	}
}

<*
 Skip Cutscenes for STANDALONE_SONG_SCENES. Run after the item edits, so the gift is the spot's item.
 Zig: patchStandaloneSongScenes.

 @return? patchset::NOT_AS_EXPECTED, world::GAME_FILES, bytes::INVALID_DATA
*>
fn void? patch_standalone_song_scenes(World* game_world, PatchSet* patches, Progress* progress)
{
	Allocator a = patches.allocator;
	foreach (scene : STANDALONE_SONG_SCENES)
	{
		String rel = flow_rel(a, scene);
		if (!game_world.files.exists(rel))
		{
			progress.log("warning: Skip Cutscenes: %s not found; it still plays", scene);
			continue;
		}
		Latest orig = patches.read(rel)!;
		StandaloneSkip? result = song_scene_cut_to_its_effects(a, game_world, orig.data, progress);
		if (catch failure = result)
		{
			if (!is_refusal(failure)) return failure~;
			progress.log("warning: Skip Cutscenes: %s not changed (%s); it still plays", scene, progress.failure_message());
			continue;
		}
		patches.emit_zs(rel, orig, result.data)!;
		progress.log("Skip Cutscenes: %s cut down (sets %s; hands over %s)", scene, join_names(a, result.flags),
			result.gift.ptr != null ? result.gift : "nothing");
	}
}

<*
 Skip Cutscenes' area intros: the intros AREA_SKIPS and AREA_STANDALONE list. Zig: patchAreaIntros.

 @return? patchset::NOT_AS_EXPECTED, world::GAME_FILES, bytes::INVALID_DATA
*>
fn void? patch_area_intros(World* game_world, PatchSet* patches, Progress* progress)
{
	patch_story_scenes(game_world, patches, progress, AREA_SKIPS, "Skip Cutscenes (area intros)", true)!;
	Allocator a = patches.allocator;
	foreach (scene : AREA_STANDALONE)
	{
		String rel = flow_rel(a, scene);
		if (!game_world.files.exists(rel))
		{
			progress.log("warning: Skip Cutscenes (area intros): %s not found; it still plays", scene);
			continue;
		}
		Latest orig = patches.read(rel)!;
		FlowAndFlags? result = empty_intro(a, game_world, orig.data, progress);
		if (catch failure = result)
		{
			if (!is_refusal(failure)) return failure~;
			progress.log("warning: Skip Cutscenes (area intros): %s not changed (%s); it still plays", scene, progress.failure_message());
			continue;
		}
		patches.emit_zs(rel, orig, result.data)!;
		String joined = join_names(a, result.flags);
		progress.log("Skip Cutscenes (area intros): %s emptied (sets %s)", scene, joined.len > 0 ? joined : "nothing");
	}
}
