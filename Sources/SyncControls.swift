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
                if workspace.source.selectionNeedsReview {
                    Text("Check selection").font(.caption).foregroundStyle(.orange)
                } else if workspace.source.isReady {
                    let count = workspace.source.selection.count
                    Text(count == 0 ? "Entire folder" : "\(count) selected")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(width: 102)
    }
}
