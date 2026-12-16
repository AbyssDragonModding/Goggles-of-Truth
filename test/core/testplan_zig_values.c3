// Plans and the dump the Zig reference parser (0.8.9, src/core/testplan.zig) printed for each, used by
// testplan_test.c3. Made by a throwaway Zig harness over the reference's test_plans/ folder (a few real plans copied
// here) and crafted plans that reach every check. Floats are dumped as their bits. Do not edit by hand.
module goggles::tests::core::testplan;

struct ZigPlanDump @private
{
	String id;
	String text;
	String dump;
}

const ZigPlanDump[*] ZIG_PLAN_DUMPS @private = {
	{
		.id = "TEMPLATE.test.toml",
		.text = "# Goggles of Truth Randomizer: test plan template.\r\n"
		"#\r\n"
		"# A test plan describes one test seed: which items go where, and how a NEW game starts in it (where Link\r\n"
		"# appears, his age, the time, what he owns, which quests and cutscenes are already done).\r\n"
		"#\r\n"
		"# Make the seed:            goggles_cli test test_plans/my_test.test.toml\r\n"
		"#   The game and the output folder are the ones the window uses (user_settings.toml); --game and --out change\r\n"
		"#   them. The seed folder is GogglesOfTruth_<name>, and the plan is kept in it as test_plan.toml.\r\n"
		"# Make it again:            run the same command. The folder keeps its seed number. When the settings and\r\n"
		"#   placements haven't changed, its saves are kept (a changed start only shows when you start a new game).\r\n"
		"#   \"Rebuild Seed\" in the window and `goggles_cli generate --rebuild <folder>` use the kept plan too.\r\n"
		"# Look up names:            goggles_cli test-catalog <folder>\r\n"
		"#   writes scenes.txt, start_spots.txt, boot_events.txt, quests.txt, cutscenes.txt, locations.txt and items.txt\r\n"
		"#   for the game you have.\r\n"
		"#\r\n"
		"# The start only applies to a NEW game: start a new file in the test seed.\r\n"
		"# Every name is checked before anything is written. A plan with a wrong name stops with a message that says\r\n"
		"# which name and what the choices are.\r\n"
		"# Copy this file, delete what you don't need: every key except `name` can be left out.\r\n"
		"\r\n"
		"# ---------------------------------------------------------------------------------------------- the seed\r\n"
		"name = \"MYTEST1\"                 # letters, digits, - and _ only; the seed folder is GogglesOfTruth_MYTEST1\r\n"
		"# seed = \"ABCDEFGHJK\"            # leave out for a random seed (kept when the plan is made again)\r\n"
		"# preset = \"Standard\"            # Beginner, Standard, Expert, Hell or Race, on top of your own settings\r\n"
		"# settings_string = \"eNq...\"     # or a settings string instead of your own settings\r\n"
		"\r\n"
		"[settings]\r\n"
		"# Any user_settings.toml setting, changed for this test only (an unknown name or value stops the test):\r\n"
		"# shuffle_ocarinas = true\r\n"
		"# skip_child_zelda = true\r\n"
		"# starting_inventory = [\"Hookshot\", \"Hookshot\", \"Melody_ZeldaLullaby\"]   # 0.8.0 Starting Inventory: item keys\r\n"
		"#                      # (items.txt, second column), one per copy; the logic counts them and one copy of each\r\n"
		"#                      # leaves the item pool. \"Hookshot\" twice is the Longshot.\r\n"
		"\r\n"
		"# ------------------------------------------------------------------------------------------- placements\r\n"
		"[place]\r\n"
		"# \"location\" = \"item\", names as the spoiler log and locations.txt / items.txt show them.\r\n"
		"# The location must be shuffled with these settings. Each item copy can be placed once.\r\n"
		"# A tier of a progressive item (\"Ocarina of Time\", \"Longshot\") placed where no tier can be chosen (an item lying in\r\n"
		"# the world, a Gold Skulltula, a shop shelf, a big or invisible chest) takes one progressive copy out of the pool and\r\n"
		"# gives exactly that tier: test seeds only, normal seeds never put a progressive item there.\r\n"
		"# \"Kokiri Forest Chest 1\" = \"Hookshot\"\r\n"
		"\r\n"
		"[forbid]\r\n"
		"# \"location\" = \"item\" or [\"item\", ...]: these items are never placed there (the seed puts them elsewhere).\r\n"
		"# Same names as [place]. Adds to the settings' own Item Restrictions (Exclusions tab). A Progressive item's name\r\n"
		"# covers every tier of it, with Progressive Items on or off. A name the game doesn't have is ignored (the log says so).\r\n"
		"# \"LW Deku Scrub Nut Upgrade\" = [\"Progressive Bomb Bag\", \"Megaton Hammer\"]\r\n"
		"\r\n"
		"# ------------------------------------------------------------------------------------------- the start\r\n"
		"[start]\r\n"
		"# age = \"adult\"                  # \"child\" or \"adult\"\r\n"
		"#\r\n"
		"# Where Link appears (leave out `scene` for the normal start outside the Kokiri Shop):\r\n"
		"# scene = \"KakarikoVillage\"      # scenes.txt. A scene with a child and an adult version takes the one for `age`\r\n"
		"#                                # (KakarikoVillage -> KakarikoVillage_Adult); you can also name the version.\r\n"
		"#                                # Dungeons and boss rooms take Link at the age you give.\r\n"
		"# start_spot = \"Kakariko_WellSide\"   # start_spots.txt. Leave out for the scene's entrance.\r\n"
		"# position = [-5.78, 85.19, 44.21]   # or exact coordinates instead of a start spot\r\n"
		"# facing = -90                       # degrees, with `position`\r\n"
		"# boot_event = \"SageRoom_MeetRauru\"  # boot_events.txt: an event that starts as soon as the scene has loaded\r\n"
		"#\r\n"
		"# time = 20                      # the hour, 0-23\r\n"
		"# items = [\"Hookshot\", \"Fairy Bow\", \"Bomb Bag\"]   # owned from the start (items.txt); a progressive item\r\n"
		"#                                                 # listed twice gives its second tier. The logic doesn't count\r\n"
		"#                                                 # these, and the seed may hold them again: for a start the\r\n"
		"#                                                 # seed plans around, use starting_inventory in [settings]\r\n"
		"\r\n"
		"# -------------------------------------------------------------------------------------- quests and flags\r\n"
		"[quests]\r\n"
		"# quest = \"step\", from quests.txt. Steps run from NotReady to Complete. Setting a step only moves the quest;\r\n"
		"# items and cutscenes that come with it are separate (give them with items and [cutscenes]).\r\n"
		"# The opening itself moves Meet_DekuTree to Step01, so that quest can't start earlier than that.\r\n"
		"# DoorOfTime = \"Step04\"\r\n"
		"\r\n"
		"[flags]\r\n"
		"# Any save flag by its exact name: true/false, a whole number, or a quoted value name for an Enum flag.\r\n"
		"# \"DungeonInfo.ForestTemple.SmallKeyNum\" = 5\r\n"
		"\r\n"
		"[cutscenes]\r\n"
		"# Cutscenes from cutscenes.txt that already count as seen (they won't play), or as not seen (they play again,\r\n"
		"# even when a setting skips them).\r\n"
		"# seen = [\"Dm_Kokiri_0070\"]\r\n"
		"# unseen = [\"Dm_Kokiri_0150\"]\r\n"
		"\r\n"
		"[cosmetics]\r\n"
		"# Colors, as \"#RRGGBB\" or \"default\" (the game's own). They never change where items are. Left out: the game's colors.\r\n"
		"# navi_glow = \"#00FF00\"            # Navi's usual glow\r\n"
		"# navi_red_glow = \"#0000FF\"        # her glow at enemies (pointing one out, targeting it)\r\n"
		"# Each tunic in parts: Leather (the vest and cap), Cloth (the sleeves and skirt), Threading, Linens (what adult\r\n"
		"# Link wears under it, on his arms and legs). The Goron Tunic's Threading is its gold trim.\r\n"
		"# kokiri_tunic = \"#C83030\"            # Kokiri Tunic Leather\r\n"
		"# kokiri_tunic_cloth = \"#C8B030\"      # Kokiri Tunic Cloth\r\n"
		"# kokiri_tunic_threading = \"#3050C8\"  # Kokiri Tunic Threading\r\n"
		"# kokiri_tunic_linens = \"#40A0C0\"     # Kokiri Tunic Linens (adult)\r\n"
		"# goron_tunic = \"#30B050\"             # Goron Tunic Leather\r\n"
		"# goron_tunic_cloth = \"#3050C8\"       # Goron Tunic Cloth\r\n"
		"# goron_tunic_threading = \"#40E0E0\"   # Goron Tunic Threading\r\n"
		"# goron_tunic_linens = \"#C8B030\"      # Goron Tunic Linens\r\n"
		"# zora_tunic = \"#9040D0\"              # Zora Tunic Leather\r\n"
		"# zora_tunic_cloth = \"#C83030\"        # Zora Tunic Cloth\r\n"
		"# zora_tunic_threading = \"#30B050\"    # Zora Tunic Threading\r\n"
		"# zora_tunic_linens = \"#C8B030\"       # Zora Tunic Linens\r\n"
		"# hearts = \"#2850E6\"                  # the life hearts on the screen (their glow and sparkles too)\r\n"
		"# magic_meter = \"#E62CB4\"             # the magic meter on the screen\r\n"
		"# tunic_blend_mode = \"hue\"            # how the tunics take their colors: \"hue\" (default), \"multiply\" or \"overlay\"\r\n"
		"\r\n"
		"# ------------------------------------------------------------------------------------- recipe: a cutscene\r\n"
		"# To test a cutscene or a quest conversation, start right before it:\r\n"
		"#   1. find the scene and the start spot next to the trigger (start_spots.txt),\r\n"
		"#   2. set the quest step the trigger waits for ([quests]),\r\n"
		"#   3. mark the cutscene as not seen ([cutscenes] unseen), and earlier ones as seen,\r\n"
		"#   4. or start the event directly on arrival (boot_event).\r\n",
		.dump = "name: MYTEST1\n"
		"seed: \n"
		"settings_string: \n"
		"preset: \n"
		"settings: 0\n"
		"placements: 0\n"
		"restrictions: 0\n"
		"age: none\n"
		"spawn: none\n"
		"time: none\n"
		"items: 0\n"
		"quests: 0\n"
		"flags: 0\n"
		"seen: 0\n"
		"unseen: 0\n"
		"cosmetics: 0\n"
		"empty: true\n",
	},
	{
		.id = "examples/adult_kakariko_night.test.toml",
		.text = "# Adult Link by the Kakariko well at night, with the Hookshot and the Fairy Bow, and the Hover Boots in the\r\n"
		"# first Kokiri Forest chest. Tests: an adult scene, a start spot, the time, start items, a placement.\r\n"
		"name = \"TESTKIT1\"\r\n"
		"\r\n"
		"[place]\r\n"
		"\"Kokiri Forest Chest 1\" = \"Hover Boots\"\r\n"
		"\r\n"
		"[start]\r\n"
		"age = \"adult\"\r\n"
		"scene = \"KakarikoVillage\"\r\n"
		"start_spot = \"Kakariko_WellSide\"\r\n"
		"time = 21\r\n"
		"items = [\"Hookshot\", \"Fairy Bow\"]\r\n",
		.dump = "name: TESTKIT1\n"
		"seed: \n"
		"settings_string: \n"
		"preset: \n"
		"settings: 0\n"
		"placements: 1\n"
		"  Kokiri Forest Chest 1 => Hover Boots\n"
		"restrictions: 0\n"
		"age: adult\n"
		"spawn: scene=KakarikoVillage|spot=Kakariko_WellSide|pos=none|facing=0|boot=\n"
		"time: 21\n"
		"items: 2\n"
		"  Hookshot\n"
		"  Fairy Bow\n"
		"quests: 0\n"
		"flags: 0\n"
		"seen: 0\n"
		"unseen: 0\n"
		"cosmetics: 0\n"
		"empty: false\n",
	},
	{
		.id = "examples/feature_item_restrictions.test.toml",
		.text = "# Item Restrictions ([forbid]): the Bomb Bags never go to the Lost Woods Deku Scrub under the bombable rock\r\n"
		"# (the softlock report: a seed's only reachable Bomb Bag was there). The log lists how many rules apply.\r\n"
		"name = \"FORBID1\"\r\n"
		"\r\n"
		"[settings]\r\n"
		"shuffle_scrubs = true\r\n"
		"\r\n"
		"[forbid]\r\n"
		"\"LW Deku Scrub Nut Upgrade\" = \"Progressive Bomb Bag\"   # every Bomb Bag tier\r\n",
		.dump = "name: FORBID1\n"
		"seed: \n"
		"settings_string: \n"
		"preset: \n"
		"settings: 1\n"
		"  shuffle_scrubs = bool:true\n"
		"placements: 0\n"
		"restrictions: 1\n"
		"  LW Deku Scrub Nut Upgrade | Progressive Bomb Bag\n"
		"age: none\n"
		"spawn: none\n"
		"time: none\n"
		"items: 0\n"
		"quests: 0\n"
		"flags: 0\n"
		"seen: 0\n"
		"unseen: 0\n"
		"cosmetics: 0\n"
		"empty: true\n",
	},
	{
		.id = "examples/before_deku_tree_talk.test.toml",
		.text = "# Child Link in front of the Great Deku Tree with the Kokiri Sword and the Deku Shield, before his talk.\r\n"
		"# Tests: a start spot by a trigger, start items, a cutscene marked as not seen.\r\n"
		"name = \"TESTKIT3\"\r\n"
		"\r\n"
		"[start]\r\n"
		"scene = \"KokiriForest\"\r\n"
		"start_spot = \"FrontDekuTree\"\r\n"
		"items = [\"Kokiri Sword\", \"Deku Shield\"]\r\n"
		"\r\n"
		"[cutscenes]\r\n"
		"unseen = [\"Dm_Kokiri_0070\"]\r\n",
		.dump = "name: TESTKIT3\n"
		"seed: \n"
		"settings_string: \n"
		"preset: \n"
		"settings: 0\n"
		"placements: 0\n"
		"restrictions: 0\n"
		"age: none\n"
		"spawn: scene=KokiriForest|spot=FrontDekuTree|pos=none|facing=0|boot=\n"
		"time: none\n"
		"items: 2\n"
		"  Kokiri Sword\n"
		"  Deku Shield\n"
		"quests: 0\n"
		"flags: 0\n"
		"seen: 0\n"
		"unseen: 1\n"
		"  Dm_Kokiri_0070\n"
		"cosmetics: 0\n"
		"empty: false\n",
	},
	{
		.id = "examples/bugfix_open_door_after_zelda.test.toml",
		.text = "# Door of Time: Open, after meeting Zelda (0.8.3 report: seed 8GPACV7JSU, child start; after Zelda and Impa's\r\n"
		"# send-off to Hyrule Field, the Master Sword couldn't be pulled). This seed starts there: child Link in the Temple of\r\n"
		"# Time hall facing the pedestal room, with Zelda met (Goto_HyruleCastle done, the Door of Time quest at Step02, as\r\n"
		"# Impa's send-off leaves it, and her send-off scene seen). Skip Cutscenes is on.\r\n"
		"# Check:\r\n"
		"# - walk to the pedestal: is there a prompt to pull the sword? Does pulling it work?\r\n"
		"# - if it works: the first trip to adult fades to black at the pedestal and goes straight to Rauru as adult (0.8.4:\r\n"
		"#   no more child Link standing alone in the Chamber of Sages). Rauru's item is handed over, then Link is in the\r\n"
		"#   Temple of Time as adult.\r\n"
		"name = \"BUGDOOR1\"\r\n"
		"seed = \"8GPACV7JSU\"\r\n"
		"\r\n"
		"[settings]\r\n"
		"random_start_items = \"off\"\r\n"
		"open_door = \"open\"\r\n"
		"starting_age = \"child\"\r\n"
		"skip_child_zelda = false\r\n"
		"skip_story_scenes = true\r\n"
		"\r\n"
		"[start]\r\n"
		"age = \"child\"\r\n"
		"scene = \"Market\"\r\n"
		"position = [84.751, 104.232, -34.0]\r\n"
		"facing = 90\r\n"
		"\r\n"
		"[quests]\r\n"
		"Goto_HyruleCastle = \"Complete\"\r\n"
		"DoorOfTime = \"Step02\"\r\n"
		"\r\n"
		"[cutscenes]\r\n"
		"seen = [\"Dm_HrlField_0020\"]\r\n",
		.dump = "name: BUGDOOR1\n"
		"seed: 8GPACV7JSU\n"
		"settings_string: \n"
		"preset: \n"
		"settings: 5\n"
		"  random_start_items = string:\"off\"\n"
		"  open_door = string:\"open\"\n"
		"  starting_age = string:\"child\"\n"
		"  skip_child_zelda = bool:false\n"
		"  skip_story_scenes = bool:true\n"
		"placements: 0\n"
		"restrictions: 0\n"
		"age: child\n"
		"spawn: scene=Market|spot=|pos=42a98083,42d076c9,c2080000|facing=42b40000|boot=\n"
		"time: none\n"
		"items: 0\n"
		"quests: 2\n"
		"  Goto_HyruleCastle => Complete\n"
		"  DoorOfTime => Step02\n"
		"flags: 0\n"
		"seen: 1\n"
		"  Dm_HrlField_0020\n"
		"unseen: 0\n"
		"cosmetics: 0\n"
		"empty: false\n",
	},
	{
		.id = "examples/bugfix_086_sage_reward_scene.test.toml",
		.text = "# 0.8.6 fix: after an adult dungeon's boss with Skip Cutscenes on, Link fell through the void in the Chamber of Sages,\r\n"
		"# was put back on a platform and only then got the reward (player reports). The boss's blue warp drops Link at the\r\n"
		"# Chamber's centre, below the platforms; the sage's reward scene is what lifts him onto the platform, and it was\r\n"
		"# skipped too. Now only the sage's awakening talk is skipped and the reward scene plays.\r\n"
		"# Start: adult Link arriving in the Chamber of Sages exactly as Phantom Ganon's blue warp brings him (the same spot\r\n"
		"# and the same event), with Skip Cutscenes on.\r\n"
		"# Check:\r\n"
		"# - no fall: Link appears standing on the centre platform,\r\n"
		"# - no sage awakening talk (Saria doesn't speak), but the reward scene plays: the reward floats down, glows and is\r\n"
		"#   handed over (with these settings it may be a randomized item: its model is shown),\r\n"
		"# - afterwards Link is sent to the Kokiri Forest (adult) warp pad as usual.\r\n"
		"name = \"FIX086SAGE\"\r\n"
		"seed = \"FIX086SAG1\"\r\n"
		"\r\n"
		"[settings]\r\n"
		"random_start_items = \"off\"\r\n"
		"skip_story_scenes = true\r\n"
		"\r\n"
		"[start]\r\n"
		"age = \"adult\"\r\n"
		"scene = \"SageRoom\"\r\n"
		"position = [0.0, 0.0, 0.0]\r\n"
		"facing = 0\r\n"
		"boot_event = \"ForestTemple_SageOfForest_SageRoom\"\r\n",
		.dump = "name: FIX086SAGE\n"
		"seed: FIX086SAG1\n"
		"settings_string: \n"
		"preset: \n"
		"settings: 2\n"
		"  random_start_items = string:\"off\"\n"
		"  skip_story_scenes = bool:true\n"
		"placements: 0\n"
		"restrictions: 0\n"
		"age: adult\n"
		"spawn: scene=SageRoom|spot=|pos=0,0,0|facing=0|boot=ForestTemple_SageOfForest_SageRoom\n"
		"time: none\n"
		"items: 0\n"
		"quests: 0\n"
		"flags: 0\n"
		"seen: 0\n"
		"unseen: 0\n"
		"cosmetics: 0\n"
		"empty: false\n",
	},
	{
		.id = "examples/cosmetics_navi_colors.test.toml",
		.text = "# Cosmetics tab: Navi's colors. Both of her colors are set to something the game never uses, so every change is\r\n"
		"# easy to see.\r\n"
		"# Start: child Link in Kokiri Forest by day, with the Kokiri Sword and the Deku Shield.\r\n"
		"#\r\n"
		"# Colors:\r\n"
		"# - Glow ............ green (#00FF40)\r\n"
		"# - Enemy glow ...... cyan  (#00FFFF)\r\n"
		"#\r\n"
		"# Check:\r\n"
		"# 1. Navi flying beside Link glows green (the light around her, her trail).\r\n"
		"# 2. Target a Kokiri or a sign with ZL, and talk to her: she glows green.\r\n"
		"# 3. Walk up to a Deku Baba (or another enemy) and target it: her glow turns cyan, or darker than in the normal\r\n"
		"#    game. Darker means the enemy glow keeps its red underneath (the color mixes with it); say which you see.\r\n"
		"# 4. The items of the seed are where its spoiler log says (cosmetics never move items).\r\n"
		"# Not changed: her wings' own glow textures.\r\n"
		"name = \"NAVICOLORS\"\r\n"
		"seed = \"NAVICOLOR1\"\r\n"
		"\r\n"
		"[settings]\r\n"
		"random_start_items = \"off\"\r\n"
		"randomize_enemies = false\r\n"
		"randomize_enemy_size = false\r\n"
		"\r\n"
		"[start]\r\n"
		"age = \"child\"\r\n"
		"scene = \"KokiriForest\"\r\n"
		"time = 12\r\n"
		"items = [\"Kokiri Sword\", \"Deku Shield\"]\r\n"
		"\r\n"
		"[cosmetics]\r\n"
		"navi_glow = \"#00FF40\"\r\n"
		"navi_red_glow = \"#00FFFF\"\r\n",
		.dump = "name: NAVICOLORS\n"
		"seed: NAVICOLOR1\n"
		"settings_string: \n"
		"preset: \n"
		"settings: 3\n"
		"  random_start_items = string:\"off\"\n"
		"  randomize_enemies = bool:false\n"
		"  randomize_enemy_size = bool:false\n"
		"placements: 0\n"
		"restrictions: 0\n"
		"age: child\n"
		"spawn: scene=KokiriForest|spot=|pos=none|facing=0|boot=\n"
		"time: 12\n"
		"items: 2\n"
		"  Kokiri Sword\n"
		"  Deku Shield\n"
		"quests: 0\n"
		"flags: 0\n"
		"seen: 0\n"
		"unseen: 0\n"
		"cosmetics: 2\n"
		"  navi_glow = string:\"#00FF40\"\n"
		"  navi_red_glow = string:\"#00FFFF\"\n"
		"empty: false\n",
	},
	{
		.id = "crafted/000",
		.text = "seed = \"X\"",
		.dump = "ERROR InvalidPlan\n"
		"the plan needs name = \"...\"\n",
	},
	{
		.id = "crafted/001",
		.text = "name = \"bad name\"",
		.dump = "ERROR InvalidPlan\n"
		"name = \"bad name\": use letters, digits, '-' and '_' only (it becomes the folder name)\n",
	},
	{
		.id = "crafted/002",
		.text = "name = \"A\"\n"
		"[start]\n"
		"age = \"old\"",
		.dump = "ERROR InvalidPlan\n"
		"[start] age = \"old\": use \"child\" or \"adult\"\n",
	},
	{
		.id = "crafted/003",
		.text = "name = \"A\"\n"
		"[start]\n"
		"position = [1, 2, 3]",
		.dump = "ERROR InvalidPlan\n"
		"[start] start_spot, position, facing and boot_event need a scene\n",
	},
	{
		.id = "crafted/004",
		.text = "name = \"A\"\n"
		"[start]\n"
		"scene = \"X\"\n"
		"start_spot = \"S\"\n"
		"position = [1, 2, 3]",
		.dump = "ERROR InvalidPlan\n"
		"[start] give start_spot or position, not both\n",
	},
	{
		.id = "crafted/005",
		.text = "name = \"A\"\n"
		"[start]\n"
		"scene = \"X\"\n"
		"position = [1, 2]",
		.dump = "ERROR InvalidPlan\n"
		"[start] position must have three numbers [x, y, z]\n",
	},
	{
		.id = "crafted/006",
		.text = "name = \"A\"\n"
		"[start]\n"
		"time = 24",
		.dump = "ERROR InvalidPlan\n"
		"[start] time = 24: use an hour from 0 to 23\n",
	},
	{
		.id = "crafted/007",
		.text = "name = \"A\"\n"
		"[start]\n"
		"spawn = \"X\"",
		.dump = "ERROR InvalidPlan\n"
		"unknown key spawn in [start]\n",
	},
	{
		.id = "crafted/008",
		.text = "name = \"A\"\n"
		"[teleport]",
		.dump = "ERROR InvalidPlan\n"
		"unknown table [teleport] (known: [settings], [place], [forbid], [start], [quests], [flags], [cutscenes], [cosmetics])\n",
	},
	{
		.id = "crafted/009",
		.text = "name = \"A\"\n"
		"[place]\n"
		"\"L\" = \"I\"\n"
		"\"L\" = \"J\"",
		.dump = "ERROR InvalidPlan\n"
		"[place] \"L\" is listed twice\n",
	},
	{
		.id = "crafted/010",
		.text = "name = \"A\"\n"
		"[forbid]\n"
		"\"L\" = 3",
		.dump = "ERROR InvalidPlan\n"
		"[forbid] \"L\": give a quoted item name or a list of them\n",
	},
	{
		.id = "crafted/011",
		.text = "name = \"A\"\n"
		"[cutscenes]\n"
		"seen = [\"X\"]\n"
		"unseen = [\"X\"]",
		.dump = "ERROR InvalidPlan\n"
		"[cutscenes] X is both seen and unseen\n",
	},
	{
		.id = "crafted/012",
		.text = "name = \"A\"\n"
		"[flags]\n"
		"\"F\" = [1]",
		.dump = "ERROR InvalidPlan\n"
		"[flags] \"F\": the value must be true/false, a whole number or a quoted value name\n",
	},
	{
		.id = "crafted/013",
		.text = "",
		.dump = "ERROR InvalidPlan\n"
		"the plan needs name = \"...\"\n",
	},
	{
		.id = "crafted/014",
		.text = "this is not toml",
		.dump = "ERROR InvalidPlan\n"
		"line 1 is not TOML this program reads (strings need quotes; tables are [name])\n",
	},
	{
		.id = "crafted/015",
		.text = "name = \"A\"\n"
		"name = \"B\"",
		.dump = "ERROR InvalidPlan\n"
		"name is given twice\n",
	},
	{
		.id = "crafted/016",
		.text = "name = 3",
		.dump = "ERROR InvalidPlan\n"
		"name must be a quoted text\n",
	},
	{
		.id = "crafted/017",
		.text = "name = \"\"",
		.dump = "ERROR InvalidPlan\n"
		"name can't be empty\n",
	},
	{
		.id = "crafted/018",
		.text = "name = \"A\"\n"
		"bogus = 1",
		.dump = "ERROR InvalidPlan\n"
		"unknown key bogus at the top of the plan\n",
	},
	{
		.id = "crafted/019",
		.text = "name = \"A\"\n"
		"seed = 5",
		.dump = "ERROR InvalidPlan\n"
		"seed must be a quoted text\n",
	},
	{
		.id = "crafted/020",
		.text = "name = \"A\"\n"
		"settings_string = \"eNq\"\n"
		"preset = \"Standard\"\n"
		"seed = \"ABC\"",
		.dump = "name: A\n"
		"seed: ABC\n"
		"settings_string: eNq\n"
		"preset: Standard\n"
		"settings: 0\n"
		"placements: 0\n"
		"restrictions: 0\n"
		"age: none\n"
		"spawn: none\n"
		"time: none\n"
		"items: 0\n"
		"quests: 0\n"
		"flags: 0\n"
		"seen: 0\n"
		"unseen: 0\n"
		"cosmetics: 0\n"
		"empty: true\n",
	},
	{
		.id = "crafted/021",
		.text = "name = \"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa\"",
		.dump = "name: aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa\n"
		"seed: \n"
		"settings_string: \n"
		"preset: \n"
		"settings: 0\n"
		"placements: 0\n"
		"restrictions: 0\n"
		"age: none\n"
		"spawn: none\n"
		"time: none\n"
		"items: 0\n"
		"quests: 0\n"
		"flags: 0\n"
		"seen: 0\n"
		"unseen: 0\n"
		"cosmetics: 0\n"
		"empty: true\n",
	},
	{
		.id = "crafted/022",
		.text = "name = \"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa\"",
		.dump = "ERROR InvalidPlan\n"
		"name = \"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa\": use letters, digits, '-' and '_' only (it becomes the folder name)\n",
	},
	{
		.id = "crafted/023",
		.text = "name = \"caf\xc3\xa9\"",
		.dump = "ERROR InvalidPlan\n"
		"name = \"caf\xc3\xa9\": use letters, digits, '-' and '_' only (it becomes the folder name)\n",
	},
	{
		.id = "crafted/024",
		.text = "name = \"A-b_9\"",
		.dump = "name: A-b_9\n"
		"seed: \n"
		"settings_string: \n"
		"preset: \n"
		"settings: 0\n"
		"placements: 0\n"
		"restrictions: 0\n"
		"age: none\n"
		"spawn: none\n"
		"time: none\n"
		"items: 0\n"
		"quests: 0\n"
		"flags: 0\n"
		"seen: 0\n"
		"unseen: 0\n"
		"cosmetics: 0\n"
		"empty: true\n",
	},
	{
		.id = "crafted/025",
		.text = "name = \"A\"\n"
		"[start]\n"
		"age = 3",
		.dump = "ERROR InvalidPlan\n"
		"[startage must be a quoted text\n",
	},
	{
		.id = "crafted/026",
		.text = "name = \"A\"\n"
		"[start]\n"
		"age = \"Adult\"",
		.dump = "ERROR InvalidPlan\n"
		"[start] age = \"Adult\": use \"child\" or \"adult\"\n",
	},
	{
		.id = "crafted/027",
		.text = "name = \"A\"\n"
		"[start]\n"
		"age = \"child\"",
		.dump = "name: A\n"
		"seed: \n"
		"settings_string: \n"
		"preset: \n"
		"settings: 0\n"
		"placements: 0\n"
		"restrictions: 0\n"
		"age: child\n"
		"spawn: none\n"
		"time: none\n"
		"items: 0\n"
		"quests: 0\n"
		"flags: 0\n"
		"seen: 0\n"
		"unseen: 0\n"
		"cosmetics: 0\n"
		"empty: false\n",
	},
	{
		.id = "crafted/028",
		.text = "name = \"A\"\n"
		"[start]\n"
		"age = \"adult\"\n"
		"age = \"child\"",
		.dump = "ERROR InvalidPlan\n"
		"age is given twice\n",
	},
	{
		.id = "crafted/029",
		.text = "name = \"A\"\n"
		"[place]\n"
		"\"L\" = 3",
		.dump = "ERROR InvalidPlan\n"
		"[place] \"L\": the item must be a quoted name\n",
	},
	{
		.id = "crafted/030",
		.text = "name = \"A\"\n"
		"[place]\n"
		"\"L=x\" = \"I\"",
		.dump = "ERROR InvalidPlan\n"
		"[place] \"L=x\" = \"I\": names can't contain '=' or ';'\n",
	},
	{
		.id = "crafted/031",
		.text = "name = \"A\"\n"
		"[place]\n"
		"\"L\" = \"I;J\"",
		.dump = "ERROR InvalidPlan\n"
		"[place] \"L\" = \"I;J\": names can't contain '=' or ';'\n",
	},
	{
		.id = "crafted/032",
		.text = "name = \"A\"\n"
		"[place]\n"
		"\"\" = \"I\"",
		.dump = "ERROR InvalidPlan\n"
		"[place] \"\" = \"I\": names can't contain '=' or ';'\n",
	},
	{
		.id = "crafted/033",
		.text = "name = \"A\"\n"
		"[place]\n"
		"\"L\" = \"\"",
		.dump = "ERROR InvalidPlan\n"
		"[place] \"L\" = \"\": names can't contain '=' or ';'\n",
	},
	{
		.id = "crafted/034",
		.text = "name = \"A\"\n"
		"[place]\n"
		"\" L \" = \"I\"\n"
		"\"L\" = \"J\"",
		.dump = "ERROR InvalidPlan\n"
		"[place] \"L\" is listed twice\n",
	},
	{
		.id = "crafted/035",
		.text = "name = \"A\"\n"
		"[place]\n"
		"\" L\t\" = \"  I \"\n"
		"\"M\" = \"J\"",
		.dump = "name: A\n"
		"seed: \n"
		"settings_string: \n"
		"preset: \n"
		"settings: 0\n"
		"placements: 2\n"
		"  L => I\n"
		"  M => J\n"
		"restrictions: 0\n"
		"age: none\n"
		"spawn: none\n"
		"time: none\n"
		"items: 0\n"
		"quests: 0\n"
		"flags: 0\n"
		"seen: 0\n"
		"unseen: 0\n"
		"cosmetics: 0\n"
		"empty: true\n",
	},
	{
		.id = "crafted/036",
		.text = "name = \"A\"\n"
		"[forbid]\n"
		"\"L\" = []",
		.dump = "ERROR InvalidPlan\n"
		"[forbid] \"L\": the list is empty\n",
	},
	{
		.id = "crafted/037",
		.text = "name = \"A\"\n"
		"[forbid]\n"
		"\"L\" = [\"A\", 1]",
		.dump = "ERROR InvalidPlan\n"
		"[forbid] \"L\": item names must be quoted\n",
	},
	{
		.id = "crafted/038",
		.text = "name = \"A\"\n"
		"[forbid]\n"
		"\"L|M\" = \"I\"",
		.dump = "ERROR InvalidPlan\n"
		"[forbid] \"L|M\": names can't contain '|'\n",
	},
	{
		.id = "crafted/039",
		.text = "name = \"A\"\n"
		"[forbid]\n"
		"\"L\" = \"I|J\"",
		.dump = "ERROR InvalidPlan\n"
		"[forbid] \"L\": names can't contain '|'\n",
	},
	{
		.id = "crafted/040",
		.text = "name = \"A\"\n"
		"[forbid]\n"
		"\"L\" = [\"A\", \"B\"]\n"
		"\"M\" = \"C\"\n"
		"\"L\" = \"D\"",
		.dump = "name: A\n"
		"seed: \n"
		"settings_string: \n"
		"preset: \n"
		"settings: 0\n"
		"placements: 0\n"
		"restrictions: 4\n"
		"  L | A\n"
		"  L | B\n"
		"  M | C\n"
		"  L | D\n"
		"age: none\n"
		"spawn: none\n"
		"time: none\n"
		"items: 0\n"
		"quests: 0\n"
		"flags: 0\n"
		"seen: 0\n"
		"unseen: 0\n"
		"cosmetics: 0\n"
		"empty: true\n",
	},
	{
		.id = "crafted/041",
		.text = "name = \"A\"\n"
		"[start]\n"
		"scene = \"X\"\n"
		"position = \"x\"",
		.dump = "ERROR InvalidPlan\n"
		"[start] position must be [x, y, z]\n",
	},
	{
		.id = "crafted/042",
		.text = "name = \"A\"\n"
		"[start]\n"
		"scene = \"X\"\n"
		"position = [1, \"a\", 3]",
		.dump = "ERROR InvalidPlan\n"
		"[start] position must be numbers [x, y, z]\n",
	},
	{
		.id = "crafted/043",
		.text = "name = \"A\"\n"
		"[start]\n"
		"scene = \"X\"\n"
		"position = [1e40, -1e-50, 0.1]\n"
		"facing = -0.0",
		.dump = "name: A\n"
		"seed: \n"
		"settings_string: \n"
		"preset: \n"
		"settings: 0\n"
		"placements: 0\n"
		"restrictions: 0\n"
		"age: none\n"
		"spawn: scene=X|spot=|pos=7f800000,80000000,3dcccccd|facing=80000000|boot=\n"
		"time: none\n"
		"items: 0\n"
		"quests: 0\n"
		"flags: 0\n"
		"seen: 0\n"
		"unseen: 0\n"
		"cosmetics: 0\n"
		"empty: false\n",
	},
	{
		.id = "crafted/044",
		.text = "name = \"A\"\n"
		"[start]\n"
		"scene = \"X\"\n"
		"facing = \"x\"",
		.dump = "ERROR InvalidPlan\n"
		"[start] facing must be a number of degrees\n",
	},
	{
		.id = "crafted/045",
		.text = "name = \"A\"\n"
		"[start]\n"
		"facing = 3",
		.dump = "ERROR InvalidPlan\n"
		"[start] start_spot, position, facing and boot_event need a scene\n",
	},
	{
		.id = "crafted/046",
		.text = "name = \"A\"\n"
		"[start]\n"
		"boot_event = \"E\"",
		.dump = "ERROR InvalidPlan\n"
		"[start] start_spot, position, facing and boot_event need a scene\n",
	},
	{
		.id = "crafted/047",
		.text = "name = \"A\"\n"
		"[start]\n"
		"start_spot = \"S\"",
		.dump = "ERROR InvalidPlan\n"
		"[start] start_spot, position, facing and boot_event need a scene\n",
	},
	{
		.id = "crafted/048",
		.text = "name = \"A\"\n"
		"[start]\n"
		"time = \"x\"",
		.dump = "ERROR InvalidPlan\n"
		"[start] time must be an hour from 0 to 23\n",
	},
	{
		.id = "crafted/049",
		.text = "name = \"A\"\n"
		"[start]\n"
		"time = -1",
		.dump = "ERROR InvalidPlan\n"
		"[start] time = -1: use an hour from 0 to 23\n",
	},
	{
		.id = "crafted/050",
		.text = "name = \"A\"\n"
		"[start]\n"
		"time = 1.5",
		.dump = "ERROR InvalidPlan\n"
		"[start] time must be an hour from 0 to 23\n",
	},
	{
		.id = "crafted/051",
		.text = "name = \"A\"\n"
		"[start]\n"
		"time = 0",
		.dump = "name: A\n"
		"seed: \n"
		"settings_string: \n"
		"preset: \n"
		"settings: 0\n"
		"placements: 0\n"
		"restrictions: 0\n"
		"age: none\n"
		"spawn: none\n"
		"time: 0\n"
		"items: 0\n"
		"quests: 0\n"
		"flags: 0\n"
		"seen: 0\n"
		"unseen: 0\n"
		"cosmetics: 0\n"
		"empty: false\n",
	},
	{
		.id = "crafted/052",
		.text = "name = \"A\"\n"
		"[start]\n"
		"time = 23",
		.dump = "name: A\n"
		"seed: \n"
		"settings_string: \n"
		"preset: \n"
		"settings: 0\n"
		"placements: 0\n"
		"restrictions: 0\n"
		"age: none\n"
		"spawn: none\n"
		"time: 23\n"
		"items: 0\n"
		"quests: 0\n"
		"flags: 0\n"
		"seen: 0\n"
		"unseen: 0\n"
		"cosmetics: 0\n"
		"empty: false\n",
	},
	{
		.id = "crafted/053",
		.text = "name = \"A\"\n"
		"[start]\n"
		"items = \"x\"",
		.dump = "ERROR InvalidPlan\n"
		"[start] items must be a list such as [\"A\", \"B\"]\n",
	},
	{
		.id = "crafted/054",
		.text = "name = \"A\"\n"
		"[start]\n"
		"items = [1]",
		.dump = "ERROR InvalidPlan\n"
		"[start] items must list quoted names\n",
	},
	{
		.id = "crafted/055",
		.text = "name = \"A\"\n"
		"[start]\n"
		"items = []",
		.dump = "name: A\n"
		"seed: \n"
		"settings_string: \n"
		"preset: \n"
		"settings: 0\n"
		"placements: 0\n"
		"restrictions: 0\n"
		"age: none\n"
		"spawn: none\n"
		"time: none\n"
		"items: 0\n"
		"quests: 0\n"
		"flags: 0\n"
		"seen: 0\n"
		"unseen: 0\n"
		"cosmetics: 0\n"
		"empty: true\n",
	},
	{
		.id = "crafted/056",
		.text = "name = \"A\"\n"
		"[start]\n"
		"scene = \"X\"\n"
		"facing = 45.5\n"
		"boot_event = \"E\"",
		.dump = "name: A\n"
		"seed: \n"
		"settings_string: \n"
		"preset: \n"
		"settings: 0\n"
		"placements: 0\n"
		"restrictions: 0\n"
		"age: none\n"
		"spawn: scene=X|spot=|pos=none|facing=42360000|boot=E\n"
		"time: none\n"
		"items: 0\n"
		"quests: 0\n"
		"flags: 0\n"
		"seen: 0\n"
		"unseen: 0\n"
		"cosmetics: 0\n"
		"empty: false\n",
	},
	{
		.id = "crafted/057",
		.text = "name = \"A\"\n"
		"[start]\n"
		"scene = \"X\"\n"
		"start_spot = \"S\"",
		.dump = "name: A\n"
		"seed: \n"
		"settings_string: \n"
		"preset: \n"
		"settings: 0\n"
		"placements: 0\n"
		"restrictions: 0\n"
		"age: none\n"
		"spawn: scene=X|spot=S|pos=none|facing=0|boot=\n"
		"time: none\n"
		"items: 0\n"
		"quests: 0\n"
		"flags: 0\n"
		"seen: 0\n"
		"unseen: 0\n"
		"cosmetics: 0\n"
		"empty: false\n",
	},
	{
		.id = "crafted/058",
		.text = "name = \"A\"\n"
		"[start]\n"
		"scene = 3",
		.dump = "ERROR InvalidPlan\n"
		"[startscene must be a quoted text\n",
	},
	{
		.id = "crafted/059",
		.text = "name = \"A\"\n"
		"[start]\n"
		"start_spot = 3",
		.dump = "ERROR InvalidPlan\n"
		"[startstart_spot must be a quoted text\n",
	},
	{
		.id = "crafted/060",
		.text = "name = \"A\"\n"
		"[start]\n"
		"scene = \"X\"\n"
		"position = [0x10, 1.5e2, -7]",
		.dump = "ERROR InvalidPlan\n"
		"[start] position must be numbers [x, y, z]\n",
	},
	{
		.id = "crafted/061",
		.text = "name = \"A\"\n"
		"[start]\n"
		"scene = \"X\"\n"
		"position = [1, 2, 3, 4]",
		.dump = "ERROR InvalidPlan\n"
		"[start] position must have three numbers [x, y, z]\n",
	},
	{
		.id = "crafted/062",
		.text = "name = \"A\"\n"
		"[quests]\n"
		"Q = 1",
		.dump = "ERROR InvalidPlan\n"
		"[quests] Q: the step must be a quoted name such as \"Step02\" or \"Complete\"\n",
	},
	{
		.id = "crafted/063",
		.text = "name = \"A\"\n"
		"[quests]\n"
		"Q = \"Step01\"\n"
		"R = \"Complete\"\n"
		"Q = \"Step02\"",
		.dump = "name: A\n"
		"seed: \n"
		"settings_string: \n"
		"preset: \n"
		"settings: 0\n"
		"placements: 0\n"
		"restrictions: 0\n"
		"age: none\n"
		"spawn: none\n"
		"time: none\n"
		"items: 0\n"
		"quests: 3\n"
		"  Q => Step01\n"
		"  R => Complete\n"
		"  Q => Step02\n"
		"flags: 0\n"
		"seen: 0\n"
		"unseen: 0\n"
		"cosmetics: 0\n"
		"empty: false\n",
	},
	{
		.id = "crafted/064",
		.text = "name = \"A\"\n"
		"[flags]\n"
		"F = \"Step04\"\n"
		"G = false\n"
		"H = -12\n"
		"I = 9223372036854775807",
		.dump = "name: A\n"
		"seed: \n"
		"settings_string: \n"
		"preset: \n"
		"settings: 0\n"
		"placements: 0\n"
		"restrictions: 0\n"
		"age: none\n"
		"spawn: none\n"
		"time: none\n"
		"items: 0\n"
		"quests: 0\n"
		"flags: 4\n"
		"  F = enum:Step04\n"
		"  G = bool:false\n"
		"  H = int:-12\n"
		"  I = int:9223372036854775807\n"
		"seen: 0\n"
		"unseen: 0\n"
		"cosmetics: 0\n"
		"empty: false\n",
	},
	{
		.id = "crafted/065",
		.text = "name = \"A\"\n"
		"[flags]\n"
		"F = 1.5",
		.dump = "ERROR InvalidPlan\n"
		"[flags] \"F\": the value must be true/false, a whole number or a quoted value name\n",
	},
	{
		.id = "crafted/066",
		.text = "name = \"A\"\n"
		"[cutscenes]\n"
		"other = [\"X\"]",
		.dump = "ERROR InvalidPlan\n"
		"unknown key other in [cutscenes]\n",
	},
	{
		.id = "crafted/067",
		.text = "name = \"A\"\n"
		"[cutscenes]\n"
		"seen = \"x\"",
		.dump = "ERROR InvalidPlan\n"
		"[cutscenes] seen must be a list such as [\"A\", \"B\"]\n",
	},
	{
		.id = "crafted/068",
		.text = "name = \"A\"\n"
		"[cutscenes]\n"
		"seen = [1]",
		.dump = "ERROR InvalidPlan\n"
		"[cutscenes] seen must list quoted names\n",
	},
	{
		.id = "crafted/069",
		.text = "name = \"A\"\n"
		"[cutscenes]\n"
		"unseen = [1]",
		.dump = "ERROR InvalidPlan\n"
		"[cutscenes] unseen must list quoted names\n",
	},
	{
		.id = "crafted/070",
		.text = "name = \"A\"\n"
		"[cutscenes]\n"
		"seen = [\"A\", \"B\"]",
		.dump = "name: A\n"
		"seed: \n"
		"settings_string: \n"
		"preset: \n"
		"settings: 0\n"
		"placements: 0\n"
		"restrictions: 0\n"
		"age: none\n"
		"spawn: none\n"
		"time: none\n"
		"items: 0\n"
		"quests: 0\n"
		"flags: 0\n"
		"seen: 2\n"
		"  A\n"
		"  B\n"
		"unseen: 0\n"
		"cosmetics: 0\n"
		"empty: false\n",
	},
	{
		.id = "crafted/071",
		.text = "name = \"A\"\n"
		"[cutscenes]\n"
		"seen = []\n"
		"seen = []",
		.dump = "ERROR InvalidPlan\n"
		"seen is given twice\n",
	},
	{
		.id = "crafted/072",
		.text = "name = \"A\"\n"
		"[settings]\n"
		"a = 1\n"
		"b = 1.25\n"
		"c = \"x\"\n"
		"d = true\n"
		"e = [1, \"y\", [2]]\n"
		"f = 1979-05-27\n"
		"g = -0.0\n"
		"h = inf",
		.dump = "name: A\n"
		"seed: \n"
		"settings_string: \n"
		"preset: \n"
		"settings: 8\n"
		"  a = int:1\n"
		"  b = float:3ff4000000000000\n"
		"  c = string:\"x\"\n"
		"  d = bool:true\n"
		"  e = array[int:1, string:\"y\", array[int:2]]\n"
		"  f = other\n"
		"  g = float:8000000000000000\n"
		"  h = other\n"
		"placements: 0\n"
		"restrictions: 0\n"
		"age: none\n"
		"spawn: none\n"
		"time: none\n"
		"items: 0\n"
		"quests: 0\n"
		"flags: 0\n"
		"seen: 0\n"
		"unseen: 0\n"
		"cosmetics: 0\n"
		"empty: true\n",
	},
	{
		.id = "crafted/073",
		.text = "name = \"A\"\n"
		"[cosmetics]\n"
		"tunic = \"#FF0000\"\n"
		"n = 3",
		.dump = "name: A\n"
		"seed: \n"
		"settings_string: \n"
		"preset: \n"
		"settings: 0\n"
		"placements: 0\n"
		"restrictions: 0\n"
		"age: none\n"
		"spawn: none\n"
		"time: none\n"
		"items: 0\n"
		"quests: 0\n"
		"flags: 0\n"
		"seen: 0\n"
		"unseen: 0\n"
		"cosmetics: 2\n"
		"  tunic = string:\"#FF0000\"\n"
		"  n = int:3\n"
		"empty: true\n",
	},
	{
		.id = "crafted/074",
		.text = "name = \"A\"\n"
		"[settings]\n"
		"[cosmetics]\n"
		"[place]\n"
		"[forbid]\n"
		"[start]\n"
		"[quests]\n"
		"[flags]\n"
		"[cutscenes]",
		.dump = "name: A\n"
		"seed: \n"
		"settings_string: \n"
		"preset: \n"
		"settings: 0\n"
		"placements: 0\n"
		"restrictions: 0\n"
		"age: none\n"
		"spawn: none\n"
		"time: none\n"
		"items: 0\n"
		"quests: 0\n"
		"flags: 0\n"
		"seen: 0\n"
		"unseen: 0\n"
		"cosmetics: 0\n"
		"empty: true\n",
	},
	{
		.id = "crafted/075",
		.text = "name = \"A\"\n"
		"[start]\n"
		"[start]\n"
		"age = \"adult\"",
		.dump = "name: A\n"
		"seed: \n"
		"settings_string: \n"
		"preset: \n"
		"settings: 0\n"
		"placements: 0\n"
		"restrictions: 0\n"
		"age: adult\n"
		"spawn: none\n"
		"time: none\n"
		"items: 0\n"
		"quests: 0\n"
		"flags: 0\n"
		"seen: 0\n"
		"unseen: 0\n"
		"cosmetics: 0\n"
		"empty: false\n",
	},
	{
		.id = "crafted/076",
		.text = "name = \"A\"\n"
		"[start]\n"
		"age = \"adult\"\n"
		"[start]\n"
		"age = \"x\"",
		.dump = "ERROR InvalidPlan\n"
		"age is given twice\n",
	},
	{
		.id = "crafted/077",
		.text = "[start]\n"
		"age = \"adult\"",
		.dump = "ERROR InvalidPlan\n"
		"the plan needs name = \"...\"\n",
	},
	{
		.id = "crafted/078",
		.text = "name = \"A\"\n"
		"[place]\n"
		"\"L\" = \"I\"\n"
		"[place]\n"
		"\"L\" = \"J\"",
		.dump = "ERROR InvalidPlan\n"
		"[place] \"L\" is listed twice\n",
	},
	{
		.id = "crafted/079",
		.text = "name = \"A\"\n"
		"[start]\n"
		"scene = \"X\"\n"
		"position = [1, 2, 3]\n"
		"position = [4, 5, 6]",
		.dump = "ERROR InvalidPlan\n"
		"position is given twice\n",
	},
	{
		.id = "crafted/080",
		.text = "[x",
		.dump = "ERROR InvalidPlan\n"
		"line 1 is not TOML this program reads (strings need quotes; tables are [name])\n",
	},
	{
		.id = "crafted/081",
		.text = "name = \"A\"\n"
		"seed = \n",
		.dump = "ERROR InvalidPlan\n"
		"line 2 is not TOML this program reads (strings need quotes; tables are [name])\n",
	},
	{
		.id = "crafted/082",
		.text = "name = \"A\" # c\n"
		"[place] # c\n"
		"\"K\" = \"V\" # c",
		.dump = "name: A\n"
		"seed: \n"
		"settings_string: \n"
		"preset: \n"
		"settings: 0\n"
		"placements: 1\n"
		"  K => V\n"
		"restrictions: 0\n"
		"age: none\n"
		"spawn: none\n"
		"time: none\n"
		"items: 0\n"
		"quests: 0\n"
		"flags: 0\n"
		"seen: 0\n"
		"unseen: 0\n"
		"cosmetics: 0\n"
		"empty: true\n",
	},
};
