import SwiftUI

/// Search the escaped names people actually see. A newer keystroke cancels
/// the previous pass without touching the immutable plan being reviewed.
struct PreviewFilter: Equatable, Sendable {
    var kind: FileChange.Kind?
    var search = ""
    var isActive: Bool { kind != nil || !search.isEmpty }

    func matching(_ changes: [FileChange]) async throws -> [FileChange] {
        try changes.filter { change in
            try Task.checkCancellation()
            return (kind == nil || kind == change.kind) &&
                   (search.isEmpty || change.displayPath.localizedCaseInsensitiveContains(search))
        }
    }
}

struct PreviewSheet: View {
    @Environment(Workspace.self) private var workspace
    let review: Review
    @State private var filter = PreviewFilter()
    @State private var results: (filter: PreviewFilter, changes: [FileChange])?
    @State private var showSelection = false
    @FocusState private var searching: Bool
    @AccessibilityFocusState private var readingTitle: Bool

    private var preview: SyncPreview { review.preview }
    private var plan: SyncPlan { preview.plan }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                title
                Spacer()
                scope
            }
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
                endpoint("From", plan.source)
                endpoint("To", plan.destination)
                if !preview.changes.isEmpty {
                    GridRow {
                        Text(plan.isUndo ? "Restore" : "Transfer").foregroundStyle(.secondary)
                        Text(preview.transferSummary)
                            .font(.headline.monospacedDigit())
                            .accessibilityIdentifier("review.size")
                            .help("\(preview.transferBytes.formatted()) bytes of file contents. Sparse files may use less disk space. Compression and reuse of existing data can reduce network traffic. Excludes recovery copies.")
                    }
                }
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
                        .accessibilityIdentifier("review.warning")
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
                if !preview.changes.isEmpty && filter.isActive {
                    Text("Filters only change this view. \(applyScope)")
                        .foregroundStyle(.secondary).font(.callout)
                        .accessibilityIdentifier("review.scopeNotice")
                } else {
                    Text("No changes made yet").foregroundStyle(.secondary)
                }
                Spacer()
                Button(preview.changes.isEmpty ? "Close" : "Cancel") { workspace.dismissReview() }
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("review.cancel")
                if !preview.changes.isEmpty {
                    Button(actionTitle,
                           role: preview.hasDestructiveChanges || plan.mode == .mirror ? .destructive : nil) {
                        workspace.apply(review)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(preview.hasDestructiveChanges || plan.mode == .mirror ? .red : .accentColor)
                    .accessibilityIdentifier("review.apply")
                    .accessibilityLabel("\(actionTitle). \(applyScope) \(risk)")
                }
            }
        }
        .padding(22)
        .frame(width: 730, height: 594)
        .task {
            if !preview.changes.isEmpty { searching = true }
            // Let keyboard focus settle before introducing the review to VoiceOver.
            await Task.yield()
            if !Task.isCancelled { readingTitle = true }
        }
        .onKeyPress(keys: ["f"]) { press in
            guard press.modifiers == .command, !preview.changes.isEmpty else { return .ignored }
            searching = true
            return .handled
        }
    }

    private var title: some View {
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
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(summary)
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier("review.title")
        .accessibilityFocused($readingTitle)
    }

    private var applyScope: String {
        preview.changes.count == 1 ? "One change will apply." : "All \(preview.changes.count.formatted()) changes will apply."
    }

    private var risk: String {
        if preview.hasDestructiveChanges { return "Deletions and replacements bypass the Trash." }
        return preview.counts[.update] != nil ? "Matching files will be overwritten." : ""
    }

    private var summary: String {
        let title = plan.isUndo ? "Undo Last Sync" : "\(plan.mode.rawValue) preview. \(plan.direction.label)"
        let counts = FileChange.Kind.allCases.compactMap { kind in
            preview.counts[kind].map { "\(kind.rawValue) \($0.formatted())" }
        }
        if counts.isEmpty { return "\(title). No changes needed." }
        return "\(title). \(plan.scope.label). \(preview.transferSummary). \(counts.joined(separator: ", ")). \(risk)"
    }

    private var actionTitle: String {
        if plan.isUndo { return "Undo Sync" }
        return plan.mode == .mirror ? "Mirror to Destination" : "Update Destination"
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
            Text(label).foregroundStyle(.secondary).accessibilityHidden(true)
            Text(endpoint.label.displayPath).font(.callout.monospaced()).lineLimit(3).truncationMode(.middle)
                .help(endpoint.label.displayPath)
                .accessibilityIdentifier("review.\(label.lowercased())")
                .accessibilityLabel("\(label) \(endpoint.label.displayPath)")
        }
    }

    private var changeList: some View {
        let pending = filter.isActive && results?.filter != filter
        let changes = filter.isActive ? results?.changes ?? [] : preview.changes
        return VStack(spacing: 8) {
            Picker("Show changes", selection: $filter.kind) {
                Text("All \(preview.changes.count)").tag(nil as FileChange.Kind?)
                ForEach(FileChange.Kind.allCases, id: \.self) { kind in
                    if let count = preview.counts[kind] {
                        Text("\(kind.rawValue) \(count)").tag(Optional(kind))
                    }
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .accessibilityIdentifier("review.kinds")
            HStack {
                TextField("Filter paths", text: $filter.search)
                    .textFieldStyle(.roundedBorder)
                    .focused($searching)
                    .accessibilityLabel("Filter paths")
                    .accessibilityHint("Only filters this view. \(applyScope)")
                    .accessibilityIdentifier("review.filter")
                if filter.isActive {
                    Text(pending ? "Filtering…" : "\(changes.count.formatted()) shown")
                        .font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                        .accessibilityIdentifier("review.matches")
                }
            }
            List(changes.indices, id: \.self) { index in
                let change = changes[index]
                HStack(spacing: 12) {
                    Label(change.kind.rawValue, systemImage: change.kind.symbol)
                        .foregroundStyle(change.kind.tint)
                        .frame(width: 104, alignment: .leading)
                    Text(change.displayPath)
                        .lineLimit(1).truncationMode(.middle)
                        .help(change.displayPath).textSelection(.enabled)
                    Spacer()
                    if change.isLink {
                        Text("Link").foregroundStyle(.secondary)
                    } else if change.transfersFile {
                        Text(change.size.formattedFileSize)
                            .foregroundStyle(.secondary)
                    }
                }
                .font(.callout)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(change.kind.rawValue) \(change.displayPath)")
                .accessibilityValue(change.isLink ? "Link" : change.isDirectory ? "Folder" :
                                    change.kind == .delete ? "File" : change.size.formattedFileSize)
                .accessibilityAddTraits(.isStaticText)
            }
            .listStyle(.bordered)
            .accessibilityIdentifier("review.changes")
            .opacity(pending ? 0.4 : 1)
            .accessibilityHidden(pending)
            .overlay {
                if changes.isEmpty && !pending { Text("No matching paths").foregroundStyle(.secondary) }
            }
        }
        .task(id: filter) { [filter] in
            guard filter.isActive else { results = nil; return }
            guard let matches = try? await filter.matching(preview.changes), !Task.isCancelled else { return }
            results = (filter, matches)
        }
    }
}
