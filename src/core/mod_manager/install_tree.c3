// goggles::core::mod_manager::install_tree: the install chooser's model (the window's install tree shows it): an
// archive's folders and files as a tree, in tree order (a folder before everything inside it), each folder folded or
// unfolded, each file chosen for the mod or not, and the game file each one becomes
// (archive::romfs_path_of_archive_name). Kept apart from the window so it is tested without one.
// Translated from the Zig reference's src/core/mod_manager/install_tree.zig (release 0.8.9).
module goggles::core::mod_manager::install_tree;
import goggles::core::fs;
import goggles::core::mod_manager::archive;
import goggles::core::mod_manager::vanilla_cache;
import std::collections::list, std::collections::map;
import std::core::mem::alloc;

<* One folder or file of the archive. Zig: InstallTree.Node. *>
struct Node
{
	<* the last part of its path ("Model", "Link.bfres.zs"); owned by the tree *>
	String name;
	<* its name inside the archive ("Fierce Deity/romfs/Model/Link.bfres.zs"; a folder's ends in "/"); owned by the tree *>
	String archive_name;
	ushort depth;
	bool is_folder;
	<* a folder: one past the last node inside it (a file: its own index + 1) *>
	usz subtree_end;
	bool unfolded;
	<* a file: it goes into the mod *>
	bool chosen;
	<*
	 a file: the game file it becomes (points into `archive_name`). No game file (Zig's null): `game_path.ptr == null`
	 (a game path is never empty, so the two can't be confused); ask `has_game_path()`.
	*>
	String game_path;
}

<* Whether the node becomes a game file (Zig: `game_path != null`). *>
fn bool Node.has_game_path(&self) @inline => self.game_path.ptr != null;

<* The chooser's tree: `nodes` in tree order. Zig: InstallTree. *>
struct InstallTree
{
	Allocator allocator;
	List{Node} nodes;
}

<* A file without a game file: `Node.game_path` and `ChoiceCheck.duplicate_game_path` are this (Zig's null). *>
const String NO_GAME_PATH = {};

<* How many nodes the tree has (Zig: `nodes.items.len`; C3's List counts in signed `sz`). *>
fn usz InstallTree.node_count(&self) @inline => (usz)self.nodes.len();

<* An empty tree whose nodes and texts live in `allocator`. Zig: InstallTree.init. *>
fn void InstallTree.init(&self, Allocator allocator)
{
	self.allocator = allocator;
	self.nodes.init(allocator);
}

<* Frees every node's texts and the node list. Zig: InstallTree.deinit. *>
fn void InstallTree.free(&self)
{
	foreach (&node : self.nodes)
	{
		node.name.free(self.allocator);
		node.archive_name.free(self.allocator);
	}
	self.nodes.free();
}

<*
 Makes the tree from an archive's file names ("/" between folders). `vanilla` (the game, when open; null when not)
 tells which top folders are the game's, for files without a romfs folder. The tree comes out in tree order. Why
 sorting the names makes it right: every name below "A/" sorts between the first and the last of them, so a folder's
 files are together, and the folders still open form a stack. Appends to the nodes already there, as Zig did (the
 window builds each tree once). Zig: buildTree.
*>
fn void InstallTree.build_tree(&self, String[] unsorted_names, VanillaBase* vanilla) => @pool()
{
	String[] names = alloc::new_array(tmem, String, (sz)unsorted_names.len);
	names[..] = unsorted_names[..];
	fs::sort_names(names);
	List{usz} open_folders;
	open_folders.init(tmem);
	foreach (name : names)
	{
		List{String} parts;
		parts.init(tmem);
		split_on_slashes(name, &parts);
		String[] folder_parts = parts.array_view()[:parts.len() - 1];
		// the open folders this file is still inside
		usz kept = 0;
		while (kept < (usz)open_folders.len() && kept < folder_parts.len &&
			mem::equals(self.nodes.array_view()[open_folders.array_view()[kept]].name, folder_parts[kept])) kept++;
		while ((usz)open_folders.len() > kept) self.nodes.array_view()[open_folders.pop()!!].subtree_end = self.node_count();
		usz folder_end = 0;
		foreach (part : folder_parts[:kept]) folder_end += part.len + 1;
		for (usz depth = kept; depth < folder_parts.len; depth++)
		{
			folder_end += folder_parts[depth].len + 1;
			open_folders.push(self.node_count());
			self.append_node(folder_parts[depth], name[:folder_end], depth, true, NO_GAME_PATH);
		}
		String? game_path = vanilla
			? archive::romfs_path_of_archive_name(name, vanilla, &vanilla_has_folder)
			: archive::romfs_path_of_archive_name(name, null, &no_game_folder);
		self.append_node(parts.last()!!, name, folder_parts.len, false, game_path ?? NO_GAME_PATH);
	}
	while (open_folders.len() > 0) self.nodes.array_view()[open_folders.pop()!!].subtree_end = self.node_count();
	// the top folders start unfolded
	foreach (&node : self.nodes)
	{
		if (node.is_folder && node.depth == 0) node.unfolded = true;
	}
}

<* Zig's `std.mem.splitScalar(u8, name, '/')`: every piece, empty ones too ("a//b/" -> "a", "", "b", ""). *>
fn void split_on_slashes(String name, List{String}* parts) @local
{
	usz piece_start = 0;
	for (usz index = 0; index < name.len; index++)
	{
		if (name[index] != '/') continue;
		parts.push(name[piece_start:index - piece_start]);
		piece_start = index + 1;
	}
	parts.push(name[piece_start..]);
}

<* With the game open: its top-level romfs folders. *>
fn bool vanilla_has_folder(void* context, String folder_name) @local
{
	return ((VanillaBase*)context).has_folder(folder_name);
}

<* Without the game, only romfs folders tell where a file goes. Zig: noGameFolder. *>
fn bool no_game_folder(void* context, String folder_name) @local
{
	return false;
}

<*
 Appends one node with its own copies of `name` and `archive_name`. `game_path_in_name` is a suffix of
 `archive_name` (null pointer: none); the node's game path points into its own copy. Zig: appendNode.
*>
fn void InstallTree.append_node(&self, String name, String archive_name, usz depth, bool is_folder,
	String game_path_in_name)
{
	String name_text = name.copy(self.allocator);
	String archive_name_text = archive_name.copy(self.allocator);
	// the game path points into the node's own copy of the archive name
	String game_path;
	if (game_path_in_name.ptr != null) game_path = archive_name_text[archive_name.len - game_path_in_name.len..];
	// Zig's @intCast to u16 (a path of over 65535 folders) would trap in Debug; no archive name is that deep
	self.nodes.push({
		.name = name_text,
		.archive_name = archive_name_text,
		.depth = (ushort)depth,
		.is_folder = is_folder,
		.subtree_end = self.node_count() + 1,
		.game_path = game_path,
	});
}

<* Every game file ticked, but only the first of two that would become the same game file. Zig: chooseDefaults. *>
fn void InstallTree.choose_defaults(&self) => @pool()
{
	HashMap{String, bool} taken;
	taken.init(tmem);
	foreach (&node : self.nodes)
	{
		if (!node.has_game_path()) continue;
		node.chosen = !taken.has_key(node.game_path);
		if (node.chosen) taken.set(node.game_path, true);
	}
}

<* Ticks or unticks a node: a file, or every file inside a folder. Zig: setChosen. *>
fn void InstallTree.set_chosen(&self, usz node_index, bool chosen)
{
	Node[] nodes = self.nodes.array_view();
	foreach (&inside : nodes[node_index..nodes[node_index].subtree_end - 1])
	{
		if (!inside.is_folder) inside.chosen = chosen;
	}
}

<* How many files are inside a node (itself, for a file), and how many of them are chosen. *>
struct FileCount
{
	usz files;
	usz chosen;
}

<* How many files are inside `node_index` (itself, for a file), and how many of them are chosen. Zig: countFiles. *>
fn FileCount InstallTree.count_files(&self, usz node_index)
{
	FileCount count;
	Node[] nodes = self.nodes.array_view();
	foreach (&inside : nodes[node_index..nodes[node_index].subtree_end - 1])
	{
		if (inside.is_folder) continue;
		count.files++;
		if (inside.chosen) count.chosen++;
	}
	return count;
}

<*
 What the choice comes to: files chosen, how many become game files, and the first game file two chosen files would
 both become (Zig's null: `duplicate_game_path.ptr == null`; it points into a node's archive name). Zig: ChoiceCheck.
*>
struct ChoiceCheck
{
	usz chosen_count;
	usz game_file_count;
	String duplicate_game_path;
}

<* Whether two chosen files would become the same game file. *>
fn bool ChoiceCheck.has_duplicate(&self) @inline => self.duplicate_game_path.ptr != null;

<* What the choice comes to (see ChoiceCheck). Zig: checkChoice. *>
fn ChoiceCheck InstallTree.check_choice(&self) => @pool()
{
	ChoiceCheck check;
	HashMap{String, bool} taken;
	taken.init(tmem);
	foreach (&node : self.nodes)
	{
		if (node.is_folder || !node.chosen) continue;
		check.chosen_count++;
		if (!node.has_game_path()) continue;
		check.game_file_count++;
		if (taken.has_key(node.game_path))
		{
			if (!check.has_duplicate()) check.duplicate_game_path = node.game_path;
		}
		else
		{
			taken.set(node.game_path, true);
		}
	}
	return check;
}

<*
 The chosen files' names inside the archive, in tree order, for the install: the array and each name allocated with
 `allocator` (free each name, then the array, or use a scratch allocator). Zig: chosenArchiveNames.
*>
fn String[] InstallTree.chosen_archive_names(&self, Allocator allocator)
{
	usz chosen_count = 0;
	foreach (&node : self.nodes)
	{
		if (!node.is_folder && node.chosen) chosen_count++;
	}
	String[] chosen = alloc::new_array(allocator, String, (sz)chosen_count);
	usz next = 0;
	foreach (&node : self.nodes)
	{
		if (!node.is_folder && node.chosen) chosen[next++] = node.archive_name.copy(allocator);
	}
	return chosen;
}

<* Whether the choice can be installed (something chosen, no two files on the same game file). Zig: canInstall. *>
fn bool InstallTree.can_install(&self)
{
	ChoiceCheck check = self.check_choice();
	return check.chosen_count > 0 && !check.has_duplicate();
}
