//! The install chooser's model (src/ui/InstallTree.zig shows it): an archive's folders and files as a tree, in
//! tree order (a folder before everything inside it), each folder folded or unfolded, each file chosen for the mod or
//! not, and the game file each one becomes (archive.romfsPathOfArchiveName). Kept apart from the window so it is
//! tested without one.

const std = @import("std");
const String = @import("string").String;
const archive = @import("archive.zig");
const VanillaBase = @import("vanilla_cache.zig").VanillaBase;
const Allocator = std.mem.Allocator;

const InstallTree = @This();

gpa: Allocator,
nodes: std.ArrayList(Node) = .empty,

pub fn init(gpa: Allocator) InstallTree {
    return .{ .gpa = gpa };
}

pub fn deinit(self: *InstallTree) void {
    for (self.nodes.items) |*node| {
        node.name.deinit();
        node.archive_name.deinit();
    }
    self.nodes.deinit(self.gpa);
}

/// One folder or file of the archive.
pub const Node = struct {
    /// the last part of its path ("Model", "Link.bfres.zs")
    name: String,
    /// a file: its name inside the archive ("Fierce Deity/romfs/Model/Link.bfres.zs")
    archive_name: String,
    depth: u16,
    is_folder: bool,
    /// a folder: one past the last node inside it (a file: its own index + 1)
    subtree_end: usize,
    unfolded: bool = false,
    /// a file: it goes into the mod
    chosen: bool = false,
    /// a file: the game file it becomes (points into `archive_name`), null when it is no game file
    game_path: ?[]const u8 = null,
};

/// Makes the tree from an archive's file names ("/" between folders). `vanilla` (the game, when open) tells which
/// top folders are the game's, for files without a romfs folder. The tree in tree order. Why sorting the names makes it right: every name below "A/" sorts between the first and
/// the last of them, so a folder's files are together, and the folders still open form a stack.
pub fn buildTree(self: *InstallTree, unsorted_names: []const []const u8, vanilla: ?*VanillaBase) !void {
    const names = try self.gpa.dupe([]const u8, unsorted_names);
    defer self.gpa.free(names);
    std.mem.sort([]const u8, names, {}, nameLessThan);
    var open_folders: std.ArrayList(usize) = .empty;
    defer open_folders.deinit(self.gpa);
    for (names) |name| {
        var parts: std.ArrayList([]const u8) = .empty;
        defer parts.deinit(self.gpa);
        var part_iterator = std.mem.splitScalar(u8, name, '/');
        while (part_iterator.next()) |part| try parts.append(self.gpa, part);
        const folder_parts = parts.items[0 .. parts.items.len - 1];
        // the open folders this file is still inside
        var kept: usize = 0;
        while (kept < open_folders.items.len and kept < folder_parts.len and
            std.mem.eql(u8, self.nodes.items[open_folders.items[kept]].name.slice(), folder_parts[kept])) kept += 1;
        while (open_folders.items.len > kept) self.nodes.items[open_folders.pop().?].subtree_end = self.nodes.items.len;
        var folder_end: usize = 0;
        for (folder_parts[0..kept]) |part| folder_end += part.len + 1;
        for (folder_parts[kept..], kept..) |part, depth| {
            folder_end += part.len + 1;
            try open_folders.append(self.gpa, self.nodes.items.len);
            try self.appendNode(part, name[0..folder_end], depth, true, null);
        }
        const game_path = if (vanilla) |base| archive.romfsPathOfArchiveName(name, base, VanillaBase.hasFolder) else archive.romfsPathOfArchiveName(name, {}, noGameFolder);
        try self.appendNode(parts.items[parts.items.len - 1], name, folder_parts.len, false, game_path);
    }
    while (open_folders.pop()) |folder_index| self.nodes.items[folder_index].subtree_end = self.nodes.items.len;
    // the top folders start unfolded
    for (self.nodes.items) |*node| {
        if (node.is_folder and node.depth == 0) node.unfolded = true;
    }
}

fn nameLessThan(_: void, first: []const u8, second: []const u8) bool {
    return std.mem.order(u8, first, second) == .lt;
}

/// Without the game, only romfs folders tell where a file goes.
fn noGameFolder(_: void, _: []const u8) bool {
    return false;
}

fn appendNode(self: *InstallTree, name: []const u8, archive_name: []const u8, depth: usize, is_folder: bool, game_path_in_name: ?[]const u8) !void {
    var name_text = try String.from(self.gpa, name);
    errdefer name_text.deinit();
    var archive_name_text = try String.from(self.gpa, archive_name);
    errdefer archive_name_text.deinit();
    // the game path points into the node's own copy of the archive name
    const game_path: ?[]const u8 = if (game_path_in_name) |path| archive_name_text.slice()[archive_name.len - path.len ..] else null;
    try self.nodes.append(self.gpa, .{
        .name = name_text,
        .archive_name = archive_name_text,
        .depth = @intCast(depth),
        .is_folder = is_folder,
        .subtree_end = self.nodes.items.len + 1,
        .game_path = game_path,
    });
}

/// Every game file ticked, but only the first of two that would become the same game file.
pub fn chooseDefaults(self: *InstallTree) void {
    var taken: std.StringHashMapUnmanaged(void) = .empty;
    defer taken.deinit(self.gpa);
    for (self.nodes.items) |*node| {
        const game_path = node.game_path orelse continue;
        const slot = taken.getOrPut(self.gpa, game_path) catch continue;
        node.chosen = !slot.found_existing;
    }
}

