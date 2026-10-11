import Foundation
import MailCore
#if os(macOS)
import AppKit
#else
import UIKit
#endif

@MainActor enum SignatureTemplates {
    /// RTF preserves the template marker even on platforms that omit inline images.
    static func restore(_ source: NSAttributedString) -> NSAttributedString {
        var templates: [(NSRange, SignatureProfile)] = []
        source.enumerateAttribute(.link, in: NSRange(location: 0, length: source.length)) { value, range, _ in
            guard let value, let url = URL(string: String(describing: value)), let profile = SignatureProfile.fromEditorMarker(url) else { return }
            var replacement = range
            if range.location > 0, source.attribute(.attachment, at: range.location - 1, effectiveRange: nil) != nil {
                replacement.location -= 1; replacement.length += 1
            }
            templates.append((replacement, profile))
        }
        let output = NSMutableAttributedString(attributedString: source)
        for (range, profile) in templates.reversed() {
            var signature = Signature(accountID: "", name: "", text: profile.text)
            signature.profile = profile
            output.replaceCharacters(in: range, with: SignatureRenderer.render(signature))
        }
        return output
    }
}
