import SwiftUI

extension EnvironmentValues {
    @Entry var showFocusOutline = false
}

/// Track input only in PairSync. Never move the responder or consume an event.
struct KeyboardFocus: ViewModifier {
    @AppStorage("showKeyboardFocus") private var enabled = false
    @State private var keyboard = false
    @State private var monitor: Any?

    func body(content: Content) -> some View {
        content
            .focusEffectDisabled()
            .environment(\.showFocusOutline, enabled && keyboard)
            .onAppear { updateMonitor() }
            .onChange(of: enabled) { updateMonitor() }
            .onDisappear { stopMonitoring() }
    }

    private func updateMonitor() {
        stopMonitoring()
        guard enabled else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [
            .keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel, .mouseMoved
        ]) { event in
            let fromKeyboard = event.type == .keyDown
            if keyboard != fromKeyboard { keyboard = fromKeyboard }
            return event
        }
    }

    private func stopMonitoring() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        keyboard = false
    }
}

struct FocusOutline: View {
    @Environment(\.showFocusOutline) private var visible
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.appearsActive) private var windowActive
    @Environment(\.isFocused) private var focused
    var active: Bool?
    var radius: CGFloat = 7
    var inset: CGFloat = -3

    var body: some View {
        if visible && windowActive && (active ?? focused) {
            RoundedRectangle(cornerRadius: radius, style: .circular)
                .strokeBorder(Ink.link.opacity(contrast == .increased ? 1 : 0.68),
                              lineWidth: contrast == .increased ? 2 : 1.5)
                .padding(inset)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}

private struct ControlFocus: ViewModifier {
    @FocusState private var focused: Bool
    let radius: CGFloat

    func body(content: Content) -> some View {
        content.focused($focused)
            .overlay { FocusOutline(active: focused, radius: radius) }
    }
}

extension View {
    func controlFocus(radius: CGFloat = 7) -> some View {
        modifier(ControlFocus(radius: radius))
    }
}
