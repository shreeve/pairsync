# PairSync

A beautiful dual-pane file synchronization app for macOS, built with SwiftUI.

![PairSync Screenshot](pairsync.jpg)

**No Xcode required** — just `swift build` and run!

## Features

- **Dual-Pane Browser**: View source and destination side-by-side
- **Remote SSH Browsing**: Connect either pane to a remote server over SSH, using your own keys and `~/.ssh/config`
- **Selective Sync**: Select specific files/folders or sync entire directories
- **Safety First**: Confirms before syncing an entire directory (with a dry-run **Preview**), and refuses syncs that would copy a folder into itself or let Force delete its own source
- **Two Sync Modes**:
  - **Force**: `rsync -haz --info=name,del --delete --force` (mirror, deletes extras)
  - **Slurp**: `rsync -haz --info=name` (copy only, preserves destination)
- **Bidirectional**: Sync left → right or right → left
- **Hidden Files**: Show or hide them with ⇧⌘. (they are synced either way)
- **Light/Dark/System Theme**: Toggle with the sun/moon button, persists across sessions
- **Live Log**: Real-time rsync output, including the exact command, with auto-refresh on completion
- **Context Menu**: Right-click to open, select, or delete (local items go to the Trash)
- **Custom App Icon**: Beautiful sync icon matching the app design

## Requirements

- macOS 14.0+ (Sonoma), Apple Silicon or Intel
- Swift 5.9+ (for building from source)
- rsync 3.x (Homebrew or MacPorts). The rsync built into macOS can't run PairSync's commands.
- SSH key authentication configured (for remote connections)

## Setup

### Install rsync (Required)

PairSync needs rsync 3, which Homebrew provides. The rsync that ships with macOS (openrsync, or 2.6.9 on older versions) lacks options PairSync uses:

```bash
brew install rsync
```

Verify it's installed:

```bash
rsync --version
# Should show: rsync  version 3.x.x
```

### SSH Key Setup (For Remote Connections)

If you plan to sync with remote servers, set up passwordless SSH:

```bash
# Generate a key if you don't have one
ssh-keygen -t ed25519

# Copy your key to the remote server
ssh-copy-id user@hostname

# Test the connection (should not prompt for password)
ssh user@hostname "echo Connected!"
```

Connecting once from Terminal also records the server's host key; PairSync never prompts, so an unknown host key fails with "Host key verification failed".

Any `Host` alias from `~/.ssh/config` works in the SSH field, which is the easiest way to use a non-standard port, a specific key, or a jump host. For remote hosts, PairSync prefers rsync 3 at `/opt/homebrew/bin`, `/usr/local/bin`, `/opt/local/bin` or `/usr/bin`, and otherwise uses whatever `rsync` is on the remote PATH.

## Install

### Via Homebrew (Recommended)

```bash
brew tap shreeve/tap
brew install --cask pairsync
```

### Download DMG

