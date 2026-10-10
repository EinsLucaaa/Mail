import SwiftUI

/// Each action owns one persistent native glass surface. Toolbar items disable
/// their separate shared background so the system does not add a second layer.
struct MailGlassButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.foregroundStyle(.primary)
            .padding(.horizontal, 12).padding(.vertical, 7)
            .contentShape(.capsule)
            .glassEffect(.regular.interactive(), in: .capsule)
            .opacity(isEnabled ? 1 : 0.45)
    }
}
extension View {
    func mailGlassSurface() -> some View { glassEffect(.regular.interactive(), in: .capsule) }
}

struct ReplyStyleTabs: View {
    @Binding var selection: String
    private let styles = [("Short", "short"), ("Friendly", "friendly"), ("Professional", "professional")]
    var body: some View {
        HStack(spacing: 12) {
            ForEach(styles, id: \.1) { title, value in
                Button { selection = value } label: {
                    Text(LocalizedStringKey(title)).font(.caption.weight(selection == value ? .semibold : .regular))
                        .foregroundStyle(selection == value ? .primary : .secondary)
                        .padding(.vertical, 6)
                        .overlay(alignment: .bottom) { if selection == value { Rectangle().fill(.primary).frame(height: 1) } }
                }.buttonStyle(.plain).mailGlassSurface().accessibilityAddTraits(selection == value ? .isSelected : [])
            }
        }.accessibilityElement(children: .contain).accessibilityLabel("Reply Style")
    }
}
