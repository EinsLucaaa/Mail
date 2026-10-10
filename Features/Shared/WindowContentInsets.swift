import SwiftUI
import AppKit

/// Follow the real NSWindow content-layout rectangle, including changing native
/// toolbar/fullscreen geometry. No fixed titlebar heights or custom window chrome.
struct WindowContentInsets: ViewModifier {
    @State private var top: CGFloat = 0
    func body(content: Content) -> some View {
        content.padding(.top, top).background(WindowLayoutProbe { value in if abs(top - value) > 0.5 { top = value } })
    }
}
extension View {
    func mailContentInsets() -> some View { modifier(WindowContentInsets()) }
}
private struct WindowLayoutProbe: NSViewRepresentable {
    let changed: (CGFloat) -> Void
    func makeNSView(context: Context) -> ProbeView { let view = ProbeView(); view.changed = changed; return view }
    func updateNSView(_ view: ProbeView, context: Context) { view.changed = changed; view.reportSoon() }
    static func dismantleNSView(_ view: ProbeView, coordinator: ()) { view.stop() }
    @MainActor final class ProbeView: NSView {
        var changed: ((CGFloat) -> Void)?
        private var observers: [any NSObjectProtocol] = []
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow(); stop()
            if let window {
                window.backgroundColor = .textBackgroundColor
                window.titlebarAppearsTransparent = true
                window.isOpaque = true
                for name in [NSWindow.didResizeNotification, NSWindow.didEnterFullScreenNotification, NSWindow.didExitFullScreenNotification] {
                    observers.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in Task { @MainActor in self?.reportSoon() } })
                }
            }
            reportSoon()
        }
        override func layout() { super.layout(); reportSoon() }
        func stop() { observers.forEach { NotificationCenter.default.removeObserver($0) }; observers.removeAll() }
        func reportSoon() {
            Task { @MainActor [weak self] in
                guard let self, let window = self.window else { return }
                let rect = self.convert(self.bounds, to: nil)
                self.changed?(max(0, rect.maxY - window.contentLayoutRect.maxY))
            }
        }
    }
}

/// A neutral surface shared by every app window and its presented sheets.
struct MailSurface: ViewModifier {
    func body(content: Content) -> some View {
        content.background(Color(nsColor: .textBackgroundColor))
            .buttonStyle(.plain)
            .tint(Color(nsColor: .secondaryLabelColor))
            .toolbarBackground(Color(nsColor: .textBackgroundColor), for: .windowToolbar)
            .toolbarBackground(.visible, for: .windowToolbar)
    }
}
extension View {
    func mailSurface() -> some View { modifier(MailSurface()) }
}
