# Distribution Guide

Retro7800 is an independent emulator. Atari has no affiliation with this
project. The name Atari 7800 identifies the hardware it emulates.
The project license grants no rights to third-party brands, games,
firmware, box art or manuals.

## Release Policy

Group features into planned releases. A fix can ship separately when
users need it sooner. Routine commits and test builds stay unversioned
on GitHub Releases. Each published release needs a public changelog
entry, matching source and verified downloads.

## Release Downloads

Choose the DMG or app ZIP for a compiled build. Both include source
and notices. The standalone source ZIP is for developers. See the
[quick start](README.md) for installation. No games or firmware ship
with the app.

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
