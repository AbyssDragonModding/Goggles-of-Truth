# Changelog

What changed in each version of the randomizer. A new setting or feature raises the middle number (0.**7**.0), a
fix raises the last number (0.7.**5**).

**Placement version:** since 0.7.4, every seed records a placement version in its `settings.txt`. Versions with
the same placement version put items in the same places, so you can rebuild an older seed with a newer version and
keep your saves. When a version changes where items go, it gets a new placement version.


## Unreleased

### Added

- **Ice Traps (Items tab, Item Pool): Off, Scarce, Normal, Abundant or Random.** Some junk items become Ice Traps:
  2%, 4% or 8% of your seed's checks (Random picks a share from 2% to 8%), at most 100, so a seed with more shuffled
  checks has more traps. Traps only replace junk, so every seed stays beatable. The spoiler log says how many your
  seed has. A trap looks like a real item of your seed: its model in a chest, out of a pot or lying on the ground,
  and its name and price on a shop shelf. Pick it up and Link is frozen in a block of ice and hurt, as a child too (with Ice Traps on, other ice
  attacks can now freeze child Link as well). Traps are only in chests, pots, items lying in the world, Gold
  Skulltula drops and shop shelves, never gifts from characters or Business Scrubs. The spoiler log shows what each
  trap pretends to be; the Checklist tab and the overlay show the disguise until you pick it up. Archipelago seeds
  don't have traps yet. Off (the default) changes nothing. Not tested in-game yet.
- **Ice Traps: Custom Range.** A new Ice Traps choice lets you pick the smallest and largest share of checks that may
  become traps (0% to 50%); your seed picks a share in between. Not tested in-game yet.
- **Spanish and French text.** If your game is set to Spanish or French, the randomizer's texts are now in that
  language too: hint stones, the Temple of Time altar, the Business Scrubs' offers, and the names, descriptions and
  item-get messages of key rings, boss keys, maps, compasses, the Bronze Scale, the Ladder and progressive items.
  Item and place names use the game's own words. Other languages still get English. The menu at the start of a new
  game now names the Spiritual Stones or medallions you start with in Spanish and several other languages too
  (French and Italian still show the game's own line). The lines characters say when they hand you a reward are
  still only changed in English. Make a new seed to get them. Not tested in-game yet.

- **Rock Shuffle (Items tab, Shuffled Locations; experimental).** The small rocks you can lift in Kokiri Forest,
  Hyrule Field, Zora's River, Gerudo Valley, Death Mountain Trail, Death Mountain Crater and the Desert Colossus
  become checks, each age's rocks their own. A rock holding an item is dark brown: throw it or break it and the item
  falls out. Until you pick the item up, the rock is back with the item inside each time you return, so throwing it
  into water doesn't lose the item; after that it stays gone for good. The rocks that hide bugs, the silver boulders
  and the huge rocks stay as they are. The Checklist tab, the overlay's Checks window and the overlay map show the
  rocks (a few at the far edge of Death Mountain Crater are off the drawn map). Archipelago seeds leave this setting off for now. Off (the default) changes nothing.
  Not tested in-game yet.

- **Grass Patch Shuffle (Items tab, Shuffled Locations, experimental).** The bushes you can cut or lift, in the
  overworld and in dungeons, hold items. A bush with an item is dry and yellow-brown, so you can tell it apart. Cut it
  and the item pops out; the bush grows back each time you return until you pick the item up, and then stays cut for
  good. Child Link needs the Kokiri Sword or bombs for a bush to count in logic. The Checklist tab, the overlay's
  checks and map, and the spoiler log list the bushes by area and number. Off (the default) changes nothing. Make a
  new seed to get it. Not tested in-game yet.

- **Tree Shuffle (Items tab, Shuffled Locations).** The trees you can roll into in Hyrule Field, Kokiri Forest,
  Hyrule Castle and the Market become checks, 50 in all. A tree holding an item has autumn leaves: roll into it and
  the item falls out. Once you pick the item up, the tree turns green for good, from the next time you come back. An
  item you leave lying is back in its tree the next time you come. The Checklist tab and the overlay mark a tree once
  its item is picked up. Archipelago seeds don't have it yet. Off (the default) changes nothing. Not tested in-game
  yet.
- **Cowsanity (Items tab, Shuffled Locations, experimental).** Every cow becomes a check, 12 in all: the first time
  you play Epona's Song to a cow, it gives you a random item instead of milk (no bottle needed). After that it gives
  milk as usual. The cows are at Lon Lon Ranch (listed under Hyrule Field), in Kakariko, in the Hyrule Field and Death
  Mountain Trail grottos, in Gerudo Valley, at the Gerudo Fortress and in Link's house once you win Malon's horse
  race; the adult Kakariko cows are left out. The logic expects an ocarina and Epona's Song for every cow. The
  Checklist tab and the overlay mark a cow once it has given its item, and the overlay map shows each cow with a cow
  icon. Archipelago seeds don't have it yet. Off (the default) changes nothing. Not tested in-game yet.

### Changed

- **Randomize Enemy Size goes further:** enemies can now be anywhere from a quarter to three times their normal size
  (before: half to twice). Enemies in dungeons are still never too tall for a doorway, and enemies on walls, ceilings
  and in water stay close to their normal size. Seeds from older versions keep their old sizes when rebuilt. Not
  tested in-game yet.
- **Dungeon items you need show up before the dungeon that needs them.** The randomizer now makes sure you have the
  Slingshot before Dodongo's Cavern and the Spirit Temple, and the Longshot before the Gerudo Training Ground. Before,
  a seed could hide them inside that dungeon or behind it. With a closed Kokiri Forest, the Kokiri Sword and the
  Slingshot are always somewhere in the forest or the Lost Woods that you can reach without any items. The Deku
  Tree's Slingshot chest no longer holds an item you need to get back out of its room. Items go in new places with
  this: make a new seed. To rebuild an older seed, use the version it was made with. Not tested in-game yet.

- **With Potsanity, every item is in its pot, and the pot waits for you to pick the item up.** A pot holding an item
  comes back with the item inside each time you return, until you pick the item up. After that it stays gone for good,
  like a Gold Skulltula once you take its token. This covers everything in a pot. Pieces of Heart, tokens, keys,
  bottles and progressive items used to lie on the ground where their pot was; now they're in the pot too. An item
  hops out of its pot, lands and spins on the ground like any dropped item. Rupees and other small stuff in a gold pot
  vanish as soon as you pick them up, and don't come back. A pot thrown into water, lava or off
  the map comes back with its item the next time you return. The Checklist tab's Track save marks a pot once its item
  is picked up. Make a new seed (or rebuild yours) to get it. Not tested in-game yet.

- **A Docker image of the command-line tool.** Each release can now also be used as a Docker image, for making seeds
  on a server or in scripts without downloading the program. It runs on Linux, and on Windows and macOS through
  Docker Desktop. It holds no game files: you point it at your own. The README's "Making seeds with Docker" says how.
- **A new in-game overlay.** The overlay's windows were rebuilt from scratch. Its windows can be dragged into tabs
  beside each other or docked together, the Checks and Items lists scroll, and the Map and Notes fill their window
  when you make it bigger. Install the overlay again to get it.
- **Overlay themes.** The overlay's Settings window has a Theme picker: Hyrulian (the green look it had, with larger
  window tabs), Raven Dark, Raven Light, Raven Glass Dark and Raven Glass Light. Your choice is saved with the other
  overlay settings. The themes are files in the overlay's `themes` folder, so you can edit their colors.
- **The overlay's Settings window can be resized**, and its pickers and sliders widen with it.
- **A Map switch on the overlay's bar** shows or hides the Map window, like Checks, Items and Notes.
- **Hide window headers.** A new overlay setting removes the name strip at the top of the Checks, Items, Notes and
  Map windows, so less of the game is covered. Windows tabbed together keep theirs so you can still switch tabs.
  It's off by default. Not tested in-game yet.
- **Lock windows.** A new overlay setting keeps the Checks, Items, Notes and Map windows where they are, so a click
  can't pull one out, dock it or drag it by accident. You can still resize them. Turn it off to move, dock or undock
  them again. It's off by default, and goes well with Hide window headers. Not tested in-game yet.
- **The overlay's bar, Settings window and Archipelago log use on/off switches** instead of checkboxes. Not tested
  in-game yet.
- **Overlay windows can leave the game window.** With "Windows can leave the game" on in the overlay's Settings,
  you can drag the Checks, Items, Notes or Map window past the edge of the game, and it becomes a window of its own
  on your desktop, for example on a second monitor. Drag its edges or corners to resize it. It comes back where you
  left it next time. On Linux this works under X11 and Wayland. On Wayland your desktop decides where a new window
  goes, and dragging one back onto the game doesn't dock it: close it from the desktop (for example Alt+F4) to put
  it back in the game. Not tested in-game yet.
- **Equipment radial menu (experimental, Longshot Nightly only).** A new overlay setting, off by default, opens a ring
  while you hold Left Trigger and press D-pad Up (or press Page Up). The ring has two sides: Equipment on the left
  (swords, shields, tunics, boots, the Lens of Truth and your mask) and Items on the right (your item button's
  items). Pointing at a side opens its own ring around it; then point at what you want. Your bottles share one
  Bottle spot that opens a ring of up to five, each showing what's in it (a fairy, a potion, a bug...). Point with a
  stick, then let go of Left Trigger or press A to choose; B closes the outer ring. The rings show just the item icons. An
  item joins once your save has it, and only the ones Link can use at his age show. A mask shows only while Link has
  it, so during the mask quest the ring has the one you borrowed. You can change the key and buttons in the
  overlay's Settings. Choosing an item equips it, or puts it on your item button; choosing boots, a tunic or a mask
  Link wears again takes it off. While the ring is open, Link and the camera stay still. Install to game adds a
  small Longshot mod for it, and Longshot asks you once to let that mod change your game and hold the camera and
  controller. Outside Longshot the setting isn't there. The controller works with PlayStation and Xbox controllers,
  on Windows only for now. Not tested in-game yet.
- **Shop shelves you've seen turn orange.** With shops shuffled, walking into a shop marks its shelves as seen in the
  overlay's Checks window and the Checklist tab: each turns orange and shows its item and price. On the overlay's map
  its icon gets an orange ring. A shelf turns green once you buy it. Install the overlay again to get it. Make a new
  seed (or rebuild yours) for bought shelves to turn green by themselves; with an older seed, mark them done by
  hand as before. Not tested in-game yet.
- **Done checks leave the overlay's Checks list.** Once a check is done it no longer takes a row in the Checks
  window; its area still counts it. It stays on the overlay's map with its checkmark, and double-clicking it there
  unmarks it and brings it back to the list. Install the overlay again to get it.
- **Shop shelves selling their normal goods are no longer checks.** With shops shuffled, a shelf that keeps what the
  shop always sells isn't listed in the Checklist tab, the overlay's Checks window or its map any more.
- **Map icons for rocks, bushes and trees.** The overlay's map shows Rock, Grass Patch and Tree Shuffle checks with
  icons of their own. Install the overlay again to get it.

### Fixed

- **The game crashed when starting a new game with Grass Patch Shuffle on.** Make a new seed. Not tested in-game yet.
- **Far-away autumn trees looked like rainbow noise** with Tree Shuffle on. They now show autumn leaves from every
  side. Make a new seed.
- **Gold Skulltula tokens found in bushes, rocks, trees and pots no longer play the big item-get scene**, just like
  rupees and other small items. Make a new seed. Not tested in-game yet.
- **Songs lying in the world or dropped from a pot play their full item-get scene again.** Make a new seed. Not
  tested in-game yet.
- **Some settings couldn't make a seed.** Starting with an upgrade item, such as the Goron Bracelet or a scale, from
  Random Starting Items or your Starting Inventory took away a second copy too, so the seed could end up without the
  Golden Gauntlets and Ganon's Castle out of reach. Now it takes away just the one you start with. A closed Kokiri
  Forest with Swimming Requires Bronze Scale also failed when nothing in the forest was shuffled but chests and pots:
  the Bronze Scale can now be in a forest chest. Make a new seed. Not tested in-game yet.
- **The overlay could crash the game on Linux as it started.** Not tested in-game yet.
- **Skip Child Zelda: Malon's check is marked done from the start.** The tracker left her check open, though a new
  save already has its item. The same goes for Rauru's check when you start as an adult.
- **Linux: the radial menu shows a mouse pointer you can move.** With a keyboard and mouse, the ring had no pointer
  until you pressed Alt+Tab, and while the game held the mouse for its camera the pointer didn't move. Install the
  overlay again to get it. Not tested in-game yet.
