// goggles::core::mod_manager: the Mod Manager (0.9.0): install mod archives, switch them on and off in a priority
// order, merge the files two mods both change, resolve the conflicts that can't be merged, and deploy the result into
// the game's mods folder. manager.c3 says how it all fits together; the window's tab is the ModManagerTab.
// Translated from src/core/mod_manager/root.zig (Zig reference 0.8.9). Its parts are this module's submodules, and
// `import goggles::core::mod_manager;` imports them all, as Zig's root re-exported them:
//   Zig root.zig                      C3
//   diff_engine, manifest, diff_index, goggles::core::mod_manager::diff_engine, ::manifest, ::diff_index,
//   vanilla_cache, archive, manager    ::vanilla_cache, ::archive, ::manager
//   InstallTree (install_tree.zig)    ::install_tree (its type is install_tree::InstallTree)
//   ModManager, FileConflict          manager::ModManager, manager::FileConflict
//   VanillaBase                       vanilla_cache::VanillaBase
//   ModManifest, ModState             manifest::ModManifest, manifest::ModState
// The shortcuts are not aliased here: C3 submodules see their parent module's names, so an alias such as VanillaBase
// here would make every submodule's own unqualified VanillaBase ambiguous.
module goggles::core::mod_manager;
