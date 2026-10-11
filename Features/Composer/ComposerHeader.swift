import SwiftUI
import MailCore

struct ComposerHeader: View {
    @Binding var draft: Draft
    let accounts: [Account]
    let suggestions: [String]
    let chooseRecipient: (String) -> Void
    @FocusState.Binding var recipientFocused: Bool
    @State private var expandedRecipients = false
    @State private var replyToVisible = false
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                let account = accounts.first { $0.id == draft.accountID }
                if let account { AccountAvatar(account: account, size: 32) }
                else { Image(systemName: "person.crop.circle").frame(width: 32, height: 32) }
                Menu {
                    ForEach(accounts) { candidate in
                        Toggle("\(candidate.name) <\(candidate.email)>", isOn: Binding(get: { draft.accountID == candidate.id }, set: { selected in if selected { draft.accountID = candidate.id } }))
                    }
                } label: {
                    Text(account.map { "\($0.name) <\($0.email)>" } ?? String(localized: "Choose Account"))
                        .font(.callout.weight(.medium))
                }.menuStyle(.borderlessButton).fixedSize().mailGlassSurface().accessibilityLabel("From")
                Spacer()
                Button(expandedRecipients ? "Hide CC/BCC" : "CC / BCC") { expandedRecipients.toggle() }.buttonStyle(.plain).font(.caption.weight(.medium)).foregroundStyle(.secondary)
                Menu {
                    Toggle("Reply-To", isOn: $replyToVisible)
                } label: { Image(systemName: "ellipsis").frame(width: 28, height: 28) }.menuStyle(.borderlessButton).fixedSize().accessibilityLabel("Recipient Options")
            }
            address("To", symbol: "person", text: $draft.to)
            if recipientFocused && !suggestions.isEmpty {
                HStack { Spacer().frame(width: 50)
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(suggestions, id: \.self) { address in Button(address) { chooseRecipient(address) }.buttonStyle(.plain).font(.caption) }
                    }
                }
            }
            if expandedRecipients || !draft.cc.isEmpty || !draft.bcc.isEmpty {
                address("CC", symbol: "person.2", text: $draft.cc)
                address("BCC", symbol: "eye.slash", text: $draft.bcc)
            }
            if replyToVisible || !draft.replyTo.isEmpty { address("Reply-To", symbol: "arrowshape.turn.up.left", text: $draft.replyTo) }
            Divider().padding(.vertical, 2)
            TextField("Subject", text: $draft.subject).font(.system(size: 22, weight: .semibold)).textFieldStyle(.plain).accessibilityLabel("Subject")
        }.padding(24)
    }
    private func address(_ title: String, symbol: String, text: Binding<String>) -> some View {
        HStack(spacing: 12) {
            Label(LocalizedStringKey(title), systemImage: symbol).font(.caption.weight(.medium)).foregroundStyle(.secondary).frame(width: 50, alignment: .leading)
            if title == "To" { TextField("Recipients", text: text).textFieldStyle(.plain).focused($recipientFocused).accessibilityLabel("To") }
            else { TextField(LocalizedStringKey(title), text: text).textFieldStyle(.plain).accessibilityLabel(LocalizedStringKey(title)) }
        }.padding(.vertical, 2)
    }
}
