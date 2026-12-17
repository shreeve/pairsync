import SwiftUI

struct SheetIcon: View {
    enum Tone {
        case neutral, warning, danger, success

        var color: Color {
            switch self {
            case .neutral: Ink.link
            case .warning: Ink.caution
            case .danger: Ink.danger
            case .success: Ink.positive
            }
        }

        var fill: Color {
            switch self {
            case .neutral: Ink.selection
            case .warning: Ink.warningFill
            case .danger: Ink.riskFill
            case .success: Ink.successFill
            }
        }
    }

    let symbol: String
    let tone: Tone
    var size: CGFloat = 52

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.45, weight: .medium))
            .foregroundStyle(tone.color)
            .frame(width: size, height: size)
            .background(tone.fill, in: .circle)
            .accessibilityHidden(true)
    }
}

struct SheetFooter<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        HStack(spacing: 12) { content() }
            .padding(.horizontal, 26)
            .frame(height: 74)
            .background(Ink.surface)
            .overlay(alignment: .top) { Hairline() }
    }
}

struct FolderPromptView: View {
    @Environment(Workspace.self) private var workspace
    let prompt: FolderPrompt

    private var plan: SyncPlan { prompt.plan }
    private var quick: Bool { prompt.intent == .syncNow }

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 17) {
                HStack(spacing: 16) {
                    SheetIcon(symbol: "folder", tone: quick ? .warning : .neutral)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(quick ? "Sync the entire folder now?" : "Preview the entire folder?")
                            .font(.system(size: 20, weight: .semibold))
                            .accessibilityAddTraits(.isHeader)
                            .accessibilityIdentifier("folder.title")
                        Text("Sync  ·  \(plan.direction.label)")
                            .foregroundStyle(Ink.secondary)
                    }
                }
                Hairline()
                Text("Nothing is checked. This includes every file and subfolder in the source, including hidden items.")
                    .fixedSize(horizontal: false, vertical: true)
                Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 6) {
                    endpoint("From", plan.source)
                    endpoint("To", plan.destination)
                }
                .font(.system(size: 13))
                .textSelection(.enabled)
                warning
            }
            .font(.system(size: 14))
            .padding(26)
            SheetFooter {
                Spacer()
                Button("Cancel", action: workspace.dismissFolderPrompt)
                    .keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier("folder.cancel")
                    .buttonStyle(ActionStyle(.secondary))
                Button(quick ? "Sync Entire Folder" : "Preview Entire Folder") {
                    workspace.confirmFolder(prompt)
                }
                .buttonStyle(ActionStyle(quick ? .quick : .primary))
                .accessibilityIdentifier("folder.preview")
            }
        }
        .frame(width: 558)
        .foregroundStyle(Ink.text)
        .background(Ink.canvas)
        .onExitCommand(perform: workspace.dismissFolderPrompt)
    }

    private var warning: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Sync can overwrite matching files. Extra items stay unless you choose to delete them in the preview.")
            if quick {
                Text("Overwrites can start immediately. You’ll still need to approve deletions and type replacements.")
                    .fontWeight(.semibold)
            } else {
                Text("You’ll review the changes first.").foregroundStyle(Ink.secondary)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("folder.warning")
    }

    private func endpoint(_ title: String, _ endpoint: SyncEndpoint) -> some View {
        GridRow {
            Text(title).foregroundStyle(Ink.secondary)
            Text(endpoint.label.displayPath)
                .fontWeight(.medium).lineLimit(3).truncationMode(.middle)
                .help(endpoint.label.displayPath)
                .accessibilityIdentifier("folder.\(title.lowercased())")
        }
    }
}

struct DeleteSheet: View {
    @Environment(Workspace.self) private var workspace
    let request: Deletion

