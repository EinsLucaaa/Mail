import SwiftUI
import MailCore

@main struct MailMobileApp: App {
    @State private var store = MailStore()
    @Environment(\.scenePhase) private var phase
    @AppStorage("appearance") private var appearance = "system"
    init() {
        if let clientID = Bundle.main.object(forInfoDictionaryKey: "GoogleIOSClientID") as? String, !clientID.isEmpty { UserDefaults.standard.register(defaults: ["googleIOSClientID": clientID]) }
        UserDefaults.standard.register(defaults: ["appearance": "dark", "senderDomainIcons": true, "aiEnabled": true, "aiSummaries": true, "aiActionItems": true, "syncInterval": 120, "undoSendDelay": 10, "blockRemoteImages": true, "dockBadge": true, "composeFontSize": 16, "microsoftIOSRedirectURI": "mailclient-ios://oauth"])
    }
    var body: some Scene {
        WindowGroup {
            MobileMainView().environment(store).tint(.primary)
                .preferredColorScheme(appearance == "dark" ? .dark : appearance == "light" ? .light : nil)
                .task { await store.activate() }
                .onChange(of: phase) { _, phase in
                    Task { if phase == .active { await store.activate() } else if phase == .background { await store.suspend() } }
                }
        }
    }
}
