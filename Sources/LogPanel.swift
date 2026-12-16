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
                Button("Clear", action: log.clear).disabled(log.entries.isEmpty)
            }
            .controlSize(.small)
            .font(.callout)
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
            Divider()
            ScrollViewReader { scroller in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 3) {
                        ForEach(log.entries) { entry in
                            HStack(alignment: .top, spacing: 14) {
                                Text(entry.time, format: .dateTime.hour().minute().second())
                                    .foregroundStyle(.secondary)
                                Text(entry.message)
                                    .foregroundStyle(entry.isError ? Color.red : .primary)
                                    .textSelection(.enabled)
                            }
                            .id(entry.id)
                        }
                    }
                    .font(.caption.monospaced())
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                }
                .background(.background)
                .onChange(of: follow ? log.entries.last?.id : nil, initial: true) { _, id in
                    if let id { scroller.scrollTo(id, anchor: .bottom) }
                }
            }
        }
    }
}
