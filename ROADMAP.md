# Retro7800 Roadmap

## Completed

- Released a compiled Apple Silicon preview with source and checksums.
- Added temporary fast forward, screenshot capture and cartridge notices.
- Changed Space to Fire 1 and added tests for saved keyboard bindings.
- Added build checks for library startup, matching source and mounted
  disk images. Release notes and the public changelog share one entry.

## Stabilization

- Compare new builds against the [cartridge results](COMPATIBILITY.md).
- Test two physical controllers together, including disconnects,
  reconnects and port swaps.
- Check audio sync, memory use and frame pacing during extended play.
- Install a downloaded DMG on another Mac and test sleep and wake.

## Player Features

- Add save previews and per-game preferences.
- Evaluate rewind memory use before choosing a recording interval.
- Add favorites and play history controls.

## Stable Release

Repeat the [release checks](TESTING.md), document remaining gaps and
verify the published files against their checksums. Keep manual review
before publishing.
