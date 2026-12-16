import SwiftUI

struct LogPanel: View {
    let log: TransferLog
    @State private var follow = true

    var body: some View {
        VStack(spacing: 0) {
            Divider()
            HStack {
                Label("Sync log", systemImage: "terminal").fontWeight(.medium)
                if log.omitted > 0 {
                    Text("\(log.omitted) earlier lines omitted").foregroundStyle(.secondary)
                }
                Spacer()
                Toggle("Follow output", isOn: $follow)
                    .accessibilityIdentifier("log.follow")
                Button("Clear", action: log.clear).disabled(log.entries.isEmpty)
                    .accessibilityIdentifier("log.clear")
            }
            .controlSize(.small)
            .font(.callout)
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
            Divider()
            LogTable(rows: log.entries, follow: follow)
        }
    }
}

/// Keep the transfer stream out of SwiftUI's row diffing. Only the visible
/// cells need formatting, even when thousands of older entries roll off.
private struct LogTable: NSViewRepresentable {
    let rows: [LogEntry]
    let follow: Bool

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let table = NSTableView()
        table.headerView = nil
        table.style = .plain
        table.usesAutomaticRowHeights = true
        table.selectionHighlightStyle = .none
        table.addTableColumn(NSTableColumn(identifier: .init("message")))
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        table.delegate = context.coordinator
        table.dataSource = context.coordinator
        table.setAccessibilityIdentifier("log.entries")
        table.setAccessibilityLabel("Transfer log")
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.documentView = table
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let table = scroll.documentView as? NSTableView else { return }
        let old = context.coordinator.rows
        if rows.last?.id != old.last?.id {
            context.coordinator.rows = rows
            if rows.first?.id == old.first?.id { table.noteNumberOfRowsChanged() }
            else { table.reloadData() }
        }
        if follow, let last = rows.indices.last { table.scrollRowToVisible(last) }
    }

    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate {
        var rows: [LogEntry] = []

        func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

        func tableView(_ table: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
            let id = NSUserInterfaceItemIdentifier("line")
            let label = table.makeView(withIdentifier: id, owner: nil) as? NSTextField
                ?? NSTextField(wrappingLabelWithString: "")
            label.identifier = id
            label.isSelectable = true
            label.font = .monospacedSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
            let entry = rows[row]
            let time = entry.time.formatted(.dateTime.hour().minute().second())
            let line = NSMutableAttributedString(string: time + "  ", attributes: [.foregroundColor: NSColor.secondaryLabelColor])
            line.append(NSAttributedString(string: entry.message, attributes: [
                .foregroundColor: entry.isError ? NSColor.systemRed : NSColor.labelColor
            ]))
            label.attributedStringValue = line
            return label
        }
    }
}
