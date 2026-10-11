import Foundation
import SwiftUI
import UIKit
import WebKit
import Contacts
import ImageIO
import Darwin
import MailCore

private final class NoAvatarRedirects: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) { completionHandler(nil) }
}

/// Memory-only, bounded image cache. No address is sent to third-party avatar services.
actor SenderImageStore {
    static let shared = SenderImageStore()
    private var cache: [String: Data] = [:]
    private var failed: Set<String> = []
    private var accountFailures: [String: Date] = [:]
    private var inFlight: [String: Task<Data?, Never>] = [:]
    private var active = 0
    private let session: URLSession
    init() {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false; config.httpCookieStorage = nil; config.urlCache = nil
        config.timeoutIntervalForRequest = 6; config.timeoutIntervalForResource = 8
        config.httpMaximumConnectionsPerHost = 1
        session = URLSession(configuration: config, delegate: NoAvatarRedirects(), delegateQueue: nil)
    }
    func image(sender: String, remote: Bool) async -> Data? {
        guard let address = SenderDomain.address(sender) else { return nil }
        let contactKey = "contact:\(address.lowercased())"
        if let data = cache[contactKey] { return data }
        // Never trigger a Contacts permission dialog when viewing messages.
        if !failed.contains(contactKey), CNContactStore.authorizationStatus(for: .contacts) == .authorized {
            let data = await Task.detached {
                let store = CNContactStore()
                let predicate = CNContact.predicateForContacts(matchingEmailAddress: address)
                return try? store.unifiedContacts(matching: predicate, keysToFetch: [CNContactThumbnailImageDataKey as CNKeyDescriptor]).first?.thumbnailImageData
            }.value
            if let data { remember(data, key: contactKey); return data }
            failed.insert(contactKey)
        }
        guard remote, let url = SenderDomain.faviconURLs(sender).first, let host = url.host else { return nil }
        let urls = SenderDomain.faviconURLs(sender)
        if let data = cache[host] { return data }
        if failed.contains(host) { return nil }
        if let task = inFlight[host] { return await task.value }
        // Visible rows only; cap concurrent network work and retry on a later appearance.
        while active >= 3 {
            do { try await Task.sleep(for: .milliseconds(150)); try Task.checkCancellation() } catch { return nil }
        }
        if let data = cache[host] { return data }
        if let task = inFlight[host] { return await task.value }
        active += 1
        let session = self.session
        let task = Task<Data?, Never> {
            if let record = await BIMIDiscovery.record(domain: host) {
                if let certificate = record.certificateURL,
                   let data = await Self.fetch(certificate, session: session, bimi: true, certificate: true) { return data }
                if let logo = record.logoURL,
                   let data = await Self.fetch(logo, session: session, bimi: true) { return data }
            }
            for url in urls {
                guard !Task.isCancelled else { return nil }
                if let data = await Self.fetch(url, session: session) { return data }
            }
            return nil
        }
        inFlight[host] = task
        let result = await task.value
        inFlight[host] = nil; active -= 1
        if let result { remember(result, key: host) } else { failed.insert(host) }
        return result
    }
    func accountImage(_ account: Account) async -> Data? {
        let key = "account:" + account.id
        if let data = cache[key] { return data }
        if let failure = accountFailures[key], Date().timeIntervalSince(failure) < 300 { return await image(sender: account.email, remote: false) }
        if let task = inFlight[key] { return await task.value }
        guard account.authentication == .googleOAuth else { return await image(sender: account.email, remote: false) }
        let session = self.session
        let task = Task<Data?, Never> {
            do {
                let token = try await OAuthTokenService().accessToken(account: account, configuration: OAuthPreferences.configuration(for: account.authentication))
                guard let endpoint = URL(string: "https://openidconnect.googleapis.com/v1/userinfo") else { return nil }
                var request = URLRequest(url: endpoint)
                request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
                let (bytes, response) = try await session.bytes(for: request)
                guard (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
                var data = Data()
                for try await byte in bytes {
                    try Task.checkCancellation()
                    guard data.count < 32_000 else { return nil }; data.append(byte)
                }
                let profile = try JSONDecoder().decode(GoogleAccountProfile.self, from: data)
                guard let picture = profile.pictureURL(for: account.email) else { return nil }
                return await Self.fetch(picture, session: session)
            } catch { return nil }
        }
        inFlight[key] = task
        let data = await task.value; inFlight[key] = nil
        if let data { remember(data, key: key); return data }
        if !task.isCancelled { accountFailures[key] = Date() }
        return await image(sender: account.email, remote: false)
    }
    func invalidateAccountImage(_ accountID: String) {
        let key = "account:" + accountID
        cache[key] = nil; accountFailures[key] = nil
        inFlight[key]?.cancel()
    }
    func clear() {
        inFlight.values.forEach { $0.cancel() }; cache.removeAll(); failed.removeAll(); accountFailures.removeAll()
    }
    private nonisolated static func fetch(_ url: URL, session: URLSession, bimi: Bool = false, certificate: Bool = false) async -> Data? {
        guard let host = url.host, await Task.detached(operation: { publicHost(host) }).value else { return nil }
        do {
            var request = URLRequest(url: url); request.setValue(certificate ? "application/x-pem-file, application/pkix-cert, text/plain" : "image/*", forHTTPHeaderField: "Accept")
            let (bytes, response) = try await session.bytes(for: request)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200,
                  response.expectedContentLength <= 512_000 else { return nil }
            var data = Data()
            for try await byte in bytes {
                try Task.checkCancellation()
                guard data.count < 512_000 else { return nil }; data.append(byte)
            }
            if certificate {
                guard let svg = BIMICertificateLogo.svg(from: data) else { return nil }; data = svg
            }
            if bimi {
                guard BIMISVG.isSafe(data) else { return nil }
                // macOS decodes self-contained SVG natively through NSImage.
                guard let raster = await MobileSVGRenderer.png(data) else { return nil }
                data = raster
            }
            guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 128] as CFDictionary) else { return nil }
            let output = NSMutableData()
            guard let destination = CGImageDestinationCreateWithData(output, "public.png" as CFString, 1, nil) else { return nil }
            CGImageDestinationAddImage(destination, thumbnail, nil)
            guard CGImageDestinationFinalize(destination) else { return nil }
            return output as Data
        } catch { return nil }
    }
    private func remember(_ data: Data, key: String) {
        if cache.count >= 200 { cache.removeAll() }; cache[key] = data
        if failed.count > 1000 { failed.removeAll() }
    }
    private nonisolated static func publicHost(_ host: String) -> Bool {
        var hints = addrinfo(); hints.ai_socktype = SOCK_STREAM; hints.ai_family = AF_UNSPEC
        var list: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, nil, &hints, &list) == 0, let first = list else { return false }
        defer { freeaddrinfo(first) }
        var current: UnsafeMutablePointer<addrinfo>? = first
        while let entry = current {
            guard let address = entry.pointee.ai_addr else { return false }
            if entry.pointee.ai_family == AF_INET {
                let ipv4 = UnsafeRawPointer(address).assumingMemoryBound(to: sockaddr_in.self).pointee
                let value = UInt32(bigEndian: ipv4.sin_addr.s_addr)
                let a = value >> 24, b = (value >> 16) & 255
                if a == 0 || a == 10 || a == 127 || a >= 224 || (a == 169 && b == 254) || (a == 172 && (16...31).contains(b)) || (a == 192 && b == 168) || (a == 100 && (64...127).contains(b)) { return false }
            } else if entry.pointee.ai_family == AF_INET6 {
                let ipv6 = UnsafeRawPointer(address).assumingMemoryBound(to: sockaddr_in6.self).pointee
                let bytes = withUnsafeBytes(of: ipv6.sin6_addr) { Array($0) }
                // Only global unicast IPv6 (2000::/3); excludes mapped IPv4 and local ranges.
                if bytes.first.map({ ($0 & 0xe0) == 0x20 }) != true { return false }
            } else { return false }
            current = entry.pointee.ai_next
        }
        return true
    }
}

