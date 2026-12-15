# Testing Retro7800

## Standard Checks

Follow [the setup instructions](CONTRIBUTING.md) and run `make qa`.
A nonzero exit means a check failed. Fix the first error and rerun.
In a Git checkout the suite checks tracked and non-ignored files.
In an extracted archive it checks the files in `scripts/source-files.txt`
and skips Git history. Workflow lint runs when workflows are present.
Generated builds, dependency installs, task board state and private game
files are outside that inventory.

| Area | Checks |
| --- | --- |
| Swift | Strict swift-format, SwiftLint safety rules, build and tests |
| C | Clang syntax, warnings, header coverage and static analysis |
| Python | Parse, compile, Ruff formatting, lint and security rules |
| Shell and Make | Bash syntax, ShellCheck and Make dry runs |
| Workflows | YAML parsing and actionlint |
| Metadata | JSON, TOML, plist, PNG decoding and UTF-8 checks |
| Documentation | Markdown lint, local links and README index |
| Security | Gitleaks for files and history, npm audit |

The C checks use the macOS configuration. All C files use `-Wall`,
`-Wformat-security` and `-Werror`. The host adapter adds `-Wextra`.
SwiftLint targets risky constructs. The Swift compiler treats warnings
as errors. The optional ROM test runs only when its folder is specified.

## Cartridge Regression

Exercise gameplay with 360 frames of reset, movement and fire inputs.
The optional second path receives the final frame in PPM format.

```bash
swift run -c release Retro7800 --check-rom /path/to/game.a78 /tmp/game.ppm
python3 scripts/check-library.py .build/release/Retro7800 /path/to/roms > results.csv
```

The library check flags errors, timeouts and static output with a nonzero
exit status. Frame changes can include title animation. Nonzero audio
samples alone cannot establish audio quality.

Run the optional save-state regression against a local ROM folder.
It saves in memory, advances the machine, restores and compares the
serialized state. It leaves your on-disk saves alone.

```bash
RETRO7800_TEST_ROMS=/path/to/roms swift test -c release --filter cartridgeSaveRoundTrips
```

To inspect the experimental Swift core separately, use the headless CLI.

```bash
swift run Retro7800 --headless --rom /path/to/game.a78 \
  --steps 64 --trace --inspect-runtime \
  --dump-frame /tmp/frame.ppm --dump-maria /tmp/maria.txt
```

## AddressSanitizer

Use a separate build directory for instrumented tests. To exercise your
own cartridges, set the environment variable as shown below.

```bash
export RETRO7800_TEST_ROMS=/path/to/roms
swift test --sanitize=address --scratch-path .build/asan
```

## Native App and Package

1. Run `make package` and launch `dist/Retro7800.app`.
2. Search the library and start a game. Verify movement, fire and pause.
3. Open Settings with Command-comma. Check Done, Esc and Command-W.
4. Save to an unused slot. Reset, load and confirm gameplay resumes.
5. Switch between PAL and NTSC games. Check sound and both gamepads on
   physical hardware when available.

```bash
codesign --verify --deep --strict dist/Retro7800.app
unzip -tq dist/Retro7800.zip
```

An ad hoc signature check verifies local integrity. Public distribution
needs a separate signing and release review.

The package script runs the built executable with `--check-window`.
This requires a macOS graphical session. It checks the library layout
at the minimum and default window sizes without opening a game.

## Gameplay Regression Checks

- With default controls, press Space during play. It should act like Z,
  including when both keys are held and one is released. Verify X fires
  the second button. Test Return, keypad Enter and Command-R separately.
- Assign Space to Player 2 in Controllers, relaunch and verify it only
  affects that player. Restore the previous bindings after testing.

- While paused, press Command-K and save a PNG. Confirm it matches the
  displayed game frame without the pause message or CRT overlay.
  Cancel a second save and confirm the first file stays unchanged.
- Choose half speed, toggle Command-D twice and verify the speed returns
  to half. Start a second game and check that fast forward is off.
- For each known blank image, wait 360 frames and check the message
  against [Compatibility](COMPATIBILITY.md). The CSV status column
  distinguishes moving, static, alteredPrototype, diagnostic, debugger
  and error results. Static results still produce a nonzero exit.
