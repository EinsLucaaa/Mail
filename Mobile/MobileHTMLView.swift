import SwiftUI
import WebKit
import UIKit
import MailCore

struct MobileHTMLView: UIViewRepresentable {
    let html: String
    let allowRemoteImages: Bool
    @Binding var contentHeight: CGFloat
    var searchQuery: String = ""
    var forceLight = false
    @Environment(\.colorScheme) private var colorScheme
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: WKWebView, context: Context) -> CGSize? {
        guard let width = proposal.width, let height = proposal.height else { return nil }
        return CGSize(width: max(0, width), height: max(0, height))
    }
    func makeCoordinator() -> Coordinator { Coordinator(height: $contentHeight) }
    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = context.coordinator
        webView.isOpaque = false; webView.backgroundColor = .clear; webView.scrollView.backgroundColor = .clear
        webView.scrollView.isScrollEnabled = false
        webView.scrollView.bounces = false
        context.coordinator.observe(webView)
        webView.isInspectable = false
        return webView
    }
    func updateUIView(_ webView: WKWebView, context: Context) {
        context.coordinator.height = $contentHeight
        webView.overrideUserInterfaceStyle = forceLight ? .light : colorScheme == .dark ? .dark : .light
        let key = String(forceLight) + html + searchQuery + String(allowRemoteImages) + String(describing: colorScheme)
        guard context.coordinator.key != key else { return }; context.coordinator.key = key
        let remotePolicy = allowRemoteImages ? "https:" : ""
        // A CSP placed before untrusted content cannot be relaxed by a later CSP.
        let csp = "default-src 'none'; img-src data: \(remotePolicy); style-src 'unsafe-inline'; font-src 'none'; media-src 'none'; object-src 'none'; frame-src 'none'; base-uri 'none'; form-action 'none'; connect-src 'none'; script-src 'none'"
        let markedHTML = SearchHighlights.html(html, query: searchQuery)
        let document = """
        <!doctype html><html><head><meta charset="utf-8"><meta http-equiv="Content-Security-Policy" content="\(csp)"><meta name="color-scheme" content="\(forceLight ? "light" : "light dark")"><meta name="viewport" content="width=device-width,initial-scale=1"><style>:root{color-scheme:\(forceLight ? "light" : "light dark")}body{font:16px -apple-system,system-ui;line-height:1.55;margin:20px;color:CanvasText;background:Canvas;overflow-wrap:anywhere}img{max-width:100%;height:auto}pre{white-space:pre-wrap}table{max-width:100%}a{color:LinkText}</style></head><body>\(markedHTML)</body></html>
        """
        let rules = allowRemoteImages ? #"[{"trigger":{"url-filter":"^https?://"},"action":{"type":"block"}},{"trigger":{"url-filter":"^https://","resource-type":["image"]},"action":{"type":"ignore-previous-rules"}}]"# : #"[{"trigger":{"url-filter":"^https?://"},"action":{"type":"block"}}]"#
        let expectedKey = key
        WKContentRuleListStore.default().compileContentRuleList(forIdentifier: allowRemoteImages ? "MailImagesAllowed" : "MailPrivate", encodedContentRuleList: rules) { list, _ in
            guard context.coordinator.key == expectedKey else { return }
            webView.configuration.userContentController.removeAllContentRuleLists()
            if let list { webView.configuration.userContentController.add(list) }
            webView.loadHTMLString(document, baseURL: nil)
        }
    }
    static func dismantleUIView(_ uiView: WKWebView, coordinator: Coordinator) {
        coordinator.observation?.invalidate()
        coordinator.observation = nil
        uiView.navigationDelegate = nil
        uiView.stopLoading()
    }
    @MainActor final class Coordinator: NSObject, WKNavigationDelegate {
        var key = ""
        var height: Binding<CGFloat>
        var observation: NSKeyValueObservation?
        init(height: Binding<CGFloat>) { self.height = height }
        func observe(_ webView: WKWebView) {
            // Native layout observation also follows images loaded after navigation.
            // Email JavaScript stays disabled; there is only one vertical scroll owner.
            observation = webView.scrollView.observe(\.contentSize, options: [.initial, .new]) { [weak self] _, change in
                guard let value = change.newValue?.height, value.isFinite, value > 0 else { return }
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    let measured = max(1, ceil(value))
                    if abs(self.height.wrappedValue - measured) >= 1 { self.height.wrappedValue = measured }
                }
            }
        }
        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void) {
            guard let url = navigationAction.request.url else { decisionHandler(.cancel); return }
            if navigationAction.navigationType == .linkActivated {
                if ["https", "http", "mailto"].contains(url.scheme?.lowercased() ?? "") { UIApplication.shared.open(url) }
                decisionHandler(.cancel)
            } else if url.scheme == "about" && navigationAction.targetFrame?.isMainFrame == true { decisionHandler(.allow) }
            else { decisionHandler(.cancel) }
        }
    }
}