    var body: some View {
        let permanent = request.endpoint.host != nil
        let name = request.item.name.displayPath
        let folder = request.item.isDirectory
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 16) {
                    SheetIcon(symbol: "trash", tone: permanent ? .danger : .warning)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(permanent ? "Delete “\(name)” permanently?" : "Move “\(name)” to Trash?")
                            .font(.system(size: 20, weight: .semibold))
                            .lineLimit(3).truncationMode(.middle)
                            .accessibilityAddTraits(.isHeader)
                        Text(request.endpoint.label.displayPath)
                            .lineLimit(3).truncationMode(.middle).foregroundStyle(Ink.secondary)
                    }
                    .textSelection(.enabled)
                    .help(request.item.path.displayPath)
                }
                Hairline()
                if permanent {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(folder ? "This removes the folder and all of its contents." : "This permanently removes the file.")
                            .fontWeight(.semibold).foregroundStyle(Ink.danger)
                        Text("This SSH action bypasses the Trash. PairSync cannot undo it or recover the item.")
                    }
                } else {
                    Text(folder ? "The folder and its contents will move to the Trash. You can restore them in Finder."
                                : "Only this local file will move to the Trash. You can restore it in Finder.")
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(26)
            SheetFooter {
                Spacer()
                Button("Cancel") { workspace.dismissDeletion() }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(ActionStyle(.secondary))
                    .accessibilityIdentifier("delete.cancel")
                Button(permanent ? "Delete Permanently" : "Move to Trash", role: .destructive) {
                    workspace.remove(request)
                }
                .buttonStyle(ActionStyle(.destructive))
                .accessibilityIdentifier("delete.confirm")
                .accessibilityHint(permanent ? "This action cannot be undone." : "Restore the item from the Trash in Finder.")
            }
        }
        .font(.system(size: 14))
        .foregroundStyle(Ink.text)
        .frame(width: 544)
        .background(Ink.canvas)
        .onExitCommand(perform: workspace.dismissDeletion)
    }
}

struct CopyPromptView: View {
    @Environment(Workspace.self) private var workspace
    let prompt: CopyPrompt
    @State private var dontAskAgain = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                SheetIcon(symbol: "doc.on.doc", tone: .neutral, size: 44)
                VStack(alignment: .leading, spacing: 5) {
                    let count = prompt.items.count
                    Text(count == 1 ? "Copy 1 new item?" : "Copy \(count.formatted()) new items?")
                        .font(.system(size: 20, weight: .semibold))
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("copy.title")
                    Text("If an item already exists, you’ll review the changes first.")
                        .foregroundStyle(Ink.secondary)
                }
                Spacer()
            }
            .padding(22)
            .background(ChromeBar())
            VStack(alignment: .leading, spacing: 6) {
                path("From", prompt.plan.source)
                path("To", prompt.plan.destination)
            }
            .padding(.horizontal, 24).padding(.vertical, 14)
            Hairline()
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(prompt.items) { item in
                        HStack(spacing: 10) {
                            FileIcon(fileName: item.isDirectory ? nil : item.name, size: 20)
                            Text(item.name.displayPath).lineLimit(1).truncationMode(.middle)
                                .help(item.name.displayPath)
                            Spacer()
                            Text(item.isDirectory ? "Folder" : item.size.formattedFileSize)
                                .monospacedDigit()
                                .help(item.isDirectory ? "Folder" : item.size.exactFileSize)
                                .accessibilityLabel(item.isDirectory ? "Folder" : item.size.exactFileSize)
                                .foregroundStyle(Ink.secondary)
                        }
                        .frame(height: 32)
                        .accessibilityElement(children: .combine)
                    }
                }
                .padding(.horizontal, 24)
            }
            .frame(height: CGFloat(min(prompt.items.count, 7)) * 32)
            .padding(.vertical, 8)
            .controlFocus()
            SheetFooter {
                Toggle("Don’t ask again for new items", isOn: $dontAskAgain)
                    .toggleStyle(.checkbox).controlFocus()
                    .accessibilityIdentifier("copy.dontAskAgain")
                    .help("Turn confirmation back on in Settings → General.")
                Spacer()
                Button("Cancel", action: workspace.dismissCopyPrompt)
                    .keyboardShortcut(.cancelAction)
                    .buttonStyle(ActionStyle(.secondary))
                    .accessibilityIdentifier("copy.cancel")
                Button("Copy") { workspace.confirmCopy(prompt, dontAskAgain: dontAskAgain) }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(ActionStyle())
                    .accessibilityIdentifier("copy.apply")
            }
        }
        .frame(width: 576)
        .foregroundStyle(Ink.text)
        .background(Ink.canvas)
    }

    private func path(_ label: String, _ endpoint: SyncEndpoint) -> some View {
        HStack {
            Text(label).foregroundStyle(Ink.secondary).frame(width: 38, alignment: .leading)
            Text(endpoint.label.displayPath).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                .help(endpoint.label.displayPath)
                .accessibilityIdentifier("copy.\(label.lowercased())")
            Spacer(minLength: 0)
        }
    }
}
