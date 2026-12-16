import SwiftUI

struct SettingsSheet: View {
    @Environment(Workspace.self) private var workspace
    @AppStorage("appTheme") private var theme: AppTheme = .system
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        @Bindable var workspace = workspace
        VStack(spacing: 0) {
            HStack {
                Text("Settings").font(.title2.bold())
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            .padding(18)
            Divider()
            Form {
                Section("Appearance") {
                    Picker("Theme", selection: $theme) {
                        ForEach(AppTheme.allCases, id: \.self) { Text($0.rawValue) }
                    }
                    .pickerStyle(.segmented)
                    Toggle("Show hidden files", isOn: $workspace.showHidden)
                    Text("This affects browsing and Select All. Whole folders always include hidden files.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                Section("Sync") {
                    Toggle("Keep source items selected after a successful sync", isOn: $workspace.keepSelection)
                        .accessibilityIdentifier("settings.keepSelection")
                    Text("By default, checks clear after a verified sync. With nothing selected, PairSync asks before previewing the entire folder.")
                        .font(.callout).foregroundStyle(.secondary)
                    Toggle("Use sparse files", isOn: $workspace.sparseFiles)
                        .accessibilityIdentifier("settings.sparseFiles")
                    Text("Save space by skipping long runs of zeros during sync, recovery and undo. Turn this off for files that reserve disk space in advance.")
                        .font(.callout).foregroundStyle(.secondary)
                    Toggle("Compare file contents by checksum", isOn: $workspace.checksum)
                    Text("Normally rsync checks size and modification time. Checksums also detect same-size edits with matching timestamps, but read both copies.")
                        .font(.callout).foregroundStyle(.secondary)
                    ForEach(SyncMode.allCases, id: \.self) { mode in
                        VStack(alignment: .leading, spacing: 3) {
                            Label(mode.rawValue, systemImage: mode.icon).foregroundStyle(mode.tint)
                            Text(mode.description).font(.callout)
                        }
                    }
                }
                Section("Recovery") {
                    Text("PairSync saves affected destination files on this Mac, including files from SSH hosts. Use Sync → Undo Last Sync to review a restore.")
                    Text("Dated copies stay until you remove them in Finder. Manual deletions outside a sync aren’t saved.")
                        .font(.callout).foregroundStyle(.secondary)
                    Button("Show Recovery Files") { workspace.showRecoveryFiles() }
                }
                Section("Remote connections") {
                    Text("Click SSH and enter user@host or a config alias. Verify the host fingerprint in Terminal before trusting it. PairSync needs a login without password prompts.")
                }
                Section("Keyboard shortcuts") {
                    Grid(alignment: .leading, horizontalSpacing: 32, verticalSpacing: 6) {
                        GridRow { Text(""); Text("Left → right"); Text("Right → left") }.foregroundStyle(.secondary)
                        shortcuts("Preview Mirror", "⇧⌘F", "⌥⌘F")
                        shortcuts("Preview Update", "⇧⌘S", "⌥⌘S")
                        GridRow { Text(""); Text("Left pane"); Text("Right pane") }.foregroundStyle(.secondary)
                        shortcuts("Focus pane", "⌘1", "⌘2")
                        shortcuts("SSH", "⇧⌘K", "⌥⌘K")
                        shortcuts("Select all", "⇧⌘A", "⌥⌘A")
                        shortcuts("Deselect all", "⇧⌘N", "⌥⌘N")
                        shortcuts("Show hidden files", "⇧⌘.", "")
                        shortcuts("Review undo", "⌥⌘Z", "")
                    }
                    Text("Click or press Space to toggle an item. Shift-click or use ⇧↑ and ⇧↓ for a range. Hold ⌘ with Shift to add another range. ⌘A selects all visible items in the focused pane.")
                        .font(.callout).foregroundStyle(.secondary)
                    Text("Double-click or press Return to open a folder or preview a file. ⌘Y opens Quick Look. ⌘↑ goes up a folder. Escape closes the preview.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                if workspace.updates.available {
                    @Bindable var updates = workspace.updates
                    Section("Updates") {
                        Toggle("Check for updates automatically", isOn: $updates.automaticChecks)
                            .accessibilityIdentifier("settings.automaticChecks")
                        Text("When enabled, PairSync checks daily and asks before installing. You can also choose PairSync → Check for Updates…")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                }
                Section("About") {
                    LabeledContent("PairSync", value: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "Development build")
                    if rsyncTool == "/usr/bin/rsync" {
                        Text("Install rsync 3 with Homebrew or MacPorts.").foregroundStyle(.orange)
                    } else {
                        LabeledContent("rsync", value: rsyncTool)
                    }
                }
            }
            .formStyle(.grouped)
        }
        .frame(width: 490, height: 580)
    }

    private func shortcuts(_ action: String, _ left: String, _ right: String) -> some View {
        GridRow {
            Text(action)
            Text(left).font(.body.monospaced())
            Text(right).font(.body.monospaced())
        }
    }
}
