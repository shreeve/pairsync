# Changelog

## Unreleased

### Fixed
- **Force sync works.** It passed `--force-delete`, which rsync rejects ("unknown option"), so every Force run failed before copying anything. It now uses `--force`.
- Remote folders with more than ~900 entries no longer hang forever on "Loading...".
- Keyboard shortcuts no longer skip the "sync entire folder?" confirmation.
- Remote file names with non-ASCII characters, double or leading spaces, quotes, `*`, `?` or `[ ]` open, sync and delete correctly, including when PairSync is opened from Finder. (rsync expands those wildcards on the remote side, so a folder like `x[1]` could otherwise be read from, or Force could delete from, a sibling like `x1`.)
- Remote dates are exact (recent files showed as the year 2000).
- A slow folder listing can no longer replace a newer one, or land in the other mode after disconnecting.
- Cancelling a connection no longer crashes the app, and failed connections show ssh's error instead of nothing.
- Folders that can't be read show why, with Try Again, instead of "Empty Directory".
- The sync log no longer drops or splits lines, loses characters split across reads, or reports the result before the last output. It keeps the last 10,000 lines.
- Cancel no longer lets a second sync start while the first is still stopping; quitting stops a running rsync.
- Symlinked folders can be opened, locally and remotely.
- "Deselect All - Right Pane" was unreachable (⌥⌘D is macOS's Dock shortcut).
- System theme follows macOS appearance changes; alerts, menus and text fields match the chosen theme.
- Settings showed v0.5.0, a nonexistent wifi icon, and an incomplete shortcut list. Tooltips showed wrong shortcuts.
- `build-app.sh` signs the whole bundle, not just the binary, and finds the binary on newer SwiftPM layouts. `create-icon.swift` works from any folder and renders exact pixel sizes.

### Added
- Preview (`--dry-run`) in the whole-folder confirmation, which now names both folders and says what Force deletes.
- Refuses syncs that would copy a folder into itself, or let Force delete its own source (the destination contains the source, or a selected `app/app` would be forced over its parent `app`), and remote-to-remote syncs, which rsync can't do.
- View → Show Hidden Files (⇧⌘.). Hidden files were never shown but were always synced and deleted.
- The log shows the exact rsync command, quoted so it can be pasted into Terminal.
- `~/.ssh/config` aliases, MacPorts rsync, and a clear log message when rsync 3 is missing.
- Tests (`swift test`; `Scripts/test-remote.sh` for SSH).

### Changed
- **Requires macOS 27 or later on Apple Silicon** (was macOS 14, Apple Silicon or Intel). Builds are arm64 only. rsync 3 is looked for only in Homebrew's `/opt/homebrew` and MacPorts' `/opt/local`, on this Mac and on remote Macs; other hosts use the rsync on their PATH.
- **Deselect All shortcuts are now ⇧⌘N / ⌥⌘N** (were ⇧⌘D / ⌥⌘D).
- **Local Delete moves items to the Trash.** Remote Delete is still permanent.
- Connect with Return in the SSH field (the ⌘Return shortcut was dropped because both panes claimed it).
- rsync exit 23/24 (some files not transferred) is a warning, and the destination refreshes after every sync.
- Remote browsing uses `rsync --list-only` instead of sftp, so it too needs rsync 3 on this Mac (syncing always did), and ssh connections to a host are shared (`ControlMaster`, sockets in `/tmp/pairsync-<uid>`): connecting takes one SSH handshake instead of up to five, and each folder after that none. Remote hosts need rsync (they already did, to sync).
- One window. Extra windows or tabs each received the menu commands.
- Files sort like Finder (`file9` before `file10`); dates use your locale's format.
- Remote host names that ssh would read as options (leading `-`, spaces) are rejected.
- The selection is cleared when a folder fails to load and on connect/disconnect, so it can't silently carry over to another folder or machine.

## 0.6.1
- Detect rsync 3 on remote hosts.

## 0.6.0
- Selection controls; folder sync fixes.
