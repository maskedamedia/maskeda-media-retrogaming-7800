# Distribution Guide

Retro7800 is an independent emulator. Atari has no affiliation with this
project. The name Atari 7800 identifies the hardware it emulates.
The project license grants no rights to third-party brands, games,
firmware, box art or manuals.

## Downloads

The DMG and application ZIP each include the compiled app, matching
source and license files. A separate ZIP contains just the source.
Use `shasum -a 256` on your download and compare the result with the
corresponding line in SHA256SUMS.txt. See [installation](README.md)
for first-launch instructions.

## What Goes in the Local App ZIP

Run `make package` on macOS with Swift 6.2, Python 3.11 or later and
the Xcode command line tools. Share the complete `dist/Retro7800.zip`
after review. The app alone omits the corresponding source. The rest of
`dist/` may contain private cartridge reports.

- `Retro7800.app` contains the executable, icon and notices. Choose
  **Retro7800 > Licenses…** to reveal the license files in Finder.
- `Retro7800-source/` includes the Swift and C code, headers, tests,
  build scripts, icon generator and licenses. Run `make package` there
  to rebuild and relink a modified version. No Git history is needed.
- `LICENSE.txt` and `ThirdPartyNotices.txt` sit beside the app.

The combined program and original project code use [GPL version 2
only](LICENSE.txt). Recipients may use, modify and redistribute the
program under those terms. It comes without warranty. Preserve notices,
date changes to covered files and provide complete matching source
when sharing binaries by this method. These obligations apply even
when the download is free. See [GPL sections 1–3][gpl] and the
[third-party guide](THIRD_PARTY.md) for individual component terms.

## Sharing Changes

Keep your own game files, save data and private reports out of releases.
Review changes to the source manifest before packaging. Build from a
clean folder and verify the result using [Testing](TESTING.md).

[gpl]: https://opensource.org/license/GPL-2.0
