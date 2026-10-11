import Foundation
import Testing
@testable import MailCore

@Suite("Signature templates") struct SignatureTests {
    @Test func existingPlainTextSignaturesRemainReadable() throws {
        let data = Data(#"{"id":"old","accountID":"test","name":"Old","text":"Best regards"}"#.utf8)
        let signature = try JSONDecoder().decode(Signature.self, from: data)
        #expect(signature.profile == nil)
        #expect(signature.text == "Best regards")
    }
    @Test func profileAndEmbeddedImagePersist() async throws {
        let repo = try testRepository(); try await repo.saveAccount(testAccount())
        var profile = SignatureProfile(); profile.fullName = "Anna Example"; profile.title = "Engineer"; profile.company = "Example"; profile.email = "anna@example.com"; profile.linkedIn = "https://www.linkedin.com/in/example"; profile.imagePNG = Data([1, 2, 3])
        var signature = Signature(accountID: "test", name: "Professional", text: profile.text); signature.profile = profile
        try await repo.saveSignature(signature)
        let restored = try await repo.signatures()
        #expect(restored == [signature])
        #expect(profile.text.contains("Engineer · Example"))
        #expect(!profile.text.contains("\n\n"))
    }
    @Test func signatureLinksCannotExecuteCode() {
        #expect(SignatureProfile.safeLink("javascript:alert(1)") == nil)
        #expect(SignatureProfile.safeLink("file:///private/tmp/example") == nil)
        #expect(SignatureProfile.safeLink("https://user:password@example.com") == nil)
        #expect(SignatureProfile.safeLink("example.com\nInjected") == nil)
        #expect(SignatureProfile.safeLink("linkedin.com/in/example")?.scheme == "https")
    }
    @Test func cardEscapesUserFieldsAndPreservesLocalMetadata() throws {
        var profile = SignatureProfile(); profile.fullName = "Anna <script>"; profile.email = "anna@example.com"; profile.linkedIn = "javascript:alert(1)"
        let html = profile.cardHTML()
        #expect(html.contains("Anna &lt;script&gt;"))
        #expect(!html.contains("javascript:"))
        #expect(html.contains("<table"))
        let marker = try #require(profile.editorMarker)
        #expect(SignatureProfile.fromEditorMarker(marker) == profile)
        #expect(SignatureProfile.fromEditorMarker(try #require(URL(string: "https://example.com/profile"))) == nil)
    }

}
