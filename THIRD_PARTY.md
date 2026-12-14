# Third-Party Software

## ProSystem for libretro

The macOS build uses a subset of [ProSystem for libretro][upstream],
including its libretro-common and BupBoop sources. The upstream commit
is `8a88014287c7a01cd568067e5a557d0a2b2a051f`.

- Source directory: `Sources/CProSystem/vendor/`
- [Upstream GPL version 2 license text](Sources/CProSystem/vendor/License.txt)
- Packaged copy: `Contents/Resources/ProSystem-License.txt`

Greg Stanton's ProSystem files specify GPL version 2 or later.
Retro7800 distributes the combined work under version 2. Individual
components retain their own terms. See [full notices](ThirdPartyNotices.txt).

- Ron Fries's PokeySound and TiaSound use the [GNU Library GPL version
  2](Sources/CProSystem/vendor/LGPL-2.0.txt). The ZIP includes the
  source needed to modify the routines and relink the executable.
- The RetroArch team's libretro-common files and `core/boolean.h`
  carry MIT permission notices reproduced with the app.
- Osman Celimli's BupBoop code carries a
  [zlib-style notice](Sources/CProSystem/vendor/bupboop/License.txt).

See [Distribution](DISTRIBUTION.md) for package contents and rebuilding.

## Local Changes

The Swift host calls the C adapter in `Sources/CProSystem/Player.c`.
Local edits inside the upstream subset cover the region override,
bounded string formatting, allocation and error paths, null checks,
save format bookkeeping and compiler diagnostics.

When updating the core, compare the selected files against the pinned
commit. Review each local difference, retain applicable fixes and update
the commit here and in the app. Run Clang analysis, sanitizer tests and
the cartridge regression suite described in [Testing](TESTING.md).
Check the upstream commit against OSV and review upstream changes.
A commit lookup alone cannot certify the vendored code.

## Development Tools

The npm lockfile pins Markdown lint dependencies. The KaTeX override
uses 0.19.1 to address [GHSA-238p-pmpm-9mq7][advisory]. Check
`npm audit` and the full Markdown suite after dependency changes.
The app package excludes development tools and cartridge images.

[upstream]: https://github.com/libretro/prosystem-libretro/tree/8a88014287c7a01cd568067e5a557d0a2b2a051f
[advisory]: https://github.com/advisories/GHSA-238p-pmpm-9mq7
