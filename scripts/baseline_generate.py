"""Makes the baseline seed corpus with the frozen Zig reference (release 0.8.9, commit 2cb4a86).

    python scripts/baseline_generate.py [--game <.nup or romfs>] [--cli <goggles_cli.exe>] [--only 1001,1036]
                                        [--keep-romfs]

For each seed in baseline_corpus.BASELINE_SEEDS it runs the Zig goggles_cli into seed-baseline/zig/seed_<id>/, hashes
every output file (romfs included), keeps the small ones (spoiler log, placement dump, settings.txt...) and deletes
the romfs (tens of MB a seed) unless --keep-romfs. seed-baseline/zig/manifest.json records each seed's arguments,
the settings string the CLI reported, and every file's SHA-256; docs/BASELINE.md lists the seeds.

Build the reference first: `zig build --release` in the reference worktree. The game path defaults to
user_settings.toml's [paths] game in the live Zig repo's zig-out/windows. Seeds run one at a time: the CLI already
compresses on several threads, and parallel runs would share its file cache next to the program.
"""

from __future__ import annotations

import argparse
import json
import subprocess
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import baseline_corpus as corpus  # noqa: E402

ZIG_SIDE_FOLDER = corpus.BASELINE_ROOT / "zig"
BASELINE_DOC = corpus.REPO_ROOT / "docs" / "BASELINE.md"


def reference_commit() -> str:
    try:
        return subprocess.run(["git", "-C", str(corpus.ZIG_REFERENCE_ROOT), "rev-parse", "--short", "HEAD"],
                              capture_output=True, text=True, check=True).stdout.strip()
    except (OSError, subprocess.CalledProcessError):
        return "unknown"


