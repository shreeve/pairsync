import Accessibility
import SwiftUI

enum WorkspaceFocus: Hashable {
    case files(Side), address(Side), preview(SyncMode), undo, settings
}

typealias WorkspaceFocusBinding = FocusState<WorkspaceFocus?>.Binding

extension FocusedValues {
    @Entry var paneFocus: WorkspaceFocusBinding?
}

func announce(_ message: String) {
    AccessibilityNotification.Announcement(message).post()
}

struct ContentView: View {
    @Environment(Workspace.self) private var workspace
    @AppStorage("appTheme") private var theme: AppTheme = .system
    @FocusState private var focus: WorkspaceFocus?
    @State private var returnFocus: WorkspaceFocus?

    @ViewBuilder private var mainWindow: some View {
        @Bindable var workspace = workspace
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                FileBrowserPane(side: .left, focus: $focus)
                SyncControls(focus: $focus)
                FileBrowserPane(side: .right, focus: $focus)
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
        .focusedSceneValue(\.paneFocus, $focus)
        .onChange(of: workspace.folderPrompt?.id) {
            if let prompt = workspace.folderPrompt { returnFocus = .preview(prompt.plan.mode) }
        }
        .onChange(of: workspace.filePreview?.id) {
            if let preview = workspace.filePreview { returnFocus = .files(preview.side) }
        }
        .onChange(of: workspace.review?.id) {
            if let review = workspace.review {
                returnFocus = review.undo == nil ? .preview(review.preview.plan.mode) : .undo
            }
        }
        .onChange(of: workspace.deletion?.id) {
            if let deletion = workspace.deletion { returnFocus = .files(deletion.side) }
        }
        .onChange(of: workspace.activity) {
            // Announce milestones once, never a stream of filenames.
            switch workspace.activity {
            case .idle where !workspace.locked: announce(workspace.status)
            case .transferring, .restoring, .stopping: announce(workspace.activity.rawValue)
            default: break
            }
        }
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
                    .pickerStyle(.inline)
                    .labelsHidden()
                } label: {
                    Label("Appearance", systemImage: "circle.lefthalf.filled")
                }
                .help("Appearance")
                .accessibilityIdentifier("appearance")

                Button { workspace.showingSettings = true } label: {
                    Label("Settings", systemImage: "gearshape")
                }
                .help("Settings (⌘,)")
                .focused($focus, equals: .settings)
                .disabled(workspace.locked)
            }
        }
    }

    var body: some View {
        @Bindable var workspace = workspace
        mainWindow
            .sheet(isPresented: $workspace.showingSettings, onDismiss: { focus = .settings }) { SettingsSheet() }
            .sheet(item: Binding(get: { workspace.filePreview }, set: { _ in workspace.dismissFilePreview() }),
                   onDismiss: restoreFocus) { request in
                FilePreviewSheet(request: request)
            }
            .sheet(item: Binding(get: { workspace.folderPrompt }, set: { _ in workspace.dismissFolderPrompt() }),
                   onDismiss: restoreFocus) { prompt in
                FolderPromptView(prompt: prompt)
            }
            .sheet(item: Binding(get: { workspace.review }, set: { _ in workspace.dismissReview() }),
                   onDismiss: restoreFocus) { review in
                PreviewSheet(review: review)
            }
            .sheet(item: Binding(get: { workspace.deletion }, set: { _ in workspace.dismissDeletion() }),
                   onDismiss: restoreFocus) { deletion in
                DeleteSheet(request: deletion)
            }
            .alert("PairSync", isPresented: Binding(get: { workspace.error != nil }, set: { _ in workspace.error = nil })) {
                Button("OK") {}
            } message: {
                Text(workspace.error ?? "")
            }
    }

    private func restoreFocus() {
        if !workspace.locked { focus = returnFocus }
        returnFocus = nil
    }

    private var statusBar: some View {
        HStack(spacing: 10) {
            if workspace.isWorking {
                ProgressView().controlSize(.regular).accessibilityHidden(true)
                ActivityStatus()
            } else {
                Image(systemName: "arrow.triangle.2.circlepath").foregroundStyle(.secondary).accessibilityHidden(true)
                Text(workspace.status).accessibilityIdentifier("status")
                Spacer()
            }
            if workspace.activity.canCancel {
                Button("Cancel", role: .cancel) { workspace.cancel() }
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("cancelTransfer")
            } else if workspace.hasUndo && !workspace.isWorking {
                Button { workspace.undoLastSync() } label: {
                    Label("Undo Last Sync…", systemImage: "arrow.uturn.backward")
                }
                .disabled(workspace.locked)
                .accessibilityIdentifier("undo")
                .focused($focus, equals: .undo)
                .help("Preview the changes needed to undo the last sync")
            }
            Button { workspace.log.isVisible.toggle() } label: {
                Label(workspace.log.isVisible ? "Hide Log" : "Show Log", systemImage: "terminal")
            }
            .accessibilityIdentifier("toggleLog")
        }
        .font(.callout)
        .controlSize(.small)
        .padding(.horizontal, 16)
        .frame(height: 44)
    }
}

private struct ActivityStatus: View {
    @Environment(Workspace.self) private var workspace

    var body: some View {
        let progress = workspace.progress
        VStack(spacing: 5) {
            HStack(spacing: 10) {
                Text(workspace.activity.rawValue)
                    .fontWeight(.medium)
                    .accessibilityIdentifier("activity")
                Text(progress?.item ?? "")
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let progress, progress.total > 0 {
                    Text(progress.label)
                        .monospacedDigit()
                        .accessibilityIdentifier("transfer.bytes")
                }
                Text(workspace.started, style: .timer)
                    .monospacedDigit()
                    .frame(width: 60, alignment: .trailing)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("Elapsed time")
            }
            .lineLimit(1)
            ProgressView(value: progress?.fraction)
                .progressViewStyle(.linear)
                .accessibilityLabel(workspace.activity.rawValue)
        }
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
                .accessibilityAddTraits(.isHeader)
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
                    .accessibilityHint(permanent ? "Permanently deletes this item and its contents. You can’t undo this." : "Moves this item to the Trash.")
            }
        }
        .padding(24)
        .frame(width: 440)
    }
}
