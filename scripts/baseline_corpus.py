"""The baseline seed corpus: which seeds, with which settings, and how one seed is made and fingerprinted.

Shared by baseline_generate.py (the Zig reference makes the corpus) and baseline_diff.py (the C3 build makes the
same seeds with the same arguments, and the two are compared). docs/BASELINE.md lists the same seeds.

Every seed is `goggles_cli generate --game <game> --out <folder> --seed <seed> --name seed_<id>
[--settings <string> | --preset <name>] --dump-placement <seed folder>/placement.json`. Without --settings the CLI uses
the default settings (it reads user_settings.toml only with --from-user-settings, which the corpus never passes), and
cosmetics are always the game's own colors, so the corpus doesn't depend on anyone's saved settings.
"""

from __future__ import annotations

import base64
import hashlib
import json
import re
import shutil
import subprocess
import zlib
from dataclasses import dataclass, field
from pathlib import Path

# ------------------------------------------------------------------------------------------------------- locations

REPO_ROOT = Path(__file__).resolve().parent.parent
BASELINE_ROOT = REPO_ROOT.parent / "seed-baseline"
ZIG_REFERENCE_ROOT = REPO_ROOT.parent.parent / "Zig" / "Goggles-of-Truth-zig-reference"
ZIG_CLI = ZIG_REFERENCE_ROOT / "zig-out" / "windows" / "goggles_cli.exe"
# The C3 command-line tool, once src/cli.zig is translated (the release build, as published).
C3_CLI = REPO_ROOT / "build" / "release" / "goggles_cli.exe"
# Where the player's window keeps the game path ([paths] game = "..."), next to the program
# (Zig src/settings/usersettings.zig: user_settings.toml in the program's folder).
LIVE_USER_SETTINGS = REPO_ROOT.parent.parent / "Zig" / "Goggles-of-Truth" / "zig-out" / "windows" / "user_settings.toml"

# Folders deleted after hashing (the patched game files: tens of MB per seed). Everything else a seed writes is kept:
# settings.txt, spoiler.txt, spoiler.json, cosmetics.toml, placement.json (the --dump-placement output) and, with
# some settings, exefs/ (a small game code patch) or the hardcore marker.
BULKY_SEED_FOLDERS = ("romfs",)


def kept_files_of(file_hashes: dict[str, str]) -> list[str]:
    """The files of a seed that stay on disk after its bulky folders are deleted."""
    return [path for path in file_hashes if not any(path.startswith(bulky + "/") for bulky in BULKY_SEED_FOLDERS)]

# ------------------------------------------------------------------------------------------------ settings string


def encode_settings_string(changed_settings: dict) -> str:
    """A settings string as the window writes it: the changed settings as sorted compact JSON (ASCII, like Python's
    json.dumps), zlib-compressed, URL-safe base64 without padding (Zig src/settings/settings.zig toString).

    The compressed bytes may differ from Zig's own compressor; the CLI reads any valid zlib stream, and the seed's
    random stream uses the CLI's own re-encoding (printed as "Settings string:" and recorded in the manifest)."""
    compact_json = json.dumps(changed_settings, sort_keys=True, separators=(",", ":"), ensure_ascii=True)
    compressed = zlib.compress(compact_json.encode("ascii"), 9)
    return base64.urlsafe_b64encode(compressed).decode("ascii").rstrip("=")


# ------------------------------------------------------------------------------------------------------ the seeds


@dataclass
class BaselineSeed:
    """One corpus seed. `seed_id` names the folder (seed_<id>); `seed` is what goes to --seed."""

    seed_id: int
    group: str
    description: str
    seed: str = ""
    preset: str | None = None
    changed_settings: dict = field(default_factory=dict)

    def __post_init__(self) -> None:
        if not self.seed:
            self.seed = str(self.seed_id)

    @property
    def folder_name(self) -> str:
        return f"seed_{self.seed_id}"

    @property
    def settings_string(self) -> str | None:
        return encode_settings_string(self.changed_settings) if self.changed_settings else None

    def argument_template(self) -> list[str]:
        """The generate arguments after the program name, with {game} and {out} standing for the game path and the
        output folder (recorded in the manifest: the Zig and C3 runs differ only in {out})."""
        arguments = ["generate", "--game", "{game}", "--out", "{out}", "--seed", self.seed, "--name", self.folder_name]
        if self.settings_string is not None:
            arguments += ["--settings", self.settings_string]
        if self.preset is not None:
            arguments += ["--preset", self.preset]
        arguments += ["--dump-placement", "{out}/" + self.folder_name + "/placement.json"]
        return arguments


def fill_argument_template(argument_template: list[str], game_path: str, out_folder: Path) -> list[str]:
    out_text = out_folder.as_posix()
    return [argument.replace("{game}", game_path).replace("{out}", out_text) for argument in argument_template]


def _default_seeds() -> list[BaselineSeed]:
    seeds = [BaselineSeed(seed_id, "default", "default settings") for seed_id in range(1001, 1009)]
    # the window's own seed names: 10 characters from the seed alphabet (Zig generator.zig randomSeed)
    seeds.append(BaselineSeed(1009, "default", "default settings, window-style seed name", seed="K7QMZ2XRWD"))
    seeds.append(BaselineSeed(1010, "default", "default settings, window-style seed name", seed="HP4N8TJV3A"))
    return seeds


