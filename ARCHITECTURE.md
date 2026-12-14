# Architecture

## Scope

This repository hosts a native Apple Silicon macOS Atari 7800 emulator
implemented primarily in Swift with a native macOS presentation layer.

## Source Layout

- `Sources/EmulatorCore/`: hardware emulation core and shared emulator
  domain types
- `Sources/CProSystem/`: C bridge and bundled playback core
- `Sources/AppMain/`: app entry point and host-side bootstrapping
- `Resources/AppBundle/`: packaged app metadata and icon assets
- `Tests/EmulatorCoreTests/`: baseline unit tests for emulator-facing
  types, playback and state restoration

## Boundary Rules

- Keep machine logic in `EmulatorCore` and the C playback adapter
- Keep app lifecycle, packaging, and host integration concerns out of
  the hardware core
- Add tests alongside core behavior as subsystems are introduced
- Treat Metal presentation as a host concern unless a core API requires
  frame output contracts

## Interactive Playback

The app opens a cartridge through `EmulatorCore.Playback`. It validates
the payload, handles raw images and nine-bank CC2 ordering, and calls
the C adapter in `Sources/CProSystem/Player.c`. The upstream sources under
`vendor` come from the revision linked in the README. SwiftPM compiles
them locally without a separate runtime download.

ProSystem has one process-wide machine. The main actor serializes open,
frame and close calls. The adapter requests XRGB8888 and returns RGBA
pixels and stereo PCM. Swift copies each frame before the next run.
The AppKit timer uses the reported PAL or NTSC rate and limits catch-up
after a stall. A bounded audio queue feeds AVAudioEngine. The bitmap
layer fits a 4:3 viewport with nearest-neighbor sampling.

## Swift Core Diagnostics

The original Swift CPU, bus, synthetic timing, MARIA inspection and
title-specific rendering remain in `EmulatorCore.swift`. The headless
diagnostic CLI uses this path. Use `--check-rom` for playback regression
tests. Each library test starts a new process to isolate cartridge state.

## Preferences and State Files

The AppKit delegate hosts a SwiftUI settings window and routes commands
to the active player. Preferences stores versioned JSON in UserDefaults.
The app samples keyboard and gamepad input independently for both ports.
A small hook in the vendored libretro loader applies the region override
after database lookup and before palette and timing initialization.

The player writes standard ProSystem state inside a versioned envelope
with a SHA-256 cartridge identifier, region selection, frame number and
checksum. It validates the file before passing it to the core. Slot writes
are atomic. Automatic saves use a separate path. Standard states restore
CPU, bank and RAM, without sample-accurate audio or BIOS boot progress.
