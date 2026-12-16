# PairSync

PairSync is a two-pane macOS app for copying files in one direction at a time. Browse two local folders or connect one pane to another Mac over SSH. Every sync starts with a preview, including transfers started from the keyboard.

![PairSync showing a source folder and a destination folder](pairsync.jpg)

## Choose what to copy

1. Open folders with a double-click, the breadcrumbs or the folder picker. Both panes start at your home folder.
2. Choose **→** or **←**. Check the **Source** and **Destination** labels. Only selections on the source side determine what gets copied.
3. Click items to select them. **All** selects visible entries. With no selection, the scope is the entire folder's contents, including hidden files. Selecting a folder copies that folder and everything inside it, including hidden files.
4. Choose **Slurp** or **Force**. Review the hosts, paths, selection and proposed changes. Cancel to leave both folders untouched, or confirm to start the transfer.

| Mode | What happens at the destination |
| --- | --- |
| **Slurp** | Adds or updates matching paths. Keeps unrelated entries. |
| **Force** | Mirrors the chosen scope. Deletes extra entries in mirrored folders, including hidden ones. A selection leaves unrelated top-level siblings alone. |

**Both modes can overwrite files and replace objects of a different type.** A selected file can replace a folder with the same name. Sync operations bypass the Trash. PairSync saves affected destination items before making changes. Keep a separate backup of anything irreplaceable.

## Undo a sync

Choose **Sync → Undo Last Sync…** or click **Undo Last Sync…** in the status bar. Review the original destination and the proposed restore, then click **Undo Sync**. PairSync restores displaced files and removes the additions from that sync. It leaves unrelated paths alone. The review also works after restarting the app or navigating elsewhere. If the original destination was remote, connect either pane to the same SSH name first.

Before a sync or undo, PairSync saves the previous versions in a dated folder under `~/Library/Application Support/PairSync/Recovery/`. **The copies live on this Mac**, including copies from remote destinations. Allow space for the affected files and time to transfer and verify them. A failed backup stops the sync. Use a narrower selection if the sync would include the recovery folder itself.

Only the most recent successfully verified sync has automatic undo. PairSync checks for later edits, recreated files, changed access permissions and moved folders. It stops if it cannot verify that restoration is safe. Cancelled and partial transfers can leave some changes in place.

For an older sync, a partial transfer or a conflict, choose **Sync → Show Recovery Files**. Open the dated folder and inspect `Before`. Copy the versions you need to a separate folder for comparison. `Recovery.json` lists the original destination and affected paths. Files added by the sync have no previous version. Dated copies remain until you remove them in Finder. Removing the latest copy prevents automatic undo.

The recovery feature covers syncs. A separate context-menu **Delete Permanently** on an SSH host still deletes the item immediately after confirmation.

## Review the preview

- The list puts **Delete** and **Replace** first. **Update** changes an existing item, **Add** creates an entry, and **Metadata** changes attributes such as permissions or modification time. A folder may have both a metadata change and edits to its contents.
- Click the selection count to review the source names. Search and category filters only change the view. Confirming applies the entire preview.
- By default, rsync compares regular files by size and modification time. Enable **Settings → Compare file contents by checksum** when two different versions might have the same size and timestamp. This reads more data on both machines.
- PairSync checks the folders and repeats the preview after saving the recovery files. A changed plan or changed affected entries require a new review. It rejects overlapping folder trees on this Mac, including recognized SSH connections back to this Mac. Distinct hosts can still expose the same shared storage. Check those paths yourself.
- A preview is a snapshot. Avoid other writers during sync. Cancellation, permission errors or a lost connection can leave partial changes and temporary files. Inspect **Show Log** and preview again. The live log retains up to 10,000 lines and reports omissions. Preview details are kept separately.

PairSync uses rsync archive mode for both transfers and recovery. It copies selected symlinks as links, even when double-clicking them opens a folder. Affected file contents are checked by checksum before automatic undo becomes available. Neither operation captures every macOS ACL, extended attribute, resource fork or hard-link relationship.

## Install and run

Requires **Apple Silicon, macOS 27 or later and local rsync 3**. Install rsync with Homebrew (`brew install rsync`) or MacPorts (`sudo port install rsync`). PairSync checks `/opt/homebrew/bin/rsync` and `/opt/local/bin/rsync`. Apple's system rsync can act as a remote peer.

Build from the repository root with Swift 6 and the macOS 27 SDK installed.

```sh
./Scripts/build-app.sh
open dist/PairSync.app
```

Use `swift run PairSync` for development. See [LAUNCH.md](LAUNCH.md) for disk images, signing and release checks. Previously published builds may differ from this branch. See [GitHub Releases](https://github.com/shreeve/pairsync/releases) or the `shreeve/tap` Homebrew cask.

## Use SSH

In Terminal, verify that you trust the host key and can log in without an interactive prompt. Test the same SSH name you plan to enter in PairSync.

```sh
ssh -o BatchMode=yes user@host true
```

Click **SSH**, enter `user@host` or a `~/.ssh/config` alias, then press Return. Use an alias for a custom port or jump host. PairSync uses your keys and SSH configuration. It has no password prompt. **Disconnect** restores the previous local folder.

If a name ending in `.local` fails, check the other Mac’s local hostname under **System Settings → General → Sharing**. A hostname can have a numeric suffix. For an unfamiliar host, confirm its fingerprint with the owner before trusting it. If the identity has changed, stop and investigate. **Details** shows the original message from SSH.

The remote needs rsync and a POSIX shell with `stat` and `xargs -0`. PairSync looks for Homebrew or MacPorts rsync 3 first, then uses rsync on the remote PATH. Direct remote-to-remote copies are unsupported.

Right-click an item to open, select or remove it. **Move to Trash** applies to individual local items. **Delete Permanently** on an SSH connection removes the remote item and its contents. Each requires confirmation.

## Shortcuts

| Action | Left → right | Right → left |
| --- | --- | --- |
| Preview Force | ⇧⌘F | ⌥⌘F |
| Preview Slurp | ⇧⌘S | ⌥⌘S |

| Browsing | Left pane | Right pane |
| --- | --- | --- |
| Focus pane | ⌘1 | ⌘2 |
| Connect or disconnect SSH | ⇧⌘K | ⌥⌘K |
| Select all visible items | ⇧⌘A | ⌥⌘A |
| Deselect all | ⇧⌘N | ⌥⌘N |

Use **↑** and **↓** to move without selecting, **Space** to toggle the current item, **Return** to open a folder and **⌘↑** to go up. **Home** and **End** jump to the first and last items. Each file list takes one Tab stop regardless of its size. With VoiceOver, use the file’s default action to toggle selection and the **Open folder** action to enter a directory.

Use **⇧⌘.** to toggle hidden files, **⌘,** for Settings, **⌘F** to focus the filter in a preview and **⌥⌘Z** to review Undo Last Sync. **Esc** dismisses a preview or cancels an active transfer. A dismissed preview returns focus to its preview or undo button.

## Test

```sh
swift test                     # Local tests, skips SSH fixtures
./Scripts/test-remote.sh        # All tests on this Mac, including private loopback SSH
./Scripts/test-remote.sh -c release -Xswiftc -warnings-as-errors
```

The loopback script uses private temporary keys and a random port on 127.0.0.1. It needs no changes to Remote Login or your SSH configuration. See [HANDOFF.md](HANDOFF.md) for the architecture, the packaged-window test and checks on a second Mac.

[Changelog](CHANGELOG.md) · MIT license
