# Contributing to Retro7800

## Set Up a Checkout

Use an Apple Silicon Mac with Xcode and Swift 6.2 or later. The player
builds with SwiftPM. Quality checks also need the following tools on PATH.

- Python 3.11 or later, Ruby, Bash, Git and Make
- SwiftLint, Ruff, ShellCheck, actionlint and Gitleaks 8
- Node.js 24 and npm for the pinned Markdown tools

Run these commands in the repository root.

```bash
npm ci --ignore-scripts
make qa
```

The first command installs the locked development dependencies locally.
The app does not ship them. The audit step requires registry access.
Use a full Git clone to check the entire reachable history.

## Make a Change

1. Start a branch named `milestone/short-description-YYYYMMDDHHMMSS`.
   Describe the goal and how to verify it.
2. Add a regression test for behavior changes. Use synthetic fixtures
   in Git and keep private cartridges and BIOS images outside the checkout.
3. Update the affected guides and [changelog](CHANGELOG.md). Link new
   top-level Markdown files in the README index in alphabetical order.
4. Run `make qa` and the relevant checks in [Testing](TESTING.md).
   Review the diff, including new files, before committing.

Format only the files you changed. For example, run these commands.

```bash
xcrun swift-format format -i Sources/EmulatorCore/Playback.swift
ruff format scripts/check-library.py
```

## Review and Release

Group features into planned releases. A fix can ship separately when
users need it sooner. Routine commits and test builds stay unversioned
on GitHub Releases. Each published release needs a public changelog
entry, matching source and verified downloads.

Record the test commands, results and any hardware you could not verify.
Keep local builds in `dist/`.

Add new build inputs to `scripts/source-files.txt` in sorted order.
Review [distribution](DISTRIBUTION.md) before sharing builds.
