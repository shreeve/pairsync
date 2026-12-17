# Maintainer guide

Start with [README.md](README.md) for the user-visible behavior and [LAUNCH.md](LAUNCH.md) for packaging. This Swift 6 executable package pins Sparkle for in-app updates. SwiftPM fetches the framework on the first build.

`AppUpdates` starts once per workspace when a distribution bundle provides a feed. Sparkle manages the user's check schedule. The workspace lock gates manual and scheduled checks. If the user accepts an already offered update during a transfer, Sparkle's relaunch waits for the workspace to unlock. `WorkspaceTests` covers this during sync, Undo and overlapping sheets.

## Follow a transfer

1. `FileBrowserViewModel` owns each pane’s pending endpoint and last complete listing. Navigation invalidates the revision and blocks actions immediately. The displayed path, rows and checks remain together until a new listing is ready. Only the current request may show progress after 150 ms, commit a listing or publish an error. Back reads the previous location again. See the [browser design notes](Docs/design/IMPLEMENTATION.md).
2. `Workspace` in `Sync.swift` coordinates both panes, commands and the live log on the main actor. The Copy prompt uses selected rows from the current listing. Only confirming it can save the opt-out. Copy and Option-click retain the same checks for late arrivals. With no source selection, a `FolderPrompt` binds the whole-folder choice to the current endpoints, intent and settings. Each review stores both pane revisions and an immutable `SyncPlan`. Only the current review can be applied. Quick sync can proceed directly from planning to recovery only when there are changes and none is a deletion or type replacement. Clear source checks only after `PreparedSync.finish()` verifies a successful sync, subject to the saved preference.
3. `SyncPlan` builds the rsync command for a whole folder or a nonempty selection. Selected roots use `-r --no-relative --from0 --files-from`. Each item starts with `./` to preserve names starting with a hash or semicolon. Selections never become separate process arguments.
4. `PathSafety.swift` compares directory identities and both physical and browsed ancestors. For selections, check the actual landing paths. An existing symlink may itself be replaced. Do not assume path spelling, case folding alone or the absence of `--delete` makes a transfer safe.
5. `SyncPreview.swift` parses itemized changes and confirms whether a new object would replace a different type. `keepingExtras()` derives the default choice from one comparison. It drops optional deletion paths and their ordered stamps while retaining all deletions necessary for type replacements. Only the approved path set enters recovery and transfer. Repeated `--itemize-changes` during preview includes unchanged rows for detecting case collisions. A remote volume with unknown case rules is treated conservatively. Only regular file contents contribute to the logical transfer size. `RsyncProgress` reads the local client’s aggregate counter and divides by the reviewed total because rsync’s own percentage can include unchanged entries.
6. `RecoveryStore.prepare` takes a private directory lock, saves displaced files and verifies the snapshot. `PreparedSync.verifiedCommand` checks folder identities and `FileVersion` stamps for the affected paths and parents. It reuses the preview’s `RecoveryPaths` to limit the transfer without a second full dry run. Mirror also caps deletions at the reviewed count. External edits to an approved path can still race with rsync.
7. `PreparedSync.runTransfer` in `ParallelTransfer.swift` filters new files in non-destructive syncs using size, allocation and compression samples. `SFTP.swift` splits a file into disjoint 64 KiB ranges with at most 32 outstanding per SSH connection. Each client requires a known host key. The optional Whisk engine requires a verified Thunderbolt control master and protocol 5. Whisk creates a new private staging file so pin the parent at creation, check it again at seal, then use the sealed file identity for publication. Keep source device, inode and size pinned in both directions. The receiver uses private, same-volume storage. Only the staged additions leave the reviewed rsync manifest. Their parents remain for metadata. Exclusive link creation cannot overwrite a late arrival. The temporary link is removed immediately. Neither source nor recovery files are hard-linked. The per-peer staging journal lives under the recovery lock. Only retry via ordinary rsync before publication, after cleanup and revalidation. A successful mixed run must pass the same `finish` checks as an all-rsync run.
8. `Command.swift` owns process launch, separate stdout and stderr drains, streaming and cancellation. Blocking reads run outside Swift's cooperative pool. Stdin uses an unlinked temporary file. When selections need both a root list and nested filters, rsync opens the private root list by name. The command removes that list on exit, cancellation or launch failure. Cancellation gives the rsync client one second to coordinate cleanup before signalling its remaining process group. Other commands receive group termination immediately. Escalation follows after three seconds in either case. The destination refreshes after a transfer, including partial or cancelled runs.

