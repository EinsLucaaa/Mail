import AppKit
import SwiftUI
import MailCore

@MainActor enum SignatureRenderer {
    static func render(_ signature: Signature) -> NSAttributedString {
        guard let profile = signature.profile else { return NSAttributedString(string: signature.text, attributes: [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.labelColor]) }
        if profile.style == "professional", let marker = profile.editorMarker {
            let renderer = ImageRenderer(content: SignatureCardView(profile: profile)); renderer.scale = 2
            if let image = renderer.nsImage {
                let attachment = NSTextAttachment(); attachment.image = image
                attachment.bounds = CGRect(origin: .zero, size: CGSize(width: 360, height: image.size.height))
                let output = NSMutableAttributedString(attachment: attachment)
                output.append(NSAttributedString(string: "\u{200b}", attributes: [.link: marker, .font: NSFont.systemFont(ofSize: 1), .foregroundColor: NSColor.clear]))
                return output
            }
        }
        let output = NSMutableAttributedString(string: "")
        func line(_ value: String, bold: Bool = false, link: URL? = nil) {
            guard !value.isEmpty else { return }
            var attributes: [NSAttributedString.Key: Any] = [.font: bold ? NSFont.boldSystemFont(ofSize: 14) : NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.labelColor]
            if let link { attributes[.link] = link }
            output.append(NSAttributedString(string: value + "\n", attributes: attributes))
        }
        line(profile.closing)
        if let data = profile.imagePNG, let image = NSImage(data: data) {
            let attachment = NSTextAttachment(); attachment.image = image
            let wrapper = FileWrapper(regularFileWithContents: data); wrapper.preferredFilename = "signature.png"; attachment.fileWrapper = wrapper
            attachment.bounds = CGRect(x: 0, y: 0, width: 64, height: 64)
            output.append(NSAttributedString(attachment: attachment)); output.append(NSAttributedString(string: "\n"))
        }
        line(profile.fullName, bold: profile.style == "professional")
        line([profile.title, profile.company].filter { !$0.isEmpty }.joined(separator: " · "))
        line(profile.phone)
        line(profile.email, link: URL(string: "mailto:" + profile.email))
        line(profile.website, link: SignatureProfile.safeLink(profile.website))
        line(profile.linkedIn, link: SignatureProfile.safeLink(profile.linkedIn))
        line(profile.address)
        return output
    }
}
