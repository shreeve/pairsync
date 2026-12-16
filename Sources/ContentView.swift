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

    var body: some View {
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
                } label: {
                    Label("Appearance", systemImage: "circle.lefthalf.filled")
                }
                .help("Appearance")

                Button { workspace.showingSettings = true } label: {
                    Label("Settings", systemImage: "gearshape")
                }
                .help("Settings (⌘,)")
                .focused($focus, equals: .settings)
                .disabled(workspace.locked)
            }
        }
        .sheet(isPresented: $workspace.showingSettings, onDismiss: { focus = .settings }) { SettingsSheet() }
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
                ProgressView().controlSize(.small).accessibilityHidden(true)
                Text(workspace.activity.rawValue).fontWeight(.medium).accessibilityIdentifier("activity")
                Text(workspace.progress)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            } else {
                Image(systemName: "arrow.triangle.2.circlepath").foregroundStyle(.secondary).accessibilityHidden(true)
                Text(workspace.status).accessibilityIdentifier("status")
            }
            Spacer()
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
