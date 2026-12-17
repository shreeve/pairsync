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

    private var changes: [FileChange] {
        filter.isActive ? results?.changes ?? preview.changes : preview.changes
    }
    private var pending: Bool { filter.isActive && results?.filter != filter }
    private var count: Int { preview.changes.count }
    private var changeCount: String { count == 1 ? "1 change" : "\(count.formatted()) changes" }
    private var destructive: Bool { preview.hasDestructiveChanges || plan.isUndo }

    var body: some View {
        Group {
            if preview.changes.isEmpty {
                noChanges
            } else {
                VStack(spacing: 0) {
                    header
                    endpoints
                    filterBar
                    changeList
                    notice
                    footer
                }
                .frame(minWidth: 690, idealWidth: 844, maxWidth: .infinity,
                       minHeight: 492, idealHeight: min(725, 406 + CGFloat(count) * 33), maxHeight: .infinity)
            }
        }
        .foregroundStyle(Ink.text)
        .background(Ink.canvas)
        .task {
            if !preview.changes.isEmpty { searching = true }
            await Task.yield()
            if !Task.isCancelled { readingTitle = true }
        }
        .onKeyPress(keys: ["f"]) { press in
            guard press.modifiers == .command, !preview.changes.isEmpty else { return .ignored }
            searching = true
            return .handled
        }
        .onExitCommand { workspace.dismissReview() }
    }

    private var noChanges: some View {
        VStack(spacing: 15) {
            SheetIcon(symbol: "checkmark.circle", tone: .success, size: 60)
            Text("No changes needed")
                .font(.system(size: 22, weight: .semibold))
                .accessibilityIdentifier("review.title")
                .accessibilityLabel(summary)
                .accessibilityFocused($readingTitle)
            Text("\(plan.scope.label)  ·  \(plan.source.folderName) → \(plan.destination.folderName)")
                .font(.system(size: 15)).lineLimit(2).truncationMode(.middle)
            Text(plan.checksum ? "Compared by checksum." : "Compared by size and modification time.")
                .foregroundStyle(Ink.secondary)
            Button("Done") { workspace.dismissReview() }
                .keyboardShortcut(.defaultAction)
                .accessibilityIdentifier("review.cancel")
                .buttonStyle(ActionStyle())
                .padding(.top, 10)
        }
        .multilineTextAlignment(.center)
        .padding(32)
        .frame(width: 526)
    }

    private var header: some View {
        HStack(spacing: 14) {
            SheetIcon(symbol: plan.isUndo ? "arrow.uturn.backward" : plan.mode.icon,
                      tone: plan.isUndo ? .neutral : plan.mode == .mirror ? .warning : .neutral, size: 42)
            VStack(alignment: .leading, spacing: 5) {
                Text(title)
                    .font(.system(size: 21, weight: .semibold))
                    .accessibilityLabel(summary)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("review.title")
                    .accessibilityFocused($readingTitle)
                HStack(spacing: 6) {
                    Text(preview.transferSummary)
                        .accessibilityIdentifier("review.size")
                        .help("\(preview.transferBytes.formatted()) bytes of file contents. Sparse files may use less disk space. Compression and reuse of existing data can reduce network traffic. Excludes recovery copies.")
                    Text("·  \(changeCount)")
                }
                .font(.system(size: 13)).foregroundStyle(Ink.secondary)
            }
            Spacer()
            scope
        }
        .padding(.horizontal, 26)
        .frame(height: 87)
        .background(ChromeBar())
        .overlay(alignment: .bottom) { Hairline() }
    }

    private var title: String {
        if plan.isUndo { return "Undo Last Sync" }
        if review.intent == .syncNow { return "Review required for \(plan.mode.rawValue)" }
        return "\(plan.mode.rawValue) preview"
    }

    private var applyScope: String {
        count == 1 ? "One change will apply." : "All \(count.formatted()) changes will apply."
    }

    private var risk: String {
        if preview.hasDestructiveChanges {
            var effects = [String]()
            if preview.deletions > 0 {
                effects.append(preview.deletions == 1 ? "1 deletion" : "\(preview.deletions.formatted()) deletions")
            }
            if preview.replacements > 0 {
                effects.append(preview.replacements == 1 ? "1 type replacement" : "\(preview.replacements.formatted()) type replacements")
            }
            return "\(effects.joined(separator: " and ")) in \(plan.destination.folderName). These changes bypass the Trash."
        }
        if plan.isUndo { return "Restore saved items from the last verified sync." }
        if plan.mode == .mirror { return "Matching files can be overwritten. No extra items will be deleted." }
        return "Matching files can be overwritten. Other items stay in \(plan.destination.folderName)."
    }

    private var summary: String {
        let heading = plan.isUndo ? title : "\(title). \(plan.direction.label)"
        let counts = FileChange.Kind.allCases.compactMap { kind in
            preview.counts[kind].map { "\(kind.rawValue) \($0.formatted())" }
        }
        if counts.isEmpty { return "\(heading). No changes needed." }
        return "\(heading). \(plan.scope.label). \(preview.transferSummary). \(counts.joined(separator: ", ")). \(risk)"
    }

    private var actionTitle: String {
        if plan.isUndo { return "Undo Sync" }
        let action = plan.mode == .mirror ? "Mirror" : "Apply"
        if count == 1 { return preview.replacements == 1 ? "Replace Item" : "\(action) 1 Change" }
        return "\(action) All \(count.formatted()) Changes"
    }

    @ViewBuilder private var scope: some View {
        if case .selection(let names) = plan.scope {
            Button { showSelection.toggle() } label: {
                Label(plan.scope.label, systemImage: "square.3.layers.3d").padding(.horizontal, 16)
            }
            .buttonStyle(ToolStyle(tint: Ink.text, height: 34, raised: true))
            .accessibilityIdentifier("review.selection")
            .popover(isPresented: $showSelection) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Selected in \(plan.source.folderName)").fontWeight(.semibold).lineLimit(2)
                    Hairline()
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(names, id: \.self) { name in
                                Text(name.displayPath).lineLimit(1).truncationMode(.middle)
                                    .textSelection(.enabled).help(name.displayPath)
                                    .frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
                            }
                        }
                    }
                    .frame(height: min(240, CGFloat(names.count) * 30))
                }
                .padding(16)
                .frame(width: 310)
            }
        } else if let point = review.undo {
            Label(point.created.formatted(date: .abbreviated, time: .shortened), systemImage: "clock.arrow.circlepath")
                .foregroundStyle(Ink.secondary)
        } else {
            Label(plan.scope.label, systemImage: "folder")
                .padding(.horizontal, 16).frame(height: 34).raisedCapsule()
        }
    }

    private var endpoints: some View {
        let forward = plan.isUndo || plan.direction == .leftToRight
        return HStack(spacing: 26) {
            endpoint(source: forward)
            Image(systemName: forward ? "arrow.right" : "arrow.left")
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(Ink.link)
                .accessibilityLabel(forward ? "Left to right" : "Right to left")
            endpoint(source: !forward)
        }
        .padding(.horizontal, 26)
        .frame(height: 70)
        .overlay(alignment: .bottom) { Hairline().padding(.horizontal, 26) }
    }

    private func endpoint(source: Bool) -> some View {
        let endpoint = source ? plan.source : plan.destination
        let role = plan.isUndo ? (source ? "Recovery" : "Restore to") : (source ? "Source" : "Destination")
        return HStack(spacing: 12) {
            FileIcon(size: 36)
            VStack(alignment: .leading, spacing: 4) {
                Text("\(role) · \(endpoint.host?.name.displayPath ?? "This Mac")")
                    .font(.system(size: 12, weight: .semibold)).foregroundStyle(Ink.secondary)
                Text(endpoint.dir.displayPath).font(.system(size: 14, weight: .semibold))
                    .textSelection(.enabled)
            }
            .lineLimit(1).truncationMode(.middle)
            .accessibilityElement(children: .ignore)
            .accessibilityIdentifier(source ? "review.from" : "review.to")
            .accessibilityLabel("\(role) \(endpoint.label.displayPath)")
            .help(endpoint.label.displayPath)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var filterBar: some View {
        HStack(spacing: 14) {
            Picker("Show changes", selection: $filter.kind) {
                Text("All \(count)").tag(nil as FileChange.Kind?)
                ForEach(FileChange.Kind.allCases, id: \.self) { kind in
                    if let total = preview.counts[kind] {
                        Text("\(kind.rawValue) \(total)").tag(Optional(kind))
                    }
                }
            }
            .pickerStyle(.segmented).labelsHidden()
            .controlFocus(radius: 16)
            .accessibilityIdentifier("review.kinds")
            Spacer(minLength: 0)
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                TextField("Filter paths", text: $filter.search)
                    .textFieldStyle(.plain)
                    .focused($searching)
                    .accessibilityLabel("Filter paths")
                    .accessibilityHint("Only filters this view. \(applyScope)")
                    .accessibilityIdentifier("review.filter")
                if filter.isActive {
                    Text(pending ? "Filtering…" : "\(changes.count.formatted()) shown")
                        .font(.system(size: 12).monospacedDigit())
                        .accessibilityIdentifier("review.matches")
                } else {
                    Text("⌘F").font(.caption).accessibilityHidden(true)
                }
            }
            .lineLimit(1)
            .padding(.horizontal, 12)
            .frame(minWidth: 146, idealWidth: 216, maxWidth: 216, minHeight: 32)
            .foregroundStyle(Ink.secondary)
            .background(Ink.surface, in: .capsule)
            .overlay { Capsule(style: .circular).strokeBorder(Ink.edge) }
            .overlay { FocusOutline(active: searching, radius: 16, inset: 0) }
        }
        .padding(.horizontal, 26)
        .frame(height: 58)
    }

    private var changeList: some View {
        let visible = changes
        return List(visible.indices, id: \.self) { index in
            let change = visible[index]
            ChangeRow(change: change, undo: plan.isUndo, alternate: !index.isMultiple(of: 2))
                .listRowInsets(EdgeInsets())
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
        }
        .environment(\.defaultMinListRowHeight, 33)
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .padding(.horizontal, 24)
        .accessibilityIdentifier("review.changes")
        .accessibilityHidden(pending)
        .overlay {
            if visible.isEmpty && !pending { Text("No matching paths").foregroundStyle(Ink.secondary) }
        }
        .transaction { $0.animation = nil }
        .task(id: filter) { [filter] in
            guard filter.isActive else { results = nil; return }
            guard let matches = try? await filter.matching(preview.changes), !Task.isCancelled else { return }
            results = (filter, matches)
        }
    }

    private var notice: some View {
        let danger = preview.hasDestructiveChanges
        return HStack(alignment: .top, spacing: 10) {
            Image(systemName: danger ? "exclamationmark.triangle" : "info.circle")
                .foregroundStyle(danger ? Ink.danger : Ink.link)
            VStack(alignment: .leading, spacing: 5) {
                Text(risk).fontWeight(.semibold).foregroundStyle(danger ? Ink.danger : Ink.text)
                    .accessibilityIdentifier("review.warning")
                if plan.isUndo {
                    Text("Restore saved files and remove additions from that sync. Other paths stay in place.")
                } else {
                    if preview.replacements > 0 {
                        Text("Replacing a folder removes its contents. Check each replacement before continuing.")
                    }
                    let scope = plan.scope == .folder ? "Includes hidden files." : "Includes hidden contents of selected folders."
                    Text(scope + (danger ? " Matching files can be overwritten." : ""))
                }
                Text("Affected items are saved on this Mac first." + (plan.checksum ? " Files are compared by checksum." : " Files are compared by size and modification time."))
                    .help(workspace.recovery.root.path)
                if !plan.source.isLocal || !plan.destination.isLocal {
                    Text("Check that the folders don’t overlap on shared storage.")
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .font(.system(size: 13))
        .foregroundStyle(Ink.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 26)
        .padding(.vertical, 16)
    }

    private var footer: some View {
        SheetFooter {
            if filter.isActive {
                Text("\(applyScope) Filters only change this view.")
                    .foregroundStyle(destructive ? Ink.danger : Ink.secondary)
                    .fontWeight(.medium)
                    .accessibilityIdentifier("review.scopeNotice")
            } else {
                Text("No changes made yet").foregroundStyle(Ink.secondary)
            }
            Spacer()
            Button("Cancel") { workspace.dismissReview() }
                .keyboardShortcut(.cancelAction)
                .buttonStyle(ActionStyle(.secondary))
                .accessibilityIdentifier("review.cancel")
            Button(actionTitle, role: destructive ? .destructive : nil) { workspace.apply(review) }
                .buttonStyle(ActionStyle(destructive ? .destructive : .primary))
                .accessibilityIdentifier("review.apply")
                .accessibilityLabel("\(actionTitle). \(applyScope) \(risk)")
        }
    }
}

private struct ChangeRow: View {
    let change: FileChange
    let undo: Bool
    let alternate: Bool

    private var destructive: Bool { change.kind == .delete || change.kind == .replace }
    private var label: String {
        if undo && change.kind == .delete { return "Remove" }
        if undo && (change.kind == .add || change.kind == .update) { return "Restore" }
        return change.kind.rawValue
    }

    var body: some View {
        HStack(spacing: 10) {
            Label(label, systemImage: change.kind.symbol)
                .fontWeight(.semibold).foregroundStyle(change.kind.tint)
                .frame(width: 115, alignment: .leading)
            FileIcon(fileName: change.isDirectory ? nil : change.name, size: 19)
            Text(change.displayPath)
                .lineLimit(1).truncationMode(.middle)
                .help(change.displayPath).textSelection(.enabled)
            Spacer(minLength: 5)
            Text(change.isLink ? "Link" : change.transfersFile ? change.size.formattedFileSize : "—")
                .foregroundStyle(Ink.secondary)
        }
        .font(.system(size: 13))
        .padding(.horizontal, 12)
        .frame(height: 32)
        .background(destructive ? Ink.riskFill : alternate ? Ink.surface : Ink.canvas, in: .rect(cornerRadius: 7))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label) \(change.displayPath)")
        .accessibilityValue(change.isLink ? "Link" : change.isDirectory ? "Folder" :
                            change.kind == .delete ? "File" : change.size.formattedFileSize)
        .accessibilityAddTraits(.isStaticText)
    }
}
