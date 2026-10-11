import SwiftUI
import AppKit
import CryptoKit
import MailCore

@MainActor @Observable final class EditorController {
    weak var textView: NSTextView?
    var writingAction: ((WritingAction) -> Void)?
    func capture(_ action: WritingAction) -> WritingSelection? {
        guard let textView else { return nil }
        let selected = textView.selectedRange()
        let range = selected.length > 0 ? selected : NSRange(location: 0, length: textView.string.utf16.count)
        let text = (textView.string as NSString).substring(with: range)
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return WritingSelection(action: action, text: text, original: textView.string, range: range)
    }
    func apply(_ text: String, selection: WritingSelection, insert: Bool) throws {
        guard let textView, textView.isEditable, textView.string == selection.original else { throw AIError.staleDraft }
        let range = insert ? NSRange(location: NSMaxRange(selection.range), length: 0) : selection.range
        let attributes: [NSAttributedString.Key: Any]
        if let storage = textView.textStorage, storage.length > 0 {
            attributes = storage.attributes(at: min(selection.range.location, storage.length - 1), effectiveRange: nil).filter { $0.key != .attachment && $0.key != .link }
        } else { attributes = textView.typingAttributes }
        // Native insertion records undo and calls the delegate to persist a draft.
        textView.insertText(NSAttributedString(string: insert ? "\n" + text : text, attributes: attributes), replacementRange: range)
    }
    func trait(_ trait: NSFontTraitMask) {
        guard let textView else { return }
        let range = textView.selectedRange()
        if range.length == 0 {
            let font = textView.typingAttributes[.font] as? NSFont ?? .systemFont(ofSize: 14)
            var attributes = textView.typingAttributes
            attributes[.font] = NSFontManager.shared.traits(of: font).contains(trait) ? NSFontManager.shared.convert(font, toNotHaveTrait: trait) : NSFontManager.shared.convert(font, toHaveTrait: trait)
            textView.typingAttributes = attributes
        } else {
            let font = textView.textStorage?.attribute(.font, at: range.location, effectiveRange: nil) as? NSFont ?? .systemFont(ofSize: 14)
            let adding = !NSFontManager.shared.traits(of: font).contains(trait)
            textView.textStorage?.enumerateAttribute(.font, in: range) { value, subrange, _ in
                let current = value as? NSFont ?? .systemFont(ofSize: 14)
                textView.textStorage?.addAttribute(.font, value: adding ? NSFontManager.shared.convert(current, toHaveTrait: trait) : NSFontManager.shared.convert(current, toNotHaveTrait: trait), range: subrange)
            }
            textView.didChangeText()
        }
        textView.window?.makeFirstResponder(textView)
    }
    func appendQuote(_ quote: String) {
        guard let textView else { return }
        let paragraph = NSMutableParagraphStyle(); paragraph.headIndent = 14; paragraph.firstLineHeadIndent = 14
        let value = NSAttributedString(string: "\n\n" + quote, attributes: [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.secondaryLabelColor, .paragraphStyle: paragraph])
        textView.insertText(value, replacementRange: NSRange(location: textView.string.utf16.count, length: 0))
        textView.setSelectedRange(NSRange(location: 0, length: 0))
        textView.typingAttributes = [.font: NSFont.systemFont(ofSize: 14), .foregroundColor: NSColor.labelColor]
    }
    func appendSignature(_ signature: Signature) {
        guard let textView else { return }
        let content = NSMutableAttributedString(string: "\n\n"); content.append(SignatureRenderer.render(signature))
        textView.insertText(content, replacementRange: NSRange(location: textView.string.utf16.count, length: 0))
    }
    func underline() { textView?.underline(nil) }
    func list(numbered: Bool) {
        guard let textView, let storage = textView.textStorage, storage.length > 0 else { return }
        let range = (storage.string as NSString).paragraphRange(for: textView.selectedRange())
        let style = NSMutableParagraphStyle(); style.textLists = [NSTextList(markerFormat: numbered ? .decimal : .disc, options: 0)]
        style.headIndent = 24; style.firstLineHeadIndent = 0
        storage.addAttribute(.paragraphStyle, value: style, range: range); textView.didChangeText()
    }
    func link(_ url: URL) {
        guard let textView, textView.selectedRange().length > 0, ["https", "http", "mailto"].contains(url.scheme?.lowercased() ?? "") else { return }
        textView.textStorage?.addAttribute(.link, value: url, range: textView.selectedRange()); textView.didChangeText()
    }
}
struct RichTextEditor: NSViewRepresentable {
    @Binding var draft: Draft
    let controller: EditorController
    @Environment(\.isEnabled) private var isEnabled
    func makeCoordinator() -> Coordinator { Coordinator(draft: $draft) }
    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView(); scroll.hasVerticalScroller = true; scroll.autohidesScrollers = true
        let text = MailTextView(frame: .zero)
        text.writingAction = { [weak controller] action in controller?.writingAction?(action) }
        text.isRichText = true; text.importsGraphics = true; text.allowsImageEditing = true
        text.isEditable = true; text.isSelectable = true; text.allowsUndo = true
        text.isAutomaticSpellingCorrectionEnabled = true; text.isContinuousSpellCheckingEnabled = true
        text.isAutomaticTextReplacementEnabled = true; text.isAutomaticQuoteSubstitutionEnabled = true
        text.textContainerInset = NSSize(width: 20, height: 20)
        text.isVerticallyResizable = true; text.isHorizontallyResizable = false
        text.autoresizingMask = [.width]; text.textContainer?.widthTracksTextView = true
        text.font = .systemFont(ofSize: CGFloat(UserDefaults.standard.integer(forKey: "composeFontSize") == 0 ? 14 : UserDefaults.standard.integer(forKey: "composeFontSize")))
        text.delegate = context.coordinator; scroll.documentView = text; controller.textView = text
        text.setAccessibilityLabel(String(localized: "Message Body"))
        context.coordinator.load(draft, into: text)
        return scroll
    }
    func updateNSView(_ view: NSScrollView, context: Context) {
        context.coordinator.draft = $draft
        if let text = view.documentView as? NSTextView {
            controller.textView = text; text.isEditable = isEnabled
            if draft.rtf != context.coordinator.lastRTF || (draft.rtf == nil && draft.text != text.string) { context.coordinator.load(draft, into: text) }
        }
    }
    @MainActor final class Coordinator: NSObject, NSTextViewDelegate {
        var draft: Binding<Draft>
        var lastRTF: Data?
        var loading = false
        init(draft: Binding<Draft>) { self.draft = draft }
        func load(_ draft: Draft, into text: NSTextView) {
            loading = true; defer { loading = false }; lastRTF = draft.rtf
            if let rtf = draft.rtf, let content = NSAttributedString(rtf: rtf, documentAttributes: nil) { text.textStorage?.setAttributedString(SignatureTemplates.restore(content)) }
            else { text.string = draft.text }
        }
        func textDidChange(_ notification: Notification) {
            guard !loading, let text = notification.object as? NSTextView, let storage = text.textStorage else { return }
            let output = EmailHTML.export(storage)
            var updated = draft.wrappedValue
            updated.text = output.text; updated.html = output.html
            updated.attachments.removeAll { $0.contentID != nil }; updated.attachments.append(contentsOf: output.images)
            updated.rtf = storage.rtf(from: NSRange(location: 0, length: storage.length), documentAttributes: [:])
            lastRTF = updated.rtf; updated.updated = Date().timeIntervalSince1970; draft.wrappedValue = updated
        }
    }
}
@MainActor enum EmailHTML {
    struct Output { var html: String; var text: String; var images: [CachedAttachment] }
    static func escape(_ value: String) -> String { value.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;") }
    static func export(_ source: NSAttributedString) -> Output {
        var html = "<html><body>"; var text = ""; var images: [CachedAttachment] = []
        let string = source.string as NSString; var location = 0
        while location < source.length {
            let paragraph = string.paragraphRange(for: NSRange(location: location, length: 0))
            let style = source.attribute(.paragraphStyle, at: location, effectiveRange: nil) as? NSParagraphStyle
            let list = style?.textLists.first
            let tag = list == nil ? "p" : "li"
            let listTag = list?.markerFormat == .decimal ? "ol" : "ul"
            if list != nil { html += "<\(listTag)>"; text += listTag == "ol" ? "1. " : "• " }
            html += "<\(tag) style=\"margin:0 0 10px;font-family:-apple-system,Arial,sans-serif\">"
            source.enumerateAttributes(in: paragraph) { attributes, range, _ in
                if let marker = attributes[.link], let url = URL(string: String(describing: marker)), let profile = SignatureProfile.fromEditorMarker(url) {
                    var photoSource: String?
                    if let data = profile.imagePNG {
                        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
                        let id = "image-\(digest)@mail.local"
                        if !images.contains(where: { $0.id == id }) { images.append(CachedAttachment(id: id, filename: "signature.png", mimeType: "image/png", size: data.count, contentID: id, data: data)) }
                        photoSource = "cid:" + id
                    }
                    html += "</\(tag)>" + profile.cardHTML(photoSource: photoSource, phoneLabel: String(localized: "Phone"), addressLabel: String(localized: "Address")) + "<\(tag)>"
                    text += profile.text
                    return
                }
                if attributes[.attachment] != nil, NSMaxRange(range) < source.length,
                   let value = source.attribute(.link, at: NSMaxRange(range), effectiveRange: nil),
                   let url = URL(string: String(describing: value)), SignatureProfile.fromEditorMarker(url) != nil { return }
                if let attachment = attributes[.attachment] as? NSTextAttachment {
                    let data = attachment.fileWrapper?.regularFileContents ?? attachment.image?.tiffRepresentation
                    if let data {
                        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
                        let id = "image-\(digest)@mail.local"
                        let name = attachment.fileWrapper?.preferredFilename ?? "image.tiff"
                        let mime = name.lowercased().hasSuffix("png") ? "image/png" : name.lowercased().hasSuffix("jpg") || name.lowercased().hasSuffix("jpeg") ? "image/jpeg" : "image/tiff"
                        if !images.contains(where: { $0.id == id }) { images.append(CachedAttachment(id: id, filename: name, mimeType: mime, size: data.count, contentID: id, data: data)) }
                        let bounds = attachment.bounds
                        let dimensions = bounds.width > 0 && bounds.height > 0 ? " width=\"\(Int(min(1200, bounds.width)))\" height=\"\(Int(min(1200, bounds.height)))\"" : ""
                        html += "<img src=\"cid:\(id)\" alt=\"\(escape(name))\"\(dimensions)>"; text += "[\(name)]"
                    }
                    return
                }
                let raw = string.substring(with: range).trimmingCharacters(in: .newlines)
                text += raw
                var run = escape(raw).replacingOccurrences(of: "\t", with: "&emsp;")
                if let font = attributes[.font] as? NSFont {
                    let traits = NSFontManager.shared.traits(of: font)
                    if traits.contains(.boldFontMask) { run = "<strong>\(run)</strong>" }
                    if traits.contains(.italicFontMask) { run = "<em>\(run)</em>" }
                }
                if (attributes[.underlineStyle] as? Int ?? 0) != 0 { run = "<u>\(run)</u>" }
                if let link = attributes[.link], let url = URL(string: String(describing: link)), ["https", "http", "mailto"].contains(url.scheme ?? "") { run = "<a href=\"\(escape(url.absoluteString))\">\(run)</a>" }
                html += run
            }
            html += "</\(tag)>"; if list != nil { html += "</\(listTag)>" }; text += "\n"
            location = NSMaxRange(paragraph)
        }
        html += "</body></html>"; return Output(html: html, text: text, images: images)
    }
}


@MainActor final class MailTextView: NSTextView {
    var writingAction: ((WritingAction) -> Void)?
    override func menu(for event: NSEvent) -> NSMenu? {
        guard let menu = super.menu(for: event) else { return nil }
        if isEditable && UserDefaults.standard.bool(forKey: "aiEnabled") {
            menu.addItem(.separator())
            let item = NSMenuItem(title: String(localized: "AI Writing Tools"), action: nil, keyEquivalent: "")
            let submenu = NSMenu()
            for action in WritingAction.allCases {
                let command = NSMenuItem(title: NSLocalizedString(action.rawValue, comment: ""), action: #selector(runWritingAction(_:)), keyEquivalent: "")
                command.target = self; command.representedObject = action.rawValue; submenu.addItem(command)
            }
            item.submenu = submenu; menu.addItem(item)
        }
        return menu
    }
    @objc private func runWritingAction(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let action = WritingAction(rawValue: raw) else { return }
        writingAction?(action)
    }
}
