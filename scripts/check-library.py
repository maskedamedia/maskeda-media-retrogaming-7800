"""Smoke-test extracted cartridges in isolated processes and print CSV."""

import csv
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path


def check(path):
    try:
        # The operator chooses the binary. Cartridge paths are separate argv entries.
        run = subprocess.run(  # noqa: S603
            [binary, "--check-rom", path],
            capture_output=True,
            text=True,
            timeout=15,
            check=True,
        )
        values = dict(pair.split("=") for pair in run.stdout.split())
        return (
            path.name,
            values["fps"],
            values["changes"],
            values["audioFrames"],
            values["status"],
        )
    except (subprocess.SubprocessError, KeyError, ValueError) as error:
        return path.name, "error", str(error), "", "error"


if __name__ == "__main__":
    if len(sys.argv) != 3:
        sys.exit("Usage: check-library.py EXECUTABLE ROM_DIRECTORY")
    binary = Path(sys.argv[1]).resolve(strict=True)
    if not binary.is_file():
        sys.exit("Expected a Retro7800 executable")
    paths = sorted(
        p
        for p in Path(sys.argv[2]).rglob("*")
        if p.suffix.lower() == ".a78" and p.is_file()
    )
    if not paths:
        sys.exit("No .a78 files found")
    writer = csv.writer(sys.stdout)
    writer.writerow(["file", "fps", "changed_frames", "nonzero_audio_frames", "status"])
    failed = False
    with ThreadPoolExecutor(max_workers=4) as pool:
        for result in pool.map(check, paths):
            writer.writerow(result)
            failed |= result[1] == "error" or result[2] == "0"
    sys.exit(int(failed))
