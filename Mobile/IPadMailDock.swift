import SwiftUI

/// A single system glass surface. Only the handle owns the drag gesture so
/// dragging never accidentally triggers compose or interferes with scrolling.
struct IPadMailDock: View {
    let canCompose: Bool
    let mailboxes: () -> Void
    let search: () -> Void
    let compose: () -> Void
    let assistant: () -> Void
    let settings: () -> Void
    @AppStorage("ipadMailDockPlacement") private var savedPlacement = "bottom"
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @GestureState private var translation = CGSize.zero

    private enum Placement: String, CaseIterable {
        case bottom, left, right
        var title: LocalizedStringKey {
            switch self {
            case .bottom: "Bottom Center"
            case .left: "Left Edge"
            case .right: "Right Edge"
            }
        }
    }
    private var placement: Placement { Placement(rawValue: savedPlacement) ?? .bottom }
    private var vertical: Bool { placement != .bottom }
    private var dockSize: CGSize { vertical ? CGSize(width: 60, height: 268) : CGSize(width: 268, height: 60) }

    var body: some View {
        GeometryReader { geometry in
            let origin = anchor(in: geometry.size)
            let layout = vertical ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
            layout {
                Image(systemName: "circle.grid.2x2.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: vertical ? 44 : 32, height: vertical ? 32 : 44)
                    .contentShape(.rect)
                    .gesture(drag(in: geometry.size, origin: origin))
                    .accessibilityLabel("Move Navigation Bar")
                    .accessibilityHint("Drag to the left or right edge, or use the position actions.")
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction(named: "Bottom Center") { move(to: .bottom) }
                    .accessibilityAction(named: "Left Edge") { move(to: .left) }
                    .accessibilityAction(named: "Right Edge") { move(to: .right) }
                action("Mailboxes", symbol: "tray.2", perform: mailboxes)
                action("Search", symbol: "magnifyingglass", perform: search)
                action("New Message", symbol: "square.and.pencil", perform: compose).disabled(!canCompose)
                action("Assistant", symbol: "apple.intelligence", perform: assistant)
                action("Settings", symbol: "gearshape", perform: settings)
            }
            .padding(8)
            .buttonStyle(.plain)
            .foregroundStyle(.primary)
            .glassEffect(.regular.interactive(), in: .capsule)
            .contextMenu {
                ForEach(Placement.allCases, id: \.rawValue) { destination in
                    Button { move(to: destination) } label: {
                        Label(destination.title, systemImage: placement == destination ? "checkmark" : "rectangle.3.group")
                    }
                }
            }
            .position(clamped(CGPoint(x: origin.x + translation.width, y: origin.y + translation.height), in: geometry.size))
            .sensoryFeedback(.selection, trigger: savedPlacement)
        }
    }

    private func action(_ title: LocalizedStringKey, symbol: String, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            Label(title, systemImage: symbol).labelStyle(.iconOnly)
                .font(.system(size: 19, weight: .medium))
                .frame(width: 44, height: 44).contentShape(.rect)
        }.accessibilityLabel(title).help(title)
    }
    private func move(to destination: Placement) {
        withAnimation(reduceMotion ? nil : .snappy(duration: 0.28)) { savedPlacement = destination.rawValue }
    }
    private func anchor(in size: CGSize) -> CGPoint {
        switch placement {
        case .bottom: CGPoint(x: size.width / 2, y: size.height - 46)
        case .left: CGPoint(x: 16 + dockSize.width / 2, y: size.height / 2)
        case .right: CGPoint(x: size.width - 16 - dockSize.width / 2, y: size.height / 2)
        }
    }
    private func clamped(_ point: CGPoint, in size: CGSize) -> CGPoint {
        let xInset = min(dockSize.width / 2 + 12, size.width / 2)
        let yInset = min(dockSize.height / 2 + 12, size.height / 2)
        return CGPoint(x: min(max(point.x, xInset), size.width - xInset), y: min(max(point.y, yInset), size.height - yInset))
    }
    private func drag(in size: CGSize, origin: CGPoint) -> some Gesture {
        DragGesture(minimumDistance: 8)
            .updating($translation) { value, state, _ in state = value.translation }
            .onEnded { value in
                let x = origin.x + value.translation.width
                if x < size.width * 0.28 { move(to: .left) }
                else if x > size.width * 0.72 { move(to: .right) }
                else { move(to: .bottom) }
            }
    }
}