- **Items lying around always show they were found.** A sword, shield or other real item picked up from the ground
  or a pot now always gets its full item scene and fanfare, even when Link already has one (a second Hylian Shield
  gave nothing before). Rupees, hearts, ammo and tokens still skip it. Make a new seed (or rebuild yours) to get it.
  Not tested in-game yet.
- **Linux: playing from the Longshot Launcher has the overlay.** Install to game now also sets up the Longshot
  Launcher in your apps menu and its icon on your desktop to start the game with the overlay, so you don't need
  Launch Game or the start script. Close the launcher and install the overlay again to get it. A Longshot update may undo this; installing again
  sets it up again. Not tested in-game yet.
- **Linux: rebuilding a seed right after closing the game could be refused** with a message that the game was still
  running.
- **Deku Sticks and Blue and Purple Rupees no longer stop the game**, from pots too. Link still held them up with a
  text box. They now just show the small count in the corner, like the other basic items. Rebuild your seed or make a
  new one to get it. Not tested in-game yet.

## 0.9.2 - 2026-12-21

Items go in new places (see the dungeon items change under Unreleased): make a new seed. A 0.9.1 or 0.9.0 seed
needs the version it was made with to rebuild.

### Changed

- **Basic items no longer stop the game.** Getting a rupee, a Gold Skulltula token, a Piece of Heart, a Heart
  Container, a recovery heart, a magic jar or ammo (arrows, seeds, the Business Scrub's seeds, bombs, Bombchus, Deku
  Sticks and Deku Nuts) just
  shows the small count in the corner. Link no longer holds it up with a text box and a jingle. This counts even the
  first time you get each one, and whether it lies in the world, sits in a chest or is a character's gift. A chest
  still opens as before, and a character still says their lines. The first Deku Sticks and Deku Nuts still bring
  their bag, and Gold Skulltulas still count and stay gone. This also covers rupees and ammo that drop from pots and
  Gold Skulltulas, and items caught in a jump, in the water or in a tight corner, which still played a shorter
  scene with the jingle and the text box. Link can keep moving while a heart refills the meter. Major items (equipment, items, songs,
  Spiritual Stones, medallions, progressive upgrades) keep their scene, and so does buying from a shop shelf. Rebuild
  your seed or make a new one to get it. Not tested in-game yet.
- **Blue, Red, Purple and Gold Rupees and Gold Skulltula tokens no longer play their own little jingle** when you
  pick them up, also from a chest. They make the plain rupee sound now. Rebuild your seed or make a new one to get it. Not tested in-game yet.
- **With Potsanity, items from a pot fall down quickly.** A pot thrown against a wall broke high up, and its item
  drifted down slowly. Now it drops to the ground about twice as fast. Rebuild your seed or make a new one to
  get it. Not tested in-game yet.
- **With Potsanity, pots that hold an item have their own look.** They used to be a little bigger than the others;
  now they are cream pots with a gold Triforce band and Hylian crest, made the way the game makes the Forest Temple's
  green pots. Their broken pieces match. Rebuild your seed or make a new one to get it. Not tested in-game yet.

Items go in the same places as in 0.9.0, so you can rebuild a 0.9.0 seed and keep your saves.

### Added

- **Bigger icons on the in-game map, with a size you can pick.** The Map window's check icons now start twice as
  big, and a new Map icon size slider in the overlay's Settings window sets them anywhere from their old
  size to 6 times that. Install the overlay again to get it.
- **"Windows can leave the game window" works on Linux (Wayland).** Drag an overlay window by its title past the
  edge of the game and it becomes a window of its own on your desktop. Closing it there (its taskbar entry or
  Alt+F4) puts it back inside the game. Not yet on X11. Install the overlay again to get it.

### Changed

- **Reachable only is back above the seed name** in the overlay's Checks window, on a line of its own.

### Fixed

- **Install to game works on Linux.** The Linux download now includes the in-game overlay, so the button in the
  Checklist tab installs it instead of saying the overlay files are missing. It also finds the game for Longshot
  profiles made in the newer Longshot launcher. Start the game with Launch Game or the start script it writes.
- **The overlay's map follows Link on Linux too.** Before, the Map window showed the checks but never where Link was.
  Install the overlay again to get it.
- **Clicking the overlay works right away on Linux (Wayland).** Before, the overlay ignored the mouse until you
  switched away from the game and back. Install the overlay again to get it.
- **Install Into Archipelago finds Archipelago on Linux.** It now looks where Archipelago 0.6.8's AppImage keeps
  its files, instead of saying Archipelago isn't installed.
- **"Show when the game starts" and the overlay's key now name the Map too.** The Map window always followed them;
  the Settings window just didn't say so.
- **Overlay windows outside the game wait until the game has settled.** With "Windows can leave the game window"
  on, a window you left outside the game is now always brought back 15 seconds after the overlay first shows. Before,
  it could appear right away if the overlay was hidden at the start or the game took a while to load, and the game
  could crash. Install the overlay again to get it.
- **The checklist and the in-game map only list what your seed shuffled.** With a setting such as Shuffle
  Freestanding Rupees, Potsanity or Tokensanity off, its rupees, pots or Gold Skulltulas no longer show up as checks
  in the window's Checklist tab, the overlay's Checks window or its map. Pieces of Heart and keys left in their usual
  places still count toward the tracker's totals. Works with seeds you already have. Install the overlay again to get
  the map change.


## 0.9.0 - 2026-12-15

New placement version 0.9.0: a seed made with 0.9.0 puts items in different places than 0.8.9 did, even with the
same seed number and settings. Finish a run you started with 0.8.9 on that version, or make a new seed.

### Added
- **Archipelago multiworld (experimental).** A new Archipelago tab lets you play your seed in an Archipelago
  multiworld room with other games: make your player file, join the room, then play. Keep the window open while you
  play: it sends the room the checks you find and hands you the items other players find for you. Windows only for
  now (Linux can join a room too, see below). Still being tested, so expect rough edges.
- **Archipelago: the Linux download can join a room.** Its Archipelago tab now connects to the room as the Windows one
  does, with nothing extra to install. Handing items to the running game still needs Windows for now. Not tested
  with the game yet.
- **Archipelago: the Checklist and the in-game tracker follow your multiworld seed.** Items other
  players send you light up on the item tracker, checks the room has for you are marked done, and a check holding
  another player's item shows whose it is ("Master Sword (for Malon)") instead of the Archipelago item. Make a new
  room's seed to get this: seeds made before it don't know whose items are where.
- **Archipelago: the in-game overlay's Archipelago window colours the server log.** Items others
  found for you, items you found for others, chat, hints, players joining and leaving, and errors each have their
  own colour, and switches at the top hide the kinds you don't want to see.
- **The in-game overlay's notes have a window of their own.** Notes used to sit at the bottom of the Items window; now
  the Notes window can be moved, resized, docked and hidden on its own, like the Checks and Items windows, and the
  overlay remembers where you put it. The bar and the Settings window have a switch for it.
- **Archipelago: join the room from inside the game.** The in-game overlay's bar (F9) has a Connect button:
  it joins the room and slot you last joined in the randomizer window, sends the room the checks you find and hands
  you the items other players find for you, so the window doesn't have to stay open. Type the room's password there
  if it has one; it is never saved. If the room's address changed (a room on archipelago.gg
  gets a new port when it is opened again), type the new one there too: it is kept for next time. The window and the overlay can't both be joined as the same slot: disconnect one
  before connecting the other. Do this once in the randomizer window first: join the room there, which makes
  your seed and puts it in the game, then install the overlay again (Install to game). After that the overlay can
  connect on its own; a seed the window didn't make for the room can't connect from the overlay.
- **New Hardcore setting: Swimming Requires Bronze Scale.** Deep water makes Link drown until he
  finds the Bronze Scale, a new item and the first Progressive Scale. The scales become three: Bronze (swim), Silver
  (dive), then Gold (dive deeper). The Bronze Scale looks like a bronze-colored Silver Scale (the pause menu still
  shows the Silver Scale's picture). The logic makes sure you find it before any check it counts as needing a swim:
  the water dungeons, the Zora areas, the castle moat, Kokiri Forest and the Lost Woods, Kakariko and Gerudo Valley.
  Off by default.
- **New Hardcore setting: Climbing Requires the Ladder.** Link can't climb ladders, vines, climbable
  walls or fences until he finds the Ladder, a new item that looks like a small wooden ladder. Without it he slips
  off as soon as he grabs on. The logic makes sure you find it before any check it counts as needing a climb: every dungeon with
  ladders or vines (all but the Water Temple, the Ice Cavern and Ganon's Castle), Kokiri Forest, the Lost Woods,
  Hyrule Castle, Kakariko, Zora's River, Zora's Fountain, the Gerudo Fortress (and its membership card), the Haunted
  Wasteland, and Anju's cuccos as a child. Off by default.
- **The Checklist tab's item tracker knows the Bronze Scale and the Ladder.** In a seed with Swimming Requires
  Bronze Scale, the scale button goes Bronze Scale, Silver Scale, then Golden Scale. In a seed with Climbing Requires
  the Ladder, the tracker has a Ladder button. Both work in the in-game overlay too, and Track save follows them.
  Seeds without these settings keep the tracker they had. The two new icons show up after the randomizer next reads
  your game.
- **See what two conflicting mods change before you choose.** When two of your mods change the same file, the
  conflict window now shows both mods' versions of it side by side, with the differences colored, the older mod on
  the left. A button switches to one column. Game files that aren't text show as their bytes. For most files your game
  must be chosen on the General Settings tab to see them.
- **A new list of your seeds and saves.** On the General Settings tab each seed now has its own row with three
  buttons: an arrow plays it, a circle of arrows rebuilds it, and a bin removes it. Removing asks first, then cleans up
  safely: the seed's folder and every save of that seed (also its save slots in the game, if they are there now) go
  to the Recycle Bin (the Trash on macOS and Linux), so you can get them back, and Longshot Nightly's mod list forgets
  the seed. Your other seeds and their saves are never touched. The Play Seed and Rebuild Seed buttons are gone.
- **The Checklist can show only the checks you can reach.** A new Reachable only switch, in the Checklist tab and
  at the top of the in-game overlay's Checks window, hides the checks you can't get to yet with the items on your item tracker, using the
  same logic the seed was made with. Shop items and Business Scrubs that cost more than your wallet holds wait
  for the bigger wallet. Checks you marked done stay in the list, and each area's count shows how many
  of the checks you can reach are done. The logic is careful: a check inside a
  dungeon only shows once you have everything needed to finish that whole dungeon, so dungeon checks show up late.
  Keep the tracker up to date (Track save does it for you). The randomizer has to read your game once with this
  version (Scan Game; the Checklist tab does it by itself when it can), and install the overlay again to get the
  switch in the game.
- **In-game map tracker.** The overlay can show the game's own area and dungeon maps with a small
  icon on each check for what it held in the original game (chest, key, Piece of Heart, Gold Skulltula, pot...),
  and a checkmark once the check is done, whether you marked it, Track save did, or the Archipelago room did. It
  works as a minimap: it shows the map Link is on, with a blue arrow where he stands and which way he faces, and
  slides along when he walks away from the middle (Windows only). Follow can instead show the map of the last check
  you got, or only the map you pick; double-click an icon to mark its check. The icons are a bit bigger, and they
  and Link's arrow now sit on their true spots (they used to be pulled in toward the middle of the map, and the
  arrow faced the wrong way). Zoom in and out with the
  mouse wheel or the + and - keys, and move around by dragging or with the arrow keys while the pointer is over the
  map; double-click an empty spot to see the whole map again. It's off for now: switch on
  "Show the Map window" in the overlay's Settings window. Checks in grottos, graves, rooms the map
  leaves out, Gerudo Training Ground and inside Ganon's Castle have no icon yet. Scan the game once with this
  version for the maps, and install the overlay again. The minimap has been tried in-game; the rest is not fully
  tested yet.
- **Your first Deku Sticks and Deku Nuts bring their bag.** Getting Deku Sticks or Deku Nuts from a chest or
  someone's gift before you have anything to carry them in used to give you nothing (or a Blue Rupee with Refills
  Need Their Item). Now the first ones give you the basic stick or nut bag, filled up: 10 sticks or 20 nuts.
  Bombchus still need the Bomb Bag. Make a new seed. Tested in-game.
- **Ammo drops give three times as much.** Bombs, Bombchus, arrows, Deku Seeds and Deku Nuts dropped by grass,
  pots, enemies and the like now give three times their usual amount: a dropped bomb gives 3 bombs, a Deku Nut 3
  nuts, a small arrow drop 9 arrows, Deku Seeds 9. Items from chests and gifts are unchanged. Make a new seed. Tested in-game.

