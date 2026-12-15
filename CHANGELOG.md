# Changelog

## Retro7800 20261214194044 (Public Preview)

[Release downloads](https://github.com/maskedamedia/maskeda-media-retrogaming-7800/releases/tag/20261214194044)

- Space now fires Player 1's first button by default, just like Z.
  Return, keypad Enter and Command-R still send console Reset.
  Existing custom key assignments take priority.
- Controller settings now explain the Space shortcut and reset behavior.
- Added PNG screenshots with Command-K and temporary 2× playback with
  Command-D. Both commands are in the Game menu.
- Added specific guidance for five known blank-screen images and a
  status column to the cartridge report.
- Added release checks for the DMG, ZIP and corresponding source, plus
  public CI, reporting templates and a compatibility guide.

## Retro7800 20261213220804 (Public Preview)

Retro7800 plays Atari 7800 cartridge images on Apple Silicon Macs running
macOS 14 or later. This first public preview includes two-player controls,
a searchable library, nine save slots, automatic resume and adjustable
video and sound.

### Install

1. Download **Retro7800-macOS-arm64.dmg**, open it and drag Retro7800 to
   Applications. Eject the disk image before opening the app.
2. If you prefer a ZIP, extract **Retro7800-macOS-arm64.zip** and move
   Retro7800.app to Applications. Neither download requires Xcode.
3. Choose **Open ROM...** and select an extracted game image you have
   permission to use. Press Return to start, Z and X to fire, and Esc
   to return to the library. Command-comma opens Settings.

The app has an ad hoc signature and is not notarized. macOS may block
the first launch. Verify the download against **SHA256SUMS.txt**.
Only if you trust the app, follow [Apple's instructions][apple] for
**System Settings > Privacy & Security > Open Anyway**. Do not override
a malware warning.

### Compatibility and Source

Games and BIOS files are not included. Some games may display a static
screen. Light guns and other special controllers are unsupported.
For bug reports, include the game title, region, macOS version and steps
to reproduce. Leave out game files, saves and personal paths.

Each app download includes matching source and licenses. You can also
download **Retro7800-source.zip** separately. Retro7800 is independent
of Atari. The combined program uses GPL-2.0-only. See LICENSE.txt and
ThirdPartyNotices.txt for component terms.

[apple]: https://support.apple.com/en-us/102445
