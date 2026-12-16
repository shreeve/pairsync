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
                        shortcuts("Preview Force", "⇧⌘F", "⌥⌘F")
                        shortcuts("Preview Slurp", "⇧⌘S", "⌥⌘S")
                        GridRow { Text(""); Text("Left pane"); Text("Right pane") }.foregroundStyle(.secondary)
                        shortcuts("Focus pane", "⌘1", "⌘2")
                        shortcuts("SSH", "⇧⌘K", "⌥⌘K")
                        shortcuts("Select all", "⇧⌘A", "⌥⌘A")
                        shortcuts("Deselect all", "⇧⌘N", "⌥⌘N")
                        shortcuts("Show hidden files", "⇧⌘.", "")
                        shortcuts("Review undo", "⌥⌘Z", "")
                    }
                    Text("Use ↑ and ↓ to move, Space to select, Return to open a folder and ⌘↑ to go up. Escape cancels a review.")
                        .font(.callout).foregroundStyle(.secondary)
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
