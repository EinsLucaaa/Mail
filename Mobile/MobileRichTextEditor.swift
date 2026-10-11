import SwiftUI
import UIKit
import MailCore

@MainActor @Observable final class MobileEditorController {
    @ObservationIgnored weak var view: UITextView?
    @ObservationIgnored var changed: (() -> Void)?
    var selectedText: String { guard let view else { return "" }; let range = view.selectedRange; return range.length > 0 ? (view.text as NSString).substring(with: range) : view.text }
    var selectedRange: NSRange { view?.selectedRange ?? NSRange(location: 0, length: 0) }
    func replace(_ text: String, range: NSRange) {
        guard let view, range.location + range.length <= view.attributedText.length else { return }
        let original = NSAttributedString(attributedString: view.attributedText)
        view.undoManager?.registerUndo(withTarget: self) { target in Task { @MainActor in target.view?.attributedText = original; target.changed?() } }
        let content = NSMutableAttributedString(attributedString: view.attributedText)
        let attributes = range.location < content.length ? content.attributes(at: range.location, effectiveRange: nil) : view.typingAttributes
        content.replaceCharacters(in: range, with: NSAttributedString(string: text, attributes: attributes))
        view.attributedText = content; view.selectedRange = NSRange(location: range.location + text.utf16.count, length: 0); changed?()
    }
    func format(_ trait: UIFontDescriptor.SymbolicTraits) {
        guard let view else { return }
        let range = view.selectedRange
        func converted(_ font: UIFont) -> UIFont {
            let current = font.fontDescriptor.symbolicTraits
            let desired = current.contains(trait) ? current.subtracting(trait) : current.union(trait)
            return font.fontDescriptor.withSymbolicTraits(desired).map { UIFont(descriptor: $0, size: font.pointSize) } ?? font
        }
        if range.length == 0 { view.typingAttributes[.font] = converted(view.typingAttributes[.font] as? UIFont ?? .systemFont(ofSize: 16)) }
        else {
            let content = NSMutableAttributedString(attributedString: view.attributedText)
            content.enumerateAttribute(.font, in: range) { value, subrange, _ in content.addAttribute(.font, value: converted(value as? UIFont ?? .systemFont(ofSize: 16)), range: subrange) }
            view.attributedText = content; view.selectedRange = range; changed?()
        }
    }
    func underline() {
        guard let view else { return }; let range = view.selectedRange
        if range.length == 0 { view.typingAttributes[.underlineStyle] = (view.typingAttributes[.underlineStyle] as? Int ?? 0) == 0 ? 1 : 0 }
        else { let content = NSMutableAttributedString(attributedString: view.attributedText); let current = content.attribute(.underlineStyle, at: range.location, effectiveRange: nil) as? Int ?? 0; content.addAttribute(.underlineStyle, value: current == 0 ? 1 : 0, range: range); view.attributedText = content; view.selectedRange = range; changed?() }
    }
    func list() {
        guard let view else { return }; let range = (view.text as NSString).paragraphRange(for: view.selectedRange)
        let value = (view.text as NSString).substring(with: range).components(separatedBy: "\n").map { "• " + $0 }.joined(separator: "\n")
        replace(value, range: range)
    }
    func link(_ url: URL) {
        guard let view, view.selectedRange.length > 0, ["https", "http", "mailto"].contains(url.scheme ?? "") else { return }
        let range = view.selectedRange; let content = NSMutableAttributedString(attributedString: view.attributedText); content.addAttribute(.link, value: url, range: range); view.attributedText = content; view.selectedRange = range; changed?()
    }
    func signature(_ signature: Signature) {
        guard let view else { return }; let content = NSMutableAttributedString(attributedString: view.attributedText)
        content.append(NSAttributedString(string: "\n\n")); content.append(SignatureRenderer.render(signature)); content.append(NSAttributedString(string: "\n", attributes: [.font: UIFont.systemFont(ofSize: 14), .foregroundColor: UIColor.label])); view.attributedText = content; view.typingAttributes = [.font: UIFont.systemFont(ofSize: 16), .foregroundColor: UIColor.label]; changed?()
    }
}
struct MobileRichTextEditor: UIViewRepresentable {
    @Binding var draft: Draft
    let controller: MobileEditorController
    func makeCoordinator() -> Coordinator { Coordinator(draft: $draft, controller: controller) }
    func makeUIView(context: Context) -> UITextView {
        let view = UITextView(); view.font = .preferredFont(forTextStyle: .body); view.textColor = .label; view.backgroundColor = .secondarySystemBackground
        view.adjustsFontForContentSizeCategory = true; view.allowsEditingTextAttributes = true
        view.autocorrectionType = .yes; view.spellCheckingType = .yes
        view.textContainerInset = UIEdgeInsets(top: 16, left: 16, bottom: 16, right: 16)
        view.delegate = context.coordinator; controller.view = view
        controller.changed = { [weak coordinator = context.coordinator] in if let view = coordinator?.controller.view { coordinator?.textViewDidChange(view) } }
        return view
    }
    func updateUIView(_ view: UITextView, context: Context) {
        context.coordinator.draft = $draft
        guard context.coordinator.lastRTF != draft.rtf || context.coordinator.lastText != draft.text else { return }
        if let rtf = draft.rtf, let content = try? NSAttributedString(data: rtf, options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil) { view.attributedText = SignatureTemplates.restore(content) }
        else { view.attributedText = NSAttributedString(string: draft.text, attributes: [.font: UIFont.preferredFont(forTextStyle: .body), .foregroundColor: UIColor.label]) }
        context.coordinator.lastRTF = draft.rtf; context.coordinator.lastText = draft.text
    }
    @MainActor final class Coordinator: NSObject, UITextViewDelegate {
        var draft: Binding<Draft>
        let controller: MobileEditorController
        var lastRTF: Data?
        var lastText = "__initial__"
        init(draft: Binding<Draft>, controller: MobileEditorController) { self.draft = draft; self.controller = controller }
        func textViewDidChange(_ view: UITextView) {
            let result = EmailHTML.export(view.attributedText)
            draft.wrappedValue.text = result.text; draft.wrappedValue.html = result.html
            draft.wrappedValue.rtf = try? view.attributedText.data(from: NSRange(location: 0, length: view.attributedText.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
            draft.wrappedValue.attachments.removeAll { $0.contentID?.hasPrefix("inline-") == true }; draft.wrappedValue.attachments.append(contentsOf: result.images)
            lastRTF = draft.wrappedValue.rtf; lastText = draft.wrappedValue.text
        }
    }
}
@MainActor enum EmailHTML {
    struct Output { var html: String; var text: String; var images: [CachedAttachment] }
    static func escape(_ text: String) -> String { text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;") }
    static func export(_ content: NSAttributedString) -> Output {
        var textOutput = ""
        var html = "<html><body style=\"font-family:-apple-system,Arial,sans-serif\">"; var images: [CachedAttachment] = []
        content.enumerateAttributes(in: NSRange(location: 0, length: content.length)) { attributes, range, _ in
            if let marker = attributes[.link], let url = URL(string: String(describing: marker)), let profile = SignatureProfile.fromEditorMarker(url) {
                var photoSource: String?
                if let data = profile.imagePNG {
                    let id = "inline-\(images.count)"; images.append(CachedAttachment(filename: "signature.png", mimeType: "image/png", size: data.count, contentID: id, data: data)); photoSource = "cid:" + id
                }
                html += profile.cardHTML(photoSource: photoSource, phoneLabel: String(localized: "Phone"), addressLabel: String(localized: "Address"))
                textOutput += profile.text
                return
            }
            textOutput += (content.string as NSString).substring(with: range).replacingOccurrences(of: "\u{fffc}", with: "")
            if attributes[.attachment] != nil, NSMaxRange(range) < content.length,
               let value = content.attribute(.link, at: NSMaxRange(range), effectiveRange: nil),
               let url = URL(string: String(describing: value)), SignatureProfile.fromEditorMarker(url) != nil { return }
            if let attachment = attributes[.attachment] as? NSTextAttachment, let data = attachment.image?.pngData() ?? (attachment.contents ?? attachment.fileWrapper?.regularFileContents).flatMap { UIImage(data: $0)?.pngData() } {
                let id = "inline-\(images.count)"; images.append(CachedAttachment(filename: "image-\(images.count).png", mimeType: "image/png", size: data.count, contentID: id, data: data)); html += "<img src=\"cid:\(id)\" width=\"128\" alt=\"\">"; return
            }
            var text = escape((content.string as NSString).substring(with: range)).replacingOccurrences(of: "\n", with: "<br>")
            if let font = attributes[.font] as? UIFont { if font.fontDescriptor.symbolicTraits.contains(.traitBold) { text = "<strong>\(text)</strong>" }; if font.fontDescriptor.symbolicTraits.contains(.traitItalic) { text = "<em>\(text)</em>" } }
            if (attributes[.underlineStyle] as? Int ?? 0) != 0 { text = "<u>\(text)</u>" }
            if let link = attributes[.link] as? URL, ["https", "http", "mailto"].contains(link.scheme ?? "") { text = "<a href=\"\(escape(link.absoluteString))\">\(text)</a>" }
            html += text
        }
        html += "</body></html>"; return Output(html: html, text: textOutput, images: images)
    }
}
@MainActor enum SignatureRenderer {
    static func render(_ signature: Signature) -> NSAttributedString {
        if let profile = signature.profile, profile.style == "professional", let marker = profile.editorMarker {
            let renderer = ImageRenderer(content: SignatureCardView(profile: profile)); renderer.scale = 2
            if let image = renderer.uiImage {
                let attachment = NSTextAttachment(); attachment.image = image
                attachment.bounds = CGRect(origin: .zero, size: image.size)
                let output = NSMutableAttributedString(attachment: attachment)
                output.append(NSAttributedString(string: "\u{200b}", attributes: [.link: marker, .font: UIFont.systemFont(ofSize: 1), .foregroundColor: UIColor.clear]))
                return output
            }
        }
        let result = NSMutableAttributedString(string: signature.text, attributes: [.font: UIFont.systemFont(ofSize: 14), .foregroundColor: UIColor.label])
        if let data = signature.profile?.imagePNG, let image = UIImage(data: data) {
            let attachment = NSTextAttachment(); attachment.image = image; attachment.bounds = CGRect(x: 0, y: 0, width: 64, height: 64)
            result.append(NSAttributedString(string: "\n")); result.append(NSAttributedString(attachment: attachment))
        }
        return result
    }
}
