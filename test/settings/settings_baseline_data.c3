// Generated from C:\Users\Brenn\Documents\0. Programming\C3\seed-baseline\zig\manifest.json (the 75-seed baseline of
// docs/BASELINE.md, made by the Zig reference 0.8.9): every distinct settings case, its changes to the defaults (or
// preset), the settings string given on the command line (written by Python's zlib) and the one the Zig CLI reported.
module goggles::tests::settings::baseline_data;
import goggles::settings::settings;

struct BaselineChange
{
	String name;
	InputKind kind;
	bool boolean;
	long integer;
	String text;
	String[] list;
}

struct BaselineCase
{
	String seed_ids;
	String preset;
	BaselineChange[] changes;
	String input_string;
	String reported_string;
}

const BaselineChange[*] CHANGES_6 @private = {
	{ .name = "starting_age", .kind = STRING, .text = "adult" },
};
const BaselineChange[*] CHANGES_7 @private = {
	{ .name = "starting_age", .kind = STRING, .text = "random" },
};
const BaselineChange[*] CHANGES_8 @private = {
	{ .name = "small_keys", .kind = STRING, .text = "own" },
};
const BaselineChange[*] CHANGES_9 @private = {
	{ .name = "small_keys", .kind = STRING, .text = "any_dungeon" },
};
const BaselineChange[*] CHANGES_10 @private = {
	{ .name = "small_keys", .kind = STRING, .text = "overworld" },
};
const BaselineChange[*] CHANGES_11 @private = {
	{ .name = "small_keys", .kind = STRING, .text = "anywhere" },
};
const BaselineChange[*] CHANGES_12 @private = {
	{ .name = "key_ring_forest", .kind = BOOLEAN, .boolean = false },
	{ .name = "key_ring_gtg", .kind = BOOLEAN, .boolean = false },
	{ .name = "key_ring_water", .kind = BOOLEAN, .boolean = false },
	{ .name = "key_rings", .kind = STRING, .text = "choose" },
	{ .name = "small_keys", .kind = STRING, .text = "anywhere" },
};
const BaselineChange[*] CHANGES_13 @private = {
	{ .name = "key_rings", .kind = STRING, .text = "random" },
	{ .name = "small_keys", .kind = STRING, .text = "own" },
};
const BaselineChange[*] CHANGES_14 @private = {
	{ .name = "small_keys", .kind = STRING, .text = "remove" },
};
const BaselineChange[*] CHANGES_15 @private = {
	{ .name = "boss_keys", .kind = STRING, .text = "anywhere" },
};
const BaselineChange[*] CHANGES_16 @private = {
	{ .name = "boss_keys", .kind = STRING, .text = "own" },
	{ .name = "maps_compasses", .kind = STRING, .text = "own" },
	{ .name = "small_keys", .kind = STRING, .text = "own" },
};
const BaselineChange[*] CHANGES_17 @private = {
	{ .name = "maps_compasses", .kind = STRING, .text = "anywhere" },
};
const BaselineChange[*] CHANGES_18 @private = {
	{ .name = "shuffle_pots", .kind = BOOLEAN, .boolean = true },
};
const BaselineChange[*] CHANGES_19 @private = {
	{ .name = "shuffle_dampe_dig_spots", .kind = BOOLEAN, .boolean = true },
	{ .name = "shuffle_fountain_fairies", .kind = BOOLEAN, .boolean = true },
	{ .name = "shuffle_pots", .kind = BOOLEAN, .boolean = true },
};
const BaselineChange[*] CHANGES_20 @private = {
	{ .name = "tokensanity", .kind = STRING, .text = "all" },
};
const BaselineChange[*] CHANGES_21 @private = {
	{ .name = "tokensanity", .kind = STRING, .text = "dungeons" },
};
const BaselineChange[*] CHANGES_22 @private = {
	{ .name = "tokensanity", .kind = STRING, .text = "overworld" },
};
const BaselineChange[*] CHANGES_23 @private = {
	{ .name = "shop_prices", .kind = STRING, .text = "random_giant" },
	{ .name = "shopsanity", .kind = STRING, .text = "4" },
};
const BaselineChange[*] CHANGES_24 @private = {
	{ .name = "shopsanity", .kind = STRING, .text = "random" },
};
const BaselineChange[*] CHANGES_25 @private = {
	{ .name = "scrub_prices", .kind = STRING, .text = "remake_adult" },
	{ .name = "shuffle_scrubs", .kind = BOOLEAN, .boolean = true },
};
const BaselineChange[*] CHANGES_26 @private = {
	{ .name = "shuffle_songs", .kind = STRING, .text = "anywhere" },
};
const BaselineChange[*] CHANGES_27 @private = {
	{ .name = "shuffle_rewards", .kind = STRING, .text = "anywhere" },
};
const BaselineChange[*] CHANGES_28 @private = {
	{ .name = "shuffle_ocarinas", .kind = BOOLEAN, .boolean = true },
	{ .name = "shuffle_rupees", .kind = BOOLEAN, .boolean = true },
	{ .name = "shuffle_weird_egg", .kind = BOOLEAN, .boolean = true },
};
const BaselineChange[*] CHANGES_29 @private = {
	{ .name = "shuffle_fairies", .kind = BOOLEAN, .boolean = false },
	{ .name = "shuffle_house", .kind = BOOLEAN, .boolean = false },
	{ .name = "shuffle_kokiri_sword", .kind = BOOLEAN, .boolean = false },
	{ .name = "shuffle_npc", .kind = BOOLEAN, .boolean = false },
	{ .name = "shuffle_quest", .kind = BOOLEAN, .boolean = false },
};
const BaselineChange[*] CHANGES_30 @private = {
	{ .name = "bridge_tokens", .kind = INT, .integer = 30 },
	{ .name = "rainbow_bridge", .kind = STRING, .text = "tokens" },
};
const BaselineChange[*] CHANGES_31 @private = {
	{ .name = "bridge_medallions_random", .kind = BOOLEAN, .boolean = true },
	{ .name = "rainbow_bridge", .kind = STRING, .text = "medallions" },
};
const BaselineChange[*] CHANGES_32 @private = {
	{ .name = "rainbow_bridge", .kind = STRING, .text = "everything" },
};
const BaselineChange[*] CHANGES_33 @private = {
	{ .name = "open_dmt", .kind = STRING, .text = "open" },
	{ .name = "open_door", .kind = STRING, .text = "open" },
	{ .name = "open_forest", .kind = STRING, .text = "open" },
	{ .name = "open_zora", .kind = STRING, .text = "open" },
};
const BaselineChange[*] CHANGES_34 @private = {
	{ .name = "open_dmt", .kind = STRING, .text = "random" },
	{ .name = "open_door", .kind = STRING, .text = "random" },
	{ .name = "open_forest", .kind = STRING, .text = "random" },
	{ .name = "open_zora", .kind = STRING, .text = "random" },
	{ .name = "rainbow_bridge", .kind = STRING, .text = "random" },
};
const BaselineChange[*] CHANGES_35 @private = {
	{ .name = "item_pool", .kind = STRING, .text = "minimal" },
};
const BaselineChange[*] CHANGES_36 @private = {
	{ .name = "chest_size_matches", .kind = BOOLEAN, .boolean = true },
	{ .name = "item_pool", .kind = STRING, .text = "scarce" },
	{ .name = "refill_needs_item", .kind = BOOLEAN, .boolean = false },
};
const BaselineChange[*] CHANGES_37 @private = {
	{ .name = "barren_dungeons", .kind = STRING, .text = "3" },
};
const BaselineChange[*] CHANGES_38 @private = {
	{ .name = "random_start_items", .kind = STRING, .text = "3" },
};
const String[*] LIST_39_STARTING_INVENTORY @private = { "Hookshot", "Hookshot", "HoverBoot", "Melody_ZeldaLullaby" };
const BaselineChange[*] CHANGES_39 @private = {
	{ .name = "starting_inventory", .kind = LIST, .list = &LIST_39_STARTING_INVENTORY },
};
const String[*] LIST_40_EXCLUDED_LOCATIONS @private = { "LH Child Fishing", "Market Bombchu Bowling Bomb Bag" };
const BaselineChange[*] CHANGES_40 @private = {
	{ .name = "excluded_locations", .kind = LIST, .list = &LIST_40_EXCLUDED_LOCATIONS },
	{ .name = "gossip_stones", .kind = STRING, .text = "no_mask" },
	{ .name = "hint_distribution", .kind = STRING, .text = "balanced" },
};
const String[*] LIST_41_ITEM_RESTRICTIONS @private = { "LW Ocarina Memory Game | Hover Boots" };
const BaselineChange[*] CHANGES_41 @private = {
	{ .name = "hint_distribution", .kind = STRING, .text = "useless" },
	{ .name = "item_restrictions", .kind = LIST, .list = &LIST_41_ITEM_RESTRICTIONS },
};
const BaselineChange[*] CHANGES_42 @private = {
	{ .name = "randomize_enemies", .kind = BOOLEAN, .boolean = true },
	{ .name = "randomize_enemy_size", .kind = BOOLEAN, .boolean = true },
};
const BaselineChange[*] CHANGES_43 @private = {
	{ .name = "hardcore_delete_save_on_death", .kind = BOOLEAN, .boolean = true },
	{ .name = "hardcore_lose_container_per_hit", .kind = BOOLEAN, .boolean = true },
	{ .name = "hardcore_one_heart_start", .kind = BOOLEAN, .boolean = true },
	{ .name = "hardcore_scarce_heart_drops", .kind = BOOLEAN, .boolean = true },
	{ .name = "hardcore_shield_blocks_half_damage", .kind = BOOLEAN, .boolean = true },
};
const BaselineChange[*] CHANGES_44 @private = {
	{ .name = "big_poe_one", .kind = BOOLEAN, .boolean = true },
	{ .name = "bunny_hood_speed_boost", .kind = STRING, .text = "2.0" },
	{ .name = "gs_any_time", .kind = BOOLEAN, .boolean = true },
	{ .name = "skip_child_zelda", .kind = BOOLEAN, .boolean = true },
	{ .name = "skip_epona_race", .kind = BOOLEAN, .boolean = true },
	{ .name = "skip_ganon_trials", .kind = BOOLEAN, .boolean = true },
	{ .name = "skip_mask_quest", .kind = BOOLEAN, .boolean = true },
	{ .name = "skip_npc_dialogs", .kind = BOOLEAN, .boolean = true },
	{ .name = "skip_story_scenes", .kind = BOOLEAN, .boolean = true },
};
const BaselineChange[*] CHANGES_45 @private = {
	{ .name = "boss_keys", .kind = STRING, .text = "anywhere" },
	{ .name = "logic_rules", .kind = STRING, .text = "none" },
	{ .name = "reachable_locations", .kind = STRING, .text = "beatable" },
	{ .name = "shopsanity", .kind = STRING, .text = "4" },
	{ .name = "shuffle_pots", .kind = BOOLEAN, .boolean = true },
	{ .name = "shuffle_rewards", .kind = STRING, .text = "anywhere" },
	{ .name = "shuffle_rupees", .kind = BOOLEAN, .boolean = true },
	{ .name = "shuffle_scrubs", .kind = BOOLEAN, .boolean = true },
	{ .name = "shuffle_songs", .kind = STRING, .text = "anywhere" },
	{ .name = "small_keys", .kind = STRING, .text = "anywhere" },
	{ .name = "tokensanity", .kind = STRING, .text = "all" },
};

