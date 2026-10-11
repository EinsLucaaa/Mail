import Foundation

extension SignatureProfile {
    /// Local RTF metadata for the editable signature template; never emitted into MIME.
    public var editorMarker: URL? {
        guard let data = try? JSONEncoder().encode(self), data.count <= 2_000_000 else { return nil }
        let encoded = data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        return URL(string: "mail-signature://profile/" + encoded)
    }
    public static func fromEditorMarker(_ url: URL) -> SignatureProfile? {
        guard url.scheme == "mail-signature", url.host == "profile", url.absoluteString.count <= 3_000_000 else { return nil }
        var encoded = String(url.path.dropFirst()).replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        encoded += String(repeating: "=", count: (4 - encoded.count % 4) % 4)
        guard let data = Data(base64Encoded: encoded) else { return nil }
        return try? JSONDecoder().decode(Self.self, from: data)
    }
    public func cardHTML(photoSource: String? = nil, phoneLabel: String = "Phone", addressLabel: String = "Address") -> String {
        func escape(_ value: String) -> String {
            value.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
        }
        func linked(_ value: String, url: URL?) -> String {
            guard let url else { return escape(value) }
            return "<a href=\"\(escape(url.absoluteString))\" style=\"color:#30466a;text-decoration:underline\">\(escape(value))</a>"
        }
        let mail = email.contains(where: { $0.isWhitespace }) ? nil : URL(string: "mailto:" + email)
        let phoneDigits = phone.filter { $0.isNumber || $0 == "+" }
        var contacts: [String] = []
        if !phone.isEmpty { contacts.append("<b>\(escape(phoneLabel)):</b> " + linked(phone, url: URL(string: "tel:" + phoneDigits))) }
        if !email.isEmpty { contacts.append("<b>Mail:</b> " + linked(email, url: mail)) }
        if !address.isEmpty { contacts.append("<b>\(escape(addressLabel)):</b> " + escape(address)) }
        if !website.isEmpty { contacts.append(linked(website, url: Self.safeLink(website))) }
        if let url = Self.safeLink(linkedIn) { contacts.append("<a href=\"\(escape(url.absoluteString))\" style=\"color:#30466a;text-decoration:none;font-weight:bold\">in · LinkedIn</a>") }
        let image = photoSource.map { "<img src=\"\(escape($0))\" alt=\"\(escape(fullName))\" width=\"120\" height=\"120\" style=\"display:block;object-fit:cover;margin:0 auto 10px\">" } ?? ""
        return """
        <div style="background:#ffffff;color:#454545;padding:14px;font-family:Arial,sans-serif;font-size:12px;line-height:1.5;max-width:460px">
        \(closing.isEmpty ? "" : "<div style=\"color:#30466a;font-size:16px;font-weight:bold;margin-bottom:18px\">\(escape(closing))</div>")
        <table role="presentation" cellpadding="0" cellspacing="0" border="0" style="width:100%;border-collapse:collapse"><tr>
        <td valign="top" style="width:140px;padding-right:12px;text-align:center">\(image)<div style="font-weight:bold;font-size:15px">\(escape(fullName))</div><div style="color:#737373">\(escape(title))</div><div style="color:#737373">\(escape(company))</div></td>
        <td valign="middle" style="border-left:1px solid #b9b9b9;padding-left:12px;overflow-wrap:anywhere">\(contacts.joined(separator: "<br>"))</td>
        </tr></table></div>
        """
    }
}
