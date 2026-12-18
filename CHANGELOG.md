# Changelog

## 0.13.0 · December 17, 2026

### Choose a direction and check the destination

- Use the arrows at the top of the window to choose the direction. Look for **To** beside the receiving machine. Click the center **Copy** or **Sync** button to start, or hover over it for the full destination path.
- The file lists have more room. Transfer progress, results, and Undo stay at the bottom.
- Folder titles use the available space before shortening. **Applications** fits even at the minimum window width.
- Packaged development builds include **Check for Updates…** so you can move to an official release through Sparkle.
- For transfers of files 8 GiB or larger over Thunderbolt, update the optional [Whisk app](https://github.com/shreeve/whisk/releases/tag/v0.2.1) to 0.2.1 on the sending Mac.

## 0.12.2 · December 17, 2026

### Faster archive transfers and easier SSH connections

- Enter a short SSH name such as `studio` or `alex@studio`. If SSH can’t resolve that name, PairSync tries `.local` once. Login failures, host key warnings, and timeouts stop the attempt.
- Each pane shows its machine and folder as you switch direction. Check **From** and **To** before confirming a transfer.
- With Whisk enabled on a verified Thunderbolt connection, eligible large new files can use Whisk even when an archive’s header or padding compresses well. Existing files still use rsync for delta transfers.
- **Show Log** explains transfer decisions, including why PairSync fell back to rsync.

## 0.12.1 · December 17, 2026

### Clearer transfer progress

- File lists, Copy confirmations, Quick Look, sync previews, and receipts use the same compact sizes. Hover over a size for the exact byte count.
- Follow the live tally and transfer speed in compact units such as **931MB**, **2.6GB**, and **13.2GB/s**.
- Fixed a progress display issue with rsync clients that append a B to the byte count. PairSync shows the amount copied, percentage, speed, and time in the progress bar and keeps the filename separate.

## 0.12.0 · December 17, 2026

### One button for Copy and Sync

- Select new items to **Copy** them. The confirmation shows names and available file sizes without scanning inside folders. Choose **Don’t ask again for new items** to skip it. You can turn it back on in **Settings → General**.
- When any selected name already exists, **Sync** opens a preview. Extra items stay by default. Check **Delete extra items** to remove them within the selected folders. The preview updates in place without rescanning or resizing.
- Option-click to skip routine confirmation. Quick Sync keeps extras and can overwrite matching files. Replacing a folder with a file still requires approval, and you can review the contents that will be removed.
- Enable **Settings → General → Show keyboard focus** for subtle outlines while navigating with the keyboard. They disappear when you use the mouse.

## 0.11.0 · December 17, 2026

### Copy what’s missing. Sync what exists.

- Select items that are missing from the destination to copy them directly. If a name already exists, Sync opens a preview. Hold Option for Quick Sync to skip ordinary review. Deletions and type replacements still require review.
- On a verified Thunderbolt connection, Whisk can stream new files and folders together while rsync compares existing items. PairSync verifies the copy and keeps Undo available after a successful sync.
- Follow the active transfer engine, file count, current path, and speed as the copy runs. The Thunderbolt badge identifies the verified connection.

### Enable Whisk

Install [Whisk 0.2.0](https://github.com/shreeve/whisk/releases/tag/v0.2.0) in Applications. In **Settings → Sync**, enable **Accelerate additions over SSH** and **Use Whisk on Thunderbolt**. Whisk uses your existing SSH login and can install its helper on the other Mac.

## 0.10.1 · December 16, 2026

### Automatic Thunderbolt connections

- Connect by Mac name or SSH alias with the cable attached. PairSync checks for a direct Thunderbolt connection to the same Mac and account. A **Thunderbolt** badge shows when the check succeeds. Otherwise PairSync keeps the original connection.
- **Prefer Thunderbolt when available** is on by default in the SSH dialog. Turn it off or enter an IP address to choose the route yourself. Reconnect after changing cables.

### Easier to follow transfers

- The byte count and percentage appear before the filename and stay in place as filenames change. The transfer display and scrolling log refresh up to twice a second.
- **Show Log** remembers your choice across transfers and launches. File changes are still recorded while the log is closed.

## 0.10.0 · December 16, 2026

### Faster transfers between Macs

- **Update** can now split a new file of 256 MiB or larger across up to four encrypted SFTP connections. The transfer bar shows the average speed while PairSync stages the file.
- Existing files still use rsync, which can skip matching files and reuse unchanged blocks in edited files. Sparse and highly compressible files, Mirror and Undo also stay with rsync.
- Acceleration is on by default for compatible Macs. To use rsync for every file, turn off **Settings → Sync → Accelerate large additions over SSH**.

### One preview and one Undo

- PairSync checks the approved changes again after staging. If a file appears where a staged addition would go, PairSync stops before overwriting it. Both transfer methods share the final checksum check and one Undo record.
- Large remote folders load faster on compatible Macs. On the same APFS volume, PairSync can also use independent clones to save large local files for recovery.

## 0.9.0 · December 16, 2026

### Fit more files on screen

- PairSync now gives both folders equal space. Choose **Mirror** or **Update**, set the direction between them, then use the blue Preview button.
- Choose **Small**, **Medium** or **Large** in **View → View Size**. **⌘−** and **⌘+** adjust both panes. PairSync remembers your choice and starts in Large.
- Opening a folder keeps the current list in place until the next one is ready. Slow connections show progress. If a folder won’t open, you can retry or go back.

### Preview or go straight to copying

- Preview shows both endpoints, transfer size and the count for each kind of change. Follow the copy through verification and review **Undo Last Sync** when it finishes.
- Hold **Option** and click Preview to skip the review for ordinary copies. **Matching files can be overwritten immediately, even newer ones.** Deletions and type replacements still require approval. With nothing selected, PairSync always asks before syncing the whole folder.

## 0.8.3 · December 16, 2026

### See what each sync will do

- **= Mirror** replaces Force. It deletes extras inside mirrored folders to match the source.
- **+ Update** replaces Slurp. It copies new and changed files while keeping unrelated items.
- Click **?** beside **Preview sync** for a side-by-side comparison, or hover over either button. Both modes can overwrite matching files, even newer ones.
- The arrows on both buttons follow the direction picker. Your keyboard shortcuts and Undo history still work.

### Start copying sooner

- Confirming a preview skips the second full comparison. PairSync saves recovery copies and checks the affected entries before copying.
- The transfer uses the names in your review. A file added under a different name while the sync is starting stays out of the transfer, even when Mirror is deleting extras.

## 0.8.2 · December 16, 2026

### Update from PairSync

- After installing 0.8.2, use **PairSync → Check for Updates…** for future releases. Automatic checks are on by default and can be turned off in **Settings → Updates**. PairSync asks before installing and waits for any sync, Undo or open review to finish before restarting.

### Select and inspect files

- Checkmarks respond on the first click. Shift-click or use Shift with the arrow keys to select a range. Hold Command with Shift to add a range to earlier groups. ⌘A selects all visible items in the focused pane.
- Double-click a file, right-click and choose **Quick Look**, or press ⌘Y. Return previews a file or opens a folder. These previews leave your checks alone. PairSync downloads SSH previews to a private temporary folder and asks before downloading more than 25 MB.
- The navigation and SSH buttons highlight on hover. The Appearance menu offers System, Light and Dark directly. The new Relay icon appears in the Dock and Finder.

### Sync with clearer feedback

- A verified sync clears source checks by default. Turn on **Keep source items selected after a successful sync** in Settings to keep them. When nothing is selected, PairSync asks before previewing the entire folder, including hidden items. Cancel is the default.
- Reviews show total file size and file count, even when filtering. The status bar shows the current step, elapsed time and live byte progress when supported. A busy log batches updates and keeps your place while you read older entries.
- **Use sparse files** is on by default for sync, recovery and Undo. On supported filesystems, rsync’s `-S` option can save substantial disk space for databases and disk images. Turn it off in Settings if you rely on preallocated zeros.

## 0.8.1 · December 15, 2026

The first public release since 0.6.1 includes the previews and recovery features developed in 0.7.0 and 0.8.0. It requires **macOS 27 or later on Apple silicon**. The [Homebrew cask](https://github.com/shreeve/homebrew-tap/blob/main/Casks/pairsync.rb) installs rsync 3. The [direct download](https://github.com/shreeve/pairsync/releases/tag/v0.8.1) includes the signed, notarized disk image and a separate SHA-256 checksum.

### Browsing and review

- Jump to either pane with ⌘1 or ⌘2. Use the arrow keys to move the cursor, Space to select and Return to open folders. A long folder takes one Tab stop.
- The SSH editor distinguishes an invalid address, failed lookup, unknown host key, changed host identity and failed login. **Details** shows the original SSH message.
- Preview headings and confirmation buttons include the scope and risks for assistive technologies. Cancel returns keyboard focus to the relevant preview or undo button.
- Filtering runs off the main thread. The live log formats visible rows as needed while retaining up to 10,000 lines.
- A packaged-window test exercises keyboard shortcuts, cancellation, transfers and restoration with temporary files. It also supports an optional SSH source and a 10,000-file local run.

## 0.8.0 · Development build

### Recoverable synchronization

- Before Force, Slurp or Undo writes to the destination, PairSync saves affected files in a private, dated folder on this Mac and verifies the copy by checksum.
- **Sync → Undo Last Sync…** previews a restore of the latest verified sync, including after a restart. It restores displaced items and removes the sync’s additions. Changed files, folder access and missing recovery data stop an unsafe undo.
- **Sync → Show Recovery Files** opens the saved versions for manual recovery after conflicts, interruptions and older transfers. The app keeps dated copies until you remove them.
- Recovery supports local transfers, pushes and pulls over SSH, hidden files, literal wildcard names and file-to-folder replacements. Legacy remote deletion messages now preserve accented names and line breaks.
- Release builds with notarization check Apple's acceptance, staple and validate both the DMG and standalone app, and run system distribution checks.

## 0.7.0 · Development build

### Sync behavior

- Every Force and Slurp action now starts with a searchable, itemized preview. Keyboard shortcuts and selected items follow the same confirmation flow. The preview shows the exact hosts, paths, scope and counts, with deletions and type replacements first.
- Force mirrors the chosen scope and may delete extra entries. Slurp keeps unrelated entries and can overwrite matching paths. An optional checksum comparison detects same-size files with matching modification times.
- Both modes guard against self-copies and unsafe overlap, including ancestor paths, symlinks, filesystem case aliases and SSH connections back to this Mac. Confirmation checks for changed folders, affected files and proposed actions.
- Large selections use a NUL-delimited file list. A lost selection no longer expands to the entire folder after a failed refresh or visibility change.
- Force uses supported rsync options. A selected directory mirrors recursively while leaving its top-level siblings alone. The local client supports both newer rsync servers and Apple's built-in rsync on the remote Mac.
- Local context-menu removals go to the Trash. Remote removals are permanent. Both check the original item and directory again at confirmation.

### Browsing and controls

- Explicit direction choices, pane roles and full endpoint paths clarify where changes will land.
- Show hidden files with ⇧⌘. or from View. Selection shortcuts for deselecting all are now ⇧⌘N and ⌥⌘N. Press Return in the SSH field to connect.
- Folder links open locally and remotely. Hidden-only folders are distinguished from empty or unreadable folders. Loading, connecting and failed panes block sync.
- Shared SSH connections, rsync-based listings and safe path handling support large folders, Unicode, spaces, quotes, wildcards and line breaks. File names use Finder-style sorting and dates use the local display format.
- The live log marks omitted lines independently of the complete preview. Cancellation waits for subprocess cleanup. Partial transfers show a warning and refresh the destination.
- Settings show the current app version, installed rsync and shortcuts. System, Light and Dark appearances apply to native controls.

### Development and distribution

- Requires Apple Silicon, macOS 27 or later, and Homebrew or MacPorts rsync 3 on this Mac. Source builds use Swift 6.
- Includes regression tests for the UI, process lifecycle, transfer safety, large selections and SSH, plus an optional test on a second Mac.
- App metadata lives in `Resources/Info.plist`. The build verifies the complete signed bundle and optional DMG, with an explicit Developer ID and notarization path.

## 0.6.1
- Detect rsync 3 on remote hosts.

## 0.6.0
- Selection controls; folder sync fixes.
