import Foundation
import Security
import Compression

/// Extracts published artwork, without claiming certificate-chain, CT, or DMARC
/// validation. No verification badge may be based on this extraction alone.
public enum BIMICertificateLogo {
    public static func svg(from document: Data) -> Data? {
        guard document.count <= 512_000, let pem = String(data: document, encoding: .utf8),
              let start = pem.range(of: "-----BEGIN CERTIFICATE-----"),
              let end = pem.range(of: "-----END CERTIFICATE-----", range: start.upperBound..<pem.endIndex),
              let der = Data(base64Encoded: String(pem[start.upperBound..<end.lowerBound]).filter { !$0.isWhitespace }),
              SecCertificateCreateWithData(nil, der as CFData) != nil else { return nil }
        let bytes = Array(der); var count = 0
        guard let nodes = parse(bytes, range: 0..<bytes.count, depth: 0, count: &count),
              let extensionBytes = logotype(in: nodes, bytes: bytes) else { return nil }
        let encoded = Array(extensionBytes); count = 0
        guard let logos = parse(encoded, range: 0..<encoded.count, depth: 0, count: &count),
              let uri = imageURI(in: logos, bytes: encoded) else { return nil }
        return decodeImageURI(uri)
    }
    static func decodeImageURI(_ uri: String) -> Data? {
        let prefix = "data:image/svg+xml;base64,"
        guard uri.hasPrefix(prefix), uri.utf8.count <= 700_000,
              var data = Data(base64Encoded: String(uri.dropFirst(prefix.count))) else { return nil }
        if data.starts(with: [0x1f, 0x8b]) {
            guard let inflated = gunzip(data) else { return nil }; data = inflated
        }
        return BIMISVG.isSafe(data) ? data : nil
    }
    private struct Node {
        let tag: UInt8
        let content: Range<Int>
        let children: [Node]
    }
    private static func parse(_ bytes: [UInt8], range: Range<Int>, depth: Int, count: inout Int) -> [Node]? {
        guard depth <= 32 else { return nil }
        var nodes: [Node] = []; var position = range.lowerBound
        while position < range.upperBound {
            count += 1
            guard count <= 10_000, range.upperBound - position >= 2 else { return nil }
            let tag = bytes[position]; position += 1
            let first = bytes[position]; position += 1
            var length = Int(first)
            if first & 0x80 != 0 {
                let octets = Int(first & 0x7f)
                guard (1...4).contains(octets), octets <= range.upperBound - position else { return nil }
                length = 0
                for _ in 0..<octets { length = (length << 8) | Int(bytes[position]); position += 1 }
            }
            guard length <= range.upperBound - position else { return nil }
            let content = position..<position + length
            let children: [Node]
            if tag & 0x20 != 0 {
                guard let nested = parse(bytes, range: content, depth: depth + 1, count: &count) else { return nil }
                children = nested
            } else { children = [] }
            nodes.append(Node(tag: tag, content: content, children: children)); position += length
        }
        return nodes
    }
    private static func logotype(in nodes: [Node], bytes: [UInt8]) -> Data? {
        let oid: [UInt8] = [0x2b, 0x06, 0x01, 0x05, 0x05, 0x07, 0x01, 0x0c]
        for node in nodes {
            if node.tag == 0x30, let first = node.children.first,
               first.tag == 0x06, Array(bytes[first.content]) == oid,
               let value = node.children.last, value.tag == 0x04 { return Data(bytes[value.content]) }
            if let found = logotype(in: node.children, bytes: bytes) { return found }
        }
        return nil
    }
    private static func imageURI(in nodes: [Node], bytes: [UInt8]) -> String? {
        for node in nodes {
            if node.tag == 0x16, let value = String(bytes: bytes[node.content], encoding: .utf8), value.hasPrefix("data:image/svg+xml;base64,") { return value }
            if let found = imageURI(in: node.children, bytes: bytes) { return found }
        }
        return nil
    }
    private static func gunzip(_ data: Data) -> Data? {
        let bytes = Array(data)
        guard bytes.count >= 18, bytes[2] == 8, bytes[3] & 0xe0 == 0 else { return nil }
        var offset = 10
        if bytes[3] & 4 != 0 {
            guard offset + 2 < bytes.count - 8 else { return nil }
            let extra = Int(bytes[offset]) | (Int(bytes[offset + 1]) << 8); offset += 2 + extra
        }
        for flag: UInt8 in [8, 16] where bytes[3] & flag != 0 {
            while offset < bytes.count - 8 && bytes[offset] != 0 { offset += 1 }; offset += 1
        }
        if bytes[3] & 2 != 0 { offset += 2 }
        guard offset < bytes.count - 8 else { return nil }
        let compressed = Array(bytes[offset..<bytes.count - 8])
        var output = [UInt8](repeating: 0, count: 512_001)
        let size = output.withUnsafeMutableBufferPointer { target in
            compressed.withUnsafeBufferPointer { source in
                guard let target = target.baseAddress, let source = source.baseAddress else { return 0 }
                return compression_decode_buffer(target, 512_001, source, compressed.count, nil, COMPRESSION_ZLIB)
            }
        }
        guard size > 0, size <= 512_000 else { return nil }
        func littleEndian(at index: Int) -> UInt32 {
            (0..<4).reduce(UInt32(0)) { $0 | (UInt32(bytes[index + $1]) << ($1 * 8)) }
        }
        let result = Data(output.prefix(size))
        guard UInt32(size) == littleEndian(at: bytes.count - 4), crc32(result) == littleEndian(at: bytes.count - 8) else { return nil }
        return result
    }
    private static func crc32(_ data: Data) -> UInt32 {
        var crc = UInt32.max
        for byte in data {
            crc ^= UInt32(byte)
            for _ in 0..<8 { crc = crc & 1 == 0 ? crc >> 1 : (crc >> 1) ^ 0xedb88320 }
        }
        return crc ^ UInt32.max
    }
}