/// Ticks or unticks a node: a file, or every file inside a folder.
pub fn setChosen(self: *InstallTree, node_index: usize, chosen: bool) void {
    const node = &self.nodes.items[node_index];
    for (self.nodes.items[node_index..node.subtree_end]) |*inside| {
        if (!inside.is_folder) inside.chosen = chosen;
    }
}

/// How many files are inside `node_index` (itself, for a file), and how many of them are chosen.
pub fn countFiles(self: *const InstallTree, node_index: usize) struct { files: usize, chosen: usize } {
    var files: usize = 0;
    var chosen: usize = 0;
    for (self.nodes.items[node_index..self.nodes.items[node_index].subtree_end]) |*inside| {
        if (inside.is_folder) continue;
        files += 1;
        if (inside.chosen) chosen += 1;
    }
    return .{ .files = files, .chosen = chosen };
}

/// What the choice comes to: files chosen, how many become game files, and the first game file two chosen files
/// would both become (null: none).
pub const ChoiceCheck = struct {
    chosen_count: usize,
    game_file_count: usize,
    duplicate_game_path: ?[]const u8,
};

pub fn checkChoice(self: *const InstallTree) ChoiceCheck {
    var check = ChoiceCheck{ .chosen_count = 0, .game_file_count = 0, .duplicate_game_path = null };
    var taken: std.StringHashMapUnmanaged(void) = .empty;
    defer taken.deinit(self.gpa);
    for (self.nodes.items) |*node| {
        if (node.is_folder or !node.chosen) continue;
        check.chosen_count += 1;
        const game_path = node.game_path orelse continue;
        check.game_file_count += 1;
        const slot = taken.getOrPut(self.gpa, game_path) catch continue;
        if (slot.found_existing and check.duplicate_game_path == null) check.duplicate_game_path = game_path;
    }
    return check;
}

/// The chosen files' names inside the archive, for the install (in `allocator`).
pub fn chosenArchiveNames(self: *const InstallTree, allocator: Allocator) Allocator.Error![]const []const u8 {
    var chosen: std.ArrayList([]const u8) = .empty;
    for (self.nodes.items) |*node| {
        if (!node.is_folder and node.chosen) try chosen.append(allocator, try allocator.dupe(u8, node.archive_name.slice()));
    }
    return chosen.items;
}


/// Whether the choice can be installed (something chosen, no two files on the same game file).
pub fn canInstall(self: *const InstallTree) bool {
    const check = self.checkChoice();
    return check.chosen_count > 0 and check.duplicate_game_path == null;
}

test "the archive's files make a tree, and two versions of one game file start with the first one ticked" {
    const gpa = std.testing.allocator;
    var chooser = InstallTree.init(gpa);
    defer chooser.deinit();
    try chooser.buildTree(&.{
        "Fierce Deity/romfs/Model/Sword.bin",
        "Emulator/romfs/System/Size.bin",
        "Fierce Deity/readme.txt",
        "Fierce Deity/romfs/Model/Armor.bin",
        "Reskin B/romfs/Model/Sword.bin",
    }, null);
    chooser.chooseDefaults();
    // Emulator, romfs, System, Size.bin | Fierce Deity, readme.txt, romfs, Model, Armor.bin, Sword.bin | Reskin B ...
    const nodes = chooser.nodes.items;
    try std.testing.expectEqualStrings("Emulator", nodes[0].name.slice());
    try std.testing.expectEqual(@as(usize, 4), nodes[0].subtree_end);
    try std.testing.expectEqualStrings("Fierce Deity", nodes[4].name.slice());
    try std.testing.expectEqual(@as(usize, 10), nodes[4].subtree_end);
    try std.testing.expectEqualStrings("Fierce Deity/readme.txt", nodes[5].archive_name.slice());
    try std.testing.expect(nodes[5].game_path == null and !nodes[5].chosen);
    try std.testing.expectEqualStrings("Model/Sword.bin", nodes[9].game_path.?);
    try std.testing.expect(nodes[9].chosen);
    // Reskin B's Sword.bin would become the same game file: not ticked to start with
    try std.testing.expect(!nodes[nodes.len - 1].chosen);
    try std.testing.expect(chooser.canInstall());

    // ticking the second version too: two files on Model/Sword.bin can't be installed
    chooser.setChosen(10, true);
    try std.testing.expectEqualStrings("Model/Sword.bin", chooser.checkChoice().duplicate_game_path.?);
    try std.testing.expect(!chooser.canInstall());
    // the first version's folder unticked: only Reskin B's sword and the emulator table are left
    chooser.setChosen(4, false);
    try std.testing.expect(chooser.canInstall());
    try std.testing.expectEqual(@as(usize, 0), chooser.countFiles(4).chosen);
    try std.testing.expectEqual(@as(usize, 3), chooser.countFiles(4).files);
    var names_arena = std.heap.ArenaAllocator.init(gpa);
    defer names_arena.deinit();
    const chosen = try chooser.chosenArchiveNames(names_arena.allocator());
    try std.testing.expectEqual(@as(usize, 2), chosen.len);
    try std.testing.expectEqualStrings("Emulator/romfs/System/Size.bin", chosen[0]);
    try std.testing.expectEqualStrings("Reskin B/romfs/Model/Sword.bin", chosen[1]);
}
