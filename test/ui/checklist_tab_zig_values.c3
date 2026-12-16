// Made by the throwaway Zig program checklist_tab_dump.zig (shared notes folder), built from the frozen Zig reference's
// sources (0.8.9) with the pure parts of src/ui/ChecklistTab.zig copied into it: `checklist_tab_dump static
// spoiler_small.json`. test/ui/checklist_tab_test.c3 makes the same dump with the C3 functions.
module goggles::tests::ui::checklist_tab_zig_values;

<* A small spoiler.json: 70 checks of baseline seed 1001, seed number 4242. *>
const String SPOILER_TEXT = `{
 "seed": "4242",
 "locations": {
  "Barinade (Zora Sapphire)": "Zora Sapphire",
  "Bottom of the Well Gold Skulltula 1 (room 4)": "Token",
  "Bottom of the Well Gold Skulltula 2 (room 5)": "Token",
  "Bottom of the Well Gold Skulltula 3 (room 7)": "Token",
  "Bottom of the Well Pot 14 (room 1)": "Green Rupee",
  "Bottom of the Well Pot 42 (room 12)": "Green Rupee",
  "DMT Biggoron": "Empty Bottle",
  "Death Mountain Crater Freestanding Rupee 9": "Green Rupee",
  "Death Mountain Crater Gold Skulltula 1": "Token",
  "Death Mountain Crater Gold Skulltula 2": "Token",
  "Death Mountain Trail Gold Skulltula 1": "Token",
  "Death Mountain Trail Gold Skulltula 2": "Token",
  "Death Mountain Trail Gold Skulltula 3": "Token",
  "Death Mountain Trail Gold Skulltula 4": "Token",
  "Dodongo Cavern Gold Skulltula 1 (room 2)": "Token",
  "Dodongo Cavern Gold Skulltula 2 (room 3)": "Token",
  "Dodongo Cavern Gold Skulltula 3 (room 10)": "Token",
  "Dodongo Cavern Gold Skulltula 4 (room 18)": "Token",
  "Dodongo Cavern Gold Skulltula 5 (room 20)": "Token",
  "Dodongo Cavern Pot 10 (room 5)": "Recovery Heart",
  "Dodongo Cavern Pot 5 (room 5)": "Recovery Heart",
  "Evil Desert Colossus Gold Skulltula 1": "Token",
  "Evil Desert Colossus Gold Skulltula 2": "Token",
  "Evil Desert Colossus Gold Skulltula 3": "Token",
  "Fire Temple Chest 14 (room 16)": "Piece of Heart",
  "Fire Temple Gold Skulltula 1 (room 5)": "Token",
  "Fire Temple Gold Skulltula 2 (room 7)": "Token",
  "Fire Temple Gold Skulltula 3 (room 8)": "Token",
  "Fire Temple Gold Skulltula 4 (room 18)": "Token",
  "Fire Temple Gold Skulltula 5 (room 19)": "Token",
  "Fire Temple Pot 6 (room 2)": "Green Rupee",
  "Forest Temple Chest 1": "Boss Key (Forest Temple)",
  "Forest Temple Chest 2 (room 0)": "Small Key (Forest Temple)",
  "Forest Temple Chest 7 (room 16)": "Small Key (Forest Temple)",
  "Forest Temple Gold Skulltula 1 (room 0)": "Token",
  "Forest Temple Gold Skulltula 2 (room 2)": "Token",
  "Forest Temple Gold Skulltula 3 (room 12)": "Token",
  "Forest Temple Gold Skulltula 4 (room 14)": "Token",
  "Forest Temple Gold Skulltula 5 (room 27)": "Token",
  "Forest Temple Pot 18 (room 18)": "Green Rupee",
  "Ganondorf's Castle Gold Skulltula 1": "Token",
  "Gerudo Fortress Adult Pot 2": "Blue Rupee",
  "Gerudo Fortress Gold Skulltula 1": "Token",
  "Gerudo Fortress Gold Skulltula 2": "Token",
  "Gerudo Proving Grounds Chest 13 (room 8)": "Small Key (Gerudo Proving Grounds)",
  "Gerudo Proving Grounds Chest 9 (room 8)": "Light Arrow",
  "Gerudo Valley Gold Skulltula 1": "Token",
  "Gerudo Valley Gold Skulltula 2": "Token",
  "Gerudo Valley Gold Skulltula 3": "Token",
  "Gerudo Valley Gold Skulltula 4": "Token",
  "Goron City Child Pot 1": "Green Rupee",
  "Goron City Gold Skulltula 1": "Token",
  "Goron City Gold Skulltula 2": "Token",
  "Graveyard Child Fountain Fairy 2": "Recovery Heart",
  "Graveyard Gold Skulltula 1": "Token",
  "Graveyard Gold Skulltula 2": "Token",
  "Great Deku Tree Chest 3 (room 2)": "Blue Rupee",
  "Great Deku Tree Gold Skulltula 1 (room 3)": "Token",
  "Great Deku Tree Gold Skulltula 2 (room 4)": "Token",
  "Great Deku Tree Gold Skulltula 3 (room 4)": "Token",
  "Great Deku Tree Gold Skulltula 4 (room 11)": "Token",
  "Great Deku Tree Heart Container 1 (room 10)": "Progressive Strength Upgrade",
  "Hyrule Castle Gold Skulltula 1": "Token",
  "Hyrule Castle Gold Skulltula 2": "Token",
  "Hyrule Castle Town Child Pot 13": "Green Rupee",
  "Hyrule Castle Town Child Pot 41": "Green Rupee",
  "Hyrule Castle Town Gold Skulltula 1": "Token",
  "Hyrule Field Chest 6": "Progressive Quiver",
  "Hyrule Field Freestanding Heart Piece 1": "Progressive Strength Upgrade",
  "Hyrule Field Freestanding Rupee 17": "Blue Rupee"
 }
}`;

<*
 The dump of Zig: its line count, length in bytes and FNV-1a 64 hash. Since 0.9.0 the object keys are read with C3's
 String.to_ulong instead of a copy of Zig's parseInt, which also read "-0" (as 0) and "1__2" (as 12): the triples dump
 lost those two keys ("0;" and "12;", 5 bytes; Zig's was 257791 bytes, FNV-1a 0x7f0f6942eef65d74). The program's own
 files never hold either form. Everything else is Zig's.
*>
const usz DUMP_LINES = 2700;
const usz DUMP_LENGTH = 257786;
const ulong DUMP_FNV1A = 0x6318218a516f032d;