### Changed
- **The seed presets were reviewed.** Every preset now skips every cutscene it can, skips Ganon's trials, has Gold
  Skulltulas day and night at either age, Anju needing 1 Cucco, the Poe shop needing 1 Big Poe, and the Bunny Hood at
  2x speed (build the game again in the Longshot launcher after making a seed with it). Beginner also skips Epona's
  race and the Happy Mask Shop's quest, and its chests show by their size what they hold; Standard and Race skip
  Epona's race; Expert's maps and compasses are somewhere in their own dungeon; Hell's can be anywhere, and Hell starts
  you with one heart, makes recovery hearts scarce and makes shield blocks cost half a heart. Hover the Seed preset
  list to see each one. Choose a preset again to get its new settings.
- **The presets give Navi and the tunics new colors for every seed.** Choosing a built-in preset turns on a new
  switch on the QOL & Cosmetics tab, New Navi and tunic colors for every seed: each Generate then picks new random
  colors for Navi and every tunic, and the swatches show them. Turn it off to keep colors you chose. Rebuild Seed keeps
  the colors shown. Colors never change where items are.
- **The randomizer has been rewritten in C3.** The randomizer and its GUI program has been rewritten in C3. This does nothing on the user side of things, its just easier for me to read as I like the C style syntax more.
- **Internally renames placement_version**: the old placement_version in code is now changed to logic_version.
- **Updated Raven GUI to 0.31** Upgraded from Raven 0.3 to 0.31 includes a new diff view widget that is now used for mod conflicts
- **Making a seed now uses all of your CPU, not about three quarters of it**, so seeds are made a little faster.
  Other programs may feel slower for the few seconds a seed takes. Seeds come out the same.
- **Opening the game and making seeds is faster**, as fast as 0.8.9 or a little faster, most of all on newer processors.
  Seeds come out the same.
- **A full UI refresh.** A full GUI Refresh has been done for 0.9 with tabs taking less space and all the randomizer settings are under the randomizer tab and the traditional tabs under it as sub tabs now, the GUI has not had its general style updated since 0.1. At the same time the in game overlays theme has been updated too. Your settings are kept.
- **New seeds go in a folder named GoT_ and the seed number** (for example `GoT_123456`), instead of
  `GogglesOfTruth_` and the seed number. Your older `GogglesOfTruth_` seeds keep working: they are still switched off
  when you make a new seed, can still be rebuilt and played, and keep their saves and checklist. The Mod folder name
  option is gone, and the Seed box moved down next to the settings string.
- **Raven Dark is now the default theme, and the Goggles of Truth theme is gone.** If you used the Goggles of Truth
  theme, the window opens in Raven Dark. You can pick another theme on the navigation bar combo box.
- **The Hardcore switch Death Erases the Save is now called Death Resets the Save.** It works the same way: your
  saves go back to the start of the run.
- **Uninstalling a mod in the Mod Manager is safer.** After you confirm, the mod's files leave your game's mods folder
  first, and whatever it replaced comes back: another mod's version of the same file, or the game's own. Only then is
  the mod deleted, so if your mods folder can't be cleaned up (the game is running, or two other mods still need you to
  pick a winner), nothing is removed and the window tells you why. Longshot Nightly's mod list forgets the mod too.

### Fixed
- **The randomizer's icon shows in Windows Explorer again.** The program files showed a blank icon in Explorer
  and in shortcuts (the taskbar was fine). Now the window and the launcher carry their own icon, as before 0.9.0.
- **The Checklist and the in-game tracker follow the save back.** When Death Erases the Save put your save back to
  the start of the run, or you started a new game from the menu, the Checklist and the in-game tracker kept showing
  everything from before. Now, with Track save on, the checks the save no longer shows are unmarked and the item
  tracker starts over from what the save holds. Checks you marked by hand stay marked.
- **The Water Temple's gate opens without a visit to the Ice Cavern first.** If you found the Iron Boots somewhere
  else, the Hookshot target above the Water Temple's gate at the bottom of Lake Hylia never lit up until you had been
  inside the Ice Cavern, so the temple stayed shut. Now it works as soon as you own the Iron Boots, wherever you found
  them. Make a new seed.
- **The game no longer crashes at start when an overlay window was left outside the game window.** If you had
  dragged one of the in-game overlay's windows (such as the Archipelago window, with a multiworld seed) out of the
  game window, the game could crash a few seconds after starting. Now those windows show up outside the game about
  15 seconds after it starts. Press Install to game again on the Checklist tab.
- **The windmill man in Kakariko gives his check even if you already have the Song of Storms.** If you found the
  Song of Storms somewhere else first, the man in the windmill just chatted when you came back as an adult, and his
  check could never be had. Now he plays his song for you until you've had his check, whatever songs you own. Make
  a new seed.
- **Archipelago: rooms with your seed fail to generate far less often.** Archipelago could stop with "Not all
  required items reachable" while making a room, with some settings even the defaults: a few of your items could be
  placed where only each other could reach. Install the apworld again (Archipelago tab) and make the room again.
- **A seed you made again under the new GoT_ name keeps its saves.** If you made one of your older `GogglesOfTruth_`
  seeds again with the same seed number, playing it keeps the saves you played the old one with (also ones put
  away while you played another seed), the item tracker's Track save follows them, and Death Resets the Save watches
  them too.
- **A new seed no longer conflicts with your older seeds.** Making a seed used to leave the older seeds switched on,
  so the Mod Manager asked which seed should win (both buttons said "Randomizer") and could stop new seeds from being
  made. Now the new seed is switched on and the older ones are switched off. If you already have several seeds
  switched on, only the newest stays on.
- **Damaged mod archives no longer crash the Mod Manager.** Installing a broken or unsafe .zip mod now just shows
  an error saying the mod can't be installed, instead of crashing the randomizer or making it act up afterwards.
- **A mod file that can't be copied no longer breaks the Mod Manager.** When one of your mods' files couldn't be
  put into the mods folder, the Mod Manager could crash or lose track of the mods it had already put there. Now it
  shows the error and keeps working, and the next time you apply your mods it cleans up properly.
- **The command-line game scan shows the right shop and fairy counts.** It printed nonsense numbers for how many
  shop items and fairy spots your game has. Seeds were never affected.

## 0.8.9 - 2026-12-10

Same placement version as 0.8.8: your seeds and saves keep working.

### Added
- **Hardcore options.** A new Hardcore card on the QOL/Cosmetics tab, each switch on its own and off by default:
  - **Start With One Heart:** a new game starts with a single heart instead of three. Heart Containers and Pieces
    of Heart in the Starting Inventory aren't given at the start with this on; they are left in the world to find.
  - **Scarce Heart Drops:** enemies, grass, pots, crates, rocks and trees drop recovery hearts about a tenth as often,
    also while Link's life is low (when the game normally drops more of them). Fairies, potions and fountains still heal.
  - **Shield Blocks Take Half Damage:** blocking an attack with the shield no longer keeps Link safe: each blocked
    hit costs half a heart. With Every Hit Costs a Heart Container on too, a heart emptied by blocks
    is a heart container lost, so two blocks of a full heart cost its container.
  - **Every Hit Costs a Heart Container:** each hit that hurts Link also takes one heart container for good; a hit
    with one container left kills him. Burns, falls and drowning count as hits too. This changes the game's code: in
    Longshot, build the game again in the launcher after making the seed.
  - **Death Erases the Save:** when Link dies, the run is over. A fairy in a bottle doesn't save him, both Game Over
    choices go back to the title screen, and every save of the seed, autosaves and your own, goes back to the start
    of the run (its first save, with your starting items), so Continue starts the seed over. On Longshot and
    Triforce the in-game overlay does this, so install it (Install to game in the Checklist tab) before you start
    the seed; a message at the top of the game says when the start of the run is kept, and when the saves go back
    to it. On an emulator like Fritchii the randomizer window does it, so keep the window open while you play.
    Only tested on Longshot so far.

### Fixed
- **Triforce: Auto Detect finds the game again after Triforce updates it.** Once the Triforce launcher had updated
  your game (to v0.9.1 or v0.9.2), Auto Detect stopped finding it unless it was in the default Games folder, so you
  had to pick its mods folder with Browse. It now finds the game wherever you built it. Tested on a real Triforce
  v0.9.2 install; nothing in the game itself changed.
- **Potsanity: a Gold Skulltula Token or Piece of Heart lying where a pot was came back again.** Since 0.8.8 it
  stayed gone when you left and came back, but it reappeared later, when the area's broken pots came back (reported in the
  Castle Town gate room), and taking it again counted again. It now stays gone for good, anywhere in the game.
  Rebuild the seed with this version.

### Changed
- **Cosmetics: tunic Blend Mode.** A new Blend Mode box under Tunics picks how the tunics take their colors, like a
  layer's blend mode in an image editor: Hue (the default: only the color's hue, with the tunic's own shading, so
  it looks natural; black, white and grey all come out grey, and grey parts stay grey), Multiply (follows your
  color closely, dark colors too, a bit darker than the swatch) or Overlay (brighter, with some of the tunic's own
  color showing through). Tunic colors look different from 0.8.8's: use Rebuild Seed to update a seed's tunics. Not tested
  in-game yet.
- **Cosmetics: hearts and magic now blend like an image editor's Overlay.** The hearts' and magic meter's own
  color now shows through the chosen color (a blue over the red hearts gives a rose red). Use Rebuild
  Seed to update a seed. Not tested in-game yet.
- **Cosmetics: tunic preview.** Rest the cursor on a tunic's color for a moment to see the part of the tunic that
  color changes, with your colors and Blend Mode. While you choose that color, the preview sits beside the color
  picker and changes as you do. The preview needs your game chosen on the General Settings tab.
- **Your first seed is made much faster.** With the title screen's subtitle on (the default), the first seed you
  made took several seconds longer than the ones after it. Now it takes about a third of the time. Your next seed after
  updating is a little slower, once, while the randomizer saves its files again. Seeds play the same.


## 0.8.8 - 2026-12-03

New placement version: a 0.8.7 seed made again with this version places its items differently, so start a new
seed (the Great Fairy fix below changes where items go).

### Added
- **Cosmetics: Navi's colors.** The new Cosmetics section lets you pick the color of Navi's glow, and of her glow
  at enemies (when she points one out or you target it). The enemy glow mixes with the game's own warning color,
  so bright colors show best. Each color has its own picker, a Randomize button and a Default button, and
  Randomize All and Reset All change both at once. Her wings keep their own shine. Colors never change where items are, and your choices are kept for every new seed. To recolor a seed
  you already have, choose the colors and use Rebuild Seed (same items).
- **Cosmetics: tunic colors.** Cosmetics can now recolor the Kokiri, Goron and Zora Tunics, each in parts:
  Leather (the vest and cap), Cloth (the sleeves and skirt), Threading (the Kokiri Tunic's knit, the Goron
  Tunic's gold trim and patterns, and the Zora Tunic's cords) and Linens (the undershirt and leggings adult Link wears under it). Only Link changes: Mido and Saria
  keep their clothes. Each tunic's colors sit side by side in one row with its own Randomize and Default buttons,
  as do Navi's. The cloth keeps its folds, stitching and shading.
- **Cosmetics: hearts and magic colors.** A new HUD section recolors the life hearts and the magic meter on the
  screen, with their glow and sparkles. The color is laid over them like a tint, so they keep their shading and
  swirls, their glow and sparkles show it paler, and Double Defense keeps its gold rim. The Cosmetics colors are now grouped under Navi, Tunics and HUD.

### Changed
- **Window:** the hint settings (Hint Distribution and Gossip Stones) moved to the World tab, in a Hints card under
  Logic. The Hints tab is gone, and the Quality of Life tab is now the QOL/Cosmetics tab: its settings, then
  the new Cosmetics section for options that change how things look.
  Your saved settings still work.

