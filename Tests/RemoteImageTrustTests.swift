import Foundation
import Testing
@testable import MailCore

@Suite("Remote image domain trust") struct RemoteImageTrustTests {
    @Test func domainRuleAppliesToMessagesAndSubdomains() {
        var rules = RemoteImageTrust()
        #expect(!rules.allows(sender: "First <first@system.example.com>"))
        let added = rules.trust(sender: "First <first@system.example.com>"); #expect(added)
        #expect(rules.domains == ["example.com"])
        #expect(rules.allows(sender: "other@example.com"))
        #expect(rules.allows(sender: "other@mail.example.com"))
        #expect(!rules.allows(sender: "attacker@evil-example.com"))
        #expect(!rules.allows(sender: "attacker@example.com.evil.org"))
        #expect(RemoteImageTrust(serialized: rules.serialized) == rules)
        rules.revoke("example.com")
        #expect(!rules.allows(sender: "other@example.com"))
    }
    @Test func publicAndPrivateSuffixBoundariesStaySeparate() {
        var rules = RemoteImageTrust()
        let ukAdded = rules.trust(sender: "mail@news.example.co.uk"); #expect(ukAdded)
        #expect(rules.domains.contains("example.co.uk"))
        #expect(!rules.allows(sender: "mail@other.co.uk"))
        let tenantAdded = rules.trust(sender: "mail@tenant.github.io"); #expect(tenantAdded)
        #expect(!rules.allows(sender: "mail@other.github.io"))
        let invalid = RemoteImageTrust(serialized: #"["co.uk","github.io","*.com","localhost","example.com\ninvalid"]"#)
        #expect(invalid.domains.isEmpty)
        let invalidAdded = rules.trust(sender: "mail@example.com\nInjected"); #expect(!invalidAdded)
        #expect(RemoteImageTrust(serialized: "invalid").domains.isEmpty)
    }
}