struct MobileAvatar: View {
    let sender: String
    var account: Account? = nil
    @AppStorage("senderDomainIcons") private var remote = true
    @AppStorage("accountPhotoRevision") private var revision = 0
    @State private var image: UIImage?
    var body: some View {
        ZStack {
            Circle().fill(.quaternary)
            if let image { Image(uiImage: image).resizable().scaledToFit().frame(width: 36, height: 36, alignment: .center) }
            else { Text(mobileSenderName(sender).split(separator: " ").prefix(2).compactMap { $0.first.map(String.init) }.joined()).font(.caption.weight(.medium)).foregroundStyle(.secondary) }
        }.frame(width: 36, height: 36).clipShape(.circle).accessibilityHidden(true)
            .task(id: "\(sender):\(remote):\(revision)") {
                image = nil
                let data: Data?
                if let account { data = await SenderImageStore.shared.accountImage(account) }
                else { data = await SenderImageStore.shared.image(sender: sender, remote: remote) }
                if let data, !Task.isCancelled { image = UIImage(data: data) }
            }
    }
}
@MainActor final class MobileSVGRenderer: NSObject, WKNavigationDelegate {
    private var continuation: CheckedContinuation<Data?, Never>?
    private var timeout: Task<Void, Never>?
    private var view: WKWebView?
    static func png(_ data: Data) async -> Data? {
        guard BIMISVG.isSafe(data), let svg = String(data: data, encoding: .utf8) else { return nil }
        let renderer = MobileSVGRenderer()
        return await renderer.render(svg)
    }
    private func render(_ svg: String) async -> Data? {
        await withCheckedContinuation { continuation in
            self.continuation = continuation
            let config = WKWebViewConfiguration(); config.websiteDataStore = .nonPersistent(); config.defaultWebpagePreferences.allowsContentJavaScript = false
            let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 128, height: 128), configuration: config)
            self.view = view; view.isOpaque = false; view.backgroundColor = .clear; view.navigationDelegate = self
            view.scrollView.isScrollEnabled = false
            view.scrollView.backgroundColor = .clear
            timeout = Task { try? await Task.sleep(for: .seconds(5)); if !Task.isCancelled { finish(nil) } }
            view.loadHTMLString("<html><head><meta name=\"viewport\" content=\"width=device-width,initial-scale=1\"><meta http-equiv=\"Content-Security-Policy\" content=\"default-src 'none'; style-src 'unsafe-inline'; script-src 'none'\"><style>html,body{margin:0;padding:0;width:100%;height:100%;overflow:hidden;background:transparent}body{display:grid;place-items:center}body>svg{display:block;width:100%!important;height:100%!important;max-width:100%;max-height:100%;margin:0!important;position:static!important}</style></head><body>" + svg + "</body></html>", baseURL: nil)
        }
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        let config = WKSnapshotConfiguration(); config.rect = CGRect(x: 0, y: 0, width: 128, height: 128)
        webView.takeSnapshot(with: config) { [weak self] image, _ in self?.finish(image?.pngData()) }
    }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) { finish(nil) }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) { finish(nil) }
    private func finish(_ data: Data?) { let continuation = continuation; self.continuation = nil; timeout?.cancel(); timeout = nil; view?.stopLoading(); view = nil; continuation?.resume(returning: data) }
}
