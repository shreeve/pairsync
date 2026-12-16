import SwiftUI

enum AppTheme: String, CaseIterable {
    case system = "System"
    case light = "Light"
    case dark = "Dark"

    @MainActor
    func apply() {
        NSApp.appearance = switch self {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }
}

extension SyncMode {
    var tint: Color { self == .mirror ? .orange : .blue }
}

extension FileChange.Kind {
    var tint: Color {
        switch self {
        case .delete: .red
        case .replace: .orange
        case .update: .blue
        case .add: .green
        case .metadata: .secondary
        }
    }

    var symbol: String {
        switch self {
        case .delete: "minus.circle"
        case .replace: "arrow.triangle.swap"
        case .update: "arrow.triangle.2.circlepath"
        case .add: "plus.circle"
        case .metadata: "info.circle"
        }
    }
}