Download from [GitHub Releases](https://github.com/shreeve/pairsync/releases)

## Build from Source

### Quick Start (Debug Build)

```bash
swift build && .build/debug/PairSync
```

### Standalone App Bundle

Build a proper `.app` that runs independently (universal arm64 + x86_64 when Xcode is installed, signed ad hoc or with `$CODESIGN_IDENTITY`):

```bash
./Scripts/build-app.sh
open dist/PairSync.app
```

Or create a DMG for distribution:

```bash
./Scripts/build-app.sh --dmg
```

See [LAUNCH.md](LAUNCH.md) for details on how standalone app bundles work.

### Tests

```bash
swift test                    # unit and local rsync tests
./Scripts/test-remote.sh      # also the SSH tests, against a throwaway sshd on 127.0.0.1
```

`test-remote.sh` runs a private `sshd` as you, with its own keys, on a random localhost port; it needs neither Remote Login nor changes to `~/.ssh`.

## Usage

### Local Browsing

1. Both panes start at your home directory
2. Double-click folders (or links to folders) to navigate
3. Use breadcrumbs or navigation buttons to move around
4. Click the folder+ icon to open a directory picker
5. Press ⇧⌘. (View → Show Hidden Files) to show dot files and hidden folders like `~/Library`

### Remote SSH Browsing

1. Click the **SSH** button in any pane's header
2. Enter `user@hostname` (e.g., `deploy@server.com`) or an `~/.ssh/config` alias
3. Press **Return** or click **Connect**
4. Browse the remote filesystem just like local files!

The pane will show a **green border** when connected remotely. If the connection fails, ssh's own error appears under the field. Disconnecting returns the pane to the local folder it showed before.

### Selecting Files

- **Click** a file/folder to select (checkmark appears)
- **Click again** to deselect
- Use **All / None** links in breadcrumb bar
- Use header icons: ✓ (select all) and ○ (select none)
- Keyboard shortcuts for each pane (see below)

### Syncing

1. **Select files** (optional) — click to select, click again to deselect
2. **Choose direction** by clicking the arrow toggle (→ or ←)
3. Click **Force** or **Slurp** to sync

**Selective Sync:**
- Files selected → syncs only those items (folder itself, not just contents)
- No files selected → confirmation dialog, then syncs the entire directory's contents. **Preview** runs rsync with `--dry-run` so the log shows what would be copied or deleted.

Keyboard shortcuts use the same path, so they get the same confirmation. PairSync refuses a sync whose destination is the source folder or inside it, and a Force into a folder that contains the source (its `--delete` would remove the source). rsync exit 23/24 (some files couldn't be transferred) is reported as a warning; the rest was synced.

### Right-Click Context Menu

Right-click any file or folder for:
- **Open** — Navigate into folder
- **Select/Deselect** — Toggle selection
- **Move to Trash / Delete** — Local items go to the Trash; remote items are deleted permanently (`rm -rf`), after confirmation

### Keyboard Shortcuts

| Keys | Action |
|------|--------|
| **Sync** | |
| ⇧⌘F | Force Sync → |
| ⇧⌘S | Slurp Sync → |
| ⌥⌘F | ← Force Sync |
| ⌥⌘S | ← Slurp Sync |
| **Selection** | |
| ⇧⌘A | Select All - Left Pane |
| ⌥⌘A | Select All - Right Pane |
| ⇧⌘N | Deselect All - Left Pane |
| ⌥⌘N | Deselect All - Right Pane |
| **View** | |
| ⇧⌘. | Show Hidden Files |
| **Connection** | |
| ↩ | Connect (in SSH field) |

## Sync Combinations

| Left Pane | Right Pane | Use Case |
|-----------|------------|----------|
| Local | Local | Backup between drives |
| Local | Remote | Deploy to server |
| Remote | Local | Download from server |

rsync can't copy directly between two remote hosts, so PairSync asks you to switch one pane to a local folder.

## Project Structure

```
pairsync/
├── Package.swift
├── README.md
├── CHANGELOG.md
├── HANDOFF.md                  # Current state, what's unverified, open decisions
├── LAUNCH.md
├── Resources/
│   ├── AppIcon.icns                # App icon
│   └── icon.svg                    # Icon artwork
├── Scripts/
│   ├── build-app.sh                # Creates standalone .app bundle (and DMG)
│   ├── create-icon.swift           # Generates AppIcon.icns from SF Symbols
│   └── test-remote.sh              # Runs tests including SSH, against a throwaway sshd
├── Sources/
│   ├── PairSyncApp.swift           # App entry point & menu commands
│   ├── ContentView.swift           # Main layout
│   ├── FileBrowserPane.swift       # File list + SSH connection bar
│   ├── FileBrowserViewModel.swift  # A pane's location, listing, selection, connect/delete
│   ├── Files.swift                 # FileItem and local listing
│   ├── Remote.swift                # Running ssh/rsync, shared SSH options, remote listing
│   ├── Sync.swift                  # rsync arguments and safety checks, SyncManager
│   ├── SyncControls.swift          # Sync buttons, direction, confirmation
│   ├── LogPanel.swift              # rsync output viewer
│   ├── SettingsSheet.swift         # Settings modal
│   └── Theme.swift                 # Colors and light/dark/system appearance
└── Tests/                          # XCTest: parsing, rsync arguments, syncs, SSH
```

## How It Works

- **Local panes** list folders with `FileManager`. **Remote panes** list with `rsync --list-only` over ssh, so dates are exact and odd file names round-trip.
- Every ssh and rsync connection uses `BatchMode` (never prompts), a 10 s connect timeout, and one shared connection per host (`ControlMaster`, sockets in `/tmp/pairsync-<uid>`), so browsing costs one round trip per folder rather than a new SSH handshake.
- `rsyncArguments()` in `Sync.swift` builds every sync command and holds the safety checks; the log shows the exact command.

## Version

See [CHANGELOG.md](CHANGELOG.md). The version number lives in `Scripts/build-app.sh` and is shown in Settings.

## License

MIT
