import SwiftUI

struct SyncControls: View {
    @Environment(Workspace.self) private var workspace
    @State private var showingComparison = false
    let focus: WorkspaceFocusBinding

    var body: some View {
        VStack(spacing: 20) {
            VStack(spacing: 8) {
                Text("Direction").font(.subheadline.weight(.semibold))
                Picker("Sync direction", selection: Binding(get: { workspace.direction }, set: workspace.chooseDirection)) {
                    ForEach(SyncDirection.allCases.reversed(), id: \.self) { direction in
                        Image(systemName: direction == .leftToRight ? "arrow.right" : "arrow.left")
                            .accessibilityLabel(direction.label)
                            .tag(direction)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .accessibilityIdentifier("direction")
                Text(workspace.direction.label).font(.caption).foregroundStyle(.secondary)
                    .accessibilityIdentifier("directionLabel")
            }

            Divider()

            VStack(spacing: 10) {
                HStack(spacing: 3) {
                    Text("Preview sync").font(.subheadline.weight(.semibold))
                    Button { showingComparison.toggle() } label: {
                        Image(systemName: "questionmark.circle")
                            .frame(width: 18, height: 20)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .keyboardShortcut(showingComparison ? .cancelAction : nil)
                    .accessibilityLabel("Compare Mirror and Update")
                    .accessibilityIdentifier("sync.compare")
                    .help("Compare Mirror and Update")
                    .popover(isPresented: $showingComparison) { SyncModeComparison() }
                }
                ForEach(SyncMode.allCases, id: \.self) { mode in
                    Button { workspace.preview(mode) } label: {
                        VStack(spacing: 5) {
                            Image(systemName: mode.icon)
                                .font(.title2.weight(.semibold))
                                .frame(height: 20)
                                .foregroundStyle(mode.tint)
                            Text("\(mode.rawValue) \(workspace.direction.arrow)").font(.body.weight(.semibold))
                            Text(mode.subtitle)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, minHeight: 72)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.bordered)
                    .accessibilityLabel("Preview \(mode.rawValue). \(workspace.direction.label). \(mode.subtitle).")
                    .accessibilityIdentifier("preview.\(mode.rawValue)")
                    .accessibilityHint(mode.description)
                    .focused(focus, equals: .preview(mode))
                    .help(mode.description)
                    .disabled(!workspace.canPreview)
                }
                if workspace.source.isReady {
                    let count = workspace.source.selection.count
                    Text(count == 0 ? "No selection" : "\(count) selected")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(width: 102)
    }
}

struct SyncModeComparison: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 20) {
                ForEach(SyncMode.allCases, id: \.self) { mode in
                    VStack(alignment: .leading, spacing: 6) {
                        Label {
                            Text(mode.rawValue)
                        } icon: {
                            Image(systemName: mode.icon).foregroundStyle(mode.tint)
                        }
                        .font(.headline)
                        Text(mode.description)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("compare.\(mode.rawValue)")
                }
            }
            Divider()
            Text("Both can overwrite matching files, even newer ones. You’ll review the changes before copying.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("compare.warning")
        }
        .padding(18)
        .frame(width: 408)
    }
}

struct FolderPromptView: View {
    @Environment(Workspace.self) private var workspace
    let prompt: FolderPrompt

    var body: some View {
        let plan = prompt.plan
        VStack(alignment: .leading, spacing: 16) {
            Label("Sync the entire folder?", systemImage: "folder")
                .font(.title2.bold())
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("folder.title")
            Text("Nothing is selected. This will include every file and subfolder in the source, including hidden items.")
                .fixedSize(horizontal: false, vertical: true)
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 8) {
                endpoint("From", plan.source)
                endpoint("To", plan.destination)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 8))
            if plan.mode == .mirror {
                Label("Mirror can overwrite files and delete extra items at the destination, bypassing the Trash.",
                      systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
                    .accessibilityIdentifier("folder.warning")
            } else {
                Text("Update can overwrite matching files. It keeps unrelated items at the destination.")
                    .accessibilityIdentifier("folder.warning")
            }
            HStack {
                Text("You’ll review the changes first.").font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button("Cancel", action: workspace.dismissFolderPrompt)
                    .keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier("folder.cancel")
                Button("Preview Entire Folder") { workspace.confirmFolder(prompt) }
                    .accessibilityIdentifier("folder.preview")
            }
        }
        .padding(22)
        .frame(width: 530)
        .onExitCommand(perform: workspace.dismissFolderPrompt)
    }

    private func endpoint(_ title: String, _ endpoint: SyncEndpoint) -> some View {
        GridRow {
            Text(title).foregroundStyle(.secondary)
            Text(endpoint.label.displayPath)
                .font(.callout.monospaced()).lineLimit(3).truncationMode(.middle)
                .help(endpoint.label.displayPath)
                .accessibilityIdentifier("folder.\(title.lowercased())")
        }
    }
}
