import SwiftUI

struct SyncControls: View {
    @Environment(Workspace.self) private var workspace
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
                Text("Preview sync").font(.subheadline.weight(.semibold))
                ForEach(SyncMode.allCases, id: \.self) { mode in
                    Button { workspace.preview(mode) } label: {
                        VStack(spacing: 5) {
                            Image(systemName: mode.icon)
                                .font(.title2)
                                .foregroundStyle(mode.tint)
                            Text("\(mode.rawValue) \(workspace.direction.arrow)").font(.body.weight(.semibold))
                            Text(mode == .force ? "Mirror" : "Update")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, minHeight: 72)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.bordered)
                    .accessibilityLabel("Preview \(mode.rawValue) \(workspace.direction.label)")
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
            if plan.mode == .force {
                Label("Force can overwrite files and delete extra items at the destination, bypassing the Trash.",
                      systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
                    .accessibilityIdentifier("folder.warning")
            } else {
                Text("Slurp can overwrite matching files. It keeps unrelated items at the destination.")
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
