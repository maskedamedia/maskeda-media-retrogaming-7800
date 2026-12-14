# Retro7800

Retro7800 plays Atari 7800 cartridges on Apple Silicon Macs running
macOS 14 or later. The Swift app uses ProSystem for gameplay. The original
Swift core remains available for tracing and hardware experiments.

Retro7800 is independent of Atari. Use only cartridges and firmware you
have permission to use.

## Download for Mac

[Download Retro7800 for Apple Silicon][dmg] or browse [all releases][all].
Open the DMG, drag Retro7800 into Applications and eject the disk image.
The ZIP also contains the compiled app. You can play without Xcode.

This preview is ad hoc signed and has not been notarized. If macOS blocks
the first launch, verify the download against `SHA256SUMS.txt`. Only if
you trust the app, see [Apple's guidance][apple] on **System Settings >
Privacy & Security > Open Anyway**. Never override a malware warning.

[dmg]: https://github.com/maskedamedia/maskeda-media-retrogaming-7800/releases/download/20261213220804/Retro7800-macOS-arm64.dmg
[all]: https://github.com/maskedamedia/maskeda-media-retrogaming-7800/releases
[apple]: https://support.apple.com/en-us/102445

## Play a Game

Open Retro7800 and choose **Open ROM...** or **Choose Folder...**.
Extract archives first. The app scans subfolders of
`~/Documents/Retro7800/ROMs` by default. Search by game or folder name
and double-click a row, or select it and click **Play**.

| Action | Keyboard | Extended Gamepad |
| --- | --- | --- |
| Move | Arrows or WASD | D-pad or left stick |
| Fire 1 and 2 | Z and X | A and B |
| Reset or start | Return or Space | Menu |
| Select | Tab | Options |
| Pause or resume | P | |
| Return to library | Esc | |

Some games start with Fire. Switching away pauses emulation.
The player supports two joysticks. Light guns and other special controllers
are unimplemented. Prefer an extracted `.a78` image with a header.
Raw `.bin` and `.rom` images use size and database hints. If the screen
stays black, try a different dump. No ROMs or BIOS files are included.

## Settings and Game Menu

Press Command-comma or click **Settings** in the library. Changes persist
across launches. Click **Done**, press Esc or use Command-W to return
to the game or library. Restore Defaults keeps save files and recent games.
The General pane lets you change the library folder, reopen the last
game at startup and clear the history under File > Open Recent.

| Shortcut | Action |
| --- | --- |
| Command-P | Pause or resume |
| Command-R | Press the console reset switch |
| Command-S | Overwrite the current quick save slot |
| Command-L | Load that slot and resume |
| Command-U | Mute or unmute |
| Control-Command-F | Toggle full screen |

Choose one of nine slots in Game > Save Slot or Settings > Save States.
Automatic saves are optional and use a separate file when switching
games, returning to the library or quitting normally. Turn on automatic
resume to pick up that file on launch. Game > Load Automatic Save also
loads it manually. The default folder is `~/Documents/Retro7800/Save`.
Changing folders leaves existing saves in place. Return to the previous
folder and region setting to access them again.

Player 2 uses I/K/J/L for up/down/left/right and N/M for fire.
Settings > Controllers lets you swap bindings, change the stick dead
zone and exchange the ports for two macOS extended gamepads. Connect
controllers over USB or pair them in macOS Bluetooth settings.

Video includes 4:3, square pixels, stretch, integer scaling, smoothing,
a CRT mask and adjustable scanlines. Audio includes volume, mute,
low-pass filtering and buffer size. Half and double speed mute audio.
The Advanced pane shows performance counters and optional periodic logs.

Region overrides and optional BIOS boot take effect the next time you
open a game. Select a matching 4, 8, 12 or 16 KB boot ROM. Remove that
selection to return to direct cartridge boot.

## Build and Run

Use Xcode with Swift 6.2 or later. Packaging also requires Python 3.11
or later. Run from the project root.

```bash
swift build
swift run Retro7800
swift run Retro7800 --rom /path/to/game.a78
make package
```

The helper `./script/build_and_run.sh` closes the
copy running from this checkout, rebuilds the bundle and opens it.
Use `--verify` to check launch or `--debug` to start LLDB.

## Verification

Install the development tools in [Contributing](CONTRIBUTING.md),
then run `make qa`. See [Testing](TESTING.md) for cartridge checks,
AddressSanitizer and manual verification.

## Package for Local Use

Run `make package` to build `dist/Retro7800.app` and `dist/Retro7800.zip`.
The bundle uses a timestamped version and an ad hoc signature.

## License and Source

Retro7800 and its original artwork are available under the
[GNU General Public License version 2 only](LICENSE.txt)
(`GPL-2.0-only`), without warranty. The ZIP includes matching source.
Keep it with the app when sharing. See [Distribution](DISTRIBUTION.md)
and [Third-party software](THIRD_PARTY.md) for component licenses.

<!-- repository-markdown-index:start -->
## Documentation

- [ARCHITECTURE.md](ARCHITECTURE.md)
- [CHANGELOG.md](CHANGELOG.md)
- [CONTRIBUTING.md](CONTRIBUTING.md)
- [DISTRIBUTION.md](DISTRIBUTION.md)
- [SECURITY.md](SECURITY.md)
- [TESTING.md](TESTING.md)
- [THIRD_PARTY.md](THIRD_PARTY.md)
<!-- repository-markdown-index:end -->
