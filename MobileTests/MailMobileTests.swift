import XCTest
import UIKit
import SwiftUI
import WebKit
import MailCore
@testable import MailMobile

@MainActor final class MailMobileTests: XCTestCase {
    func testHTMLMailExpandsInsideParentScrollWithoutEnablingJavaScript() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        let host = UIHostingController(rootView: HTMLSizingFixture())
        window.rootViewController = host
        window.isHidden = false
        defer { window.isHidden = true; window.rootViewController = nil }
        host.view.layoutIfNeeded()
        func findWebView(_ view: UIView) -> WKWebView? {
            if let web = view as? WKWebView { return web }
            for child in view.subviews { if let web = findWebView(child) { return web } }
            return nil
        }
        var rendered: WKWebView?
        for _ in 0..<100 {
            host.view.layoutIfNeeded()
            if let web = findWebView(host.view), web.bounds.height >= 900 {
                rendered = web; break
            }
            try await Task.sleep(for: .milliseconds(50))
        }
        let web = try XCTUnwrap(rendered, "HTML should expand rather than create an inner scroll viewport")
        XCTAssertFalse(web.scrollView.isScrollEnabled)
        XCTAssertFalse(web.configuration.defaultWebpagePreferences.allowsContentJavaScript)
        XCTAssertGreaterThanOrEqual(web.bounds.height, 900)
    }
    func testBIMISVGUsesAvatarViewportAndCentersWideLogo() async throws {
        let svg = Data("<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 300 100' width='300' height='100'><rect width='300' height='100' fill='#ff0000'/></svg>".utf8)
        let rendered = await MobileSVGRenderer.png(svg)
        let data = try XCTUnwrap(rendered)
        let image = try XCTUnwrap(UIImage(data: data)?.cgImage)
        let width = image.width, height = image.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let bounds: CGRect? = pixels.withUnsafeMutableBytes { bytes in
            guard let context = CGContext(data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            let buffer = bytes.bindMemory(to: UInt8.self)
            var minX = width, minY = height, maxX = -1, maxY = -1
            for y in 0..<height { for x in 0..<width {
                let offset = (y * width + x) * 4
                if buffer[offset] > 200 && buffer[offset + 1] < 50 && buffer[offset + 2] < 50 && buffer[offset + 3] > 200 {
                    minX = min(minX, x); minY = min(minY, y); maxX = max(maxX, x); maxY = max(maxY, y)
                }
            } }
            guard maxX >= minX else { return nil }
            return CGRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1)
        }
        let logo = try XCTUnwrap(bounds)
        XCTAssertEqual(logo.midX / CGFloat(width), 0.5, accuracy: 0.03)
        XCTAssertEqual(logo.midY / CGFloat(height), 0.5, accuracy: 0.03)
        XCTAssertGreaterThan(logo.width / CGFloat(width), 0.95)
        XCTAssertEqual(logo.width / logo.height, 3, accuracy: 0.15)
    }
    func testProfessionalSignatureSurvivesDraftRTFAsLinkedHTMLCard() throws {
        var profile = SignatureProfile()
        profile.fullName = "Anna Example"; profile.title = "Engineer"; profile.company = "Example"
        profile.closing = "Beste Grüße,"; profile.email = "anna@example.com"
        profile.linkedIn = "https://linkedin.com/in/anna"
        let image = UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).image { context in
            UIColor.red.setFill(); context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        }
        profile.imagePNG = image.pngData()
        var signature = Signature(accountID: "test", name: "Professional", text: profile.text); signature.profile = profile
        let content = SignatureRenderer.render(signature)
        let rtf = try content.data(from: NSRange(location: 0, length: content.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
        let restored = try NSAttributedString(data: rtf, options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil)
        let recovered = SignatureTemplates.restore(restored)
        XCTAssertNotNil(recovered.attribute(.attachment, at: 0, effectiveRange: nil))
        let result = EmailHTML.export(recovered)
        XCTAssertTrue(result.html.contains("<table"))
        XCTAssertTrue(result.html.contains("border-left"))
        XCTAssertTrue(result.html.contains("mailto:anna@example.com"))
        XCTAssertTrue(result.html.contains("https://linkedin.com/in/anna"))
        XCTAssertFalse(result.html.contains("mail-signature:"))
        XCTAssertEqual(result.images.count, 1)
        XCTAssertEqual(result.images.first?.data, profile.imagePNG)
        XCTAssertTrue(result.text.contains("Anna Example"))
    }
    func testBundledGoogleOAuthCallbackAndPKCE() throws {
        let bundle = Bundle.main
        XCTAssertEqual(bundle.bundleIdentifier, "dev.lucaaa.mail")
        let id = try XCTUnwrap(bundle.object(forInfoDictionaryKey: "GoogleIOSClientID") as? String)
        XCTAssertTrue(id.hasSuffix(".apps.googleusercontent.com"))
        let scheme = "com.googleusercontent.apps." + id.replacingOccurrences(of: ".apps.googleusercontent.com", with: "")
        let registrations = bundle.object(forInfoDictionaryKey: "CFBundleURLTypes") as? [[String: Any]] ?? []
        XCTAssertTrue(registrations.flatMap { $0["CFBundleURLSchemes"] as? [String] ?? [] }.contains(scheme))
        let configuration = try OAuthPreferences.configuration(for: .googleOAuth)
        XCTAssertEqual(configuration.clientID, id)
        XCTAssertEqual(configuration.redirectURI, scheme + ":/oauthredirect")
        let pkce = try PKCE()
        let url = try pkce.authorizationURL(configuration: configuration)
        let parameters = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        XCTAssertEqual(parameters.first { $0.name == "code_challenge_method" }?.value, "S256")
        XCTAssertEqual(parameters.first { $0.name == "state" }?.value, pkce.state)
        XCTAssertFalse(parameters.contains { $0.name == "client_secret" })
    }
    func testRichTextExportPreservesFormattingAndEscapesContent() {
        let font = UIFont.boldSystemFont(ofSize: 16)
        let content = NSAttributedString(string: "Hello <world> & Grüße", attributes: [.font: font, .underlineStyle: 1])
        let result = EmailHTML.export(content)
        XCTAssertTrue(result.html.contains("<strong>"))
        XCTAssertTrue(result.html.contains("<u>"))
        XCTAssertTrue(result.html.contains("&lt;world&gt; &amp;"))
        XCTAssertEqual(result.text, content.string)
    }
    func testEditorReplacementKeepsFormattingAndUpdatesDraft() {
        let editor = MobileEditorController(); let view = UITextView(); editor.view = view
        view.attributedText = NSAttributedString(string: "Hello world", attributes: [.font: UIFont.boldSystemFont(ofSize: 16)])
        editor.replace("Mail", range: NSRange(location: 6, length: 5))
        XCTAssertEqual(view.text, "Hello Mail")
        XCTAssertTrue((view.attributedText.attribute(.font, at: 6, effectiveRange: nil) as? UIFont)?.fontDescriptor.symbolicTraits.contains(.traitBold) == true)
    }
    func testRealKeychainWriteReadUpdateAndDelete() throws {
        let key = "mobile-test-" + UUID().uuidString; let keychain = KeychainStore()
        defer { try? keychain.remove(key) }
        try keychain.write("test-value", key: key)
        XCTAssertEqual(try keychain.read(key), "test-value")
        try keychain.write("updated", key: key)
        XCTAssertEqual(try keychain.read(key), "updated")
        try keychain.remove(key)
        XCTAssertThrowsError(try keychain.read(key))
    }
    func testInlineImageCreatesMIMEAttachment() throws {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8))
        let image = renderer.image { context in UIColor.systemBlue.setFill(); context.fill(CGRect(x: 0, y: 0, width: 8, height: 8)) }
        let attachment = NSTextAttachment(); attachment.image = image
        let result = EmailHTML.export(NSAttributedString(attachment: attachment))
        XCTAssertEqual(result.images.count, 1)
        XCTAssertTrue(result.html.contains("cid:inline-0"))
        XCTAssertNotNil(result.images.first?.data)
    }
    func testBIMISVGProducesVisibleArtwork() async throws {
        let svg = Data(##"<svg xmlns="http://www.w3.org/2000/svg" width="128" height="128" viewBox="0 0 128 128"><rect width="128" height="128" fill="#ff0000"/></svg>"##.utf8)
        let png = await MobileSVGRenderer.png(svg)
        let data = try XCTUnwrap(png)
        let image = try XCTUnwrap(UIImage(data: data)?.cgImage)
        XCTAssertGreaterThan(image.width, 0)
        let pixels = try XCTUnwrap(image.dataProvider?.data) as Data
        XCTAssertTrue(pixels.contains { $0 > 200 }, "The SVG snapshot should contain visible artwork")
    }
    func testAcceptedDraftCannotBeOverwrittenByComposerDismissal() async {
        let store = MailStore(); var accepted = Draft(accountID: "test"); accepted.status = "accepted"
        store.composeDrafts[accepted.id] = accepted
        var stale = accepted; stale.status = "draft"
        await store.saveDraft(stale)
        XCTAssertEqual(store.composeDrafts[accepted.id]?.status, "accepted")
    }
    func testOfflineDatabaseAndQueuedOperationOnIOS() async throws {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".sqlite").path
        let repo = try MailRepository(path: path)
        let account = Account(id: "test", name: "Test", email: "test@example.com", username: "test@example.com", imapHost: "imap.example.com", smtpHost: "smtp.example.com")
        let folder = Folder(accountID: account.id, name: "INBOX", role: .inbox, uidValidity: 1)
        let message = MailMessage(accountID: account.id, folderID: folder.id, uid: 1, uidValidity: 1, sender: "sender@example.com", recipients: account.email, subject: "Offline")
        try await repo.saveAccount(account); try await repo.saveFolders([folder]); try await repo.upsert([message])
        try await repo.saveBody(MessageBody(text: "Cached invoice"), id: message.id)
        try await repo.enqueue(ids: [message.id], action: .read(true))
        let body = try await repo.body(message.id); let pending = try await repo.pending()
        XCTAssertEqual(body?.text, "Cached invoice"); XCTAssertEqual(pending.count, 1)
        let matches = try await repo.messages(scope: .allInboxes, search: "invoice")
        XCTAssertEqual(matches.count, 1)
    }
}

private struct HTMLSizingFixture: View {
    @State private var height: CGFloat = 100
    var body: some View {
        ScrollView {
            VStack {
                Text("Message header")
                MobileHTMLView(html: "<div style='height:900px'>Long email body</div>", allowRemoteImages: false, contentHeight: $height)
                    .frame(height: height)
            }
        }
    }
}
