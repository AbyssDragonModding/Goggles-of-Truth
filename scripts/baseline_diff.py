"""Checks the C3 build against the baseline seed corpus.

    python scripts/baseline_diff.py [--cli <goggles_cli.exe>] [--game <.nup or romfs>] [--only 1001,1036]
                                    [--skip-generate]

Runs the C3 goggles_cli with each seed's recorded arguments (seed-baseline/zig/manifest.json) into
seed-baseline/c3/seed_<id>/, then compares the two sides: the kept files (spoiler log, placement dump, settings.txt...)
byte for byte, and every output file's SHA-256 (romfs included) against the manifest. Prints one line per seed and
exits with 1 on any difference. A seed the Zig reference couldn't make must fail on the C3 side too.

--skip-generate compares an existing seed-baseline/c3/ (from an earlier run) without running the C3 build again.
"""

from __future__ import annotations

import argparse
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import baseline_corpus as corpus  # noqa: E402

ZIG_SIDE_FOLDER = corpus.BASELINE_ROOT / "zig"
C3_SIDE_FOLDER = corpus.BASELINE_ROOT / "c3"


def first_differing_line(zig_file: Path, c3_file: Path) -> str:
    """Where two text files first differ, for the report ("line 12")."""
    zig_lines = zig_file.read_bytes().splitlines()
    c3_lines = c3_file.read_bytes().splitlines()
    for number, (zig_line, c3_line) in enumerate(zip(zig_lines, c3_lines), start=1):
        if zig_line != c3_line:
            return f"line {number}"
    return f"length ({len(zig_lines)} vs {len(c3_lines)} lines)"


def compare_seed(zig_entry: dict, c3_hashes: dict[str, str], c3_ok: bool) -> list[str]:
    """The differences between one seed's Zig and C3 outputs (empty: identical)."""
    if not zig_entry["ok"]:
        return [] if not c3_ok else ["the Zig reference failed this seed, the C3 build made it"]
    if not c3_ok:
        return ["the C3 build failed this seed"]
    differences = []
    zig_seed_folder = ZIG_SIDE_FOLDER / zig_entry["folder"]
    c3_seed_folder = C3_SIDE_FOLDER / zig_entry["folder"]
    for kept_file in zig_entry["kept_files"]:
        zig_file = zig_seed_folder / kept_file
        c3_file = c3_seed_folder / kept_file
        if not c3_file.is_file():
            differences.append(f"{kept_file} missing")
        elif zig_file.read_bytes() != c3_file.read_bytes():
            differences.append(f"{kept_file} differs at {first_differing_line(zig_file, c3_file)}")
    zig_hashes = zig_entry["file_hashes"]
    missing = sorted(set(zig_hashes) - set(c3_hashes))
    extra = sorted(set(c3_hashes) - set(zig_hashes))
    changed = sorted(path for path in set(zig_hashes) & set(c3_hashes) if zig_hashes[path] != c3_hashes[path])
    changed = [path for path in changed if path not in zig_entry["kept_files"]]  # already reported above
    if missing:
        differences.append(f"{len(missing)} file(s) missing, e.g. {missing[0]}")
    if extra:
        differences.append(f"{len(extra)} extra file(s), e.g. {extra[0]}")
    if changed:
        differences.append(f"{len(changed)} file(s) with other contents, e.g. {changed[0]}")
    return differences


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--cli", type=Path, default=corpus.C3_CLI, help="the C3 goggles_cli.exe")
    parser.add_argument("--game", help="the game; default: the path recorded in the manifest")
    parser.add_argument("--only", help="comma-separated seed ids to check")
    parser.add_argument("--skip-generate", action="store_true", help="compare the existing seed-baseline/c3/")
    options = parser.parse_args()

    if not corpus.manifest_path(ZIG_SIDE_FOLDER).is_file():
        print(f"error: no {corpus.manifest_path(ZIG_SIDE_FOLDER)}: run scripts/baseline_generate.py first")
        return 2
    manifest = corpus.read_manifest(ZIG_SIDE_FOLDER)
    if not options.skip_generate and not options.cli.is_file():
        print(f"error: {options.cli} not found: build the C3 command-line tool (c3c build release)")
        return 2
    game_path = options.game or manifest["game_path"]
    chosen_ids = {int(text) for text in options.only.split(",")} if options.only else None

    differing_seed_ids = []
    checked_count = 0
    for zig_entry in manifest["seeds"]:
        if chosen_ids is not None and zig_entry["seed_id"] not in chosen_ids:
            continue
        checked_count += 1
        if options.skip_generate:
            c3_seed_folder = C3_SIDE_FOLDER / zig_entry["folder"]
            c3_ok = c3_seed_folder.is_dir()
            # the romfs was deleted after the earlier run: only the kept files can be compared again
            c3_hashes = corpus.hash_seed_folder(c3_seed_folder) if c3_ok else {}
            for path, file_hash in zig_entry["file_hashes"].items():
                if path not in zig_entry["kept_files"]:
                    c3_hashes.setdefault(path, file_hash)
        else:
            result = corpus.run_seed(options.cli, zig_entry["folder"], zig_entry["arguments"], game_path,
                                     C3_SIDE_FOLDER, keep_bulky_files=False)
            c3_ok, c3_hashes = result.ok, result.file_hashes
        differences = compare_seed(zig_entry, c3_hashes, c3_ok)
        if differences:
            differing_seed_ids.append(zig_entry["seed_id"])
            print(f"{zig_entry['seed_id']} DIFF  {zig_entry['description']}: " + "; ".join(differences), flush=True)
        else:
            print(f"{zig_entry['seed_id']} same  {zig_entry['description']}", flush=True)

    print(f"{checked_count - len(differing_seed_ids)} of {checked_count} seeds identical")
    if differing_seed_ids:
        print("differ: " + ", ".join(str(seed_id) for seed_id in differing_seed_ids))
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
