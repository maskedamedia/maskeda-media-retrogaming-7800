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
