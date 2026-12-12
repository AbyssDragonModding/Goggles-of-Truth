// Printed by a throwaway Zig program running the reference's settings/custompresets.zig (Zig 0.8.9)
// (harness: custompresets-parity-harness.zig in the side-session notes folder). Don't edit by hand.
module goggles::tests::settings::custompresets_zig_values;

// Settings strings the cases use (@0@..@3@ in the load cases' texts are already replaced), then three only saved.
const String[*] SETTINGS_STRINGS = {
	"eJyrrgUAAXUA-Q",
	"eJyrVsovSM2LT8nPL1KyArOVagFNQgcy",
	"eJxdj9EOgzAIRf-lz_sCf4agrZXYQlMwZi7797Etc4lv7bkHcnmEkTI0SSCcwmB9S7eQRZUaqDnTMAQWqKhr8EQB-Q5G9ZQXYoNIap3GzUjYB_wjnN2v2BQmqQ1VP6vUsBvsZIun0hJDrOb8_TyJSL-gWXrSq3dIxz_SZZvnkmCVlTqB7tJjGGYs6iV19XumhUqEI5WIv_IfnpGFwfu7-w2eL0d3ZXY",
	"eJxNj8FuxDAIRP_F5xz3tD-DSEwcFBssQxRtq_57yUZb9QbzYBi-08wFuhKoUHr6OGhK8-BcCBplrJVVLD0fUypqxh3MYzKUJAoNbU9BDFBe4Nz-LDYWh8zmg-fDwyMWolEpMd-wGyzaOpq9rcxxOJzsW1DtJJBVR4Cr_kirDjIPcalqlCHTfgQbyDLrCXfowP9iT8m2Y10rwaATR75u3dWF9vhm2bhm-KKa8RP9rRcUFYj0WO0GP7-4FG0o",
	"line\nbreak\x09tab",
	"",
	"q\"uo\\te",
};

struct NameCase
{
	String name;
	bool valid;
}

const NameCase[*] NAME_CASES = {
	{ .name = "", .valid = false },
	{ .name = "race", .valid = false },
	{ .name = "Race", .valid = false },
	{ .name = "RACE", .valid = false },
	{ .name = "Custom", .valid = false },
	{ .name = "custom", .valid = false },
	{ .name = "CUSTOM ", .valid = true },
	{ .name = "a|b", .valid = false },
	{ .name = "My Race", .valid = true },
	{ .name = "Beginner", .valid = false },
	{ .name = "beginnerx", .valid = true },
	{ .name = "hell", .valid = false },
	{ .name = "tab\x09here", .valid = false },
	{ .name = "line\nbreak", .valid = false },
	{ .name = "\x7F del", .valid = true },
	{ .name = "1234567890123456789012345678901234567890", .valid = true },
	{ .name = "12345678901234567890123456789012345678901", .valid = false },
	{ .name = "\xC3\x89p\xC3\xA9e \xE2\x98\x85", .valid = true },
	{ .name = "My \"Race\"", .valid = true },
	{ .name = "back\\slash", .valid = true },
	{ .name = " ", .valid = true },
	{ .name = "Standard", .valid = false },
	{ .name = "Expert", .valid = false },
	{ .name = "\xC3\xA9\xC3\xA9\xC3\xA9\xC3\xA9\xC3\xA9\xC3\xA9\xC3\xA9\xC3\xA9\xC3\xA9\xC3\xA9\xC3\xA9\xC3\xA9\xC3\xA9\xC3\xA9\xC3\xA9\xC3\xA9\xC3\xA9\xC3\xA9\xC3\xA9\xC3\xA9x", .valid = false },
};

struct SaveStep
{
	bool remove;
	String name;
	sz string_index; // into SETTINGS_STRINGS
	sz removed_index;
	sz result; // the index save_preset returned, -1 = INVALID_PRESET_NAME
}

struct SaveCase
{
	SaveStep[] steps;
	String[] names;
	String[] strings;
	String dump;
}