### Fixed
- **Linux In-Game Overlay** Overlay now works on linux (doesn't support dragging outside the window)
- **Great Fairies:** if you went to a Great Fairy without enough rupees (or said no to her offering), she could skip
  her reward on your next visit and only offer to let you rest, so her item was lost. This happened when you already
  owned the item she gives in the normal game (for example the Double Magic at the Death Mountain Crater fountain).
  Now each Great Fairy keeps offering her item until she has given it. The Checklist also marks her check only once
  you have it. On an existing save, rebuild the seed with this version. A fairy whose item you already got before
  rebuilding may offer it once more. Not tested in-game yet.
- **Great Fairies at Death Mountain and Hyrule Castle:** the fairy at the top of Death Mountain Trail gave the
  item meant for the Hyrule Castle fairy, and the other way round. Now each one gives the item the spoiler log lists
  for her fountain. With Great Fairy rewards not shuffled, the Death Mountain fairy now gives Din's Fire, as she does
  in the remake. Make a new seed.
- **Great Fairies without Din's Fire:** every Great Fairy except the one on Death Mountain Trail only appeared once
  you owned Din's Fire. Without it, playing Zelda's Lullaby only made Navi tell you to visit the Death Mountain fairy
  first. When Din's Fire was hidden behind one of those fairies, the seed couldn't be finished. Now every Great Fairy
  appears whether you have Din's Fire or not. Rebuild the seed with this version. Not tested in-game yet.
- **Lost Woods target game with an Ocarina:** when the Deku Scrub's prize for hitting the target was an Ocarina,
  the prize scene froze: the scrub kept talking with no text box, Link couldn't move, and the Ocarina was never
  given. Now the scrub holds up the Ocarina and the scene ends as usual. Rebuild the seed with this version.
- **Logic: Death Mountain Crater and Gerudo Valley as a child:** the logic thought young Link could reach most of
  Death Mountain Crater (its lower floor, its grottos and the rupees around the middle platform), the far side of
  Gerudo Valley's broken bridge, and the chest under the valley's river. A seed could put the Spiritual Stones there,
  and with the Door of Time closed it could not be finished. Now those places count only for adult Link, and the
  river chest also needs the Silver Gauntlets and the Iron Boots. Make a new seed.
- **Logic checked against the other remake randomizers:** the logic could put an item where you couldn't get it yet,
  so a seed might not be finishable. Now:
  - Dungeons wait for everything they need inside: bombs for King Dodongo, Zelda's Lullaby for the Spirit Temple and
    the Bottom of the Well (which also needs the Kokiri Sword), the Goron Bracelet for the Forest, Fire, Water and
    Shadow Temples, bombs or the Hammer for the Water Temple, the Bow for the Shadow Temple, the Song of Time for the
    Ice Cavern, the Zora Tunic for the Gerudo Training Ground, and the Goron Tunic and Longshot for Ganon's Castle.
  - Grottos opened by the Song of Storms need the song (in Gerudo Valley, Zora's River, Hyrule Castle, Death Mountain
    Trail, Hyrule Field and the Sacred Forest Meadow), and the invisible chest in the Gerudo Valley grotto needs the
    Lens of Truth. The blue rupees under Zora's Domain need the Song of Storms and bombs or the Hammer.
  - Adult Link needs bombs, the Hammer, a scale or the Iron Boots to get into Zora's River, and Saria's Song or the
    Minuet of Forest to get past Mido to the Sacred Forest Meadow (and the Forest Temple).
  - Hyrule Castle's pots and Gold Skulltulas count only for young Link: adult Link's castle grounds are a different
    place.
  - The chests on the Desert Colossus statue's hands follow the Spirit Temple's needs.
  - The Lost Woods ledge chest, which also stands in the Kokiri Forest map, is one check now holding one item, and
    only adult Link counts for it. Before, it was two checks, and one of their two items was lost.
  - Two pots in the Zora's Fountain cave behind the silver boulders and four pots in the Spirit Temple's entrance
    hall are no longer checks: nobody can get what they hold.
  - Small Keys "Own Dungeon" keeps the small keys where they are in the original game for now. The logic doesn't
    know which locked door each key opens, so a key could end up behind its own door. Old settings still work.
  - With a Rainbow Bridge that needs medallions, everything inside Ganon's Castle only held junk, and with Boss Keys
    "Own Dungeon" the seed couldn't be made at all. Ganon's Castle holds real items again.
  Make a new seed.
- **Shuffle Fountain Fairies:** taking one flying item in a fairy fountain made all the other items fly away, and
  they only came back much later. Now the other items stay and keep flying about until you take them. Rebuild the
  seed with this version.
- **Tokensanity:** a Gold Skulltula Token lying where a pot or a freestanding item was came back every time you
  returned, and each pickup added to your token count again. Now it stays gone once taken. Tokens dropped by Gold
  Skulltulas were not affected. Rebuild the seed with this version.
- **In-game overlay with Longshot Nightly:** the newest Longshot Nightly builds (nightly-1103) stopped showing the
  overlay. Press Install to game again on the Checklist tab, then start the game with Launch Game: the overlay now
  also shows after a new seed, when Longshot builds the game again. Starting from Longshot's own launcher still works
  for the builds you already have; after a new seed, press Install to game again first. Older Longshot versions and
  Triforce work as before.

### New
- **Overlay keys on the Checklist tab:** choose the two keys of the in-game overlay right in the randomizer window
  (one shows the Checks and Items windows, the other the overlay's bar and Settings). A key you change there also
  works in a game that is already running.
- Longshot's new in-game menu opens with Insert or Esc, so the overlay no longer uses Insert: its bar and Settings
  now open with F9 by default (Home still shows Checks and Items). Insert and Esc can't be chosen, and you are warned
  when you pick a key Longshot also uses (F1, F8, F11). If you had Insert before, it changes to F9 by itself.

## 0.8.7 - 2026-12-02

New placement version 0.8.7: seeds with Skip Child Zelda on put items in different places than in 0.8.6, so seeds
made with an older version can't be rebuilt with this one. Make a new seed. 

In game overlay has had some changes so you need to reinstall it to your game with the button

### New
- **Randomize Enemies** (World tab, experimental, off by default): enemies standing around in the world and the
  dungeons become other enemies of the same kind, each standing where the old one stood. Walkers stay walkers and
  flyers stay flyers, and every new enemy can be beaten with a sword. Octoroks, wall Skulltulas and Blue Tektites have
  nothing of their kind to become, so they stay. Bosses and mini-bosses, the enemies in their rooms, Gold Skulltulas,
  Deku Scrubs, Deku Babas and any enemy you must beat to open a door or a chest are left as they are. Items stay
  where they would be without it. Not fully tested in-game yet.
- **Randomize Enemy Size** (World tab, experimental, off by default): with Randomize Enemies on, those enemies also
  get a random size, from half to twice as big. In dungeons, on walls and ceilings and in water they stay closer to
  their normal size, so they still fit through doorways. Not fully tested in-game yet.
- **Shuffle Fountain Fairies** (Items tab, experimental, off by default): the small fairies of the fairy fountains
  become checks: the grottos in Hyrule Field, Sacred Forest Meadow and Zora's River, the Graveyard's Shield grave,
  the Desert Colossus oasis (play the Song of Storms there) and Ganon's Castle. Each item flies about like the fairy
  did; touch it to take it. Once taken it stays gone, and Track save on the Checklist tab marks it. They show in the
  spoiler log and on the Checklist tab. The Great Fairies' gifts are not part of it. Not fully tested in-game yet.
- **Bunny Hood Speed Multiplier** (Quality of Life tab, off by default, with an "exeFS change" badge because it changes the game's code): child Link runs faster while he
  wears the Bunny Hood. Choose how much faster: 1.5x, 2.0x, 2.5x or 3.0x. This changes the game's code, so
  Longshot only adds it when it builds the game: after making a seed with it on, or with another speed, build the
  game again in the Longshot launcher before you play.
- **Skip Mask Shop Quest** (World tab, Story Skips, off by default): a new game starts with the Happy Mask Shop's
  trading quest already done. The Keaton Mask, Skull Mask, Spooky Mask and Bunny Hood count as sold and paid for,
  and child Link can borrow the Skull Mask, Spooky Mask, Bunny Hood, Mask of Truth and the Goron, Zora and Gerudo
  Masks right away. The Keaton Mask still waits until the Kakariko gate opens, as in the normal game. With it on,
  the two Deku Theater mask checks only need child Link to reach the Market. Make a new seed and start a
  new game.
- None of the five is in a preset yet. With them off, seeds put items in the same places as before.

### Changed
- **Fold away the bottom frame**: the frame at the bottom of the window (presets, settings string and log) has a
  Hide button in its top corner. Hiding it gives the tabs more room, and the progress bar stays in view next to the button; press Show to bring it back. The window
  remembers your choice next time it opens.
- **slight UI Adjustments**: Some of the ui pages are slightly readjusted, for instance the long ammount of checkboxes are now in a grid pattern to make that section smaller on the ui.
- **In-game overlay on Linux**: the checklist overlay now works in Longshot and Triforce on Linux. Press Install to
  game on the Checklist tab, then start the game with the randomizer's Launch Game button, the new "with the Goggles
  of Truth overlay" entry in your app menu, or the start script it puts next to your mods folder. Starting the game
  from Steam? Add `GOGGLES_OVERLAY=1 %command%` to its launch options. Started any other way, the game runs without
  the overlay. Not tested on a real Linux desktop yet, just WSL (windows subsystem for linux).
  
- **No Weird Egg with Skip Child Zelda**: Talon is already awake at Lon Lon Ranch and you've already met Zelda, so
  the Cucco that hatches from the egg had nothing to do. The egg is now left out of those seeds, and a Red Rupee
  takes its place.

- **Mod folders named after the mod**: each mod the Mod Manager puts into your mods folder now has a folder with its
  name. That's the name you type at the top of the "Choose the Mod's Files" box, or the archive's name. If you
  already have a folder with that name, the mod goes into "<name> (Mod Manager)" so yours is left alone. Renaming a
  mod in the list keeps its folder. Mods you installed before move into their named folders the next time they're
  put into the game.

### Fixed
- **Seeds work with the latest Longshot Nightly**: Longshot Nightly builds from December 1 left seeds out and warned
  that they were "in an emulator's layout". Seeds, and mods put in by the Mod Manager, are now set up the way that
  Longshot wants and switched on in its mod list. A seed that changes the game's code (like Bunny Hood Speed
  Multiplier) asks you once in Longshot to allow it. Make or rebuild your seed.
- **Sheik's song scenes** (Skip Cutscenes): Sheik's six song spots (Minuet of Forest, Bolero of Fire, Serenade of
  Water, Nocturne of Shadow, Requiem of Spirit and Prelude of Light) now get skipped like Saria's. The screen fades and
  you get the spot's item right away. The Bolero spot also no longer counts the Bolero of Fire as found when it holds
  something else. Not tested in-game yet. Make a new seed.
- **Dampé's Piece of Heart spot with Shuffle Dampe's Dig Spots**: the dig spot in front of the Hylian Shield grave
  is now shuffled whenever Shuffle Dampe's Dig Spots is on, even with Shuffle NPC Rewards off, so every spot of the
  tour holds a random item. With Dig Spots off, that spot is still the only one shuffled, as before. Make a new seed.
- **Dampé was missing with Shuffle Dampe's Dig Spots on**: he no longer showed up in the Graveyard, so the tour
  couldn't be done. He's back. The ten other dig spots now give their item right after the dig instead of showing it
  rising out of the hole; the Piece of Heart spot still shows its item coming up. Rebuild your seed (or make a new
  one).
- **Ruto's Letter came back after reloading**: when the bottle with Ruto's Letter was lying where a rupee or another
  item used to be, it was there again after saving and loading, so you could pick up a second bottle. It now stays
  gone once picked up. Rebuild your seed (or make a new one).
- **Potsanity: items lost with their pot**: a pot holding an item could be thrown into water, lava or off the map, and
  the item was gone for good. Now:
  - A pot holding an item you can only get once (like the Hover Boots, the Mirror Shield or a medallion) comes back
    each time you return to its area, with the item inside again, until you have that item.
  - A pot holding rupees, hearts, ammo or other small stuff comes back each time you return, like a plain pot.
  - Anything else (a Piece of Heart, a Gold Skulltula token, a key, a bottle) now lies on the ground where its pot was,
    and there's no pot there. It stays gone once you pick it up.
  The Checklist tab's Track save counts all of them. Rebuild your seed (or make a new one).
- **Track save stopped tracking after a while**: on the Checklist tab and in the overlay, Track save could stop
  marking checks partway through a session, or follow the wrong save slot. It now follows every save slot of your
  seed, waits until the game has finished writing a save before reading it, and keeps trying when a save or your
  checklist can't be read for a moment. If something keeps going wrong, it now says so in the error box instead of
  quietly stopping.
- **Checks lost when the window and the overlay saved at once**: ticking checks in the overlay while the Checklist
  tab was open could sometimes undo your progress. Both now save without getting in each other's way.
- **Seeds missing from the Mod Manager**: a seed that wasn't made with the window's Generate Mod button (a test seed,
  or one made before the Mod Manager existed) didn't show in the Mod Manager, so its clashes with your other mods
  couldn't be sorted out. Every switched-on seed in your mods folder now joins the list by itself.

## 0.8.6 - 2026-12-01

New placement version 0.8.6: items go to different places than in 0.8.5 for the same seed, so seeds made with an older version can't be rebuilt with this one. Make a new seed.

### New
- **Mod Manager tab**:(Brought forward from 0.9) install other mods for the game (texture packs, models, voices and the like) straight from
  their .zip. Each mod can be switched on or off, moved up or down the list, or uninstalled, and the randomizer puts
  the mods that are on into your game's mods folder (the output folder) by itself. Your own mods and your seeds in
  that folder are never changed. Choose your game on the General Settings tab first.

- **Mods that change the same file work together**: when two mods change different parts of the same game file, they
  are merged into one file, so both changes show up in the game.

- **Choose which mod wins**: when two mods change the same part of a file, a box asks which one to keep, by name
  ("Randomizer" for your seed), for one file or for all of them at once. Until you choose, those mods aren't put into
  the game.

- **Generate Mod checks your mods first**: while two of your mods still clash, making a seed stops and the same box
  opens, so you can sort it out before you play.

- **Your mod list**: each mod has a checkbox to switch it on or off, arrows to move it up or down (higher mods win) and
  a bin to uninstall it. You can also drag a mod up or down. Right-click a mod to rename it (the new name only shows in
  the window).

- **Reload**: changed a mod's files yourself? Reload reads your mods again and puts the changes into the game.

- **See what clashes**: pick a clash to see exactly which bytes each mod changes, where they overlap, and what the
  game and each mod have there.

- **New seeds join the Mod Manager**: every seed you make shows up in the list. When one of your mods changes the same
  game file as the seed (for example its texts), the two are merged so both work. Tick a seed to play it; delete it
  from the list and the seed is left as it was made.

- **Choose a mod's files**: when a mod's .zip isn't packed the usual way, such as an all-in-one mod with several
  versions in their own folders, a box opens where you name the mod and tick the files it should have, folder by
  folder. It warns you when two ticked files would replace the same game file.

- Only .zip mods can be installed for now

- **HSML code mods**: the Mod Manager also installs HSML (the code mod loader) and mods made for it, such as
  Immersive Camera. Install HSML's own .zip and each mod's .zip, the version for where you play:
  - Windows or Linux zips for Longshot and Triforce: they go into the game's own folder, next to the game.
  - Switch zips for an emulator: they go into the emulator's mods folder, each in its own folder beside HSML. Switch
    HSML on once in the emulator's Add-Ons list.

  They come out again when you switch them off or uninstall them. The window tells you when HSML itself is missing,
  or when two Switch mods would use the same slot. Not tested in-game yet.

- **Checklist tab**: (Brought forward from 0.9) a tracker for the seed you're playing. It lists every check of the seed by area, with a
  count of how many you've done in each, and a filter box: type part of an area's name (such as "Temple") to see
  only those areas. A notes box holds anything else you want to remember, such as hints, barren areas or what the Rainbow Bridge
  needs. Your progress and notes are saved with the seed, come back next time, and stay when you rebuild the seed.
  The seed needs its spoiler log (Create Spoiler Log on).

- **Track save** (Checklist tab): the checklist follows your game's save. It is on for every new seed, in the window and in
  the game; turn it off and it stays off for that seed. Each time the game saves,
  the items you picked up from the ground, the Gold Skulltulas you killed, the chests you opened, the gifts
  characters gave you, the minigame prizes you won and the Business Scrub upgrades you bought are marked done by
  themselves. The tracker shows the items, upgrades, trade items, songs, Spiritual Stones, Medallions, tokens, keys,
  maps and compasses you own, and counts the bottles from the checks that held them. Nothing you marked yourself
  is ever unmarked. Shops, Bombchu Bowling, Horseback Archery, the Big Poe buyer, the frogs' bug game and Biggoron
  still need a double-click. Tested with Longshot (Nightly), Triforce, Fritchii is untested.

- **In-game checklist** (Checklist tab, Install to game): shows the checklist and the item tracker inside the game,
  in two windows you can move, dock to an edge of the game, or dock together by dragging one's title onto the
  other; drag a docked window's tab or bar away to undock it. On Windows you can also drag a window out of the game
  window onto your desktop or another screen (Settings can turn this off). The Checks window shows
  the seed's name, how many of its checks you've done, and the checks by area (double-click one when it's done, as
  in the tab). The Items window shows the items, with the maps, compasses and keys sorted by dungeon, and your
  notes. Home shows or hides these two; Insert shows or hides the Goggles of Truth bar and the Settings window, so
  you can keep the trackers on screen without the bar. In Settings you can change both keys, choose which windows
  show, change the icon size and make the windows more or less see-through. The game and the Checklist tab share
  your progress, so a check you mark in one shows up in the other, and Track save works in the game too. **Only
  works with Longshot or Triforce, on Windows or Linux.** Close the game before you press Install to game. Home and
  Insert no longer reach the game while the overlay is installed (Home used to open Longshot's Debug Tools menu). To
  remove it on Windows, delete winmm.dll and the goggles_overlay folder from the game's folder. Tested with
  Longshot (Nightly) and Triforce on Windows.
  - **Linux:** the game has to run under X11 (on a Wayland desktop, start it with SDL_VIDEODRIVER=x11 and
    SDL_VIDEO_DRIVER=x11); the overlay can't read the keys of a native Wayland window. To remove it, delete
    ~/.local/share/vulkan/implicit_layer.d/goggles_overlay.json. On Linux the windows stay inside the game window.
    Not tested on Linux yet.
  
- **New Launcher Support**: Triforce, and Longshot (Nightly) are now supported.
- **Auto Detect** (replaces the Longshot button next to the output folder): finds where your game or emulator loads
  mods and sends seeds there. It knows Longshot (stable, and each profile of the new Nightly builds), Triforce,
  Fritchii and Lichii. If it finds more than one, a list opens so you can pick the one you play; if it finds none,
  it tells you to choose the folder with Browse. 
 - **Launch Game** starts the one you picked: for a Nightly profile it
  opens that profile through the Longshot launcher, for Triforce its game. Per-seed saves, the seed list, Play This
  Seed and Track save work with all of them too: a Nightly profile's saves are its own, kept next to its mods
  folder. If the Longshot launcher can't start Nightly profiles from a shortcut (it is stuck copying your stable
  saves), Launch Game tells you why and to start the profile from the launcher's window instead of showing the
  launcher's error.

- **Potsanity** (Items tab, off by default): the breakable pots in the world and in the dungeons become checks. A pot
  that holds an item is a little bigger than the others; break it and its item falls to the ground. It stays broken
  for good, so each item is found once: don't throw it off a ledge, into water or into lava. The pots of adult Kakariko and adult Zora's Domain are left out. They appear in the spoiler log and the
  Checklist tab, and Track save marks a pot once it is broken.
- **Shuffle Dampe's Dig Spots** (Items tab, off by default): the ten other spots Dampé digs on his gravedigging tour
  become checks. At the first dig at each spot, Dampé digs up that spot's item, so you can see it rise out of the
  hole, and then hands it to you; later digs there give rupees as before. The Piece of Heart
  spot in front of the Hylian Shield grave stays as it is. A dungeon's own map, compass or keys never end up at these
  spots. They appear in the spoiler log and the Checklist tab, and Track save marks a spot once it was dug.

### Fixed 
- **Crash for starting items**: Fixed OutOfMemory error crash when adding items directly to your starting inventory in the starting inventory tab
- **Saria's Song cutscene** (Skip Cutscenes): Saria's scene in the Sacred Forest Meadow now gets skipped like the
  other story scenes. The screen fades and you get the item right away. Make a new seed.
- **Fire, Ice and Light Arrows before the Bow**: getting a magic arrow first let you shoot it without owning the Bow.
  Magic arrows are now only placed where you need the Bow to reach them, so you'll always find the Bow first. This
  changes where items go: make a new seed (a seed made with an older version can't be rebuilt with this one).
- **Adult Rolling Goron in Goron City**: if you reached Death Mountain Crater or the Fire Temple before stopping
  him (with Bolero of Fire, or from the summit), he kept rolling forever and you could never talk to him or get
  his Goron Tunic. Now a bomb (or arrow) still stops him and his talk works, without setting your Fire Temple
  progress back. Make a new seed.
- **Dungeon maps, compasses and keys at Dampé's gravedigging tour**: a test seed could put a dungeon's own map,
  compass or key in Dampé's tour, where it counted for nothing and seemed to be missing. That's no longer possible.
  With Maps & Compasses set to Anywhere, the tour can still hold a map or compass, which works for its dungeon.

- **Falling in the Chamber of Sages** (Skip Cutscenes): after an adult dungeon's boss, Link fell through the floor
  of the Chamber of Sages and was put back on a platform before he got the reward. The sage's talk is still
  skipped, but the short reward scene now plays again, so Link lands on the platform and gets the reward right away. Make a new seed.
- **Invisible wall to the Deku Tree on adult starts**: with Starting Age Adult and Kokiri Forest set to Closed or
  Closed Deku, child Link found Mido already stepped aside but couldn't walk past him. A seed that starts as adult now
  always has an Open Kokiri Forest (the spoiler log says so). This changes where items go in those seeds: make a new
  seed. 
- **Longshot Nightly saves on Linux**: Auto Detect didn't find Longshot Nightly profiles on Linux, so their saves
  weren't found either. It now looks where the Longshot launcher keeps them on Linux. Not tested on Linux yet.
- **Seeds on newer Longshot Nightly builds**: newer Nightly builds stopped loading a seed they hadn't set up
  themselves and showed a box asking to import it first. Seeds written to a Nightly profile now come ready to load.
- **Two seeds switched on after making a test seed again**: making a switched-off test seed again while the game was
  running switched it back on before stopping with "close the game first", so the game then loaded two seeds. Now
  nothing in the mods folder changes until the seed is actually made.

### Changed
- **Seed bag and quiver come with the Slingshot and Bow**: a new game no longer starts with an empty Deku Seed bag
  and quiver in the pause menu. Finding the Slingshot now also gives you the seed bag and 30 seeds, and finding the
  Bow gives you the quiver and 30 arrows (unless you already found a bigger one). Make a new seed.
- **Clearer error messages**: when something goes wrong (making a seed, reading the game, saving your settings or
  checklist, launching the game), the window now says in plain words what happened and what you can try, with the
  details for a bug report below and a Copy Details button. Every error is also written down in
  `logs/goggles_error_log.txt` next to the randomizer: attach that file when you report a problem.
- **Expert preset**: now also turns on Potsanity and Shuffle Dampe's Dig Spots.
- **Standard preset**: now also turns on Shuffle Dampe's Dig Spots.
- **Hell preset** (new): Expert made as hard as the tested options go. The Rainbow Bridge needs every Gold Skulltula
  token, medallion and Spiritual Stone, maps and compasses are somewhere in their own dungeon, shops and Business Scrubs
  cost up to 1000 rupees, and the hints are useless.
- **Stack Trace enabled**: Enabled stack tracing (usually a debugging feature) for release builds to help with error reporting on crashes. Slightly slows down a release build (but its pretty neglagible, on my system I still made seeds in 2.2 seconds on average)
### Removed
- **checklist.xlsx**: seeds no longer come with the test checklist spreadsheet; the Checklist tab replaces it.
  Rebuilding an older seed removes its old spreadsheet.
- **Create Spoiler Log and Per-Seed Saves switches**: every seed now always comes with its spoiler log and keeps its
  own save slots, so the two switches are gone from the General Settings tab. Old settings files still work.

## 0.8.5 - 2026-11-28

Same placement version as 0.8.3: seeds made with 0.8.3 can be rebuilt with this version.

### Fixed
- **Kokiri Sword Shuffle Fix**: with open Temple of time, after a trip to adult, child Link came back holding the Kokiri Sword even if you hadn't found it.
  He now has no sword until you find it. Make a new seed (or rebuild yours).
- **Progressive Chests Fix**: Progressive items from chests work properly. Tested with freestanding rupees upgrades, chests and shops all came out working as intended.

### Changed
- **Progressive items in chests**: now say "You got a Progressive ...!" before the upgrade, like the ones on shop
  shelves and on the ground. Make a new seed.
- **Added title screen subtext to cache**: Making a seed is slightly faster with the title screen subtitle on: after the first seed, the title screen's pictures are
  reused instead of being made again.
- **Slightly faster seed generation**: Making a new seed, or one with changed settings, is a little faster on computers with many cores.

## 0.8.4 - 2026-11-28

Same placement version as 0.8.3: seeds made with 0.8.3 can be rebuilt with this version.

### New
- **Title screen**: "Goggles of Truth Randomizer" now shows in purple under the game's logo, in a Zelda-style font
  (Hylia Serif), so you can tell at a glance that a seed is loaded. Only on the English title screen. It's on by
  default; switch "Title Screen Subtitle" off on the General Settings tab to keep the normal title screen (each seed
  is then about 67 MB smaller). It doesn't change where items are.

### Changed
- **Warning about other Longshot mods**: when you make a seed, the window now warns you if another mod you have
  switched on replaces some of the seed's game files. A mod that changes the game's texts makes new item names show
  as "MsgNotFound" and can softlock the game when you get one of those items, so switch such mods off while playing
  a seed.

### Fixed
- **Door of Time: Open** kept the door shut until you had met Zelda, and after meeting Zelda the Master Sword could
  sometimes not be pulled. The door is now open from the start, and the sword can be pulled. A save that had this
  problem works again once the seed is rebuilt with this version.
- **Progressive items on shop shelves could be bought again and again.** Each one can now be bought only once.
- **Shop shelf names lost their last letter** ("Progressive Scal"). Names now show in full. Key rings, boss keys,
  maps and compasses on shelves had the same problem.
- **Chest Size Matches Contents:** some chests played the wrong opening, like a small chest playing the long
  big-chest opening. Big chests now always play the long opening and small chests the quick one. Dungeon map and
  compass chests that become small chests lose Navi's comment.
- **Skip Cutscenes:** the first time you pull the Master Sword, child Link no longer stands alone in the Chamber of
  Sages before turning into an adult. The screen fades out at the pedestal and you meet Rauru as an adult.

## 0.8.3 - 2026-11-27

New placement version (0.8.3): progressive items can now be in more places, so seeds made with 0.8.2 or 0.8.1
can't be rebuilt with this version. They still play fine with the version that made them, and your saves are safe.
Make a new seed to get this change.

### New
- **Overworld progressive items (MAJOR CHANGE)**: progressive items are no longer restricted to just NPCs/Chests/Minigames, they can now drop in the overworld and shops too. A Progressive Ocarina found this way shows the Ocarina tutorial the first time. The world model will be limited to the base tier of that item (so progressive strength in world will always look like goron bracelets, ect..)

### Changed
- **Progressive Items is always on**, and its switch is gone from the Items tab, it is now the new behavior of the randomizer: upgrades always come in order now
  that progressive items can be anywhere.
- **App Auto-update rework**: Now you run the "goggles_launcher" instead of the other binary which has a small splash screen that checks for updates from github releases, downloads and installs them, then runs the main generator. (Untested on linux and macos, I only have windows)
- **Closed Door of Time**: the Song of Time, both Ocarinas, the three Spiritual Stones, the Slingshot, the Boomerang
  and the Bomb Bags are always somewhere child Link can get them without any adult equipment, even with an adult
  start. With the Door of Time open this doesn't apply.
- **Random Starting Items** is no longer marked as in testing.

### Fixed 
- Saria bridge cutscene came back with shuffle ocarinas and caused a cutscene loop when entering/exiting the forest. That cutscene trigger has been moved down off the map so shouldnt happen.
- Kokiri sword when shuffled should be in a accessable spot with child link. (a user reported it being placed in DM Crater POH and required hover boots)
- Ocarina picups work (someone reported they had a invisible block over them)
- Buying a progressive item in a shop that turned into the Golden Gauntlets left the screen black until you left the
  shop menu.
- The Quiver, Ocarinas, Deku Seed Bags and Stone of Agony sat too low on shop shelves (the Quiver was almost hidden
  behind its price board). Not tested in-game yet.
- A Weird Egg in a chest now hatches into the Cucco right away, like everywhere else it can be found.
- The Longshot couldn't latch onto the vines of the tree at Lake Hylia (and its Gold Skulltula) unless you had opened
  the Water Temple's Longshot chest. Now it works as soon as you have the Longshot, wherever you found it (thanks to Kareem for sharing the info, from the Clawshot Rando)

## 0.8.2 - 2026-11-27

Same placement version as 0.8.1: seeds made with 0.8.1 come out the same, and can be rebuilt with this version.

### Changed
- **Updating is now automatic, with the launcher** (in testing): start `goggles_launcher` instead of the randomizer,
  and it keeps you on the newest version by itself. A small splash screen, in the theme you picked in the
  randomizer, shows it checking for a new version, downloading it (with a progress bar) and putting it in place,
  then the randomizer opens, with no questions. Your settings, presets, cache, save backups and crash logs are kept.
  - Without an internet connection, or if the download or the update fails, it opens the version you have. If your
    computer turns off in the middle of an update, the next start puts your old version back.
  - If the randomizer's folder needs administrator rights (for example inside Program Files), it asks for them with
    the system's own prompt. Saying no keeps the version you have.
  - Every download has it. The command-line only downloads for ARM Windows and Linux have no window to open: there
    it shows its progress as text and only updates them.
  - Tried on Windows; the administrator prompts on Linux and macOS aren't tested yet.
- **The Updates card is gone from the General Settings tab:** the launcher updates the randomizer now. You can still
  open the randomizer directly, but then it doesn't update itself. Old settings files still work.

### Fixed
- **Installing an update from the window always failed on Windows** ("the files couldn't be replaced"): Windows
  wouldn't let the randomizer move its own running files aside. The launcher's updates don't have this problem. To
  get 0.8.2 from 0.8.1, download it by hand once; from then on, start the launcher.

## 0.8.1 - 2026-11-27

New placement version (0.8.1): random shop and Business Scrub prices changed, so seeds made with 0.8.0 can't be
rebuilt with this version. They still play fine with 0.8.0, and your saves are safe. Make a new seed to get these
changes.

### New
- **More randomness** (a player's request; in testing):
  - **Random** for Kokiri Forest, Door of Time, Zora's Fountain and Death Mountain, and for the Rainbow Bridge
    Requirement. Each seed picks its own when it's made, and the spoiler log says what it got. Rebuilding a seed
    picks the same again.
  - **Three new Rainbow Bridge requirements:** All Gold Skulltula Tokens, All Medallions & Spiritual Stones, and All
    Tokens, Medallions & Stones. The Temple of Time altar shows how far along you are. Random never picks one of the
    two that need all 100 tokens.
  - **Random Medallion Count** and **Random Token Count**: the seed picks how many the bridge needs, from 1 up to
    the number you set.
  - **Random Starting Items**: a new game also starts with 1 to 5 random items, or a random number of them, on top
    of the ones you chose. The spoiler log lists them.
  - **Maps & Compasses Anywhere:** each dungeon's map and compass can be in any check of the seed and still count
    for their own dungeon wherever you find them. Two options: Not in Barren Dungeons (those stay rupees only), or
    Barren Dungeons Too.
  - **Randomize buttons:** each card has one, each settings tab has Randomize This Tab, and Randomize All sits by the
    Seed preset. They pick real values you can see before you generate, from settings marked Stable or In Testing
    only. Logic Rules, your exclusions, item restrictions, chosen starting items and the General Settings tab are
    kept.
- **Chest Size Matches Contents** (Items tab, off by default, in testing): chests show what they hold, as in the
  classic randomizer. Key items are in big chests: anything the logic can need (weapons, tools, songs, Spiritual
  Stones and Medallions, bottles, progressive upgrades) and every Small Key, Key Ring and Boss Key. Everything else
  is in small chests: Gold Skulltula Tokens, hearts, maps, compasses, rupees and refills. Invisible chests keep
  their look. A big chest holding a progressive item is a new chest made for this, so it still gives the next tier,
  and progressive items can be in big chests too while this is on. Not tested in-game yet: tell us if a big chest
  sits inside a wall or another chest.

### Changed
- **Random prices follow the wallets:** Business Scrubs and shop shelves pick a random price from 0 up to what a
  wallet holds, as the classic game's wallets (99, 200 and 500 rupees) or the remake's (200, 500 and 1,000). The
  10 Rupees and Game's Price options are gone: old settings with them now use Child Wallet (classic).
- **The logic follows the remake's wallets:** a price only needs the Adult's Wallet above 200 rupees, and the
  Giant's Wallet above 500 (it used to ask for them above 99 and 200, the classic game's sizes).
- **Death Mountain** is now a drop-down (Closed, Open, Random) instead of an on/off switch. Old settings still work.

### Fixed
- **The Lens of Truth lying in the world was hidden in the ground** (on a freestanding rupee spot, for example): you
  could pick it up but not see it. It now rests on the ground where the rupee was. Not tested in-game yet.

### For testers
- The Test Seeds tab (debug builds) changes settings with two searchable drop-downs, a setting and its value,
  instead of a text line.

## 0.8.0 - 2026-11-26

New placement version (0.8.0). Seeds made with 0.7.x can't be rebuilt with this version. They still play fine
with the version that made them, and your saves are safe. Make a new seed to get the new features.

### New
- **Progressive items.** Upgrades now come in order, whichever copy you find first: the first Progressive Hookshot
  is the Hookshot and the second the Longshot. The same goes for the Ocarinas (Fairy Ocarina, then Ocarina of Time),
  strength (Goron Bracelet, Silver Gauntlets, Golden Gauntlets), the scales (Silver, then Golden), the wallets
  (Adult's, then Giant's), the bomb bags (Bomb Bag, Bigger, Biggest), and the bigger Deku Seed bags and quivers.
  The spoiler log, the hints and the Business Scrubs call them "Progressive ..." because what you get depends on
  what you already have. They are found in small chests and given by characters, minigames and Business Scrubs,
  never lying on the ground, on a Gold Skulltula, on a shop shelf or in a big or invisible chest.
- **Progressive Items can be turned off** (Items tab, on by default). Off, the Hookshot, scales, strength upgrades
  and bomb bags are items of their own and can be in any check, as in 0.7. A stronger one is put where you need the
  weaker one first when the logic allows it, so you may still find a stronger one first. The Ocarinas, wallets,
  Deku Seed bags and quivers stay progressive.
- **Starting Age**: Child, Adult or Random. As an adult, a new game starts straight in the Temple of Time's main
  hall, facing the Master Sword room, with the Master Sword equipped and your start items handed over right away;
  young Link never shows. Rauru's item is already yours, and the Door of Time is open. Put the sword back to become
  a child. Random picks one for the seed, and the spoiler log says which.
- **Barren Dungeons**: 1 to 5 dungeons, or a random number, hold nothing but rupees (plus their own keys when keys
  stay in their dungeons). The Medallion or Stone you'd get for beating a barren dungeon, its boss's Heart
  Container, and Sheik's song in a barren Ice Cavern are put somewhere else in the seed. The altar in the Temple of
  Time tells you which dungeons are barren on its second page.
- **Starting Inventory**: a new tab where you pick items a new game starts with: equipment, items, upgrades, songs
  and hearts. Items with tiers count up (add the Hookshot twice for the Longshot). The logic knows you have them,
  and the seed won't hide a second copy (a Blue Rupee takes its place).
- **Item Restrictions** on the Exclusions tab: keep a chosen item away from a chosen location, and the seed puts
  it somewhere else. Pick a location in the list, pick an item, then click Forbid. A Progressive item covers every
  tier (Progressive Bomb Bag means any bomb bag).
- **Skip NPC Dialogs**: characters skip their long story talks and go straight to their short line, for example
  Saria after the Deku Tree. Talks that give an item or move a quest on still play. A setting of its own while it's
  being tested; it will become part of Skip Cutscenes.
- **The medallions menu opens whenever a boss, sage or character hands you a Spiritual Stone or Medallion**, as it
  does after the Deku Tree, and once when a new game starts with one. With Shuffle Spiritual Stones/Medallions on
  Anywhere, a Stone or Medallion found in a chest, a shop or on the ground doesn't open it. Its message now reads
  "Added to Key Items" (it used to always say Kokiri Emerald; the item window before it names the item). If only
  the start opens it, it names the Stones and Medallions you start with.
- **Updates from inside the window:** when the randomizer opens, it checks for a newer release. If there is one, it
  asks first, then downloads the version for your system, installs it and opens again. Your settings, presets and
  seeds are kept. Turn the check off, or check any time, in the new Updates card on the General Settings tab.
- **Crash reports:** if the randomizer window ever crashes, it saves a report in a `crash_logs` folder next to the
  program and tells you where. Attach it to your bug report.
- **Window themes:** pick how the randomizer window looks at the top of the window, next to Open Folder: its own
  Goggles of Truth theme (frosted glass over the night sky), light or dark, glass, high contrast, or the look of
  Windows, macOS or GNOME. It changes right away and is remembered.
- **Test seeds from a plan file**, first released early in 0.7.8, now with the parts that needed 0.8.0: a test
  start can give items already owned, and a plan can set Starting Inventory and Item Restrictions. Building the
  window yourself in debug mode adds a Test Seeds tab for them (Release builds its not there as their used for bug)

### Changed
- **Buttons are pill shaped**, with a bit more room on their sides.
- **Searchable drop-downs:** the long lists (seed presets, exclusions, Item Restrictions, Starting Inventory and
  themes) let you type to find an entry. When there's no room below, the list opens upward.
- **Stable badges:** Starting Age (Child, Adult and Random), Barren Dungeons, Starting Inventory, Item Restrictions
  and Progressive Items are marked Stable, and so is "Poe shop requires only 1 Big Poe" (it has worked since 0.7.6;
  only its badge was wrong). Skip Cutscenes and Skip NPC Dialogs are still In Testing.
- **Seed presets use the new settings:** Beginner, Standard and Race now need only one Big Poe for the Poe shop,
  and Expert starts at a random age. All four keep progressive items on.
- **The ROM Options tab is now called General Settings.**
- **Skip Area Intro Cutscenes is now part of Skip Cutscenes.** Turning on Skip Cutscenes also skips the area intros.
  Old settings still work: if you had the area intros skipped, Skip Cutscenes is turned on for you.
- **The Skulltula House wallets** can now also be given by characters, minigames and scrubs, not only chests.
- **Boss Keys is back in the main Dungeon Items card** on the Dungeon Items tab, above the Key Ring Dungeons.
- **The Not Supported tab is gone.**

### Fixed
- **Items lying underwater couldn't be picked up:** an invisible block sat above them that Link could stand on
  (a player found it over an Ocarina in the Kokiri Forest pond next to Mido). Items lying anywhere in the world now
  behave like the rupees they replace: nothing solid around them, and they're a little easier to grab. 
- **Refills Need Their Item gave a Blue Rupee even when you had the item** (arrows with the Bow, for example). Those
  refills now only go in small chests, which give the refill once you own its item.
- **A seed could hide your only Bomb Bag behind a rock that needs bombs.** The logic thought young Link could break
  the rocks over the Lost Woods and Hyrule Field scrub grottos with the Megaton Hammer, which only adult Link can
  use. Seeds no longer count on that.
- **Your first Bomb Bag is never behind a bombable rock or wall** (or anything else that needs bombs or the Megaton
  Hammer to get at), even if the logic could reach that spot another way. A new base rule, always on. With
  Progressive Items off, this covers every bomb bag, since a bigger one can be the first you find.
- **Young Link can't use the Silver or Golden Gauntlets.** The logic counted them as the Goron Bracelet for young
  Link (bomb flowers, Dodongo's Cavern, and bag bombs when they need lifting), so a seed could expect him to lift
  something he can't. Places only young Link can reach now need the Goron Bracelet itself.
- **You can put the Master Sword back as soon as you've been an adult**, not only after the Forest Temple, so a
  seed never needs the Forest Temple before you can be a child again. Sheik now waits by the door of the sword room
  instead of behind the pedestal. The Forest Temple and the Prelude of Light play as before.
- **The Hyrule Field scrub's Piece of Heart** now waits until you can reach that area as an adult (to learn his
  password) and as a child with bombs. Not fully tested in-game yet.

## 0.7.8 - 2026-11-25

Bug fixes, and 0.8.0's test seeds released early. Items stay in the same places, so you can rebuild any 0.7.6 or
0.7.7 seed with **Rebuild Seed** to get these fixes and keep your saves.

### New
- **Test seeds from a plan file** (for test seeds, on the command line), brought over early from 0.8.0. One small
  file says which items go where and how a new game starts: in which area and spot (or at exact coordinates), as a
  child or an adult, at what time of day, with quests already at a chosen step, and with cutscenes counted as seen
  or not seen, so you can start right before the thing you want to test. Making the plan again keeps the seed and
  its saves. `test_plans/TEMPLATE.test.toml` explains everything, and a second command lists every area, spot,
  quest, cutscene, location and item name you can use.
- The parts of it that rely on 0.8.0's changes were left out and come with 0.8.0: starting with items already
  owned (a plan that asks for them says so; place the items at nearby checks instead), and the hint for placing
  progressive items.

### Fixed
- **Two Malons and two Talons at Hyrule Castle.** If you got the Goron Ruby before meeting Zelda, Malon and Talon's
  later visit showed up next to their first one. Now Malon stays at her first visit until you've met Zelda, and
  moves on after your next dungeon.
- **Items sinking into or floating above shop shelves.** Every shop shelf a randomized item can go on now has its
  shelf height worked out from the shelves around it, so items rest on the shelf in every shop (the Bombchu Shop
  keeps its old placement). This fixes items sinking behind the price board on the Bazaars' arrow shelves and the
  Zora Shop's arrow spots, and items floating in the Potion Shops' pot spots. The Silver and Golden Scales and the
  Bomb Bags, which sank into any shelf, now rest on it too.
- **The Weird Egg never hatched** when you found it after the point where Malon's egg would hatch (with Shuffle
  Weird Egg on). Every Weird Egg the randomizer gives you is now the hatched Cucco straight away, ready to wake
  Talon. The spoiler log and hints still call it the Weird Egg. 
## 0.7.7 - 2026-11-24

Bug fixes only. Items stay in the same places, so you can rebuild any 0.7.6 seed with **Rebuild Seed** to get these
fixes and keep your saves.

### Fixed
- **Buying an Ocarina from a Business Scrub crashed the game** (Shuffle Ocarinas with Business Scrubs, reported in
  [issue #5](https://github.com/AbyssDragonModding/Goggles-of-Truth/issues/5)). Link now holds up the Ocarina the
  same way as when it comes out of a chest. This also covers Ocarinas given by characters and minigames.
- **An Ocarina from a Business Scrub, a character or a chest couldn't be used**: no tutorial, and no Ocarina button on
  screen. You now get the real Ocarina with its tutorial, as when Saria gives it to you. Tested with chests and scrubs;
  characters not tested in-game yet.

## 0.7.6 - 2026-11-24

New placement version (0.7.6). Seeds made with 0.7.5 or earlier can't be rebuilt with this version. They still
play fine with the version that made them, and your saves are safe.

### Changed
- **Rebuild Seed explains itself** when a seed comes from a different placement version: it tells you why it can't
  rebuild it, and that the seed and its saves are safe and can still be played.
- **Maps & Compasses "Remove" and "Start With" are now stable.**
- **Skip Epona Race is now stable.** Its description now says you get Epona just by having Epona's Song. There's
  no race, and you don't need to visit Malon as a child first.
- **Dampé's gravedigging tour always has its prize in the same spot:** the dig spot in front of the Hylian Shield
  grave. Have Dampé dig there, pay the extra rupees he asks for, and the prize comes out. Before, it was a rare
  random dig, so you could dig every spot and never find it. The other spots give rupees.

### Fixed
- **Maps & Compasses "Remove":** map and compass chests now hold a Blue Rupee, as the setting says. Before, they
  held random items, which is what "Start With" does.
- **Big Poe buyer (1 Big Poe):** selling him one Big Poe now gives you his reward and the reward is now randomized. (1000 points unchanged)
- **Dungeon reward scenes show the real item** (with Skip Cutscenes off). When a sage, Rauru or Zelda hands you
  something, you now see the randomized item instead of the usual medallion or Light Arrows. The Spiritual Stone
  scenes do the same, and the Deku Tree's scene now shows the normal item window instead of the Kokiri Emerald.
- **Key rings, boss keys, medallions and Spiritual Stones spin** on the ground like other items.
- **Key rings and boss keys are held up like a key.** Before, Link held them up in an odd pose.
- **Dampé's gravedigging tour** digs up the item you'll get, instead of always showing a Piece of Heart.
- **Dampé's gravedigging tour gives its own item.** A duplicate "Dampé Race Reward" check was replacing it with
  another item. The race's real prize is the chest at the end of the race, which is still a check.
- **Shop shelves:** items on the Red Potion's shelf no longer sink into it.
- **Making a new seed while the game is running** is now refused, with a message to close the game first. Before,
  the game kept your older seeds switched on, so it loaded several seeds at once.

### For testers
- Test seeds can place items that aren't normally in the item pool (for example a Big Poe in a bottle).
- An item placed on a character's gift in a test seed now shows its own model and name there, as it does in a
  normal seed.

## 0.7.5 - 2026-11-24

Bug fixes only. Items stay in the same places, so you can rebuild any 0.7.3 or 0.7.4 seed with **Rebuild Seed**
(ROM Options > Seeds and saves) to get these fixes and keep your saves.

### Fixed: every seed
- **Items on the ground sit at the right height.** Some items floated in the air or sank into the ground (such as
  the Gauntlets floating, or an item half inside a stump in the Lost Woods). Items are also never lowered so far
  that you can't pick them up.
- **The Gauntlets and the Goron Bracelet show up** when they're lying on the ground. Before, they were invisible.
- **Every new save comes with the basic Deku Seed bag and quiver**, so finding the Slingshot or Bow early gives you
  ammo for it.

### Fixed: Shop Shuffle
- **Items sit on their shelves** instead of sinking into them or floating above them.
- **Big items are shown at half size** so they fit on the shelf.
- **A bought shelf's price sign disappears** along with the item.

### Fixed: Shuffle Ocarinas
- **The ocarinas show up when you find them in a chest.** Before, they were invisible.

### Fixed: Songs Anywhere
- **Songs found in chests show a spinning harp** in Link's hands.
- **Songs on shop shelves show the harp facing you**, at a size that's easy to see (needs Shop Shuffle too).

## 0.7.4 - 2026-11-23

### Added
- **Rebuild Seed** (ROM Options > Seeds and saves): rebuild one of your seeds with this version's fixes. Every item,
  price and hint stays where it was, and your saves keep working.
- **Launch Game** button (top right): starts Longshot or your emulator. You can set which program it opens on the
  ROM Options tab. It won't open a second copy if the game is already running.
- **For testers:** test seeds can put a chosen item at a chosen location.

### Changed
- **Bug-fix versions no longer change your seeds.** The same seed number and settings now put items in the same
  places until a version actually changes where items go (see "Placement version" at the top).
- **Your saves are safer.** Rebuilding a seed keeps its saves, and the randomizer never deletes an older copy of
  your saves: it moves it to the `save_backups` folder instead.
- **Making a seed into a folder that's already there** replaces the old mod files, so nothing from the old build is
  left behind. Your saves in that folder stay.
- **Skip Story Scenes is now called Skip Cutscenes.** It now also skips the Royal Family's Tomb scenes in the
  Kakariko Graveyard, including the Sun's Song lesson. You get the item right away. Not tested in-game yet.

### Fixed
- **Longshot is found on Linux again.** Not tested on a Linux machine yet.
- **Bag Bombs Open Dodongo's Cavern:** a bag bomb now breaks the boulder like a normal bombable rock, with no
  cutscene. Before, it could softlock the game.

## 0.7.3 - 2026-11-22

### Added
- **Lost Woods Skull Kid ocarina game** gives all three rewards after one song.
- **Key rings and boss keys outside their dungeon** (Dungeon Items tab, experimental), based on OotrR:
  - **Small Keys: Any Dungeon / Overworld / Anywhere:** each dungeon's small keys become one key ring, which gives
    all of that dungeon's keys at once.
  - **Key Ring Dungeons:** choose which dungeons get key rings: all, the ones you pick, or random ones.
  - **Boss Keys: Any Dungeon / Anywhere:** each temple's boss key can be found anywhere and opens that temple's
    boss door. Ganon's Castle's boss key stays in its chest.
  - **Removed:** you start with every small key or boss key.
  - A dungeon's key ring and boss key are never placed inside that same dungeon.
  - Not tested in-game yet.
- **Save your own presets:** type a name and click **Save Preset**. **Delete Preset** removes one.
- **Race preset:** a fast, fair seed for racing.
- **THIRD_PARTY.md:** credits and licenses for the code this project uses from other projects.

### Changed
- **Generate Mod always makes a new seed.** If the seed number in the box was already used, it picks a new one.
  (This worked in the Python version but was lost in the move away from Python.)
- **Beginner, Standard and Expert presets** were updated to better match their difficulty.
- **The Not Supported tab** no longer lists hints, keysanity and scrubsanity, since they're all supported now.
- **The file cache is always on.** It makes seeds faster and doesn't change them.
- **Making seeds uses about 75% of your CPU**, so it's faster on computers with more cores and your computer stays
  responsive.
- **New downloads for Windows and Linux on ARM** (command-line only for now).

### Fixed
- **A Gold Skulltula's drop could give you nothing** (for example a bigger bag or wallet).

## 0.7.2 - 2026-11-22

**Seeds are made 3–6× faster:** about 2 seconds instead of 10.

### Changed
- **Making a seed uses several CPU cores at once.** The seeds themselves are exactly the same.

### Added
- **File cache** (ROM Options > Output): saves parts of earlier seeds so later seeds are made faster. It never
  changes a seed, and it can be deleted at any time.

## 0.7.1 - 2026-11-21

### Fixed
- **The randomizer could crash while making a seed** in some cases (for example with the Expert preset's hints).
  Mods made with 0.7.0 were not affected.

## 0.7.0 - 2026-11-21

The randomizer has been rewritten as a compiled program; it no longer needs Python.

### The rewrite
- **One small program, nothing to install.** No more Python or setup scripts: unzip it and run it, on Windows,
  Linux or macOS.
- **Seeds are made 2–3× faster.**
- **A seed number gives a different seed** than it did in the Python version.
- **Settings strings still work** between the Python and new versions.
- **Updating:** download the new version and copy your `user_settings.toml` into its folder.

### Deprecated
- **The Python version** (0.6.1 and earlier) won't get any more updates. It's kept under the `python-legacy` tag.
- **The Python item tracker** won't get any more updates either. A new one will come later.

### Added
- **The Temple of Time altar tells you what the Rainbow Bridge needs**, and how much of it you have (for example
  "Medallions: 2/4").
- **Character gifts and minigames show and name the real item.** Gifts like Darunia's bracelet or Biggoron's sword
  show the randomized item's model, and their text names it ("I'll give you the Hover Boots!").
- **Lost Woods Skull Kid ocarina game** gives all its rewards after one song (every seed).

### Changed
- **Skip Epona Race works a new way:** a new save already owns Epona, and playing Epona's Song as adult calls her.
  No race needed. Confirmed in-game.
- **Open Death Mountain removes Zelda's Letter** from the seed, since it has no use there. Zelda gives a random
  item instead.
- **Skip Child Zelda's three starting checks can hold any item.** Before, they could only hold certain items.
- **Shop Shuffle puts a real item on more shelves.** Before, most chosen shelves looked unchanged because they got
  junk.
- **The Kokiri Shop is now part of Shop Shuffle.**

### Fixed
- **The Kokiri Sword chest** no longer plays the sword scene when Skip Story Scenes is on.
- **A Gold Skulltula that dropped a rupee came back** after you picked the rupee up. It now stays dead.

## 0.6.1 - 2026-11-16

### Added
- **Rainbow Bridge Requirement** (World tab): choose what makes the bridge to Ganon's Castle appear: **Vanilla**,
  a number of **Medallions**, all three **Spiritual Stones**, or a number of **Gold Skulltula Tokens**. Every option
  also needs the Bow and Light Arrows. All four options are confirmed in-game.
- **Number boxes** in the window for the medallion and token counts.
- **Per-Seed Saves** (ROM Options > Output, on by default): each seed keeps its own save slots, in Longshot and in
  emulators. **Play This Seed** switches back to an older seed with its saves. Nothing is deleted without a backup.
- **Status badges:** every option shows a coloured badge: Stable (green), In Testing (yellow) or Experimental (red).

### Fixed
- **Skip Epona Race** works a new way (still experimental).
- **Epona in the logic** now also needs Malon's song check as a child.
- **The seed number now changes** when you change a setting, so you don't overwrite your last seed by accident.
- **Skip Area Intros** also skips the Temple of Time's first visit and adult Link's first look at the ruined Castle
  Town. Not tested in-game yet.
- **Excluded Locations is now stable**, and it now gives a clear error when too many locations are excluded.
- **The Gold Skulltula outside Ganon's Castle** only needs adult Link in the logic now, as in the original game.

### Changed
- **Presets** now turn on Gold Skulltulas Day and Night, Any Age, and Skip Ganon's Trials.
- **Skip Ganon's Trials** and **Gold Skulltulas Day and Night, Any Age** are confirmed in-game and no longer marked
  experimental.
- **Tooltips of stable settings** now just say what the setting does.

## 0.6.0 - 2026-11-15

The randomizer is now called **Goggles of Truth**.

### Added
- **Every seed starts outside the Kokiri Shop.** This removes the long black screen after "New Game".
- **Skip Area Intro Cutscenes skips more intros**, including the Deku Tree, Death Mountain, Goron City, Zora's
  Domain, Lon Lon Ranch, Castle Town and several dungeons. Not tested in-game yet.
- **Gold Skulltulas Day and Night, Any Age:** night-only Gold Skulltulas appear in the day, and most adult-only ones
  appear for child Link too.
- **Skip Ganon's Trials** (experimental): the six trials in Ganon's Castle are already done.
- **Longshot updates are followed:** when Longshot updates, the randomizer switches to the new version's mods
  folder.

### Fixed
- **Skip Area Intro Cutscenes:** skipped areas now count as visited, so their names and map work normally.
  Kaepora also still waits at Lake Hylia.
- **Skip Kaepora Gaebora** now skips the talks it missed (on the way to Lake Hylia and in front of Hyrule Castle).
  Not tested in-game yet.
- **Refills Need Their Item** now covers Deku Nuts and Deku Sticks.

### Changed
- **Renamed to Goggles of Truth.** Seed folders are now named `GogglesOfTruth_<seed>`. Older seeds are still
  switched off properly.
- **New GitHub address:** https://github.com/AbyssDragonModding/Goggles-of-Truth. The old address still forwards.
- **Bombs Usable Without Goron Bracelet** is now called **Bag Bombs without Goron Bracelet**. Old settings still
  work.
- **Skip Story Scenes skips many more scenes**: what happens after each boss, the scenes before the adult temples,
  and Ganon's Castle's trials. Song lessons, boss fights and the ending still play.
- **Skip Story Scenes:** confirmed in-game for the Deku Tree after Gohma and Saria on the bridge.

## 0.5.1 - 2026-11-15

### Added
- **Longshot support:** a **Longshot** button finds your Longshot game and puts seeds in its mods folder. Older
  seeds are switched off automatically (renamed, never deleted).
- **Automatic updates** for people who downloaded with git. It never overwrites your own changes, and it can be
  turned off.

### Fixed
- **Skip Kaepora Gaebora** now also skips his Lost Woods talk after Saria's Song.
- **A starting ocarina couldn't be played** with Skip Child Zelda. Confirmed fixed in-game. Make a new save.

## 0.5.0 - 2026-11-13

### Added
- **Your settings are saved in `user_settings.toml`** next to the program, every time you change something.
  Delete the file to reset everything.
- **Presets: Beginner, Standard and Expert.**
- **Read the game straight from a `.nup` file**, as well as from an extracted romfs folder. Your game files are
  never changed.
- **The item tracker can read a `.nup` too.**
- **Items Shuffled Per Shop** (experimental, from OotrR): every shop sells 1 to 4 random items, each bought once.
  Set the prices with **Shop Prices**.
- **Business Scrubs** (experimental, from OotrR): the four scrubs that sell one item sell random items, and say
  what they're selling.
- **Character Gifts and Minigames** replaces Shuffle NPC & Minigame Rewards. New checks: the Deku Theater's Skull
  Mask and Mask of Truth rewards.
- **Shuffle Quest Rewards:** Zelda's Letter, the Light Arrows and Biggoron's reward.
- **Gossip Stone hints** (new Hints tab). Choose how strong the hints are. Hints are in the spoiler log too.
- **Gossip Stones: Mask of Truth Required / No Mask of Truth.**
- **Skip Opening Movie**, **Skip Saria's Wake-Up Scene** and **Skip the Great Deku Tree's Talk** (from Clawshot).
- **Chests Without Cutscene** (from OotrR): big chests open quickly. Small chests keep their normal opening.
- **Skip Story Scenes** (experimental): many story scenes don't play, and you get their item right away.

### Fixed
- **Skip Epona Race** didn't work (still experimental).
- **Small chests couldn't be opened.**
- **A bought shop shelf could be bought again.**
- **Junk dropped by a Gold Skulltula** could stay on the ground after you picked it up.
- **Door of Time: Open** left the door shut. It now works.
- **Songs looked like green rupees** in chests and other places. They now look like a harp everywhere.
- **Gold Skulltula drops** on vines couldn't be collected. Drops now float where the Skulltula died.
- **Own Dungeon boss keys, maps and compasses only go in chests**, since they didn't count anywhere else.
- **The Gerudo Membership Card is no longer shuffled**, since a shuffled one left the guards hostile.
- **Boss keys, maps and compasses in small chests didn't count.**

### Removed
- **Small Chests Only.** Replaced by Chests Without Cutscene.

### Changed
- **The randomizer window is now built from an XML file.** It looks and works the same.
- **The settings tabs are reorganized** into World, Items and Quality of Life. Old settings strings still work.
- **Tooltips** of confirmed settings now describe what they do in the game.

### Checked
- **Your game files are never changed** by the randomizer.
- Many settings were confirmed in-game and are no longer marked experimental.

## 0.4.5 - 2026-11-12

### Fixed
- **Songs Anywhere:** songs lying on the ground looked like a green rupee. They now show Sheik's harp.

## 0.4.4 - 2026-11-12

### Fixed
- **Skip Child Zelda:** some setting combinations couldn't make a seed.
- **Zora's Fountain: Open:** King Zora moved back in front of the door after Jabu-Jabu's Belly, which could
  softlock the game.
- **Items dropped by Gold Skulltulas on walls** and **shuffled items on the ground** are now collected by walking
  into them, instead of pressing A.
- **Door of Time: Closed:** the logic now expects an ocarina and meeting Zelda before going to adult.

### Changed
- Many settings were confirmed in-game and are no longer marked experimental.
- **Tooltips** now describe what happens in-game.
- **Door of Time: Closed:** when the Spiritual Stones are shuffled, all three are placed where child Link can reach
  them.

### Added
- **One-click setup** for Windows and Linux.
- **A step-by-step setup guide** in the README.

## 0.4.3 - 2026-11-11

### Fixed
- **Shuffle Freestanding Rupees:** an item dropped by a Deku Scrub in the Deku Tree could get stuck behind an
  invisible wall. Those three spots are no longer checks. Make a new seed.
- **Talon's Cuccos:** his prize could be collected again and again.

### Added
- **Biggoron's Sword** is now a check.
- **Big Poe Buyer Needs Only 1 Big Poe** (experimental).
- **Skip Kaepora Gaebora** (experimental).

### Changed
- **Shuffle NPC & Minigame Rewards** is no longer experimental.
- Partly confirmed settings are now labelled **needs further testing**.

## 0.4.2 - 2026-11-11

### Fixed
- **Small Chests Only:** the swapped chests couldn't be opened.

### Changed
- Every setting that isn't confirmed in-game is now marked experimental.

## 0.4.1 - 2026-11-11

### Fixed
- **Skip Child Zelda** with a Closed forest: Mido's invisible wall blocked the Deku Tree even with a sword and
  shield.
- **Small Chests Only:** swapped chests still played the long big-chest opening.

## 0.4.0 - 2026-11-11

### Added
- **Item tracker:** a clickable tracker for items, songs, stones, medallions and counters.
- **Small Chests Only** (experimental): big chests use the small chest's quick opening.
- **The Big Poe buyer's bottle** is now a check.

### Fixed
- **Zora's Fountain: Open:** King Zora still blocked the Fountain.
- **Skulltula House rewards:** all five rewards are now random.

### Known issue
- While holding Zelda's Letter you can't use the Cucco, because the remake keeps the child trade items in one
  slot. This can't be fixed.

## 0.3.2 - 2026-11-11

### Added
- **Skip Child Zelda** (experimental): you start with what Zelda, Malon and Impa would give you, and Hyrule Field
  has its normal day and night.
- **Shuffle Spiritual Stones/Medallions: Anywhere** (experimental).

### Changed
- The logic now follows finished dungeons instead of held stones and medallions, since that's what the remake
  checks.

## 0.3.1 - 2026-11-11

### Fixed
- **Shuffle Ocarinas:** Saria was missing from her greeting at the start of the game.

## 0.3.0 - 2026-11-11

### Added
- **Open Death Mountain:** the gate to Death Mountain starts open, so you don't need Zelda's Letter.
- This changelog, and a list of confirmed settings in the README.

### Removed
- **Load Saves at Dungeon Entrance.** It never worked in testing.

### Changed
- **Tokensanity** and **Bag Bombs Open Dodongo's Cavern** are no longer experimental.

## 0.2.1 - 2026-11-11

### Fixed
- **Bombchus** found without a Bomb Bag gave nothing. With **Refills Need Their Item**, they now give a Blue
  Rupee until you have a Bomb Bag.
- **Open forest:** Mido still blocked the path to the Deku Tree.
- **Shuffle Kokiri Sword:** the original sword chest still played the sword scene, and the sword disappeared after
  saving.

### Changed
- The test checklist has a new **Partial** result.

## 0.2.0 - 2026-11-10

### Added
- **Game version check:** the randomizer only runs on supported game versions (currently 1.1.1).

## 0.1.0 - 2026-11-10

First public release.

- Setup guide for testers.
- Test checklist with every check grouped by region.
- **Open Folder** button.
- Error messages and an error log when something goes wrong.
