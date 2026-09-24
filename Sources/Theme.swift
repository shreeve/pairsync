import Foundation
import SwiftUI

// MARK: - Theme

enum AppTheme: String, CaseIterable {
    case dark = "Dark"
    case light = "Light"
    case system = "System"
}

/// The app's palette. The chosen theme also sets the app's AppKit appearance, so alerts,
/// menus and text fields match, and System follows macOS as it changes.
final class ThemeManager: ObservableObject {
    @Published var theme: AppTheme {
        didSet {
            UserDefaults.standard.set(theme.rawValue, forKey: "appTheme")
            applyAppearance()
        }
    }

    private var appearanceObservation: NSKeyValueObservation?

    init() {
        theme = UserDefaults.standard.string(forKey: "appTheme").flatMap(AppTheme.init) ?? .dark
        applyAppearance()
        appearanceObservation = NSApplication.shared.observe(\.effectiveAppearance) { [weak self] _, _ in
            DispatchQueue.main.async { self?.objectWillChange.send() }
        }
    }

    private func applyAppearance() {
        NSApplication.shared.appearance = switch theme {
        case .dark: NSAppearance(named: .darkAqua)
        case .light: NSAppearance(named: .aqua)
        case .system: nil
        }
    }

    var isDark: Bool {
        switch theme {
        case .dark: return true
        case .light: return false
        case .system: return NSApplication.shared.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        }
    }

    // Background colors
    var bg1: Color { isDark ? Color(r: 0.06, g: 0.06, b: 0.10) : Color(r: 0.96, g: 0.96, b: 0.98) }
    var bg2: Color { isDark ? Color(r: 0.03, g: 0.03, b: 0.06) : Color(r: 0.92, g: 0.92, b: 0.95) }
    var bg3: Color { isDark ? Color(r: 0.09, g: 0.09, b: 0.13) : Color(r: 0.98, g: 0.98, b: 1.0) }
    var bg4: Color { isDark ? Color(r: 0.11, g: 0.11, b: 0.15) : Color(r: 0.94, g: 0.94, b: 0.96) }
    var bg5: Color { isDark ? Color(r: 0.07, g: 0.07, b: 0.10) : Color(r: 0.90, g: 0.90, b: 0.93) }
    var bgHeader: Color { isDark ? Color(r: 0.08, g: 0.08, b: 0.12) : Color(r: 0.95, g: 0.95, b: 0.97) }

    // Text colors
    var text1: Color { isDark ? .white : Color(r: 0.1, g: 0.1, b: 0.12) }
    var text2: Color { isDark ? .white.opacity(0.85) : Color(r: 0.2, g: 0.2, b: 0.25) }
    var text3: Color { isDark ? .white.opacity(0.6) : Color(r: 0.4, g: 0.4, b: 0.45) }
    var textMuted: Color { .secondary }

    // Border/separator colors
    var border1: Color { isDark ? .white.opacity(0.08) : Color(r: 0.85, g: 0.85, b: 0.88) }
    var border2: Color { isDark ? .white.opacity(0.04) : Color(r: 0.90, g: 0.90, b: 0.92) }

    // Hover/selection
    var hoverBg: Color { isDark ? .white.opacity(0.08) : Color(r: 0.0, g: 0.0, b: 0.0).opacity(0.05) }
    var selectedBg: Color { isDark ? .cyan.opacity(0.35) : .cyan.opacity(0.3) }

    // Shadow
    var shadowColor: Color { isDark ? .black.opacity(0.4) : .black.opacity(0.1) }
}

extension Color {
    init(r: Double, g: Double, b: Double) {
        self.init(nsColor: NSColor(red: r, green: g, blue: b, alpha: 1))
    }
}
