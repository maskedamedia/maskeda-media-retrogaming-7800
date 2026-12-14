# Security

## Report a Problem

Send a private report to the repository owner. Use GitHub private
vulnerability reporting if enabled. Include the build version, macOS
version, expected behavior and a minimal reproducer. Redact local paths,
account names and credentials. Do not attach commercial ROMs, BIOS
images or unredacted logs to public issues.

## Cartridge and Save Files

Retro7800 runs native code in the app process. Use trusted local
cartridges and boot ROMs. The app checks image sizes and normalizes
supported cartridge headers. These checks do not isolate native code.
A save checksum detects corruption. Anyone who can modify the file can
also change the checksum. Only load trusted saves.

The library, logs and saves default to `~/Documents/Retro7800`.
Preferences and recent file paths use macOS user defaults. Clear the
recent list in General settings before sharing a machine. Logs can
contain filenames and paths.

## Check a Checkout

Run [the QA suite](TESTING.md) before packaging. Gitleaks scans a
temporary copy of project files. In Git checkouts it also scans reachable
history with redaction. In archives it uses the source manifest.

If a real credential is found, stop publication, notify the owner and
revoke or rotate it. Removing it from the current file alone leaves it
in Git history. Do not rewrite shared history without coordination.

## Dependencies and Automation

npm audits the locked lint dependencies. ProSystem is compiled from
vendored C source. Review it separately using [the source record][vendor].

Review proposed changes before executing them on your computer.

[vendor]: THIRD_PARTY.md
