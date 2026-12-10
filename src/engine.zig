//! The randomizer engine: game file formats, the world scan, the logic and the generator.
//! It has no window code, so the command-line tool and the tests use it on every target.

// ---- core helpers
pub const bytes = @import("core/bytes.zig");
pub const hash = @import("core/hash.zig");
pub const fs = @import("core/fs.zig");
pub const rng = @import("core/rng.zig");
pub const threads = @import("core/threads.zig");
pub const host = @import("platform/host.zig");
pub const Progress = @import("core/Progress.zig");
pub const version = @import("version.zig");
pub const seedinfo = @import("core/seedinfo.zig");
pub const testplan = @import("core/testplan.zig");
pub const crashlog = @import("core/crashlog.zig");
pub const error_context = @import("core/error_context.zig");
pub const ErrorContext = error_context.ErrorContext;
pub const error_messages = @import("core/error_messages.zig");
pub const error_log = @import("core/error_log.zig");
pub const seedchecklist = @import("core/seedchecklist.zig");
pub const mod_manager = @import("core/mod_manager/root.zig");

// ---- file formats
pub const zstd = @import("formats/zstd.zig");
pub const sarc = @import("formats/sarc.zig");
pub const byml = @import("formats/byml.zig");
pub const evfl = @import("formats/evfl.zig");
pub const evfl_view = @import("formats/evfl_view.zig");
pub const restbl = @import("formats/restbl.zig");
pub const msbt = @import("formats/msbt.zig");
pub const bntx = @import("formats/bntx.zig");
pub const astc = @import("formats/astc.zig");
pub const png = @import("formats/png.zig");
pub const ainb = @import("formats/ainb.zig");
pub const nup = @import("formats/nup.zig");
pub const toml = @import("formats/toml.zig");

// ---- the game
pub const gamefiles = @import("game/gamefiles.zig");
pub const gamecheck = @import("game/gamecheck.zig");
pub const world = @import("game/world.zig");
pub const itemicons = @import("game/itemicons.zig");

// ---- settings and logic
pub const settings = @import("settings/settings.zig");
pub const usersettings = @import("settings/usersettings.zig");
pub const cosmetics = @import("settings/cosmetics.zig");
pub const custompresets = @import("settings/custompresets.zig");
pub const logic = @import("logic/logic.zig");
pub const progressive = @import("logic/progressive.zig");

// ---- the generator
pub const patchset = @import("generator/patchset.zig");
pub const fill = @import("generator/fill.zig");
pub const generator = @import("generator/generator.zig");
pub const hints = @import("generator/hints.zig");
pub const teststart = @import("generator/teststart.zig");
pub const testseed = @import("generator/testseed.zig");
pub const filecache = @import("generator/filecache.zig");
pub const tunic_preview = @import("generator/tunic_preview.zig");
pub const compressor = @import("generator/compressor.zig");

// ---- where the seeds go
pub const Env = @import("platform/Env.zig");
pub const longshot = @import("platform/longshot.zig");
pub const modsfolders = @import("platform/modsfolders.zig");
pub const saves = @import("platform/saves.zig");
pub const gamesave = @import("platform/gamesave.zig");
pub const hardcoresaves = @import("platform/hardcoresaves.zig");
pub const overlayinstall = @import("platform/overlayinstall.zig");
/// the in-game overlay's settings (overlay_settings.toml): read by the overlay, its keys also set in the window
pub const OverlaySettings = @import("platform/OverlaySettings.zig");
pub const launcher = @import("platform/launcher.zig");
pub const updater = @import("platform/updater.zig");

test {
    _ = updater;
    _ = bytes;
    _ = threads;
    _ = seedinfo;
    _ = testplan;
    _ = crashlog;
    _ = error_context;
    _ = error_messages;
    _ = error_log;
    _ = seedchecklist;
    _ = mod_manager;
    _ = gamesave;
    _ = hardcoresaves;
    _ = overlayinstall;
    _ = OverlaySettings;
    _ = testseed;
    _ = host;
    _ = hash;
    _ = fs;
    _ = zstd;
    _ = sarc;
    _ = byml;
    _ = evfl;
    _ = evfl_view;
    _ = restbl;
    _ = msbt;
    _ = bntx;
    _ = astc;
    _ = png;
    _ = itemicons;
    _ = ainb;
    _ = nup;
    _ = toml;
    _ = gamefiles;
    _ = gamecheck;
    _ = world;
    _ = settings;
    _ = settings.startinventory;
    _ = settings.randomize;
    _ = @import("ui/pagecheck.zig");
    _ = @import("game/event_locations.zig");
    _ = usersettings;
    _ = custompresets;
    _ = logic;
    _ = progressive;
    _ = @import("generator/progressive_flows.zig");
    _ = @import("generator/progressive_pickups.zig");
    _ = @import("generator/basebags.zig");
    _ = @import("generator/great_fairy_rewards.zig");
    _ = @import("generator/pedestal.zig");
    _ = @import("generator/ocarina_handover.zig");
    _ = @import("generator/npcrewards.zig");
    _ = @import("generator/fill.zig");
    _ = @import("generator/teststart.zig");
    _ = @import("generator/npcdialogs.zig");
    _ = @import("generator/patches.zig");
    _ = @import("generator/storyskip.zig");
    _ = @import("generator/textpatches.zig");
    _ = @import("generator/titlelogo.zig");
    _ = @import("generator/navi_colors.zig");
    _ = @import("generator/tunic_colors.zig");
    _ = @import("generator/tunic_preview.zig");
    _ = @import("generator/hud_colors.zig");
    _ = @import("settings/cosmetics.zig");
    _ = @import("generator/enemies.zig");
    _ = @import("generator/bunny_hood_speed.zig");
    _ = @import("generator/gamedata.zig");
    _ = generator;
    _ = filecache;
    _ = compressor;
    _ = longshot;
    _ = modsfolders;
    _ = saves;
    _ = launcher;
}
