//! The Mod Manager (0.9.0): install mod archives, switch them on and off in a priority order, merge the files two
//! mods both change, resolve the conflicts that can't be merged, and deploy the result into the game's mods folder.
//! manager.zig says how it all fits together; the window's tab is src/ui/ModManagerTab.zig.

pub const diff_engine = @import("diff_engine.zig");
pub const manifest = @import("manifest.zig");
pub const diff_index = @import("diff_index.zig");
pub const vanilla_cache = @import("vanilla_cache.zig");
pub const archive = @import("archive.zig");
pub const manager = @import("manager.zig");
pub const InstallTree = @import("install_tree.zig");

pub const ModManager = manager.ModManager;
pub const VanillaBase = vanilla_cache.VanillaBase;
pub const FileConflict = manager.FileConflict;
pub const ModManifest = manifest.ModManifest;
pub const ModState = manifest.ModState;

test {
    _ = diff_engine;
    _ = manifest;
    _ = diff_index;
    _ = vanilla_cache;
    _ = archive;
    _ = manager;
    _ = InstallTree;
}