BUILT_IN_PRESETS = ("Beginner", "Standard", "Expert", "Hell", "Race")


def _preset_seeds() -> list[BaselineSeed]:
    seeds = []
    seed_id = 1011
    for preset_name in BUILT_IN_PRESETS:
        for _ in range(5):
            seeds.append(BaselineSeed(seed_id, "preset", f"{preset_name} preset", preset=preset_name))
            seed_id += 1
    return seeds


# Edge cases: each changes a few settings from the defaults (setting names and values from Zig src/settings/table.zig).
_EDGE_CASES: list[tuple[str, dict]] = [
    ("adult start", {"starting_age": "adult"}),
    ("random starting age", {"starting_age": "random"}),
    ("small keys: own dungeon", {"small_keys": "own"}),
    ("small keys: any dungeon", {"small_keys": "any_dungeon"}),
    ("small keys: overworld", {"small_keys": "overworld"}),
    ("small keys: anywhere (keysanity)", {"small_keys": "anywhere"}),
    ("keysanity with chosen key rings", {"small_keys": "anywhere", "key_rings": "choose", "key_ring_forest": False,
                                         "key_ring_water": False, "key_ring_gtg": False}),
    ("keysanity with random key rings", {"small_keys": "own", "key_rings": "random"}),
    ("small keys removed", {"small_keys": "remove"}),
    ("boss keys anywhere", {"boss_keys": "anywhere"}),
    ("own-dungeon small and boss keys, maps and compasses", {"small_keys": "own", "boss_keys": "own",
                                                             "maps_compasses": "own"}),
    ("maps and compasses anywhere", {"maps_compasses": "anywhere"}),
    ("Potsanity", {"shuffle_pots": True}),
    ("Potsanity with dig spots and fountain fairies", {"shuffle_pots": True, "shuffle_dampe_dig_spots": True,
                                                       "shuffle_fountain_fairies": True}),
    ("Tokensanity: all", {"tokensanity": "all"}),
    ("Tokensanity: dungeons", {"tokensanity": "dungeons"}),
    ("Tokensanity: overworld", {"tokensanity": "overworld"}),
    ("Shopsanity 4, giant's wallet prices", {"shopsanity": "4", "shop_prices": "random_giant"}),
    ("Shopsanity random", {"shopsanity": "random"}),
    ("Scrub shuffle with remake adult prices", {"shuffle_scrubs": True, "scrub_prices": "remake_adult"}),
    ("songs anywhere", {"shuffle_songs": "anywhere"}),
    ("stones and medallions anywhere", {"shuffle_rewards": "anywhere"}),
    ("ocarinas, Weird Egg and freestanding rupees shuffled", {"shuffle_ocarinas": True, "shuffle_weird_egg": True,
                                                              "shuffle_rupees": True}),
    ("character gifts, quests, fairies and house off", {"shuffle_npc": False, "shuffle_quest": False,
                                                        "shuffle_fairies": False, "shuffle_house": False,
                                                        "shuffle_kokiri_sword": False}),
    ("rainbow bridge: 30 tokens", {"rainbow_bridge": "tokens", "bridge_tokens": 30}),
    ("rainbow bridge: random medallion count", {"rainbow_bridge": "medallions", "bridge_medallions_random": True}),
    ("rainbow bridge: everything", {"rainbow_bridge": "everything"}),
    ("every area open", {"open_forest": "open", "open_door": "open", "open_zora": "open", "open_dmt": "open"}),
    ("random open areas", {"open_forest": "random", "open_door": "random", "open_zora": "random",
                           "open_dmt": "random", "rainbow_bridge": "random"}),
    ("minimal item pool", {"item_pool": "minimal"}),
    ("scarce item pool, refills without their item", {"item_pool": "scarce", "refill_needs_item": False,
                                                      "chest_size_matches": True}),
    ("3 barren dungeons", {"barren_dungeons": "3"}),
    ("3 random start items", {"random_start_items": "3"}),
    ("starting inventory", {"starting_inventory": ["Hookshot", "Hookshot", "HoverBoot", "Melody_ZeldaLullaby"]}),
    ("balanced hints, no mask for gossip stones, excluded locations",
     {"hint_distribution": "balanced", "gossip_stones": "no_mask",
      "excluded_locations": ["LH Child Fishing", "Market Bombchu Bowling Bomb Bag"]}),
    ("useless hints, item restrictions", {"hint_distribution": "useless",
                                          "item_restrictions": ["LW Ocarina Memory Game | Hover Boots"]}),
    ("random enemies and enemy sizes", {"randomize_enemies": True, "randomize_enemy_size": True}),
    ("hardcore", {"hardcore_one_heart_start": True, "hardcore_scarce_heart_drops": True,
                  "hardcore_lose_container_per_hit": True, "hardcore_shield_blocks_half_damage": True,
                  "hardcore_delete_save_on_death": True}),
    ("Bunny Hood speed 2.0, skips and quality of life", {"bunny_hood_speed_boost": "2.0", "skip_story_scenes": True,
                                                         "skip_npc_dialogs": True, "skip_child_zelda": True,
                                                         "skip_epona_race": True, "skip_mask_quest": True,
                                                         "gs_any_time": True, "skip_ganon_trials": True,
                                                         "big_poe_one": True}),
    ("no logic, required locations only, everything shuffled",
     {"logic_rules": "none", "reachable_locations": "beatable", "shuffle_pots": True, "tokensanity": "all",
      "shopsanity": "4", "small_keys": "anywhere", "boss_keys": "anywhere", "shuffle_songs": "anywhere",
      "shuffle_rewards": "anywhere", "shuffle_scrubs": True, "shuffle_rupees": True}),
]