`Remote.swift` keeps SSH options with the host. It recognizes connections back to this Mac using the current boot session. The remote rsync server starts in a literal, quoted directory and receives only `./` as the transfer path. This avoids wildcard expansion and newline loss. The server verifies the folder identity after changing directories. Local endpoints are checked immediately before process launch. The SSH control directory is short enough for Unix socket paths, private to the user and checked before reuse.

`Thunderbolt.swift` checks both Macs’ active hardware ports after an ordinary authenticated login. It uses the configured host key name, a fresh control socket, strict key checking and the local bridge address. Both route lookups, socket addresses, boot session, login and home folder must agree. Only the selected `SSH.options` change. Keep the original host name in rsync paths, user-facing labels and Undo records. Never retry a write on another route.

On Darwin, the SSH login probes the system Ruby interpreter with an empty environment and gems disabled. When available, one read-only program lists a directory using NUL-separated names and integer timestamps. Another streams literal names from stdin for batches of at least 32 version checks. The version records must match Darwin `stat` byte for byte, including the unsigned device number, octal mode and nanosecond times. Changing this format can invalidate existing Undo receipts. Other hosts use the original rsync listing and `stat` checks. Failed or incomplete reads stop the operation. A refresh always reads the directory again.

The `sparseFiles` preference defaults to true. `SyncPlan` captures it for the preview, sync, recovery capture and verification. Undo uses the setting at the time of its own review. `-S` changes physical allocation for written files. It does not change the logical size or force a copy of an unchanged file.

`FilePreview.swift` uses the local URL for regular files. For SSH it checks the remote folder and file, caps the receiver at the listed size and fetches one literal name into a private directory. `FilePreviewSheet` presents Quick Look and removes the copy on close. Large SSH previews require consent before any download.

Context-menu removal is separate from sync. `Deletion.swift` binds the dialog to one endpoint, item and pane revision. Remote deletion checks both the directory and item inside the command that removes the item. Local deletion uses the Trash.

## Recovery invariants

- With sparse handling enabled, `seedArchive` tries to clone reviewed top-level regular files of at least 8 MiB from a local destination into the private archive on the same volume. It pins both directories and the file by descriptor and verifies their identities. No folder is cloned. A clone is an independent file. Never use hard links here. The normal rsync checksum copy and separate verification run even when cloning succeeds.
- Each capture creates a private dated directory with `Before/` and `Recovery.json`. A partial capture is discarded. A verified capture survives a later failure. Tests inject an isolated store. Never use personal folders for test transfers.
- `RecoveryPaths` includes every affected relative path and its parents. Capture excludes additions. The post-transfer stamp excludes deletions. NUL-delimited, anchored include rules and a final exclusion protect unlisted siblings, even under `--delete`. The dry run rejects unexpected entries.
- A lock on the recovery directory serializes writers across app instances. The existing `Latest.json` is unlinked just before the first possible destination write. Only a successful, checksum-verified sync publishes a new receipt. An undo saves its own manual recovery copy and consumes the previous receipt.
- Undo requires the dated record to match the latest receipt, verifies saved and destination file stamps and checks the sets of additions and deletions. It uses a currently connected SSH host with the recorded name and checks the original folder identity. The receipt contains no login credentials or SSH options.
- A selection leaves unrelated root siblings alone. Track the root's owner, group and mode even when its timestamp can change. For an explicit root metadata change, track the full stamp. File version hashes detect changed metadata and identities. Separate rsync checksum comparisons verify file contents.

## Run the checks

```sh
swift build -Xswiftc -warnings-as-errors
swift test
./Scripts/test-remote.sh
./Scripts/test-remote.sh -c release -Xswiftc -warnings-as-errors
./Scripts/test-remote.sh --enable-code-coverage
```

