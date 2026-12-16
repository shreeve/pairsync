import SwiftUI

struct ContentView: View {
    @Environment(Workspace.self) private var workspace
    @AppStorage("appTheme") private var theme: AppTheme = .system

    var body: some View {
        @Bindable var workspace = workspace
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                FileBrowserPane(side: .left)
                SyncControls()
                FileBrowserPane(side: .right)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .frame(minHeight: 360)
            .disabled(workspace.locked)

            if workspace.log.isVisible {
                LogPanel(log: workspace.log)
                    .frame(height: 190)
            }

            Divider()
            statusBar
        }
        .frame(minWidth: 920, minHeight: 520)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Toggle(isOn: $workspace.showHidden) {
                    Label("Show Hidden Files", systemImage: workspace.showHidden ? "eye" : "eye.slash")
                }
                .help("Show hidden files (⇧⌘.)")
                .disabled(workspace.locked)

                Menu {
                    Picker("Appearance", selection: $theme) {
                        ForEach(AppTheme.allCases, id: \.self) { Text($0.rawValue) }
                    }
                } label: {
                    Label("Appearance", systemImage: "circle.lefthalf.filled")
                }
                .help("Appearance")

                Button { workspace.showingSettings = true } label: {
                    Label("Settings", systemImage: "gearshape")
                }
                .help("Settings (⌘,)")
                .disabled(workspace.locked)
            }
        }
        .sheet(isPresented: $workspace.showingSettings) { SettingsSheet() }
        .sheet(item: Binding(get: { workspace.review }, set: { _ in workspace.dismissReview() })) { review in
            PreviewSheet(review: review)
        }
        .sheet(item: Binding(get: { workspace.deletion }, set: { _ in workspace.dismissDeletion() })) { deletion in
            DeleteSheet(request: deletion)
        }
        .alert("PairSync", isPresented: Binding(get: { workspace.error != nil }, set: { _ in workspace.error = nil })) {
            Button("OK") {}
        } message: {
            Text(workspace.error ?? "")
        }
    }

    private var statusBar: some View {
        HStack(spacing: 10) {
            if workspace.isWorking {
                ProgressView().controlSize(.small)
                Text(workspace.activity.rawValue).fontWeight(.medium)
                Text(workspace.progress)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            } else {
                Image(systemName: "arrow.triangle.2.circlepath").foregroundStyle(.secondary)
                Text(workspace.status)
            }
            Spacer()
            if workspace.activity.canCancel {
                Button("Cancel", role: .cancel) { workspace.cancel() }
                    .keyboardShortcut(.cancelAction)
            } else if workspace.hasUndo && !workspace.isWorking {
                Button { workspace.undoLastSync() } label: {
                    Label("Undo Last Sync…", systemImage: "arrow.uturn.backward")
                }
                .disabled(workspace.locked)
                .help("Preview the changes needed to undo the last sync")
            }
            Button { workspace.log.isVisible.toggle() } label: {
                Label(workspace.log.isVisible ? "Hide Log" : "Show Log", systemImage: "terminal")
            }
        }
        .font(.callout)
        .controlSize(.small)
        .padding(.horizontal, 16)
        .frame(height: 38)
    }
}

private struct DeleteSheet: View {
    @Environment(Workspace.self) private var workspace
    let request: Deletion

    var body: some View {
        let permanent = request.endpoint.host != nil
        VStack(alignment: .leading, spacing: 14) {
            Label(permanent ? "Delete permanently?" : "Move to Trash?", systemImage: "trash")
                .font(.title2.bold())
            Text((request.endpoint.label.withSlash + request.item.name).displayPath)
                .font(.body.monospaced())
                .textSelection(.enabled)
            if permanent {
                Text("This will permanently remove the item and any contents from the remote host. You can't undo this.")
            }
            HStack {
                Spacer()
                Button("Cancel") { workspace.dismissDeletion() }.keyboardShortcut(.cancelAction)
                Button(permanent ? "Delete" : "Move to Trash", role: .destructive) { workspace.remove(request) }
            }
        }
        .padding(24)
        .frame(width: 440)
    }
}
