# Handoff

Current state of the `revamp` branch (branched from `main` at `c0823d5`, 0.6.1). Not merged or pushed.

## State
- `swift build`: 0 warnings. `./Scripts/test-remote.sh`: 24 tests pass (`swift test` alone skips the 7 SSH tests).
- What changed and why: [CHANGELOG.md](CHANGELOG.md) (user-facing) and `git log c0823d5..revamp` (per commit).
- How it works and how to build and test: [README.md](README.md), sections *Build from Source* and *How It Works*.

## Verified
- Everything the tests cover on macOS 27 / Apple Silicon: local and SSH listing, Force/Slurp both directions over SSH, the safety checks, and log streaming with large output.
- `./Scripts/build-app.sh` makes a universal, ad hoc signed bundle that passes `codesign --verify --deep --strict` and launches.

## Not verified yet (needs a person)
1. **The GUI itself.** No automated UI check was possible. Run `./Scripts/build-app.sh && open dist/PairSync.app`, then try:
   - Force with a selection, and a whole-folder Force with Preview
   - SSH connect (including a bad host, to see the error), then Disconnect
   - ⇧⌘. (hidden files), Move to Trash, and the Light/Dark/System themes
2. **Intel Macs and macOS 14.** The binary is universal, but it was only run on Apple Silicon with macOS 27.
3. **Real remote hosts.** Tests used a throwaway sshd on 127.0.0.1 (an openrsync server and Homebrew rsync 3.5.1). Try one Linux server before release.

## Open decisions
- **Release:** bump `VERSION` in `Scripts/build-app.sh`, then move CHANGELOG *Unreleased* under it.
- **Distribution:** a DMG downloaded from GitHub is ad hoc signed, so Gatekeeper blocks it. Building with `CODESIGN_IDENTITY="Developer ID Application: …"` and notarizing (`xcrun notarytool`) would fix that. The script supports the identity; notarization isn't scripted.
- **Bundle ID** `com.pairsync.app` isn't a domain you own. It is also where preferences (theme, hidden files) are stored, so changing it resets them. Decide before 1.0.
- **LAUNCH.md** is a general tutorial on app bundles that partly repeats `build-app.sh`. It could be folded into the README.

## Gotchas
- ssh control sockets live in `/tmp/pairsync-<uid>/` (the 104-byte socket-path limit rules out `$TMPDIR`). Deleting that folder is harmless.
- `FileHandle.bytes.lines` stalls once a pipe's buffer fills. Keep the reader-thread approach in `SyncManager.stream`.
- rsync expands `* ? [` in remote paths. Always build `host:path` with `RemoteHost.rsyncPath`.
