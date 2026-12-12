# goggles::core::mod_manager::install_tree (row 20, src/core/mod_manager/install_tree.zig): notes for manager, the window

File: `src/core/mod_manager/install_tree.c3`. `import goggles::core::mod_manager::install_tree;`
The install chooser's model: an archive's folders and files as a tree in tree order (a folder before everything
inside it), each folder folded or unfolded, each file chosen or not, and the game file each one becomes
(`archive::romfs_path_of_archive_name`). Tests: `test/core/mod_manager/install_tree_test.c3` (the Zig test, plus two
trees pinned to the frozen Zig's output; the last needs the extracted romfs and is skipped without it).

## Zig -> C3

| Zig | C3 |
| :-- | :-- |
| `InstallTree.init(gpa)` | `InstallTree tree; tree.init(allocator);` |
| `tree.deinit()` | `tree.free()` (every node's texts and the list) |
| `tree.nodes.items` | `tree.nodes` (`List{Node}`; `tree.nodes.array_view()` for a `Node[]`, `tree.node_count()` for a `usz` count) |
| `Node{name, archive_name: String, depth: u16, is_folder, subtree_end: usize, unfolded, chosen, game_path: ?[]const u8}` | `Node{String name; String archive_name; ushort depth; bool is_folder; usz subtree_end; bool unfolded; bool chosen; String game_path}` |
| `node.game_path == null` | `!node.has_game_path()` (`game_path.ptr == null`, the constant `install_tree::NO_GAME_PATH`) |
| `buildTree(names, vanilla: ?*VanillaBase) !void` | `build_tree(String[] names, VanillaBase* vanilla)` (null: the game isn't open; returns nothing, allocation failure panics) |
| `chooseDefaults()` | `choose_defaults()` |
| `setChosen(index, chosen)` | `set_chosen(usz index, bool chosen)` |
| `countFiles(index) struct{files, chosen}` | `count_files(usz index) -> FileCount{usz files; usz chosen}` |
| `ChoiceCheck{chosen_count, game_file_count, duplicate_game_path: ?[]const u8}` | `ChoiceCheck{usz chosen_count; usz game_file_count; String duplicate_game_path}`, `check.has_duplicate()` |
| `checkChoice()` | `check_choice()` |
| `chosenArchiveNames(allocator) ![]const []const u8` | `chosen_archive_names(Allocator) -> String[]` (array and names in that allocator; `tmem` in a `@pool` is easiest) |
| `canInstall()` | `can_install()` |

`name` and `archive_name` belong to the tree (its allocator); `game_path` and `duplicate_game_path` point into a
node's `archive_name`, valid until `free()`.

## Behavior worth knowing (same as Zig)

- Names are sorted by bytes first (`fs::sort_names`), so the tree doesn't depend on the archive's order.
- Names are split on every "/", empty pieces kept: a folder entry "b/" becomes a file named "" inside folder "b",
  "" is a file named "" at the top, "a//c" has a folder named "". A folder's `archive_name` ends in "/".
- `game_path` follows `romfs_path_of_archive_name`: below the first folder named romfs (any case), else from the first
  folder the open game has at its romfs top (none without the game), else none.
- Top-level folders start unfolded; nothing is chosen until `choose_defaults()`, which ticks every game file but the
  later of two with the same game path (the byte-sorted first wins).
- `build_tree` appends to whatever nodes are already there, as Zig did.

## Differences from Zig

- None in the tree, the choices, the counts or the checks.
- Zig's `@intCast` of the depth to u16 would trap in a Debug build past 65535 folders; C3 truncates. No real archive
  name gets near that.
- Zig's `catch continue` on an out-of-memory hash map insert (skipping a node) isn't there: allocation fails by panic,
  as everywhere in the C3 port.

## Parity checked

A throwaway program built from the frozen `install_tree.zig` and a C3 one ran 811 name sets (the Zig test's, edge cases
with empty pieces, "/", "//", folder entries and duplicates, 800 random sets over a pool of folder names including
romfs in three cases and the game's own top folders, two of 4000 names, and every 150th file of the extracted romfs
under four mod layouts, each with and without the game open). Each printed the tree, the check before and after
`choose_defaults`, 40 random `set_chosen` steps with `count_files`, `check_choice` and `can_install` after each, every
node's counts and the chosen archive names: 251,162 lines, byte-identical.