- `swift test` skips SSH-dependent cases unless a test host is supplied. Install local rsync 3 for real transfers. Run as a normal user so permission checks are meaningful.
- `test-remote.sh` starts a private sshd on loopback with ephemeral host and client keys, a pinned known-hosts file and an isolated starting directory. It forwards options such as `--filter RemoteTests` to SwiftPM. It shuts down the fixture on exit.
- `ViewTests` mounts SwiftUI views in an offscreen AppKit window. These tests exercise native controls and bindings. Use a logged-in Mac for the full suite.
- `PeerTests` supports testing against another Mac. Use the command below with a trusted SSH name. It creates its own UUID-named folder under `/tmp`, exercises selected Mirror and Update over SSH, verifies the returned bytes and undoes both directions. It checks permission changes, disconnected hosts and unrelated additions before removing its fixture. If the test process is forcibly killed, a scratch directory may remain.

```sh
PAIRSYNC_TEST_PEER=your-ssh-alias swift test --filter PeerTests
# With the cable attached, require verified automatic selection.
PAIRSYNC_TEST_THUNDERBOLT=1 PAIRSYNC_TEST_PEER=your-mac.local swift test --filter PeerTests
```

## Test the packaged window

Quit other copies of PairSync. Run these from a logged-in Mac with Accessibility permission for the terminal. The script opens one new instance and sends events to that process only. Keep the window active. The default app is `dist/PairSync.app`. An optional final argument selects another built bundle.

```sh
./Scripts/test-window.swift
./Scripts/test-window.swift --large
PAIRSYNC_TEST_PEER=your-ssh-alias ./Scripts/test-window.swift
```

The script sets a temporary home for the launched app, verifies the displayed endpoints and checks that undo reads from the isolated recovery folder. It exercises the SSH editor, appearance and view size, Copy confirmation, Quick Look, range selection, whole-folder confirmation in both directions, preview totals, filtering, focus restoration, Delete extras layout stability, quick sync and Undo. It compares the files after cancellation, sync and restoration. On a distribution build the small run also checks the update command and automatic-check preference.

The optional peer run requires a trusted host with noninteractive SSH login. It creates a private `000-PairSync-<UUID>` folder in the remote login directory, opens it through the accessibility action and uses it as a read-only source for the sync. The script removes its two files and the folder on exit. All destinations and recovery files stay local. Run the 10,000-file case separately.

The large run reports elapsed time and resident memory sampled at each checkpoint. Timings include accessibility polling and reflect the current machine. To investigate stalls, attach Instruments’ Time Profiler to the displayed PairSync process during the run and inspect the main thread and Hangs track. Exercise the log past its history limit. `LogPanel` wraps an AppKit table so an update formats only visible rows. Test clearing and following the log when changing this code.

## Before releasing

Use throwaway data. Include an unrelated destination sibling, a hidden item inside a selected folder, a file replacing a directory and a pair of equal-length files with matching timestamps but different bytes.

- Check buttons and shortcuts in both directions. Click the current direction twice. Confirm that a pending SSH login blocks transfers and Disconnect returns to the previous local folder.
- Toggle Delete extras in a preview and check that only optional removals change. Review hidden changes, filter by action, cancel and check the original bytes. Edit a reviewed item and confirm that a fresh preview is required.
- Apply the file-versus-directory case. Verify the scope, refresh and live log. Try checksum comparison and cancel a large copy. A cancellation cannot roll back completed work. Inspect the destination for partial changes or a temporary file.
- Try same-folder, parent, child, symlink and case-alias paths on both case-sensitive and case-insensitive volumes. Check that distinct, safe sibling copies still work.
- Check keyboard focus, hidden-only folders, Trash and permanent-delete prompts, Light, Dark and System appearance. Verify the packaged app and DMG using the release guide.

## Two-Mac Whisk check

With a trusted SSH peer and an active Thunderbolt Bridge, run `PAIRSYNC_TEST_PEER=HOSTNAME PAIRSYNC_TEST_WHISK=/absolute/path/to/whisk swift test --filter WhiskPeerTests`. This uses disposable folders, may install the remote Whisk helper and runs three mixed Updates per engine in each direction with checksums and a sample Undo.
