import Quartz
import SwiftUI

struct FilePreviewSheet: View {
    @Environment(\.dismiss) private var dismiss
    let request: FilePreview
    @State private var confirmed = false
    @State private var file: PreviewFile?
    @State private var failure: String?

    private var asking: Bool { request.needsConsent && !confirmed }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "eye").font(.title2).foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(request.item.name.displayPath)
                        .font(.headline)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(request.item.path.displayPath)
                        .accessibilityIdentifier("quicklook.name")
                    Text("\(request.endpoint.host?.name ?? "This Mac")  ·  \(request.item.size.formattedFileSize)")
                        .font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                Button(file != nil || failure != nil ? "Done" : "Cancel", action: close)
                    .keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier("quicklook.close")
            }
            .padding(16)
            Divider()
            if asking {
                VStack(spacing: 14) {
                    Text("Download \(request.item.size.formattedFileSize) for Quick Look?")
                        .font(.title3.bold())
                    Text("PairSync will remove the temporary copy from this Mac when you close the preview.")
                        .foregroundStyle(.secondary).multilineTextAlignment(.center)
                    Button("Download & Preview") { confirmed = true }
                        .accessibilityIdentifier("quicklook.download")
                }
                .padding(24)
            } else if let failure {
                ContentUnavailableView("Can’t preview this file", systemImage: "eye.slash",
                                       description: Text(failure))
            } else if let file {
                QuickLookView(url: file.url)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ProgressView(request.endpoint.host == nil ? "Opening preview…" : "Downloading a temporary copy…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(width: asking ? 450 : 760, height: asking ? nil : 550)
        .onExitCommand(perform: close)
        .task(id: confirmed) {
            guard !asking else { return }
            do {
                let result = try await request.load(allowLargeDownload: confirmed)
                try Task.checkCancellation()
                file = result
            } catch is CancellationError {
                return
            } catch {
                failure = error.localizedDescription
            }
        }
        .onDisappear { file?.discardTemporaryCopy() }
    }

    private func close() {
        file?.discardTemporaryCopy()
        dismiss()
    }
}

private struct QuickLookView: NSViewRepresentable {
    let url: URL

    func makeNSView(context: Context) -> NSView {
        guard let preview = QLPreviewView(frame: .zero, style: .normal) else {
            return NSTextField(labelWithString: "Quick Look is unavailable.")
        }
        preview.shouldCloseWithWindow = false
        preview.autostarts = false
        preview.previewItem = url as NSURL
        preview.setAccessibilityIdentifier("quicklook.content")
        return preview
    }

    func updateNSView(_ view: NSView, context: Context) {}

    static func dismantleNSView(_ view: NSView, coordinator: ()) {
        (view as? QLPreviewView)?.close()
    }
}