const SaveCase[*] SAVE_CASES = {
	{
		.steps = { },
		.names = {  },
		.strings = {  },
		.dump = "# Goggles of Truth Randomizer: your saved presets.\n#\n# The window writes this file when you save or delete a preset. Each preset is a name and a settings string;\n# `names` and `settings` are read in pairs, in the same order. Delete this file to remove every saved preset.\n\n[custom_presets]\nnames = []\nsettings = []\n",
	},
	{
		.steps = { { .name = "My Race", .string_index = 0, .result = 0 }, { .name = "Chill", .string_index = 1, .result = 1 }, },
		.names = { "My Race", "Chill" },
		.strings = { "eJyrrgUAAXUA-Q", "eJyrVsovSM2LT8nPL1KyArOVagFNQgcy" },
		.dump = "# Goggles of Truth Randomizer: your saved presets.\n#\n# The window writes this file when you save or delete a preset. Each preset is a name and a settings string;\n# `names` and `settings` are read in pairs, in the same order. Delete this file to remove every saved preset.\n\n[custom_presets]\nnames = [\"My Race\", \"Chill\"]\nsettings = [\"eJyrrgUAAXUA-Q\", \"eJyrVsovSM2LT8nPL1KyArOVagFNQgcy\"]\n",
	},
	{
		.steps = { { .name = "My \"Race\"", .string_index = 0, .result = 0 }, { .name = "Chill", .string_index = 0, .result = 1 }, { .name = "Chill", .string_index = 1, .result = 1 }, },
		.names = { "My \"Race\"", "Chill" },
		.strings = { "eJyrrgUAAXUA-Q", "eJyrVsovSM2LT8nPL1KyArOVagFNQgcy" },
		.dump = "# Goggles of Truth Randomizer: your saved presets.\n#\n# The window writes this file when you save or delete a preset. Each preset is a name and a settings string;\n# `names` and `settings` are read in pairs, in the same order. Delete this file to remove every saved preset.\n\n[custom_presets]\nnames = [\"My \\\"Race\\\"\", \"Chill\"]\nsettings = [\"eJyrrgUAAXUA-Q\", \"eJyrVsovSM2LT8nPL1KyArOVagFNQgcy\"]\n",
	},
	{
		.steps = { { .name = "A", .string_index = 0, .result = 0 }, { .name = "B", .string_index = 1, .result = 1 }, { .name = "C", .string_index = 2, .result = 2 }, { .remove = true, .removed_index = 1 }, { .name = "B", .string_index = 3, .result = 2 }, { .name = "A", .string_index = 2, .result = 0 }, { .remove = true, .removed_index = 0 }, },
		.names = { "C", "B" },
		.strings = { "eJxdj9EOgzAIRf-lz_sCf4agrZXYQlMwZi7797Etc4lv7bkHcnmEkTI0SSCcwmB9S7eQRZUaqDnTMAQWqKhr8EQB-Q5G9ZQXYoNIap3GzUjYB_wjnN2v2BQmqQ1VP6vUsBvsZIun0hJDrOb8_TyJSL-gWXrSq3dIxz_SZZvnkmCVlTqB7tJjGGYs6iV19XumhUqEI5WIv_IfnpGFwfu7-w2eL0d3ZXY", "eJxNj8FuxDAIRP_F5xz3tD-DSEwcFBssQxRtq_57yUZb9QbzYBi-08wFuhKoUHr6OGhK8-BcCBplrJVVLD0fUypqxh3MYzKUJAoNbU9BDFBe4Nz-LDYWh8zmg-fDwyMWolEpMd-wGyzaOpq9rcxxOJzsW1DtJJBVR4Cr_kirDjIPcalqlCHTfgQbyDLrCXfowP9iT8m2Y10rwaATR75u3dWF9vhm2bhm-KKa8RP9rRcUFYj0WO0GP7-4FG0o" },
		.dump = "# Goggles of Truth Randomizer: your saved presets.\n#\n# The window writes this file when you save or delete a preset. Each preset is a name and a settings string;\n# `names` and `settings` are read in pairs, in the same order. Delete this file to remove every saved preset.\n\n[custom_presets]\nnames = [\"C\", \"B\"]\nsettings = [\"eJxdj9EOgzAIRf-lz_sCf4agrZXYQlMwZi7797Etc4lv7bkHcnmEkTI0SSCcwmB9S7eQRZUaqDnTMAQWqKhr8EQB-Q5G9ZQXYoNIap3GzUjYB_wjnN2v2BQmqQ1VP6vUsBvsZIun0hJDrOb8_TyJSL-gWXrSq3dIxz_SZZvnkmCVlTqB7tJjGGYs6iV19XumhUqEI5WIv_IfnpGFwfu7-w2eL0d3ZXY\", \"eJxNj8FuxDAIRP_F5xz3tD-DSEwcFBssQxRtq_57yUZb9QbzYBi-08wFuhKoUHr6OGhK8-BcCBplrJVVLD0fUypqxh3MYzKUJAoNbU9BDFBe4Nz-LDYWh8zmg-fDwyMWolEpMd-wGyzaOpq9rcxxOJzsW1DtJJBVR4Cr_kirDjIPcalqlCHTfgQbyDLrCXfowP9iT8m2Y10rwaATR75u3dWF9vhm2bhm-KKa8RP9rRcUFYj0WO0GP7-4FG0o\"]\n",
	},
	{
		.steps = { { .name = "", .string_index = 0, .result = -1 }, { .name = "Custom", .string_index = 0, .result = -1 }, { .name = "race", .string_index = 0, .result = -1 }, { .name = "a|b", .string_index = 0, .result = -1 }, { .name = "ok", .string_index = 0, .result = 0 }, { .name = "OK", .string_index = 1, .result = 1 }, },
		.names = { "ok", "OK" },
		.strings = { "eJyrrgUAAXUA-Q", "eJyrVsovSM2LT8nPL1KyArOVagFNQgcy" },
		.dump = "# Goggles of Truth Randomizer: your saved presets.\n#\n# The window writes this file when you save or delete a preset. Each preset is a name and a settings string;\n# `names` and `settings` are read in pairs, in the same order. Delete this file to remove every saved preset.\n\n[custom_presets]\nnames = [\"ok\", \"OK\"]\nsettings = [\"eJyrrgUAAXUA-Q\", \"eJyrVsovSM2LT8nPL1KyArOVagFNQgcy\"]\n",
	},
	{
		.steps = { { .name = "back\\slash", .string_index = 0, .result = 0 }, { .name = "\xC3\x89p\xC3\xA9e \xE2\x98\x85", .string_index = 1, .result = 1 }, { .name = "'single'", .string_index = 2, .result = 2 }, { .name = "[x] = 1", .string_index = 3, .result = 3 }, },
		.names = { "back\\slash", "\xC3\x89p\xC3\xA9e \xE2\x98\x85", "'single'", "[x] = 1" },
		.strings = { "eJyrrgUAAXUA-Q", "eJyrVsovSM2LT8nPL1KyArOVagFNQgcy", "eJxdj9EOgzAIRf-lz_sCf4agrZXYQlMwZi7797Etc4lv7bkHcnmEkTI0SSCcwmB9S7eQRZUaqDnTMAQWqKhr8EQB-Q5G9ZQXYoNIap3GzUjYB_wjnN2v2BQmqQ1VP6vUsBvsZIun0hJDrOb8_TyJSL-gWXrSq3dIxz_SZZvnkmCVlTqB7tJjGGYs6iV19XumhUqEI5WIv_IfnpGFwfu7-w2eL0d3ZXY", "eJxNj8FuxDAIRP_F5xz3tD-DSEwcFBssQxRtq_57yUZb9QbzYBi-08wFuhKoUHr6OGhK8-BcCBplrJVVLD0fUypqxh3MYzKUJAoNbU9BDFBe4Nz-LDYWh8zmg-fDwyMWolEpMd-wGyzaOpq9rcxxOJzsW1DtJJBVR4Cr_kirDjIPcalqlCHTfgQbyDLrCXfowP9iT8m2Y10rwaATR75u3dWF9vhm2bhm-KKa8RP9rRcUFYj0WO0GP7-4FG0o" },
		.dump = "# Goggles of Truth Randomizer: your saved presets.\n#\n# The window writes this file when you save or delete a preset. Each preset is a name and a settings string;\n# `names` and `settings` are read in pairs, in the same order. Delete this file to remove every saved preset.\n\n[custom_presets]\nnames = [\"back\\\\slash\", \"\xC3\x89p\xC3\xA9e \xE2\x98\x85\", \"'single'\", \"[x] = 1\"]\nsettings = [\"eJyrrgUAAXUA-Q\", \"eJyrVsovSM2LT8nPL1KyArOVagFNQgcy\", \"eJxdj9EOgzAIRf-lz_sCf4agrZXYQlMwZi7797Etc4lv7bkHcnmEkTI0SSCcwmB9S7eQRZUaqDnTMAQWqKhr8EQB-Q5G9ZQXYoNIap3GzUjYB_wjnN2v2BQmqQ1VP6vUsBvsZIun0hJDrOb8_TyJSL-gWXrSq3dIxz_SZZvnkmCVlTqB7tJjGGYs6iV19XumhUqEI5WIv_IfnpGFwfu7-w2eL0d3ZXY\", \"eJxNj8FuxDAIRP_F5xz3tD-DSEwcFBssQxRtq_57yUZb9QbzYBi-08wFuhKoUHr6OGhK8-BcCBplrJVVLD0fUypqxh3MYzKUJAoNbU9BDFBe4Nz-LDYWh8zmg-fDwyMWolEpMd-wGyzaOpq9rcxxOJzsW1DtJJBVR4Cr_kirDjIPcalqlCHTfgQbyDLrCXfowP9iT8m2Y10rwaATR75u3dWF9vhm2bhm-KKa8RP9rRcUFYj0WO0GP7-4FG0o\"]\n",
	},
	{
		.steps = { { .name = "one", .string_index = 0, .result = 0 }, { .remove = true, .removed_index = 0 }, { .name = "two", .string_index = 1, .result = 0 }, },
		.names = { "two" },
		.strings = { "eJyrVsovSM2LT8nPL1KyArOVagFNQgcy" },
		.dump = "# Goggles of Truth Randomizer: your saved presets.\n#\n# The window writes this file when you save or delete a preset. Each preset is a name and a settings string;\n# `names` and `settings` are read in pairs, in the same order. Delete this file to remove every saved preset.\n\n[custom_presets]\nnames = [\"two\"]\nsettings = [\"eJyrVsovSM2LT8nPL1KyArOVagFNQgcy\"]\n",
	},
	{
		.steps = { { .name = "raw", .string_index = 4, .result = 0 }, { .name = "empty", .string_index = 5, .result = 1 }, { .name = "quoted", .string_index = 6, .result = 2 }, },
		.names = { "raw", "empty", "quoted" },
		.strings = { "line\nbreak\x09tab", "", "q\"uo\\te" },
		.dump = "# Goggles of Truth Randomizer: your saved presets.\n#\n# The window writes this file when you save or delete a preset. Each preset is a name and a settings string;\n# `names` and `settings` are read in pairs, in the same order. Delete this file to remove every saved preset.\n\n[custom_presets]\nnames = [\"raw\", \"empty\", \"quoted\"]\nsettings = [\"line\nbreak\x09tab\", \"\", \"q\\\"uo\\\\te\"]\n",
	},
};

