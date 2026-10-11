import Foundation
import dnssd
import Darwin

/// Published branding is a display hint, not proof that an individual message
/// passed DMARC or that a VMC has been validated.
public struct BIMIRecord: Sendable {
    public let logoURL: URL?
    public let certificateURL: URL?
    public init?(_ text: String) {
        var tags: [String: String] = [:]
        for field in text.split(separator: ";") {
            let parts = field.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2 else { return nil }
            let key = parts[0].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard tags[key] == nil else { return nil }
            tags[key] = parts[1].trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard tags["v"] == "BIMI1" else { return nil }
        func url(_ value: String?) -> URL? {
            guard let value, !value.isEmpty, let url = URL(string: value), url.scheme == "https",
                  url.user == nil, url.password == nil, url.fragment == nil,
                  url.port == nil || url.port == 443,
                  let host = url.host, SenderDomain.faviconURL("mail@" + host) != nil else { return nil }
            return url
        }
        logoURL = url(tags["l"]); certificateURL = url(tags["a"])
        guard logoURL != nil || certificateURL != nil else { return nil }
    }
}

public enum BIMIDiscovery {
    public static func record(domain: String) async -> BIMIRecord? {
        guard SenderDomain.faviconURL("mail@" + domain) != nil else { return nil }
        var domains = [domain]
        if let base = PublicSuffixRules.registrableDomain(domain), base != domain { domains.append(base) }
        for domain in domains {
            let records = await Task.detached { txtRecords("default._bimi." + domain) }.value
            let matching = records.compactMap(BIMIRecord.init)
            if matching.count == 1 { return matching[0] }
            if matching.count > 1 { return nil }
            if Task.isCancelled { return nil }
        }
        return nil
    }
    private final class TXTResponse {
        var records: [String] = []
        var done = false
    }
    private static func txtRecords(_ name: String) -> [String] {
        let response = TXTResponse()
        var service: DNSServiceRef?
        let result = DNSServiceQueryRecord(&service, 0, 0, name, 16, 1, { _, flags, _, error, _, _, _, length, bytes, _, context in
            guard let context else { return }
            let response = Unmanaged<TXTResponse>.fromOpaque(context).takeUnretainedValue()
            guard error == kDNSServiceErr_NoError, let bytes else { response.done = true; return }
            let data = Data(bytes: bytes, count: Int(length))
            var offset = 0; var text = Data()
            while offset < data.count {
                let count = Int(data[offset]); offset += 1
                guard count <= data.count - offset else { response.done = true; return }
                text.append(data[offset..<offset + count]); offset += count
            }
            if let value = String(data: text, encoding: .utf8) { response.records.append(value) }
            response.done = flags & UInt32(kDNSServiceFlagsMoreComing) != 0 ? false : true
        }, Unmanaged.passUnretained(response).toOpaque())
        guard result == kDNSServiceErr_NoError, let service else { return [] }
        defer { DNSServiceRefDeallocate(service) }
        let descriptor = DNSServiceRefSockFD(service)
        let deadline = ContinuousClock.now.advanced(by: .seconds(4))
        while !response.done && ContinuousClock.now < deadline {
            var event = pollfd(fd: descriptor, events: Int16(POLLIN), revents: 0)
            let ready = Darwin.poll(&event, 1, 200)
            if ready > 0 && DNSServiceProcessResult(service) != kDNSServiceErr_NoError { break }
            if ready < 0 && errno != EINTR { break }
        }
        return response.records
    }
}

public enum BIMISVG {
    /// Restrict native SVG decoding to self-contained vector artwork. External
    /// entities, scripts, fonts and embedded remote images are never permitted.
    public static func isSafe(_ data: Data) -> Bool {
        guard data.count <= 512_000, let text = String(data: data, encoding: .utf8),
              !text.localizedCaseInsensitiveContains("<!DOCTYPE"),
              !text.localizedCaseInsensitiveContains("<!ENTITY") else { return false }
        let delegate = SVGValidator()
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.delegate = delegate
        return parser.parse() && delegate.valid && delegate.hasSVG
    }
    private final class SVGValidator: NSObject, XMLParserDelegate {
        var valid = true
        var hasSVG = false
        var elements = 0
        var depth = 0
        let allowed: Set<String> = ["svg", "g", "path", "rect", "circle", "ellipse", "line", "polyline", "polygon", "defs", "linearGradient", "radialGradient", "stop", "clipPath", "mask", "title", "desc", "metadata", "use"]
        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String]) {
            elements += 1; depth += 1
            if elements == 1 { hasSVG = name == "svg" }
            guard allowed.contains(name), elements < 20_000, depth <= 64 else { valid = false; parser.abortParsing(); return }
            for (key, value) in attributes {
                let lower = value.lowercased().replacingOccurrences(of: " ", with: "")
                let withoutLocalReferences = lower.replacingOccurrences(of: #"url\(['"]?#[a-z0-9_.:-]+['"]?\)"#, with: "", options: .regularExpression)
                if key.lowercased().hasPrefix("on") || ((key == "href" || key == "xlink:href") && !value.hasPrefix("#"))
                    || withoutLocalReferences.contains("url(") || lower.contains("@import") || lower.contains("javascript:") {
                    valid = false; parser.abortParsing(); return
                }
            }
        }
        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) { depth -= 1 }
    }
}
