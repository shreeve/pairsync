import SwiftUI

struct PreviewSheet: View {
    @Environment(Workspace.self) private var workspace
    let review: Review
    @State private var filter: FileChange.Kind?
    @State private var search = ""
    @State private var showSelection = false

    private var preview: SyncPreview { review.preview }
    private var plan: SyncPlan { preview.plan }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                if let point = review.undo {
                    Image(systemName: "arrow.uturn.backward").font(.title)
                    Text("Undo Last Sync").font(.title2.bold())
                    Text(point.created.formatted()).foregroundStyle(.secondary)
                } else {
                    Image(systemName: plan.mode.icon).foregroundStyle(plan.mode.tint).font(.title)
                    Text("\(plan.mode.rawValue) preview").font(.title2.bold())
                    Text("· \(plan.direction.label)").foregroundStyle(.secondary)
                }
                Spacer()
                scope
            }
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
                endpoint("From", plan.source)
                endpoint("To", plan.destination)
            }
            .textSelection(.enabled)

            if preview.changes.isEmpty {
                ContentUnavailableView("No changes needed", systemImage: "checkmark.circle",
                                       description: Text("Nothing would be transferred with the current comparison settings."))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                changeList
            }

            VStack(alignment: .leading, spacing: 5) {
                if preview.hasDestructiveChanges {
                    Label("Deletions and replacements bypass the Trash.", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red).fontWeight(.medium)
                }
                if plan.isUndo {
                    Text("Restore saved files and remove items added by that sync. Other paths are excluded.")
                } else {
                    Text(plan.mode.description + " Matching files can be overwritten.")
                    Text(comparisonNote).foregroundStyle(.secondary)
                }
                if !preview.changes.isEmpty {
                    Label("Affected destination files will be saved on this Mac before changes begin.", systemImage: "clock.arrow.circlepath")
                        .help(workspace.recovery.root.path)
                }
                if !plan.source.isLocal || !plan.destination.isLocal {
                    Text("Check that the folders don't overlap on shared storage.").foregroundStyle(.secondary)
                }
            }
            .font(.callout)
            .fixedSize(horizontal: false, vertical: true)

            Divider()
            HStack {
                if !preview.changes.isEmpty && (filter != nil || !search.isEmpty) {
                    Text("Filters only change this view. All \(preview.changes.count) changes will apply.")
                        .foregroundStyle(.secondary).font(.callout)
                } else {
                    Text("No changes made yet").foregroundStyle(.secondary)
                }
                Spacer()
                Button(preview.changes.isEmpty ? "Close" : "Cancel") { workspace.dismissReview() }
                    .keyboardShortcut(.cancelAction)
                if !preview.changes.isEmpty {
                    Button(actionTitle,
                           role: preview.hasDestructiveChanges || plan.mode == .force ? .destructive : nil) {
                        workspace.apply(review)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(preview.hasDestructiveChanges || plan.mode == .force ? .red : .accentColor)
                }
            }
        }
        .padding(22)
        .frame(width: 730, height: 570)
    }

    private var actionTitle: String {
        if plan.isUndo { return "Undo Sync" }
        return plan.mode == .force ? "Mirror to Destination" : "Update Destination"
    }

    private var comparisonNote: String {
        let files = plan.scope == .folder ? "Includes hidden files." : "Includes hidden contents of selected folders."
        return files + (plan.checksum ? " Compares file contents by checksum." : " Compares files by size and modification time.")
    }

    @ViewBuilder private var scope: some View {
        if case .selection(let names) = plan.scope {
            Button(plan.scope.label) { showSelection.toggle() }
                .popover(isPresented: $showSelection) {
                    List(names, id: \.self) { Text($0.displayPath).textSelection(.enabled) }
                        .frame(width: 340, height: 240)
                }
        } else {
            Text(plan.scope.label).fontWeight(.semibold)
        }
    }

    private func endpoint(_ label: String, _ endpoint: SyncEndpoint) -> some View {
        GridRow {
            Text(label).foregroundStyle(.secondary)
            Text(endpoint.label.displayPath).font(.callout.monospaced()).lineLimit(3).truncationMode(.middle)
                .help(endpoint.label.displayPath)
        }
    }

    private var changeList: some View {
        let changes = filter == nil && search.isEmpty ? preview.changes : preview.changes.filter {
            (filter == nil || $0.kind == filter) && (search.isEmpty || $0.path.displayPath.localizedCaseInsensitiveContains(search))
        }
        return VStack(spacing: 8) {
            Picker("Show changes", selection: $filter) {
                Text("All \(preview.changes.count)").tag(nil as FileChange.Kind?)
                ForEach(FileChange.Kind.allCases, id: \.self) { kind in
                    if let count = preview.counts[kind] {
                        Text("\(kind.rawValue) \(count)").tag(Optional(kind))
                    }
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            TextField("Filter paths", text: $search)
                .textFieldStyle(.roundedBorder)
            List(changes.indices, id: \.self) { index in
                let change = changes[index]
                HStack(spacing: 12) {
                    Label(change.kind.rawValue, systemImage: change.kind.symbol)
                        .foregroundStyle(change.kind.tint)
                        .frame(width: 104, alignment: .leading)
                    Text(change.path.displayPath)
                        .lineLimit(1).truncationMode(.middle)
                        .help(change.path.displayPath).textSelection(.enabled)
                    Spacer()
                    if change.isLink {
                        Text("Link").foregroundStyle(.secondary)
                    } else if !change.isDirectory && change.kind != .delete {
                        Text(change.size.formattedFileSize)
                            .foregroundStyle(.secondary)
                    }
                }
                .font(.callout)
            }
            .listStyle(.bordered)
            .overlay {
                if changes.isEmpty { Text("No matching paths").foregroundStyle(.secondary) }
            }
        }
    }
}