struct LoadCase
{
	bool has_file;
	bool folder_instead;
	String file_text;
	String[] names;
	String[] strings;
	String[] messages;
	String dump;
}

// load() on an app folder holding file_text as custom_presets.toml (or no file, or a folder of that name), the
// list it gave, its messages, and dumps() of that list.
const LoadCase[*] LOAD_CASES = {
	{
		.has_file = false,
		.folder_instead = false,
		.file_text = "",
		.names = {  },
		.strings = {  },
		.messages = {  },
		.dump = "# Goggles of Truth Randomizer: your saved presets.\n#\n# The window writes this file when you save or delete a preset. Each preset is a name and a settings string;\n# `names` and `settings` are read in pairs, in the same order. Delete this file to remove every saved preset.\n\n[custom_presets]\nnames = []\nsettings = []\n",
	},
	{
		.has_file = false,
		.folder_instead = true,
		.file_text = "",
		.names = {  },
		.strings = {  },
		.messages = {  },
		.dump = "# Goggles of Truth Randomizer: your saved presets.\n#\n# The window writes this file when you save or delete a preset. Each preset is a name and a settings string;\n# `names` and `settings` are read in pairs, in the same order. Delete this file to remove every saved preset.\n\n[custom_presets]\nnames = []\nsettings = []\n",
	},
	{
		.has_file = true,
		.folder_instead = false,
		.file_text = "",
		.names = {  },
		.strings = {  },
		.messages = {  },
		.dump = "# Goggles of Truth Randomizer: your saved presets.\n#\n# The window writes this file when you save or delete a preset. Each preset is a name and a settings string;\n# `names` and `settings` are read in pairs, in the same order. Delete this file to remove every saved preset.\n\n[custom_presets]\nnames = []\nsettings = []\n",
	},
	{
		.has_file = true,
		.folder_instead = false,
		.file_text = "[custom_presets\nnames = []\n",
		.names = {  },
		.strings = {  },
		.messages = { "custom_presets.toml couldn't be read (line 1 is not valid TOML); no saved presets." },
		.dump = "# Goggles of Truth Randomizer: your saved presets.\n#\n# The window writes this file when you save or delete a preset. Each preset is a name and a settings string;\n# `names` and `settings` are read in pairs, in the same order. Delete this file to remove every saved preset.\n\n[custom_presets]\nnames = []\nsettings = []\n",
	},
	{
		.has_file = true,
		.folder_instead = false,
		.file_text = "names = [\"x\"]\nsettings = [\"eJyrrgUAAXUA-Q\"]\n",
		.names = {  },
		.strings = {  },
		.messages = {  },
		.dump = "# Goggles of Truth Randomizer: your saved presets.\n#\n# The window writes this file when you save or delete a preset. Each preset is a name and a settings string;\n# `names` and `settings` are read in pairs, in the same order. Delete this file to remove every saved preset.\n\n[custom_presets]\nnames = []\nsettings = []\n",
	},
	{
		.has_file = true,
		.folder_instead = false,
		.file_text = "[other]\nnames = [\"x\"]\nsettings = [\"eJyrrgUAAXUA-Q\"]\n",
		.names = {  },
		.strings = {  },
		.messages = {  },
		.dump = "# Goggles of Truth Randomizer: your saved presets.\n#\n# The window writes this file when you save or delete a preset. Each preset is a name and a settings string;\n# `names` and `settings` are read in pairs, in the same order. Delete this file to remove every saved preset.\n\n[custom_presets]\nnames = []\nsettings = []\n",
	},
	{
		.has_file = true,
		.folder_instead = false,
		.file_text = "[custom_presets]\nnames = [\"My Race\", \"Chill\"]\nsettings = [\"eJyrrgUAAXUA-Q\", \"eJyrVsovSM2LT8nPL1KyArOVagFNQgcy\"]\n",
		.names = { "My Race", "Chill" },
		.strings = { "eJyrrgUAAXUA-Q", "eJyrVsovSM2LT8nPL1KyArOVagFNQgcy" },
		.messages = {  },
		.dump = "# Goggles of Truth Randomizer: your saved presets.\n#\n# The window writes this file when you save or delete a preset. Each preset is a name and a settings string;\n# `names` and `settings` are read in pairs, in the same order. Delete this file to remove every saved preset.\n\n[custom_presets]\nnames = [\"My Race\", \"Chill\"]\nsettings = [\"eJyrrgUAAXUA-Q\", \"eJyrVsovSM2LT8nPL1KyArOVagFNQgcy\"]\n",
	},
	{
		.has_file = true,
		.folder_instead = false,
		.file_text = "[custom_presets]\nnames = [\"a\", \"b\", \"c\"]\nsettings = [\"eJyrrgUAAXUA-Q\", \"eJyrVsovSM2LT8nPL1KyArOVagFNQgcy\"]\n",
		.names = { "a", "b" },
		.strings = { "eJyrrgUAAXUA-Q", "eJyrVsovSM2LT8nPL1KyArOVagFNQgcy" },
		.messages = {  },
		.dump = "# Goggles of Truth Randomizer: your saved presets.\n#\n# The window writes this file when you save or delete a preset. Each preset is a name and a settings string;\n# `names` and `settings` are read in pairs, in the same order. Delete this file to remove every saved preset.\n\n[custom_presets]\nnames = [\"a\", \"b\"]\nsettings = [\"eJyrrgUAAXUA-Q\", \"eJyrVsovSM2LT8nPL1KyArOVagFNQgcy\"]\n",
	},
	{
		.has_file = true,
		.folder_instead = false,
		.file_text = "[custom_presets]\nnames = [\"a\"]\nsettings = [\"eJyrrgUAAXUA-Q\", \"eJyrVsovSM2LT8nPL1KyArOVagFNQgcy\"]\n",
		.names = { "a" },
		.strings = { "eJyrrgUAAXUA-Q" },
		.messages = {  },
		.dump = "# Goggles of Truth Randomizer: your saved presets.\n#\n# The window writes this file when you save or delete a preset. Each preset is a name and a settings string;\n# `names` and `settings` are read in pairs, in the same order. Delete this file to remove every saved preset.\n\n[custom_presets]\nnames = [\"a\"]\nsettings = [\"eJyrrgUAAXUA-Q\"]\n",
	},
	{
		.has_file = true,
		.folder_instead = false,
		.file_text = "[custom_presets]\nnames = \"a\"\nsettings = [\"eJyrrgUAAXUA-Q\"]\n",
		.names = {  },
		.strings = {  },
		.messages = {  },
		.dump = "# Goggles of Truth Randomizer: your saved presets.\n#\n# The window writes this file when you save or delete a preset. Each preset is a name and a settings string;\n# `names` and `settings` are read in pairs, in the same order. Delete this file to remove every saved preset.\n\n[custom_presets]\nnames = []\nsettings = []\n",
	},
	{
		.has_file = true,
		.folder_instead = false,
		.file_text = "[custom_presets]\nnames = [\"a\", 1, \"b\", true]\nsettings = [\"eJyrrgUAAXUA-Q\", \"eJyrVsovSM2LT8nPL1KyArOVagFNQgcy\", 2, \"eJxNj8FuxDAIRP_F5xz3tD-DSEwcFBssQxRtq_57yUZb9QbzYBi-08wFuhKoUHr6OGhK8-BcCBplrJVVLD0fUypqxh3MYzKUJAoNbU9BDFBe4Nz-LDYWh8zmg-fDwyMWolEpMd-wGyzaOpq9rcxxOJzsW1DtJJBVR4Cr_kirDjIPcalqlCHTfgQbyDLrCXfowP9iT8m2Y10rwaATR75u3dWF9vhm2bhm-KKa8RP9rRcUFYj0WO0GP7-4FG0o\"]\n",
		.names = { "a" },
		.strings = { "eJyrrgUAAXUA-Q" },
		.messages = {  },
		.dump = "# Goggles of Truth Randomizer: your saved presets.\n#\n# The window writes this file when you save or delete a preset. Each preset is a name and a settings string;\n# `names` and `settings` are read in pairs, in the same order. Delete this file to remove every saved preset.\n\n[custom_presets]\nnames = [\"a\"]\nsettings = [\"eJyrrgUAAXUA-Q\"]\n",
	},
	{
		.has_file = true,
		.folder_instead = false,
		.file_text = "[custom_presets]\nnames = [\"good\", \"bad\", \"also good\"]\nsettings = [\"eJyrrgUAAXUA-Q\", \"garbage!\", \"eJxdj9EOgzAIRf-lz_sCf4agrZXYQlMwZi7797Etc4lv7bkHcnmEkTI0SSCcwmB9S7eQRZUaqDnTMAQWqKhr8EQB-Q5G9ZQXYoNIap3GzUjYB_wjnN2v2BQmqQ1VP6vUsBvsZIun0hJDrOb8_TyJSL-gWXrSq3dIxz_SZZvnkmCVlTqB7tJjGGYs6iV19XumhUqEI5WIv_IfnpGFwfu7-w2eL0d3ZXY\"]\n",
		.names = { "good", "also good" },
		.strings = { "eJyrrgUAAXUA-Q", "eJxdj9EOgzAIRf-lz_sCf4agrZXYQlMwZi7797Etc4lv7bkHcnmEkTI0SSCcwmB9S7eQRZUaqDnTMAQWqKhr8EQB-Q5G9ZQXYoNIap3GzUjYB_wjnN2v2BQmqQ1VP6vUsBvsZIun0hJDrOb8_TyJSL-gWXrSq3dIxz_SZZvnkmCVlTqB7tJjGGYs6iV19XumhUqEI5WIv_IfnpGFwfu7-w2eL0d3ZXY" },
		.messages = { "custom_presets.toml: preset 'bad' has a settings string this version can't read; skipped." },
		.dump = "# Goggles of Truth Randomizer: your saved presets.\n#\n# The window writes this file when you save or delete a preset. Each preset is a name and a settings string;\n# `names` and `settings` are read in pairs, in the same order. Delete this file to remove every saved preset.\n\n[custom_presets]\nnames = [\"good\", \"also good\"]\nsettings = [\"eJyrrgUAAXUA-Q\", \"eJxdj9EOgzAIRf-lz_sCf4agrZXYQlMwZi7797Etc4lv7bkHcnmEkTI0SSCcwmB9S7eQRZUaqDnTMAQWqKhr8EQB-Q5G9ZQXYoNIap3GzUjYB_wjnN2v2BQmqQ1VP6vUsBvsZIun0hJDrOb8_TyJSL-gWXrSq3dIxz_SZZvnkmCVlTqB7tJjGGYs6iV19XumhUqEI5WIv_IfnpGFwfu7-w2eL0d3ZXY\"]\n",
	},
	{
		.has_file = true,
		.folder_instead = false,
		.file_text = "[custom_presets]\nnames = [\"\", \"Custom\", \"race\", \"a|b\", \"tab\\there\", \"12345678901234567890123456789012345678901\", \"1234567890123456789012345678901234567890\"]\nsettings = [\"eJyrrgUAAXUA-Q\", \"eJyrrgUAAXUA-Q\", \"eJyrrgUAAXUA-Q\", \"eJyrrgUAAXUA-Q\", \"eJyrrgUAAXUA-Q\", \"eJyrrgUAAXUA-Q\", \"eJyrVsovSM2LT8nPL1KyArOVagFNQgcy\"]\n",
		.names = { "1234567890123456789012345678901234567890" },
		.strings = { "eJyrVsovSM2LT8nPL1KyArOVagFNQgcy" },
		.messages = { "custom_presets.toml: preset name '' can't be used; skipped.", "custom_presets.toml: preset name 'Custom' can't be used; skipped.", "custom_presets.toml: preset name 'race' can't be used; skipped.", "custom_presets.toml: preset name 'a|b' can't be used; skipped.", "custom_presets.toml: preset name 'tab\x09here' can't be used; skipped.", "custom_presets.toml: preset name '12345678901234567890123456789012345678901' can't be used; skipped." },
		.dump = "# Goggles of Truth Randomizer: your saved presets.\n#\n# The window writes this file when you save or delete a preset. Each preset is a name and a settings string;\n# `names` and `settings` are read in pairs, in the same order. Delete this file to remove every saved preset.\n\n[custom_presets]\nnames = [\"1234567890123456789012345678901234567890\"]\nsettings = [\"eJyrVsovSM2LT8nPL1KyArOVagFNQgcy\"]\n",
	},
	{
		.has_file = true,
		.folder_instead = false,
		.file_text = "[custom_presets]\nnames = [\"dup\", \"other\", \"dup\"]\nsettings = [\"eJyrrgUAAXUA-Q\", \"eJyrVsovSM2LT8nPL1KyArOVagFNQgcy\", \"eJxdj9EOgzAIRf-lz_sCf4agrZXYQlMwZi7797Etc4lv7bkHcnmEkTI0SSCcwmB9S7eQRZUaqDnTMAQWqKhr8EQB-Q5G9ZQXYoNIap3GzUjYB_wjnN2v2BQmqQ1VP6vUsBvsZIun0hJDrOb8_TyJSL-gWXrSq3dIxz_SZZvnkmCVlTqB7tJjGGYs6iV19XumhUqEI5WIv_IfnpGFwfu7-w2eL0d3ZXY\"]\n",
		.names = { "dup", "other" },
		.strings = { "eJxdj9EOgzAIRf-lz_sCf4agrZXYQlMwZi7797Etc4lv7bkHcnmEkTI0SSCcwmB9S7eQRZUaqDnTMAQWqKhr8EQB-Q5G9ZQXYoNIap3GzUjYB_wjnN2v2BQmqQ1VP6vUsBvsZIun0hJDrOb8_TyJSL-gWXrSq3dIxz_SZZvnkmCVlTqB7tJjGGYs6iV19XumhUqEI5WIv_IfnpGFwfu7-w2eL0d3ZXY", "eJyrVsovSM2LT8nPL1KyArOVagFNQgcy" },
		.messages = {  },
		.dump = "# Goggles of Truth Randomizer: your saved presets.\n#\n# The window writes this file when you save or delete a preset. Each preset is a name and a settings string;\n# `names` and `settings` are read in pairs, in the same order. Delete this file to remove every saved preset.\n\n[custom_presets]\nnames = [\"dup\", \"other\"]\nsettings = [\"eJxdj9EOgzAIRf-lz_sCf4agrZXYQlMwZi7797Etc4lv7bkHcnmEkTI0SSCcwmB9S7eQRZUaqDnTMAQWqKhr8EQB-Q5G9ZQXYoNIap3GzUjYB_wjnN2v2BQmqQ1VP6vUsBvsZIun0hJDrOb8_TyJSL-gWXrSq3dIxz_SZZvnkmCVlTqB7tJjGGYs6iV19XumhUqEI5WIv_IfnpGFwfu7-w2eL0d3ZXY\", \"eJyrVsovSM2LT8nPL1KyArOVagFNQgcy\"]\n",
	},
	{
		.has_file = true,
		.folder_instead = false,
		.file_text = "[custom_presets]\nnames = [\"My \\\"Race\\\"\", \"back\\\\slash\", \"\\u00c9p\\u00e9e \\u2605\", 'single']\nsettings = [\"eJyrrgUAAXUA-Q\", \"eJyrVsovSM2LT8nPL1KyArOVagFNQgcy\", 'eJxdj9EOgzAIRf-lz_sCf4agrZXYQlMwZi7797Etc4lv7bkHcnmEkTI0SSCcwmB9S7eQRZUaqDnTMAQWqKhr8EQB-Q5G9ZQXYoNIap3GzUjYB_wjnN2v2BQmqQ1VP6vUsBvsZIun0hJDrOb8_TyJSL-gWXrSq3dIxz_SZZvnkmCVlTqB7tJjGGYs6iV19XumhUqEI5WIv_IfnpGFwfu7-w2eL0d3ZXY', \"eJxNj8FuxDAIRP_F5xz3tD-DSEwcFBssQxRtq_57yUZb9QbzYBi-08wFuhKoUHr6OGhK8-BcCBplrJVVLD0fUypqxh3MYzKUJAoNbU9BDFBe4Nz-LDYWh8zmg-fDwyMWolEpMd-wGyzaOpq9rcxxOJzsW1DtJJBVR4Cr_kirDjIPcalqlCHTfgQbyDLrCXfowP9iT8m2Y10rwaATR75u3dWF9vhm2bhm-KKa8RP9rRcUFYj0WO0GP7-4FG0o\"]\n",
		.names = { "My \"Race\"", "back\\slash", "\xC3\x89p\xC3\xA9e \xE2\x98\x85", "single" },
		.strings = { "eJyrrgUAAXUA-Q", "eJyrVsovSM2LT8nPL1KyArOVagFNQgcy", "eJxdj9EOgzAIRf-lz_sCf4agrZXYQlMwZi7797Etc4lv7bkHcnmEkTI0SSCcwmB9S7eQRZUaqDnTMAQWqKhr8EQB-Q5G9ZQXYoNIap3GzUjYB_wjnN2v2BQmqQ1VP6vUsBvsZIun0hJDrOb8_TyJSL-gWXrSq3dIxz_SZZvnkmCVlTqB7tJjGGYs6iV19XumhUqEI5WIv_IfnpGFwfu7-w2eL0d3ZXY", "eJxNj8FuxDAIRP_F5xz3tD-DSEwcFBssQxRtq_57yUZb9QbzYBi-08wFuhKoUHr6OGhK8-BcCBplrJVVLD0fUypqxh3MYzKUJAoNbU9BDFBe4Nz-LDYWh8zmg-fDwyMWolEpMd-wGyzaOpq9rcxxOJzsW1DtJJBVR4Cr_kirDjIPcalqlCHTfgQbyDLrCXfowP9iT8m2Y10rwaATR75u3dWF9vhm2bhm-KKa8RP9rRcUFYj0WO0GP7-4FG0o" },
		.messages = {  },
		.dump = "# Goggles of Truth Randomizer: your saved presets.\n#\n# The window writes this file when you save or delete a preset. Each preset is a name and a settings string;\n# `names` and `settings` are read in pairs, in the same order. Delete this file to remove every saved preset.\n\n[custom_presets]\nnames = [\"My \\\"Race\\\"\", \"back\\\\slash\", \"\xC3\x89p\xC3\xA9e \xE2\x98\x85\", \"single\"]\nsettings = [\"eJyrrgUAAXUA-Q\", \"eJyrVsovSM2LT8nPL1KyArOVagFNQgcy\", \"eJxdj9EOgzAIRf-lz_sCf4agrZXYQlMwZi7797Etc4lv7bkHcnmEkTI0SSCcwmB9S7eQRZUaqDnTMAQWqKhr8EQB-Q5G9ZQXYoNIap3GzUjYB_wjnN2v2BQmqQ1VP6vUsBvsZIun0hJDrOb8_TyJSL-gWXrSq3dIxz_SZZvnkmCVlTqB7tJjGGYs6iV19XumhUqEI5WIv_IfnpGFwfu7-w2eL0d3ZXY\", \"eJxNj8FuxDAIRP_F5xz3tD-DSEwcFBssQxRtq_57yUZb9QbzYBi-08wFuhKoUHr6OGhK8-BcCBplrJVVLD0fUypqxh3MYzKUJAoNbU9BDFBe4Nz-LDYWh8zmg-fDwyMWolEpMd-wGyzaOpq9rcxxOJzsW1DtJJBVR4Cr_kirDjIPcalqlCHTfgQbyDLrCXfowP9iT8m2Y10rwaATR75u3dWF9vhm2bhm-KKa8RP9rRcUFYj0WO0GP7-4FG0o\"]\n",
	},
	{
		.has_file = true,
		.folder_instead = false,
		.file_text = "[custom_presets]\nnames = [\"spaced\"]\nsettings = [\"  eJyrrgUAAXUA-Q\\n\"]\n",
		.names = { "spaced" },
		.strings = { "  eJyrrgUAAXUA-Q\n" },
		.messages = {  },
		.dump = "# Goggles of Truth Randomizer: your saved presets.\n#\n# The window writes this file when you save or delete a preset. Each preset is a name and a settings string;\n# `names` and `settings` are read in pairs, in the same order. Delete this file to remove every saved preset.\n\n[custom_presets]\nnames = [\"spaced\"]\nsettings = [\"  eJyrrgUAAXUA-Q\n\"]\n",
	},
	{
		.has_file = true,
		.folder_instead = false,
		.file_text = "[custom_presets]\nnames = []\nsettings = []\n",
		.names = {  },
		.strings = {  },
		.messages = {  },
		.dump = "# Goggles of Truth Randomizer: your saved presets.\n#\n# The window writes this file when you save or delete a preset. Each preset is a name and a settings string;\n# `names` and `settings` are read in pairs, in the same order. Delete this file to remove every saved preset.\n\n[custom_presets]\nnames = []\nsettings = []\n",
	},
	{
		.has_file = true,
		.folder_instead = false,
		.file_text = "# comment\n[custom_presets]\n# names\nnames = [\n  \"a\",\n  \"b\",\n]\nsettings = [\n  \"eJyrrgUAAXUA-Q\",\n  \"eJyrVsovSM2LT8nPL1KyArOVagFNQgcy\",\n]\nextra = 5\n[after]\nx = 1\n",
		.names = { "a", "b" },
		.strings = { "eJyrrgUAAXUA-Q", "eJyrVsovSM2LT8nPL1KyArOVagFNQgcy" },
		.messages = {  },
		.dump = "# Goggles of Truth Randomizer: your saved presets.\n#\n# The window writes this file when you save or delete a preset. Each preset is a name and a settings string;\n# `names` and `settings` are read in pairs, in the same order. Delete this file to remove every saved preset.\n\n[custom_presets]\nnames = [\"a\", \"b\"]\nsettings = [\"eJyrrgUAAXUA-Q\", \"eJyrVsovSM2LT8nPL1KyArOVagFNQgcy\"]\n",
	},
	{
		.has_file = true,
		.folder_instead = false,
		.file_text = "[custom_presets]\nnames = [\"x\"]\nsettings = [\"\"]\n",
		.names = {  },
		.strings = {  },
		.messages = { "custom_presets.toml: preset 'x' has a settings string this version can't read; skipped." },
		.dump = "# Goggles of Truth Randomizer: your saved presets.\n#\n# The window writes this file when you save or delete a preset. Each preset is a name and a settings string;\n# `names` and `settings` are read in pairs, in the same order. Delete this file to remove every saved preset.\n\n[custom_presets]\nnames = []\nsettings = []\n",
	},
	{
		.has_file = true,
		.folder_instead = false,
		.file_text = "[custom_presets]\nnames = [\"x\"]\n",
		.names = {  },
		.strings = {  },
		.messages = {  },
		.dump = "# Goggles of Truth Randomizer: your saved presets.\n#\n# The window writes this file when you save or delete a preset. Each preset is a name and a settings string;\n# `names` and `settings` are read in pairs, in the same order. Delete this file to remove every saved preset.\n\n[custom_presets]\nnames = []\nsettings = []\n",
	},
	{
		.has_file = true,
		.folder_instead = false,
		.file_text = "[custom_presets]\nnames = [\"x\"]\nsettings = [\"eJyrrgUAAXUA-Q\"]\nnames = [\"y\"]\n",
		.names = { "x" },
		.strings = { "eJyrrgUAAXUA-Q" },
		.messages = {  },
		.dump = "# Goggles of Truth Randomizer: your saved presets.\n#\n# The window writes this file when you save or delete a preset. Each preset is a name and a settings string;\n# `names` and `settings` are read in pairs, in the same order. Delete this file to remove every saved preset.\n\n[custom_presets]\nnames = [\"x\"]\nsettings = [\"eJyrrgUAAXUA-Q\"]\n",
	},
	{
		.has_file = true,
		.folder_instead = false,
		.file_text = "[custom_presets]\nnames = [\"a\"]\nsettings = [\"eJyrrgUAAXUA-Q\"]\n[custom_presets]\nnames = [\"b\"]\nsettings = [\"eJyrVsovSM2LT8nPL1KyArOVagFNQgcy\"]\n",
		.names = { "a" },
		.strings = { "eJyrrgUAAXUA-Q" },
		.messages = {  },
		.dump = "# Goggles of Truth Randomizer: your saved presets.\n#\n# The window writes this file when you save or delete a preset. Each preset is a name and a settings string;\n# `names` and `settings` are read in pairs, in the same order. Delete this file to remove every saved preset.\n\n[custom_presets]\nnames = [\"a\"]\nsettings = [\"eJyrrgUAAXUA-Q\"]\n",
	},
	{
		.has_file = true,
		.folder_instead = false,
		.file_text = "\xEF\xBB\xBF[custom_presets]\nnames = [\"bom\"]\nsettings = [\"eJyrrgUAAXUA-Q\"]\n",
		.names = { "bom" },
		.strings = { "eJyrrgUAAXUA-Q" },
		.messages = {  },
		.dump = "# Goggles of Truth Randomizer: your saved presets.\n#\n# The window writes this file when you save or delete a preset. Each preset is a name and a settings string;\n# `names` and `settings` are read in pairs, in the same order. Delete this file to remove every saved preset.\n\n[custom_presets]\nnames = [\"bom\"]\nsettings = [\"eJyrrgUAAXUA-Q\"]\n",
	},
	{
		.has_file = true,
		.folder_instead = false,
		.file_text = "[custom_presets]\x0D\nnames = [\"crlf\"]\x0D\nsettings = [\"eJyrrgUAAXUA-Q\"]\x0D\n",
		.names = { "crlf" },
		.strings = { "eJyrrgUAAXUA-Q" },
		.messages = {  },
		.dump = "# Goggles of Truth Randomizer: your saved presets.\n#\n# The window writes this file when you save or delete a preset. Each preset is a name and a settings string;\n# `names` and `settings` are read in pairs, in the same order. Delete this file to remove every saved preset.\n\n[custom_presets]\nnames = [\"crlf\"]\nsettings = [\"eJyrrgUAAXUA-Q\"]\n",
	},
	{
		.has_file = true,
		.folder_instead = false,
		.file_text = "[custom_presets]\nnames = [\"x\"]\nsettings = [\"eJyrrgUAAXUA-Q=\"]\n",
		.names = { "x" },
		.strings = { "eJyrrgUAAXUA-Q=" },
		.messages = {  },
		.dump = "# Goggles of Truth Randomizer: your saved presets.\n#\n# The window writes this file when you save or delete a preset. Each preset is a name and a settings string;\n# `names` and `settings` are read in pairs, in the same order. Delete this file to remove every saved preset.\n\n[custom_presets]\nnames = [\"x\"]\nsettings = [\"eJyrrgUAAXUA-Q=\"]\n",
	},
};
