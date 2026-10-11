import SwiftUI

struct MailWelcomeView: View {
    let addAccount: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            Image("MailBrand").resizable().scaledToFit().frame(width: 76, height: 76)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 10) {
                Text("Your mail. Your space.")
                    .font(.system(.largeTitle, design: .rounded, weight: .semibold))
                Text("Connect an account. Read, write and keep your mail on this device.")
                    .font(.body).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Button("Add Account", systemImage: "plus", action: addAccount)
                .buttonStyle(.glass).controlSize(.large)
            Label("Private by design", systemImage: "lock")
                .font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: 380, alignment: .leading)
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(uiColor: .secondarySystemBackground))
    }
}