def write_baseline_doc(manifest: dict) -> None:
    lines = [
        "# Baseline Seed Corpus",
        "",
        "The parity target of the C3 rewrite: 75 seeds made by the frozen Zig reference (release 0.8.9, commit",
        f"`{manifest['reference_commit']}`, `zig build --release`). Every milestone must reproduce them byte for byte.",
        "",
        "- **Corpus:** `C:\\Users\\Brenn\\Documents\\0. Programming\\C3\\seed-baseline\\zig\\` (outside the repo), one",
        "  `seed_<id>\\` folder per seed with `spoiler.txt`, `spoiler.json`, `settings.txt`, `cosmetics.toml` and",
        "  `placement.json` (the `--dump-placement` output). The romfs is hashed, then deleted (about 87 MB a seed).",
        "- **Manifest:** `seed-baseline\\zig\\manifest.json`: each seed's arguments, the settings string the CLI",
        "  reported, and the SHA-256 of every file it wrote (romfs included), for file-level parity.",
        "- **Make it again:** `python scripts/baseline_generate.py` (needs the reference built with `zig build --release`).",
        "- **Check the C3 build:** `python scripts/baseline_diff.py` runs `build\\release\\goggles_cli.exe` with the same",
        "  arguments into `seed-baseline\\c3\\`, prints one line per seed and fails on any difference.",
        "",
        "Every seed is `goggles_cli generate --game <game> --out <folder> --seed <seed> --name seed_<id>",
        "[--settings <string> | --preset <name>] --dump-placement <folder>/seed_<id>/placement.json`. Without",
        "`--settings` the defaults are used (user_settings.toml is never read), and cosmetics are the game's own.",
        "",
        "Notes for the C3 side:",
        "",
        "- The settings strings below were written by `scripts/baseline_corpus.py` (Python's zlib). The CLI re-encodes",
        "  the settings with its own compressor, and that re-encoded string (the *Reported* column) is what goes into",
        "  the seed's random stream and the spoiler log, so the C3 settings string encoder must match Zig's zlib",
        "  output byte for byte.",
        "- The first line of `spoiler.txt` and `settings.txt` names the release (`Goggles of Truth Randomizer 0.8.9`);",
        "  the second, `Placement version: 0.8.8`, is the C3 `logic_version`.",
        "- Seeds are hashed from a fresh folder; two Zig runs of the same seed were checked to give identical files.",
        "",
        f"Game: `{manifest['game_path']}`",
        "",
        "| Id | Group | Seed | Settings | Reported settings string | Output digest | Status |",
        "|---|---|---|---|---|---|---|",
    ]
    for entry in manifest["seeds"]:
        if entry["preset"]:
            settings_text = f"`--preset {entry['preset']}`"
        elif entry["settings_string_input"]:
            changed_json = json.dumps(entry["changed_settings"], separators=(", ", ": ")).replace("|", "\\|")
            settings_text = f"{entry['description']}: `{changed_json}`<br>`{entry['settings_string_input']}`"
        else:
            settings_text = entry["description"]
        if entry["preset"]:
            settings_text = f"{entry['description']} ({settings_text})"
        reported = f"`{entry['settings_string_reported']}`" if entry["settings_string_reported"] else "-"
        digest = f"`{entry['output_digest'][:16]}`" if entry["output_digest"] else "-"
        status = "ok" if entry["ok"] else "**failed**"
        lines.append(f"| {entry['seed_id']} | {entry['group']} | `{entry['seed']}` | {settings_text} | {reported} "
                     f"| {digest} | {status} |")
    failed = [entry for entry in manifest["seeds"] if not entry["ok"]]
    lines += ["", f"{len(manifest['seeds']) - len(failed)} of {len(manifest['seeds'])} seeds generated."]
    if failed:
        lines += ["", "Seeds the reference couldn't make (left in the list so the C3 build must fail the same way):", ""]
        for entry in failed:
            lines.append(f"- {entry['seed_id']} ({entry['description']}): {entry['log_tail'].splitlines()[-1]}")
    lines.append("")
    lines.append("The output digest is the SHA-256 of the sorted `path  sha256` lines of every file in the seed folder")
    lines.append("(first 16 hex digits shown; the full value and every file's hash are in the manifest).")
    lines.append("")
    BASELINE_DOC.write_text("\n".join(lines), encoding="utf-8")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--game", help="the game (.nup or romfs); default: user_settings.toml's [paths] game")
    parser.add_argument("--cli", type=Path, default=corpus.ZIG_CLI, help="the Zig goggles_cli.exe")
    parser.add_argument("--only", help="comma-separated seed ids to make again (the rest of the manifest is kept)")
    parser.add_argument("--keep-romfs", action="store_true", help="keep each seed's romfs (about 87 MB a seed)")
    options = parser.parse_args()

    if not options.cli.is_file():
        print(f"error: {options.cli} not found: run `zig build --release` in {corpus.ZIG_REFERENCE_ROOT}")
        return 2
    game_path = options.game or corpus.game_path_from_user_settings()
    chosen_ids = {int(text) for text in options.only.split(",")} if options.only else None

    previous_entries = {}
    if chosen_ids and corpus.manifest_path(ZIG_SIDE_FOLDER).is_file():
        previous_entries = {entry["seed_id"]: entry for entry in corpus.read_manifest(ZIG_SIDE_FOLDER)["seeds"]}

    entries = []
    for seed in corpus.BASELINE_SEEDS:
        if chosen_ids is not None and seed.seed_id not in chosen_ids:
            if seed.seed_id in previous_entries:
                entries.append(previous_entries[seed.seed_id])
            continue
        started = time.monotonic()
        argument_template = seed.argument_template()
        result = corpus.run_seed(options.cli, seed.folder_name, argument_template, game_path, ZIG_SIDE_FOLDER,
                                 options.keep_romfs)
        seconds = time.monotonic() - started
        entries.append({
            "seed_id": seed.seed_id,
            "folder": seed.folder_name,
            "group": seed.group,
            "description": seed.description,
            "seed": seed.seed,
            "preset": seed.preset,
            "changed_settings": seed.changed_settings,
            "settings_string_input": seed.settings_string,
            "settings_string_reported": result.settings_string_reported,
            "arguments": argument_template,
            "ok": result.ok,
            "log_tail": result.log_tail,
            "kept_files": corpus.kept_files_of(result.file_hashes),
            "file_hashes": result.file_hashes,
            "output_digest": corpus.output_digest(result.file_hashes) if result.ok else None,
        })
        state = "ok" if result.ok else "FAILED: " + (result.log_tail.splitlines() or ["(no output)"])[-1]
        print(f"{seed.seed_id} {seed.description:<55} {len(result.file_hashes):>4} files {seconds:5.1f}s  {state}",
              flush=True)

    manifest = {
        "reference": "Zig Goggles of Truth 0.8.9",
        "reference_commit": reference_commit(),
        "logic_version": "0.8.8",
        "game_path": game_path,
        "deleted_seed_folders": list(corpus.BULKY_SEED_FOLDERS),
        "seeds": entries,
    }
    corpus.write_manifest(ZIG_SIDE_FOLDER, manifest)
    write_baseline_doc(manifest)
    failed = [entry["seed_id"] for entry in entries if not entry["ok"]]
    print(f"{len(entries) - len(failed)} of {len(entries)} seeds made; manifest: {corpus.manifest_path(ZIG_SIDE_FOLDER)}")
    if failed:
        print("failed: " + ", ".join(str(seed_id) for seed_id in failed))
    return 0


if __name__ == "__main__":
    sys.exit(main())