const BaselineCase[*] BASELINE_CASES = {
	{
		.seed_ids = "1001 1002 1003 1004 1005 1006 1007 1008 1009 1010",
		.preset = "",
		.input_string = "",
		.reported_string = "eJyrrgUAAXUA-Q",
	},
	{
		.seed_ids = "1011 1012 1013 1014 1015",
		.preset = "Beginner",
		.input_string = "",
		.reported_string = "eJxdj9EOgzAIRf-lz_sCf4agrZXYQlMwZi7797Etc4lv7bkHcnmEkTI0SSCcwmB9S7eQRZUaqDnTMAQWqKhr8EQB-Q5G9ZQXYoNIap3GzUjYB_wjnN2v2BQmqQ1VP6vUsBvsZIun0hJDrOb8_TyJSL-gWXrSq3dIxz_SZZvnkmCVlTqB7tJjGGYs6iV19XumhUqEI5WIv_IfnpGFwfu7-w2eL0d3ZXY",
	},
	{
		.seed_ids = "1016 1017 1018 1019 1020",
		.preset = "Standard",
		.input_string = "",
		.reported_string = "eJxVj8Fuw0AIRP-Fc0495mcQNthG3sBqYVWlVf-9m1Z2kgsavdFohm-YdMXqgm4C12xdLrAGkt0x9XaiTS2RNbLp1FPd4AoTFbJZGC7gVQzZvQ380AdavEnkgHPxEEaWvQ8vNq9Bpnkf1scf6MtSBJluddwxKapnHO2H3eSTGg8M_-olGXPr0zOwa8V508L4JYXpja9kbjg-oXIG0nexcxJ3W8Ut4OcX_2JpQA",
	},
	{
		.seed_ids = "1021 1022 1023 1024 1025",
		.preset = "Expert",
		.input_string = "",
		.reported_string = "eJx9kMFOxDAMRP8l5z1y2p-xnMRNA6kd2QnVCvHvmAIFaYFLFPl5Zmy_BOTHCcIEaaYk4bpgM7qEiAWibNGABaJiokbjpFmycHHw1XWStfKAXG1ojXNU4XB1r4acKIdL2LAbJNk6mpGrwjNybQ0dKVaOsntYzYUcbZSxNbcwp4ZaEcxTQZL_Gc9ISzojdK3pcFTkLBvsrvWJHa_S_6fmM4ybw4ejMJelEWTcur-1gHUZLh066Rt_DnFX_61XaUfN7-nIt30lpR85OjvRneTY6b7q6_9hs1PVDFTKqRmoo_q58Djmx94uGPJEfG7sZwivb2lpvbQ",
	},
	{
		.seed_ids = "1026 1027 1028 1029 1030",
		.preset = "Hell",
		.input_string = "",
		.reported_string = "eJx9kMFuwzAIht_F5x536ssgbBOXNYEI40XVtHcvrbZsUrZdLIuP78f4PaG8DlAhKKMUTecJ506nlLFB1iV3EIVsWGgm32nVqtICfHXt5MLiULm7cR7OKumcRg-593RKhixZtwjk2igQvZHdPKQWtKMxQo9k0BJ3wT22FxsZVuNCMSsZLXglaIziD_Gi67-wo7Dfgr08C2OaZoKKyxonN-irephug77x5xMO9d96jTa0-hiOctsuZPRjjo2V6KA8NzpWY_k_YjZiq0Ct7Y6jefwc4PMrDaXqEoLrlWTfGOc5fdwBPUGy9A",
	},
	{
		.seed_ids = "1031 1032 1033 1034 1035",
		.preset = "Race",
		.input_string = "",
		.reported_string = "eJxNj8FuxDAIRP_F5xz3tD-DSEwcFBssQxRtq_57yUZb9QbzYBi-08wFuhKoUHr6OGhK8-BcCBplrJVVLD0fUypqxh3MYzKUJAoNbU9BDFBe4Nz-LDYWh8zmg-fDwyMWolEpMd-wGyzaOpq9rcxxOJzsW1DtJJBVR4Cr_kirDjIPcalqlCHTfgQbyDLrCXfowP9iT8m2Y10rwaATR75u3dWF9vhm2bhm-KKa8RP9rRcUFYj0WO0GP7-4FG0o",
	},
	{
		.seed_ids = "1036",
		.preset = "",
		.changes = &CHANGES_6,
		.input_string = "eNqrViouSSwqycxLj09MT1WyUkpMKc0pUaoFAHD1CM0",
		.reported_string = "eJyrViouSSwqycxLj09MT1WyUkpMKc0pUaoFAHD1CM0",
	},
	{
		.seed_ids = "1037",
		.preset = "",
		.changes = &CHANGES_7,
		.input_string = "eNqrViouSSwqycxLj09MT1WyUipKzEvJz1WqBQB6dwk0",
		.reported_string = "eJyrViouSSwqycxLj09MT1WyUipKzEvJz1WqBQB6dwk0",
	},
	{
		.seed_ids = "1038",
		.preset = "",
		.changes = &CHANGES_8,
		.input_string = "eNqrVirOTczJic9OrSxWslLKL89TqgUATkwHQw",
		.reported_string = "eJyrVirOTczJic9OrSxWslLKL89TqgUATkwHQw",
	},
	{
		.seed_ids = "1039",
		.preset = "",
		.changes = &CHANGES_9,
		.input_string = "eNqrVirOTczJic9OrSxWslJKzKuMTynNS0_Nz1OqBQCYEAqG",
		.reported_string = "eJyrVirOTczJic9OrSxWslJKzKuMTynNS0_Nz1OqBQCYEAqG",
	},
	{
		.seed_ids = "1040",
		.preset = "",
		.changes = &CHANGES_10,
		.input_string = "eNqrVirOTczJic9OrSxWslLKL0stKs8vyklRqgUAhEoJ0w",
		.reported_string = "eJyrVirOTczJic9OrSxWslLKL0stKs8vyklRqgUAhEoJ0w",
	},
	{
		.seed_ids = "1041",
		.preset = "",
		.changes = &CHANGES_11,
		.input_string = "eNqrVirOTczJic9OrSxWslJKzKssz0gtSlWqBQB5nAlS",
		.reported_string = "eJyrVirOTczJic9OrSxWslJKzKssz0gtSlWqBQB5nAlS",
	},
	{
		.seed_ids = "1042",
		.preset = "",
		.changes = &CHANGES_12,
		.input_string = "eNplyUEKgCAQBdC7_LUn8DIyxFcjU5gRRKK7V6sWbt-7cHAG3WsKsSmtw0cpRvd76mnFIZ26sMFjy60Z4WCnlBLe-lTqHJlK3A-CBynI",
		.reported_string = "eJxlyUEKgCAQBdC7_LUn8DIyxFcjU5gRRKK7V6sWbt-7cHAG3WsKsSmtw0cpRvd76mnFIZ26sMFjy60Z4WCnlBLe-lTqHJlK3A-CBynI",
	},
	{
		.seed_ids = "1043",
		.preset = "",
		.changes = &CHANGES_13,
		.input_string = "eNqrVspOrYwvysxLL1ayUipKzEvJz1XSUSrOTczJiQdKgUTzy_OUagE0Uw59",
		.reported_string = "eJyrVspOrYwvysxLL1ayUipKzEvJz1XSUSrOTczJiQdKgUTzy_OUagE0Uw59",
	},
	{
		.seed_ids = "1044",
		.preset = "",
		.changes = &CHANGES_14,
		.input_string = "eNqrVirOTczJic9OrSxWslIqSs3NL0tVqgUAZv4IfQ",
		.reported_string = "eJyrVirOTczJic9OrSxWslIqSs3NL0tVqgUAZv4IfQ",
	},
	{
		.seed_ids = "1045",
		.preset = "",
		.changes = &CHANGES_15,
		.input_string = "eNqrVkrKLy6Oz06tLFayUkrMqyzPSC1KVaoFAG_uCPA",
		.reported_string = "eJyrVkrKLy6Oz06tLFayUkrMqyzPSC1KVaoFAG_uCPA",
	},
	{
		.seed_ids = "1046",
		.preset = "",
		.changes = &CHANGES_16,
		.input_string = "eNqrVkrKLy6Oz06tLFayUsovz1PSUcpNLCiOT87PLUgsLk5FCBfnJubkIKusBQCfwRV3",
		.reported_string = "eJyrVkrKLy6Oz06tLFayUsovz1PSUSrOTczJQRaqBQAHkg1X",
	},
	{
		.seed_ids = "1047",
		.preset = "",
		.changes = &CHANGES_17,
		.input_string = "eNqrVspNLCiOT87PLUgsLk4tVrJSSsyrLM9ILUpVqgUApmMK_A",
		.reported_string = "eJyrVspNLCiOT87PLUgsLk4tVrJSSsyrLM9ILUpVqgUApmMK_A",
	},
	{
		.seed_ids = "1048",
		.preset = "",
		.changes = &CHANGES_18,
		.input_string = "eNqrVirOKE1Ly0mNL8gvKVayKikqTa0FAFoXCEk",
		.reported_string = "eJyrVirOKE1Ly0mNL8gvKVayKikqTa0FAFoXCEk",
	},
	{
		.seed_ids = "1049",
		.preset = "",
		.changes = &CHANGES_19,
		.input_string = "eNqrVirOKE1Ly0mNT0nMLQCSmenxxQX5JcVKViVFpak6cOm0_NK8ksTMvPi0xMyizFQMeYSeWgBq0yCN",
		.reported_string = "eJyrVirOKE1Ly0mNT0nMLQCSmenxxQX5JcVKViVFpak6cOm0_NK8ksTMvPi0xMyizFQMeYSeWgBq0yCN",
	},
	{
		.seed_ids = "1050",
		.preset = "",
		.changes = &CHANGES_20,
		.input_string = "eNqrVirJz07NK07MyyypVLJSSszJUaoFAFfSB60",
		.reported_string = "eJyrVirJz07NK07MyyypVLJSSszJUaoFAFfSB60",
	},
	{
		.seed_ids = "1051",
		.preset = "",
		.changes = &CHANGES_21,
		.input_string = "eNqrVirJz07NK07MyyypVLJSSinNS0_NzytWqgUAhgIJ1w",
		.reported_string = "eJyrVirJz07NK07MyyypVLJSSinNS0_NzytWqgUAhgIJ1w",
	},
	{
		.seed_ids = "1052",
		.preset = "",
		.changes = &CHANGES_22,
		.input_string = "eNqrVirJz07NK07MyyypVLJSyi9LLSrPL8pJUaoFAJFmClg",
		.reported_string = "eJyrVirJz07NK07MyyypVLJSyi9LLSrPL8pJUaoFAJFmClg",
	},
	{
		.seed_ids = "1053",
		.preset = "",
		.changes = &CHANGES_23,
		.input_string = "eNqrVirOyC-ILyjKTE4tVrJSKkrMS8nPjU_PTMwrUdIBSxYn5mWWVALlTJRqAaGLEME",
		.reported_string = "eJyrVirOyC-ILyjKTE4tVrJSKkrMS8nPjU_PTMwrUdIBSxYn5mWWVALlTJRqAaGLEME",
	},
	{
		.seed_ids = "1054",
		.preset = "",
		.changes = &CHANGES_24,
		.input_string = "eNqrVirOyC8oTszLLKlUslIqSsxLyc9VqgUAaJ4Ijg",
		.reported_string = "eJyrVirOyC8oTszLLKlUslIqSsxLyc9VqgUAaJ4Ijg",
	},
	{
		.seed_ids = "1055",
		.preset = "",
		.changes = &CHANGES_25,
		.input_string = "eNqrVipOLipNii8oykxOLVayUipKzU3MTo1PTCnNKVHSUSrOKE1Ly0mNB6sCypcUlabWAgAV-hP1",
		.reported_string = "eJyrVipOLipNii8oykxOLVayUipKzU3MTo1PTCnNKVHSUSrOKE1Ly0mNB6sCypcUlabWAgAV-hP1",
	},
	{
		.seed_ids = "1056",
		.preset = "",
		.changes = &CHANGES_26,
		.input_string = "eNqrVirOKE1Ly0mNL87PSy9WslJKzKssz0gtSlWqBQCbEQqU",
		.reported_string = "eJyrVirOKE1Ly0mNL87PSy9WslJKzKssz0gtSlWqBQCbEQqU",
	},
	{
		.seed_ids = "1057",
		.preset = "",
		.changes = &CHANGES_27,
		.input_string = "eNqrVirOKE1Ly0mNL0otTyxKKVayUkrMqyzPSC1KVaoFALK5C2I",
		.reported_string = "eJyrVirOKE1Ly0mNL0otTyxKKVayUkrMqyzPSC1KVaoFALK5C2I",
	},
	{
		.seed_ids = "1058",
		.preset = "",
		.changes = &CHANGES_28,
		.input_string = "eNqrVirOKE1Ly0mNz09OLMrMSyxWsiopKk3VgYsXlRakpmKIlqdmFqXEp6anQyRqAepiG4A",
		.reported_string = "eJyrVirOKE1Ly0mNz09OLMrMSyxWsiopKk3VgYsXlRakpmKIlqdmFqXEp6anQyRqAepiG4A",
	},
	{
		.seed_ids = "1059",
		.preset = "",
		.changes = &CHANGES_29,
		.input_string = "eNqrVirOKE1Ly0mNT0vMLMpMLVaySkvMKU7VgYtn5JcWp2KIZudnA5XHF5fnF6VgSOYVJGOIFZamFpdARWsBULosYw",
		.reported_string = "eJyrVirOKE1Ly0mNT0vMLMpMLVaySkvMKU7VgYtn5JcWp2KIZudnA5XHF5fnF6VgSOYVJGOIFZamFpdARWsBULosYw",
	},
	{
		.seed_ids = "1060",
		.preset = "",
		.changes = &CHANGES_30,
		.input_string = "eNqrVkoqykxJT40vyc9OzStWsjI20FEqSszMS8ovj4dIKVkpQSVrAYSUEHo",
		.reported_string = "eJyrVkoqykxJT40vyc9OzStWsjI20FEqSszMS8ovj4dIKVkpQSVrAYSUEHo",
	},
	{
		.seed_ids = "1061",
		.preset = "",
		.changes = &CHANGES_31,
		.input_string = "eNqrVkoqykxJT43PTU1JzMnJzM8rji9KzEvJz1WyKikqTdVRKkrMzEvKL4-HqFOyUkKoVKoFAAVpF98",
		.reported_string = "eJyrVkoqykxJT43PTU1JzMnJzM8rji9KzEvJz1WyKikqTdVRKkrMzEvKL4-HqFOyUkKoVKoFAAVpF98",
	},
	{
		.seed_ids = "1062",
		.preset = "",
		.changes = &CHANGES_32,
		.input_string = "eNqrVipKzMxLyi-PTyrKTElPVbJSSi1LLaosycjMS1eqBQC8Swu-",
		.reported_string = "eJyrVipKzMxLyi-PTyrKTElPVbJSSi1LLaosycjMS1eqBQC8Swu-",
	},
	{
		.seed_ids = "1063",
		.preset = "",
		.changes = &CHANGES_33,
		.input_string = "eNqrVsovSM2LT8ktUbICM5V0oCL5-UVoQmn5RanF6Oqq8osSYUK1ACaXGtk",
		.reported_string = "eJyrVsovSM2LT8ktUbICM5V0oCL5-UVoQmn5RanF6Oqq8osSYUK1ACaXGtk",
	},
	{
		.seed_ids = "1064",
		.preset = "",
		.changes = &CHANGES_34,
		.input_string = "eNqrVsovSM2LT8ktUbJSKkrMS8nPVdKBiuXnF2EIpuUXpRZjqq3KL0pEFixKzMxLyi-PTyrKTElPRcjUAgCjOSdC",
		.reported_string = "eJyrVsovSM2LT8ktUbJSKkrMS8nPVdKBiuXnF2EIpuUXpRZjqq3KL0pEFixKzMxLyi-PTyrKTElPRcjUAgCjOSdC",
	},
	{
		.seed_ids = "1065",
		.preset = "",
		.changes = &CHANGES_35,
		.input_string = "eNqrVsosSc2NL8jPz1GyUsrNzMvMTcxRqgUAZe0Iag",
		.reported_string = "eJyrVsosSc2NL8jPz1GyUsrNzMvMTcxRqgUAZe0Iag",
	},
	{
		.seed_ids = "1066",
		.preset = "",
		.changes = &CHANGES_36,
		.input_string = "eNoVykEKwCAMBMC_7NkX-JkgdqVCrJKkl5b-vXgcmBf1pId4fyijxBZy2M2EHhyy5lRkeC1WiQRj66pykYfLHsitqPP7AQxyG4I",
		.reported_string = "eJwVykEKwCAMBMC_7NkX-JkgdqWBqMWkl5b-vXgcmBf1pIe4PpReYgs51s0EDXa55jRkeC2rEgmLTc1kkIfLHsitmPP7AQxyG4I",
	},
	{
		.seed_ids = "1067",
		.preset = "",
		.changes = &CHANGES_37,
		.input_string = "eNqrVkpKLCpKzYtPKc1LT83PK1ayUjJWqgUAaIoIKg",
		.reported_string = "eJyrVkpKLCpKzYtPKc1LT83PK1ayUjJWqgUAaIoIKg",
	},
	{
		.seed_ids = "1068",
		.preset = "",
		.changes = &CHANGES_38,
		.input_string = "eNqrVipKzEvJz40vLkksKonPLEnNLVayUjJWqgUAiIUJfQ",
		.reported_string = "eJyrVipKzEvJz40vLkksKonPLEnNLVayUjJWqgUAiIUJfQ",
	},
	{
		.seed_ids = "1069",
		.preset = "",
		.changes = &CHANGES_39,
		.input_string = "eNqrViouSSwqycxLj8_MK0vNK8kvqlSyilbyyM_PLs7IL1HSQWWWpRY55YPZvqk5-SmV8VGpOSmJPqU5OYlJlUqxtQCuAx1A",
		.reported_string = "eJyrViouSSwqycxLj8_MK0vNK8kvqlSyilbyyM_PLs7IL1HSQWWWpRY55YPZvqk5-SmV8VGpOSmJPqU5OYlJlUqxtQCuAx1A",
	},
	{
		.seed_ids = "1070",
		.preset = "",
		.changes = &CHANGES_40,
		.input_string = "eNodjUEKwjAQRa8SZt0TuKwgXegJRMIkGZKhaUY6CQri3Tu6-nwe__0P0DvWkSj5KhE7S1M43eG6uHPhmtyFtXDLMMEN95W6m2ULsQzLVzXw727GDI8Jsqjy02uXRqaBJn5DXW1sju4Ta985jN-L0YAVW6QE3wN5fC-M",
		.reported_string = "eJwdjUsKwzAMRK9itM4JukygdNGeoAQjf7BFHKtEMi2U3r1qV8PwmDdvyK_YRsrJN46oxF3gdIfrxS2VWnJnkkq9wAQ3PLasbuY9xDosn83Av7sZC6wTFBahhxflnk0Dnf2OstnYHOoTiR4Uxu_FaMCGPeYEny95fC-M",
	},
	{
		.seed_ids = "1071",
		.preset = "",
		.changes = &CHANGES_41,
		.input_string = "eNoVyTEKgDAMAMCvhMy-oKOLDoqjg4hUDRiwDSRREPXv4q1348bZp5XNlefDWTIGPIx2MsMC2SlNSv8ufxqGAZseuiUq5wgtJdELqpgIHqjlJIVSxA3H9wMztiFo",
		.reported_string = "eJwVybEOQEAMANBfaTr7AqOFgRgNIpdDE03cNWlLIvh3Mb8bN84eVjZXng9nyVjiYbSTGRbITiko_br8aFiO2A7QL1E5R-goiV5Qx0TwQCMnKVQibji9HzO2IWg",
	},
	{
		.seed_ids = "1072",
		.preset = "",
		.changes = &CHANGES_42,
		.input_string = "eNqrVipKzEvJz82sSo1PzUvNzUwtVrIqKSpN1UGTqIwvBjIhcrUAPz8VDw",
		.reported_string = "eJyrVipKzEvJz82sSo1PzUvNzUwtVrIqKSpN1UGTqIwvBjIhcrUAPz8VDw",
	},
	{
		.seed_ids = "1073",
		.preset = "",
		.changes = &CHANGES_43,
		.input_string = "eNplykEKQjEMBNC7_LUn8DIhJqMp9jefJLoR725BxEUXMzDMe23GoeIBUnQUKPkJ8jEnl23nigdOf9Q9QeKjuA0EHTPWamE-QAaOoqzZy5_CIT-i4UeuxBq60qW73JOM-5WUd77hK98fWNFIHg",
		.reported_string = "eJxlykEKQkEMA9C7_LUn8DKldqIdrNNPW92Id3dAPi5mkUDIe2_K0cQD1GAoUPIL5GNOLt3OFU-c_sg8QeKjuA8E7TPaa2E-QAqOoqzZy5_CIQdp4XuuRDus0cVc7knKdqXGD77hJz9fWNFIHg",
	},
	{
		.seed_ids = "1074",
		.preset = "",
		.changes = &CHANGES_44,
		.input_string = "eNpVjUEOwjAMBP_ic4UQx35m5SZWGrW1Q5weCuLvFAkhcp2Z1T5pygnFBKZCY6u7DDTtqgdmswgvIhGTmTca6Xa50kDJwadvefstfMkFYc5rxEPWyB2XYsqoHPo8sZqi1cyrd2JjX3Df5XP5h7UExDO21OferB7wICpf8XoD-oVPsQ",
		.reported_string = "eJxVjUEKwzAMBP-icyilx3xmUWzhmCSSazmHtPTvTaGU-jozyz5pygnFBKZCY6u7DDTtqgdmswgvIhGTmTca6Xa50kDJwadvefstfMkFYc5rxEPWyB2XYsqoHPo8sZqi1cyrd2JjX3Df5XP5h7UExDO21OferB7wICpf8XoD-oVPsQ",
	},
	{
		.seed_ids = "1075",
		.preset = "",
		.changes = &CHANGES_45,
		.input_string = "eNptj0sOwyAMBe_idZdd9TLIUCdEoTYyRhGqevdCFqmUdDtvnj9v8FKKW6kVeABy2yIpwQ2SzEtwWhONgIUHVMIQ0SdySQLaIjxCT2gDdqFEyQV5sdb5fQd1mrqfxbpqWunHlDbU52nvEdZMdKmUoNVfqfB8HvPClP68ZbISHxd2Bz5fPbJdSQ",
		.reported_string = "eJxtjzEOwzAIRe_C3LFTL2Nhl8RWXIgwVmRVvXvsDqmUdH3_wYc3eCnFLdQKPAC5bZGU4AZZ5hSc1kwjYOEBlTBE9JlcloCWhEfoCW3ALpQoa0FO1jq_f0Gdpu6vYl01rfRjShvq89R7hHUluoyUoNVfqfB8XvPCnP-8ZbIQHxd2Bz47PbJdSQ",
	},
};

const usz BASELINE_SEED_COUNT = 75;
