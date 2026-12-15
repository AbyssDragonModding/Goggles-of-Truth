"""Makes an Archipelago seed from every player settings file the C3 tests leave, with an installed Archipelago.

test/archipelago/every_option_test.c3 (`c3c test`) writes one player file per option of every setting, plus random
mixes, to build/archipelago/every_option, and test/archipelago/world_data_test.c3 writes build/archipelago/
world_data.json. This script packs the apworld from apworld/goggles_of_truth and that world data, puts it in
Archipelago's custom_worlds folder for the run (the .apworld there is put back afterwards), and runs
ArchipelagoGenerate once per file and seed, on every core. A seed that fails is listed with Archipelago's error;
the exit code is 1 then. Run from the repository root, after `c3c test`:
    python apworld/tests/generate_every_option.py [--archipelago C:/ProgramData/Archipelago] [--seeds 2]
        [--with <another player's .yaml>]... [--only <part of a file name>] [--logs <folder>]
`--with` adds another game's player to every seed (a multiworld fills and balances differently from one player).
`--logs` keeps Archipelago's whole output of each seed that fails there.
"""

from __future__ import annotations

import argparse
import concurrent.futures
import os
import pathlib
import shutil
import subprocess
import sys
import tempfile
import zipfile

ROOT = pathlib.Path(__file__).resolve().parents[2]
PACKAGE = ROOT / "apworld" / "goggles_of_truth"
BUILD = ROOT / "build" / "archipelago"
APWORLD_NAME = "goggles_of_truth.apworld"
PACKAGE_FILES = ["__init__.py", "data.py", "rules.py", "options.py", "archipelago.json"]
DEFAULT_ARCHIPELAGO = pathlib.Path("C:/ProgramData/Archipelago") if os.name == "nt" else pathlib.Path("/opt/Archipelago")


def pack_apworld(destination: pathlib.Path) -> None:
    """The .apworld of the package on disk and the C3 tests' world data, as the window's Install apworld packs it:
    one top folder, files stored."""
    with zipfile.ZipFile(destination, "w", zipfile.ZIP_STORED) as archive:
        for name in PACKAGE_FILES:
            archive.write(PACKAGE / name, f"goggles_of_truth/{name}")
        archive.write(BUILD / "world_data.json", "goggles_of_truth/data/world_data.json")


def generator_program(archipelago: pathlib.Path) -> pathlib.Path:
    for name in ("ArchipelagoGenerate.exe", "ArchipelagoGenerate"):
        if (archipelago / name).exists():
            return archipelago / name
    raise SystemExit(f"no ArchipelagoGenerate in {archipelago} (pass --archipelago)")


def generate(program: pathlib.Path, player_file: pathlib.Path, partners: list[pathlib.Path], seed: int,
             logs: pathlib.Path | None) -> str:
    """"" when Archipelago made a seed of `player_file` (and the partners), else its error (and its output in `logs`)."""
    with tempfile.TemporaryDirectory(prefix="got_every_option_") as work:
        players = pathlib.Path(work) / "players"
        output = pathlib.Path(work) / "output"
        players.mkdir()
        output.mkdir()
        shutil.copy(player_file, players / player_file.name)
        for partner in partners:
            shutil.copy(partner, players / partner.name)
        result = subprocess.run(
            [str(program), "--player_files_path", str(players), "--outputpath", str(output), "--seed", str(seed)],
            cwd=program.parent, stdin=subprocess.DEVNULL, capture_output=True, text=True, errors="replace",
            timeout=900)
        made = any(output.iterdir())
        if made:
            return ""
        if logs is not None:
            (logs / f"{player_file.stem}.seed{seed}.txt").write_text(result.stdout + result.stderr, encoding="utf-8")
        lines = (result.stdout + result.stderr).splitlines()
        errors = [line for line in lines
                  if ("Error" in line or "Exception" in line) and not line.startswith("EOFError")
                  and "Exception ignored" not in line]
        return errors[-1].strip() if errors else f"no seed (exit code {result.returncode})"


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--archipelago", type=pathlib.Path, default=DEFAULT_ARCHIPELAGO)
    parser.add_argument("--seeds", type=int, default=2, help="seeds per file (1, 2, ...)")
    parser.add_argument("--with", dest="partners", type=pathlib.Path, action="append", default=[])
    parser.add_argument("--only", default="", help="only the files whose name has this text")
    parser.add_argument("--logs", type=pathlib.Path, help="a folder for the output of the seeds that fail")
    arguments = parser.parse_args()

    player_files = sorted(path for path in (BUILD / "every_option").glob("*.yaml") if arguments.only in path.name)
    if not player_files or not (BUILD / "world_data.json").exists():
        raise SystemExit("no player files or world data in build/archipelago: run `c3c test` first")
    program = generator_program(arguments.archipelago)
    installed = arguments.archipelago / "custom_worlds" / APWORLD_NAME
    backup = installed.with_name(APWORLD_NAME + ".before_every_option_test")
    if backup.exists():
        raise SystemExit(f"{backup} is there from a run that stopped: put it back as {APWORLD_NAME} first")
    if arguments.logs is not None:
        arguments.logs.mkdir(parents=True, exist_ok=True)
    jobs = [(path, seed) for path in player_files for seed in range(1, arguments.seeds + 1)]
    print(f"{len(player_files)} player files x {arguments.seeds} seeds, {os.cpu_count()} at a time")

    had_apworld = installed.exists()
    if had_apworld:
        shutil.copy2(installed, backup)
    failures: list[str] = []
    try:
        pack_apworld(installed)
        with concurrent.futures.ThreadPoolExecutor(max_workers=os.cpu_count() or 1) as pool:
            futures = {pool.submit(generate, program, path, arguments.partners, seed, arguments.logs): (path, seed) for path, seed in jobs}
            for done, future in enumerate(concurrent.futures.as_completed(futures), 1):
                path, seed = futures[future]
                problem = future.result()
                if problem:
                    failures.append(f"{path.stem} (seed {seed}): {problem}")
                    print(f"FAIL {path.stem} (seed {seed}): {problem}", flush=True)
                elif done % 50 == 0:
                    print(f"{done} of {len(jobs)} done", flush=True)
    finally:
        if had_apworld:
            shutil.move(backup, installed)
        else:
            installed.unlink(missing_ok=True)
    print(f"{len(jobs) - len(failures)} of {len(jobs)} seeds made")
    for failure in sorted(failures):
        print("  " + failure)
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
