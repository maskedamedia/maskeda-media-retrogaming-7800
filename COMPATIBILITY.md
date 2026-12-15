# Cartridge Compatibility

On December 14, 2026, we checked 146 local cartridge images. Each ran
for 360 frames with scripted reset, movement and fire inputs. Of those,
141 produced changing video. Motion alone cannot tell us whether a game
is playable through every level. The sample includes multiple revisions.

| Image | Observed result |
| --- | --- |
| Klax prototype and f1 | Changing video |
| Pit Fighter prototype and a2 | Changing video |
| Klax and Pit Fighter a1 variants | No video or sound |
| Diagnostic Test Cartridge | Audio with a blank display |
| Symbolic Debugger and Downloader, two variants | Blank display |

## Five Static Results

We repeated the five static cases for 1,800 frames. Both a1 prototypes
stall before video starts. Comparing each payload with its working
counterpart revealed a byte conversion that maps two distinct values
to one. The original data cannot be recovered from that conversion alone.
Use another verified image from your own collection.

The diagnostic cartridge continued executing with no visible pixels.
Both debugger variants remained in small loops. We have not confirmed
whether these utilities require additional hardware.

The player identifies these exact payloads by SHA-256, regardless of
filename. It leaves files untouched. New images that produce static
frames remain flagged for review. See [Testing](TESTING.md) to reproduce
the checks or report a different result.

## Hardware Coverage

The current target is Apple Silicon with macOS 14 or later. Physical
two-controller play, sleep and wake, and a downloaded build on a second
Mac still need testing. Light guns and paddles are unsupported.
