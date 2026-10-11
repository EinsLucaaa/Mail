import Foundation
import AppKit
import Testing
@testable import MailCore

@Suite("Published brand images") struct BrandImageTests {
    @Test func bimiRecordsValidateURLsAndDuplicateTags() {
        #expect(BIMIRecord("v=BIMI1; l=https://example.com/logo.svg; a=https://example.com/mark.pem")?.logoURL?.path == "/logo.svg")
        #expect(BIMIRecord("v=BIMI1; l=http://example.com/logo.svg") == nil)
        #expect(BIMIRecord("v=BIMI1; l=https://user:password@example.com/logo.svg") == nil)
        #expect(BIMIRecord("v=BIMI1; l=https://127.0.0.1/logo.svg") == nil)
        #expect(BIMIRecord("v=BIMI1; l=https://example.com/logo.svg; l=https://other.com/logo.svg") == nil)
        #expect(BIMIRecord("v=BIMI2; l=https://example.com/logo.svg") == nil)
    }
    @Test func safeSelfContainedSVGOnly() {
        #expect(BIMISVG.isSafe(Data(#"<svg xmlns="http://www.w3.org/2000/svg"><path d="M0 0L10 10"/></svg>"#.utf8)))
        for svg in [#"<svg><script>alert(1)</script></svg>"#, #"<svg><image href="https://example.com/pixel"/></svg>"#, #"<!DOCTYPE svg [<!ENTITY x SYSTEM "file:///etc/passwd">]><svg>&x;</svg>"#, #"<svg onload="bad()"/>"#, #"<svg><path fill="url(#local) url(https://example.com/remote)"/></svg>"#] {
            #expect(!BIMISVG.isSafe(Data(svg.utf8)))
        }
    }
    @Test func certificateEmbeddedSVGCanBeDecodedFromGzip() {
        let uri = "data:image/svg+xml;base64,H4sIAAAAAAACE7MpLktXqMjNySu2VcooKSmw0tcvLy/XKzfWyy9K1zcyMDDQB6pQsrMpSCzJUEixVfI1UDDwMTRQMDRQ0rezAUnaAQBg2AlxRAAAAA=="
        #expect(BIMICertificateLogo.decodeImageURI(uri) != nil)
        #expect(BIMICertificateLogo.decodeImageURI("data:image/svg+xml;base64,bad") == nil)
        #expect(BIMICertificateLogo.svg(from: Data("not a certificate".utf8)) == nil)
    }
    @Test(.enabled(if: ProcessInfo.processInfo.environment["MAIL_BIMI_INTEGRATION"] == "1"))
    @MainActor func publicBIMICertificateLoadsThroughNativeDNSAndSVGDecoder() async throws {
        let record = try #require(await BIMIDiscovery.record(domain: "paypal.com"))
        let certificate = try #require(record.certificateURL)
        let (pem, response) = try await URLSession.shared.data(from: certificate)
        #expect((response as? HTTPURLResponse)?.statusCode == 200)
        let svg = try #require(BIMICertificateLogo.svg(from: pem))
        #expect(BIMISVG.isSafe(svg))
        #expect(NSImage(data: svg)?.tiffRepresentation != nil)
    }
    @Test func googlePictureMustBelongToTheVerifiedAccountAndGoogleHost() throws {
        let profile = try JSONDecoder().decode(GoogleAccountProfile.self, from: Data(#"{"email":"me@gmail.com","email_verified":true,"picture":"https://lh3.googleusercontent.com/photo"}"#.utf8))
        #expect(profile.pictureURL(for: "ME@gmail.com") != nil)
        #expect(profile.pictureURL(for: "someone@gmail.com") == nil)
        let spoofed = try JSONDecoder().decode(GoogleAccountProfile.self, from: Data(#"{"email":"me@gmail.com","email_verified":true,"picture":"https://googleusercontent.com.evil.com/photo"}"#.utf8))
        #expect(spoofed.pictureURL(for: "me@gmail.com") == nil)
    }
}
