// Tests for goggles::engine (src/engine.c3), the map of the engine's modules. Zig's engine.zig had one test block that
// named every module it re-exported, so `zig build test` built and ran their tests. In C3 every module under test/ is
// built anyway; this checks the other half: every module Zig's engine exported is in the C3 build under the name
// src/engine.c3 gives, with the names callers use from it (one per module, resolved at compile time).
module goggles::tests::engine;
import goggles::engine;
import goggles::core::bytes, goggles::core::hash, goggles::core::fs, goggles::core::rng, goggles::core::threads;
import goggles::platform::host, goggles::core::progress, goggles::version, goggles::core::seedinfo;
import goggles::core::testplan, goggles::core::crashlog, goggles::core::error_context, goggles::core::error_messages;
import goggles::core::error_log, goggles::core::seedchecklist;
import goggles::core::mod_manager::manager, goggles::core::mod_manager::manifest, goggles::core::mod_manager::vanilla_cache;
import goggles::core::mod_manager::archive, goggles::core::mod_manager::diff_engine, goggles::core::mod_manager::diff_index;
import goggles::core::mod_manager::install_tree;
import goggles::formats::zstd, goggles::formats::sarc, goggles::formats::byml, goggles::formats::evfl;
import goggles::formats::evfl_view, goggles::formats::restbl, goggles::formats::msbt, goggles::formats::bntx;
import goggles::formats::astc, goggles::formats::png, goggles::formats::ainb, goggles::formats::nup, goggles::formats::toml;
import goggles::game::gamefiles, goggles::game::gamecheck, goggles::game::world, goggles::game::itemicons;
import goggles::game::event_locations;
import goggles::settings::settings, goggles::settings::usersettings, goggles::settings::cosmetics;
import goggles::settings::custompresets, goggles::settings::table, goggles::settings::startinventory;
import goggles::settings::randomize;
import goggles::logic::logic, goggles::logic::progressive;
import goggles::generator::patchset, goggles::generator::fill, goggles::generator::generator, goggles::generator::hints;
import goggles::generator::teststart, goggles::generator::testseed, goggles::generator::filecache;
import goggles::generator::tunic_preview, goggles::generator::compressor;
import goggles::platform::env, goggles::platform::longshot, goggles::platform::modsfolders, goggles::platform::saves;
import goggles::platform::gamesave, goggles::platform::hardcoresaves, goggles::platform::overlayinstall;
import goggles::platform::overlay_settings, goggles::platform::launcher, goggles::platform::updater;

fn void the_core_helpers_are_in_the_build() @test
{
	$assert $defined(bytes::INVALID_DATA);
	$assert $defined(hash::DIGEST_SIZE);
	$assert $defined(fs::list_dir);
	$assert $defined(rng::SplitMix64);
	$assert $defined(threads::CORE_SHARE);
	$assert $defined(host::HostSystem);
	$assert $defined(progress::Progress);
	$assert $defined(seedinfo::INVALID_TEST_PLACEMENT);
	$assert $defined(testplan::FILE_NAME_IN_SEED_FOLDER);
	$assert $defined(crashlog::FOLDER_NAME);
	$assert $defined(error_context::ErrorContext);
	$assert $defined(error_messages::PlainErrorMessage);
	$assert $defined(error_log::FOLDER_NAME);
	$assert $defined(seedchecklist::SPOILER_FILE_NAME);
	$assert $defined(manager::ModManager);
	$assert $defined(manifest::ModManifest);
	$assert $defined(vanilla_cache::VanillaBase);
	$assert $defined(archive::NOT_A_GAME_FILE);
	$assert $defined(diff_engine::OffsetRange);
	$assert $defined(diff_index::NOT_CACHED);
	$assert $defined(install_tree::Node);
	// Zig's engine.version.version is the release; placement_version is logic_version, which seeds depend on
	assert(version::RELEASE_VERSION == "0.9.0");
	assert(version::LOGIC_VERSION == "0.9.0");
}

fn void the_file_formats_are_in_the_build() @test
{
	$assert $defined(zstd::UNKNOWN_DICTIONARY);
	$assert $defined(sarc::MISSING_ENTRY);
	$assert $defined(byml::ValueKind);
	$assert $defined(evfl::read);
	$assert $defined(evfl::write);
	$assert $defined(evfl_view::NO_SUCH_PARAMETER);
	$assert $defined(restbl::MISSING_ENTRY);
	$assert $defined(msbt::MISSING_LABEL);
	$assert $defined(bntx::FORMAT_ASTC_4X4_TYPE);
	$assert $defined(astc::NOT_SOLID_BLOCK);
	$assert $defined(png::NOT_PNG);
	$assert $defined(ainb::STRING_POOL_OFFSET_FIELD);
	$assert $defined(nup::BAD_MAGIC);
	$assert $defined(toml::SYNTAX);
}

fn void the_game_settings_and_logic_are_in_the_build() @test
{
	$assert $defined(gamefiles::NOT_A_GAME);
	$assert $defined(gamecheck::check);
	$assert $defined(world::init);
	$assert $defined(itemicons::MAX_ICON_SIDE);
	$assert $defined(event_locations::DampeDigSpot);
	$assert $defined(settings::defaults);
	$assert $defined(table::SettingKey);
	$assert $defined(startinventory::StartingInventoryGroup);
	$assert $defined(randomize::Roll);
	$assert $defined(usersettings::load);
	$assert $defined(cosmetics::GAME_DEFAULTS);
	$assert $defined(custompresets::FILE_NAME);
	$assert $defined(logic::Derived);
	$assert $defined(progressive::Tier);
}

fn void the_generator_and_the_seed_places_are_in_the_build() @test
{
	$assert $defined(patchset::NOT_AS_EXPECTED);
	$assert $defined(fill::plan_init);
	$assert $defined(generator::generate);
	$assert $defined(hints::GOSSIP_FLOW);
	$assert $defined(teststart::write_catalog);
	$assert $defined(testseed::prepare);
	$assert $defined(filecache::FOLDER_NAME);
	$assert $defined(tunic_preview::TILE_SIZE);
	$assert $defined(compressor::Job);
	$assert $defined(env::ProgramEnvironment);
	$assert $defined(longshot::MOD_PREFIX);
	$assert $defined(modsfolders::Launcher);
	$assert $defined(saves::seed_name);
	$assert $defined(gamesave::PROGRESS_FILE_NAME);
	$assert $defined(hardcoresaves::SEED_MARKER);
	$assert $defined(overlayinstall::BUILT_OVERLAY_FOLDER_NAME);
	$assert $defined(overlay_settings::HOTKEY_NAMES);
	$assert $defined(launcher::LaunchPaths);
	$assert $defined(updater::REPOSITORY);
}
