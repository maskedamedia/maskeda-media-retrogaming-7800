"""Stage reviewed files and reject stale or unsafe source manifests."""

import shutil
import sys
from pathlib import Path

root = Path(__file__).resolve().parents[1]
manifest = root / "scripts/source-files.txt"
paths = manifest.read_text().splitlines()
if paths != sorted(set(paths)):
    sys.exit("Expected sorted, unique source paths")
for name in paths:
    path = root / name
    if (
        Path(name).is_absolute()
        or ".." in Path(name).parts
        or path.resolve() != path
        or not path.is_file()
    ):
        sys.exit(f"Unsafe or missing source path: {name}")

for folder in ("Sources", "Tests", "Resources", "scripts", "script"):
    for path in (root / folder).rglob("*"):
        if path.is_symlink():
            sys.exit(f"Unexpected symbolic link: {path}")
        if path.suffix in {
            ".swift",
            ".h",
            ".c",
            ".plist",
            ".png",
            ".sh",
            ".py",
            ".txt",
        }:
            if str(path.relative_to(root)) not in paths:
                sys.exit(f"Review before adding to {manifest}: {path}")

vendor = root / "Sources/CProSystem/vendor"
if (root / "LICENSE.txt").read_text() != (vendor / "License.txt").read_text():
    sys.exit("GPL text differs from the upstream copy")
notices = (root / "ThirdPartyNotices.txt").read_text()
for path in vendor.rglob("*"):
    if path.suffix in {".c", ".h"}:
        text = path.read_text()
        if "Permission is hereby" in text or "by Ron Fries" in text:
            start = (
                text.index("/* Copyright")
                if "/* Copyright" in text
                else text.index("/* ---")
            )
            header = text[start : text.index("*/", start) + 2]
            if "\n".join(line.rstrip() for line in header.splitlines()) not in notices:
                sys.exit(f"Missing notice for {path}")
if (vendor / "bupboop/License.txt").read_text().strip() not in notices:
    sys.exit("Missing BupBoop notice")

if len(sys.argv) == 2:
    dest = Path(sys.argv[1])
    dest.mkdir()
    for name in paths:
        (dest / name).parent.mkdir(parents=True, exist_ok=True)
        shutil.copy(root / name, dest / name)
print(f"Verified {len(paths)} source package files")
