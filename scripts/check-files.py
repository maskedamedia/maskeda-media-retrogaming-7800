"""Validate the Git inventory and stage only project files for secret scanning."""

import ast
import json
import plistlib
import re
import shutil
import sys
import tomllib
from collections import Counter
from pathlib import Path

stage = Path(sys.argv[1])
files = [Path(name.decode()) for name in sys.stdin.buffer.read().split(b"\0") if name]
if not files:
    sys.exit("Empty Git inventory")

kinds = Counter()
errors = []
readme = Path("README.md").read_text()
docs = sorted(p for p in files if p.suffix == ".md" and p.parent == Path("."))
index = [p.name for p in docs if p.name != "README.md"]
links = re.findall(r"^- \[([^]]+\.md)\]\(", readme, re.M)
if index != links:
    errors.append("Update the alphabetical README document index")

for path in files:
    kind = path.suffix or path.name
    kinds[kind] += 1
    if (
        path.is_symlink()
        or not path.is_file()
        or not path.resolve().is_relative_to(Path.cwd())
    ):
        errors.append(f"Missing or unsafe file: {path}")
        continue
    if kind not in {
        ".c",
        ".h",
        ".swift",
        ".sh",
        ".py",
        ".md",
        ".yml",
        ".yaml",
        ".toml",
        ".json",
        ".png",
        ".plist",
        ".txt",
        "Makefile",
        ".gitignore",
        ".gitleaksignore",
    }:
        errors.append(f"Define QA coverage for {path}")
        continue
    data = path.read_bytes()
    if not data:
        errors.append(f"Empty file: {path}")
    if kind != ".png":
        text = data.decode("utf-8")
        if "\x00" in text:
            errors.append(f"NUL in text: {path}")
        if kind == ".py":
            ast.parse(text, filename=str(path))
            compile(text, str(path), "exec")
        elif kind == ".json":
            json.loads(text)
        elif kind == ".toml":
            tomllib.loads(text)
        elif kind == ".plist":
            plistlib.loads(data)
        elif kind == ".md":
            for target in re.findall(r"\]\(([^)]+)\)", text):
                if target.startswith(("https://", "http://", "#")):
                    continue
                local = (path.parent / target.split("#")[0]).resolve()
                if not local.is_relative_to(Path.cwd()) or not local.exists():
                    errors.append(f"Broken local link in {path}: {target}")
    dest = stage / path
    dest.parent.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(path, dest)

print(f"Inventory: {len(files)} files", dict(sorted(kinds.items())))
if errors:
    sys.exit("\n".join(errors))