def _edge_case_seeds() -> list[BaselineSeed]:
    return [BaselineSeed(1036 + index, "edge case", description, changed_settings=changed)
            for index, (description, changed) in enumerate(_EDGE_CASES)]


BASELINE_SEEDS: list[BaselineSeed] = _default_seeds() + _preset_seeds() + _edge_case_seeds()
assert len(BASELINE_SEEDS) == 75, len(BASELINE_SEEDS)
assert len({s.seed_id for s in BASELINE_SEEDS}) == 75

# --------------------------------------------------------------------------------------------------- the game path


def game_path_from_user_settings(user_settings: Path = LIVE_USER_SETTINGS) -> str:
    """[paths] game = "..." from a user_settings.toml (TOML basic or literal string)."""
    in_paths_table = False
    for line in user_settings.read_text(encoding="utf-8").splitlines():
        stripped = line.strip()
        if stripped.startswith("["):
            in_paths_table = stripped == "[paths]"
            continue
        if not in_paths_table:
            continue
        match = re.match(r'^game\s*=\s*(?:"((?:[^"\\]|\\.)*)"|\'([^\']*)\')\s*(?:#.*)?$', stripped)
        if match:
            if match.group(1) is not None:
                return json.loads('"' + match.group(1) + '"')
            return match.group(2)
    raise SystemExit(f"no [paths] game in {user_settings}: pass --game")


# ------------------------------------------------------------------------------------------- making one seed


def sha256_of_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for block in iter(lambda: stream.read(1 << 20), b""):
            digest.update(block)
    return digest.hexdigest()


def hash_seed_folder(seed_folder: Path) -> dict[str, str]:
    """Every file in the seed folder (romfs included) -> its SHA-256, keyed by its path with '/' separators."""
    file_hashes = {}
    for path in sorted(seed_folder.rglob("*")):
        if path.is_file():
            file_hashes[path.relative_to(seed_folder).as_posix()] = sha256_of_file(path)
    return file_hashes


def output_digest(file_hashes: dict[str, str]) -> str:
    """One SHA-256 over the sorted "path  hash" lines: the whole seed's output in one value."""
    lines = "".join(f"{path}  {file_hash}\n" for path, file_hash in sorted(file_hashes.items()))
    return hashlib.sha256(lines.encode("utf-8")).hexdigest()


@dataclass
class SeedRunResult:
    ok: bool
    settings_string_reported: str | None
    file_hashes: dict[str, str]
    log_tail: str


def run_seed(cli: Path, folder_name: str, argument_template: list[str], game_path: str, out_folder: Path,
             keep_bulky_files: bool) -> SeedRunResult:
    """Makes one seed into out_folder/<folder_name>, hashes every file, then deletes the bulky ones (unless kept)."""
    seed_folder = out_folder / folder_name
    if seed_folder.exists():
        shutil.rmtree(seed_folder)
    out_folder.mkdir(parents=True, exist_ok=True)
    arguments = fill_argument_template(argument_template, game_path, out_folder)
    completed = subprocess.run([str(cli)] + arguments, capture_output=True,
                               text=True, encoding="utf-8", errors="replace", cwd=cli.parent)
    combined_output = completed.stdout + completed.stderr
    log_tail = "\n".join(combined_output.strip().splitlines()[-6:])
    reported = re.search(r"^Settings string: (\S+)", combined_output, re.MULTILINE)
    if completed.returncode != 0 or not seed_folder.is_dir():
        return SeedRunResult(False, None, {}, log_tail)
    file_hashes = hash_seed_folder(seed_folder)
    if not keep_bulky_files:
        for bulky in BULKY_SEED_FOLDERS:
            if (seed_folder / bulky).exists():
                shutil.rmtree(seed_folder / bulky)
    return SeedRunResult(True, reported.group(1) if reported else None, file_hashes, log_tail)


def manifest_path(side_folder: Path) -> Path:
    return side_folder / "manifest.json"


def write_manifest(side_folder: Path, manifest: dict) -> None:
    manifest_path(side_folder).write_text(json.dumps(manifest, indent=2, sort_keys=True) + "\n", encoding="utf-8")


def read_manifest(side_folder: Path) -> dict:
    return json.loads(manifest_path(side_folder).read_text(encoding="utf-8"))
