import MarkdownParser
@testable import MarkdownView
import Testing

#if canImport(UIKit)
    import UIKit
#elseif canImport(AppKit)
    import AppKit
#endif

@MainActor
struct MarkdownBlockIdentityTests {
    private func blockquoteGroups(in text: NSAttributedString) -> [BlockquoteGroup] {
        var groups: [BlockquoteGroup] = []
        for (_, group) in text.attributeRuns(for: .blockquoteGroup, as: BlockquoteGroup.self) {
            if !groups.contains(where: { $0 === group }) { groups.append(group) }
        }
        return groups
    }

    private func assertDistinctPair<V: PlatformView>(_ views: [V], in host: MarkdownTextView, sourceLocation: SourceLocation = #_sourceLocation) {
        #expect(views.count == 2, sourceLocation: sourceLocation)
        guard views.count == 2 else { return }
        #expect(views[0] !== views[1], sourceLocation: sourceLocation)
        #expect(views.allSatisfy { $0.superview === host && !$0.isHidden }, sourceLocation: sourceLocation)
        #expect(views[0].frame.minY != views[1].frame.minY, sourceLocation: sourceLocation)
    }

    @Test
    func `Two identical quotes stay two distinct quotes before and after rebuild reuse`() {
        let markdown = "> 完全相同的引用 identical quote\n\nBetween the two quotes.\n\n> 完全相同的引用 identical quote"
        let view = RenderProbe.view(markdown)
        for pass in 0 ..< 2 {
            if pass == 1 { RenderProbe.show(markdown, in: view) }
            let groups = blockquoteGroups(in: view.textLabelView.attributedText)
            #expect(groups.count == 2 && groups[0] !== groups[1])
            #expect(view.blockquoteBars.count == 2)
        }

        let single = RenderProbe.view("> 第一行 first line\n> 第二行 second line\n> 第三行 third line")
        #expect(blockquoteGroups(in: single.textLabelView.attributedText).count == 1 && single.blockquoteBars.count == 1)
    }

    @Test
    func `Two identical code blocks or tables each get distinct placed views`() {
        let codeHost = RenderProbe.view("```swift\nlet answer = 42\n```\n\nBetween.\n\n```swift\nlet answer = 42\n```")
        assertDistinctPair(codeHost.codeViews, in: codeHost)

        let tableHost = RenderProbe.view("| A | B |\n| - | - |\n| 1 | 2 |\n\nBetween.\n\n| A | B |\n| - | - |\n| 1 | 2 |")
        assertDistinctPair(tableHost.tableViews, in: tableHost)
    }

    @Test
    func `Repeated paragraphs, numbered lists, nested list indents, markers, and document order are preserved`() {
        let repeated = RenderProbe.view("完全相同的一段 repeated paragraph.\n\n完全相同的一段 repeated paragraph.\n\n完全相同的一段 repeated paragraph.")
        #expect(repeated.textLabelView.attributedText.string.components(separatedBy: "repeated paragraph.").count - 1 == 3)

        let numbered = RenderProbe.view("5. 第五 five\n6. 第六 six\n7. 第七 seven")
        #expect(RenderProbe.attachmentTexts(in: numbered.textLabelView.attributedText) == ["5. ", "6. ", "7. "])

        let nestedText = RenderProbe.view("- 相同文字 same text outer\n  - 相同文字 same text inner").textLabelView.attributedText
        let outer = RenderProbe.paragraphStyle(at: "same text outer", in: nestedText)
        let inner = RenderProbe.paragraphStyle(at: "same text inner", in: nestedText)
        #expect(outer?.headIndent == ListMarkerLayout.indent && outer?.firstLineHeadIndent == outer?.headIndent)
        #expect(inner?.headIndent == ListMarkerLayout.indent * 2 && inner?.firstLineHeadIndent == inner?.headIndent)

        let markers = RenderProbe.view("- bullet one\n- bullet two\n\n1. numbered one\n\n- [ ] open task\n- [x] done task")
        #expect(RenderProbe.attachmentTexts(in: markers.textLabelView.attributedText) == ["- ", "- ", "1. ", "- [ ] ", "- [x] "])

        let nestedBullets = RenderProbe.view("- outer\n  - inner\n    - innermost")
        #expect(RenderProbe.attachmentTexts(in: nestedBullets.textLabelView.attributedText) == ["- ", "  - ", "    - "])

        let ordered = RenderProbe.view("first paragraph\n\n- a bullet\n\nsecond paragraph\n\n> a quote\n\nthird paragraph").textLabelView.attributedText.string as NSString
        let locations = ["first paragraph", "a bullet", "second paragraph", "a quote", "third paragraph"].map { ordered.range(of: $0).location }
        #expect(zip(locations, locations.dropFirst()).allSatisfy { $0 < $1 })
    }

    @Test
    func `Code blocks and tables reserve exactly the height their views occupy`() throws {
        let codeHost = RenderProbe.view("Before.\n\n```swift\nlet a = 1\nlet b = 2\nlet c = 3\n```\n\nAfter.")
        let codeView = try #require(codeHost.firstCodeView)
        let codeReserved = RenderProbe.reservedHeight(for: codeView, in: codeHost.textLabelView.attributedText)
        #expect(codeReserved == codeView.intrinsicContentSize.height && (codeReserved ?? 0) > 0)

        let tableHost = RenderProbe.view("Before.\n\n| A | B |\n| - | - |\n| 1 | 2 |\n| 3 | 4 |\n\nAfter.")
        let tableView = try #require(tableHost.firstTableView)
        let tableReserved = RenderProbe.reservedHeight(for: tableView, in: tableHost.textLabelView.attributedText)
        #expect(tableReserved == tableView.intrinsicContentHeight && (tableReserved ?? 0) > 0)
    }
}
