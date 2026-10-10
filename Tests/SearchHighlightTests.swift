import Foundation
import Testing
@testable import MailCore

@Suite("Search highlighting") struct SearchHighlightTests {
    @Test func termsRespectOperatorsAndQuotedPhrases() {
        #expect(SearchHighlights.terms(for: #"from:Microsoft subject:"Project update" is:unread has:attachment after:2026-01-01 invoice"#) == ["Microsoft", "Project update", "invoice"])
        #expect(SearchHighlights.terms(for: "is:unread has:attachment").isEmpty)
    }
    @Test func literalUnicodeMatchesAndOverlaps() {
        let text = "Grüße, GRÜSSE! Tano TanoMC" as NSString
        let ranges = SearchHighlights.ranges(in: text as String, query: "grüße tano tanomc")
        #expect(ranges.map { text.substring(with: $0) }.contains("Grüße"))
        #expect(ranges.map { text.substring(with: $0) }.contains("TanoMC"))
        #expect(ranges.count <= 4)
        #expect(SearchHighlights.ranges(in: "nothing", query: "missing").isEmpty)
    }
    @Test func htmlPreservesTagsAttributesEntitiesAndRawText() {
        let html = #"<style>.tano { color: red }</style><!-- tano --><p title="tano > logo">Tano &amp; tano</p><script>const tano = "<p>tano</p>";</script>"#
        let marked = SearchHighlights.html(html, query: "tano amp")
        #expect(marked.contains(#"<p title="tano > logo">"#))
        #expect(marked.contains("<!-- tano -->"))
        #expect(marked.contains("&amp;"))
        #expect(marked.contains(#"<script>const tano = "<p>tano</p>";</script>"#))
        #expect(marked.contains("<style>.tano { color: red }</style>"))
        #expect(marked.components(separatedBy: "data-mail-search=\"hit\"").count - 1 == 2)
    }
    @Test func queryCannotInjectMarkupAndClearingRestoresSource() {
        let html = "<p>hello</p>"
        #expect(SearchHighlights.html(html, query: "<script>alert(1)</script>") == html)
        #expect(SearchHighlights.html(html, query: "") == html)
        let unicode = SearchHighlights.html("<p>Grüße</p>", query: "grüße")
        #expect(unicode.contains(">Grüße</mark>"))
        #expect(SearchHighlights.html("<p>tano &lt; tano</p>", query: "lt").contains("&lt;"))
    }
}
