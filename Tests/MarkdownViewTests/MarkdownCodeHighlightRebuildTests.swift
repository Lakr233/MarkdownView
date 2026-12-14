import MarkdownParser
@testable import MarkdownView
import Testing

#if canImport(UIKit)
    import UIKit
#elseif canImport(AppKit)
    import AppKit
#endif

@MainActor
struct MarkdownCodeHighlightRebuildTests {
    private static let source = "func greet(_ name: String) -> String {\n    \"hello, \\(name)\"\n}"

    private func markdown(_ code: String, language: String = "swift") -> String {
        "Before the code.\n\n```\(language)\n\(code)\n```\n\nAfter the code."
    }

    private func warmHighlightCache(for markdown: String) {
        for case let .codeBlock(language, content) in MarkdownParser().parse(markdown).document {
            _ = CodeHighlighter.current.highlight(key: CodeHighlighter.current.key(for: content, language: language), content: content, language: language)
        }
    }

    private func postHighlightUpdate(keys: Set<Int>? = nil) {
        NotificationCenter.default.post(
            name: CodeHighlighter.highlightDidUpdateNotification,
            object: nil,
            userInfo: keys.map { [CodeHighlighter.highlightedKeysUserInfoKey: $0] },
        )
    }

    @Test
    func `A cached highlight map colors code on first build and updates leave the document unchanged`() throws {
        let doc = markdown(Self.source)
        warmHighlightCache(for: doc)
        let view = RenderProbe.view(doc)
        let codeView = try #require(view.firstCodeView)
        #expect(codeView.textView.attributedText.string.contains("func greet"))
        #expect(RenderProbe.distinctColors(in: codeView).count > 1)

        RenderProbe.show(doc, in: view)
        let before = view.textLabelView.attributedText
        let beforeCodeView = view.firstCodeView

        postHighlightUpdate()
        RenderProbe.layout(view)
        RenderProbe.expectEqualDigest(before, view.textLabelView.attributedText)
        #expect(view.firstCodeView === beforeCodeView && view.codeViews.count == 1)

        _ = CodeHighlighter.current.highlight(key: nil, content: "print(\"a completely different program\")", language: "python")
        postHighlightUpdate()
        RenderProbe.layout(view)
        RenderProbe.expectEqualDigest(before, view.textLabelView.attributedText)
    }

    @Test
    func `A finished highlight only reaches the views showing that block`() throws {
        let doc = markdown("let uniqueToThisTest = 1")
        let view = RenderProbe.view(doc)
        let unhighlighted = try #require(view.firstCodeView)
        #expect(RenderProbe.distinctColors(in: unhighlighted).count == 1)

        warmHighlightCache(for: doc)
        let strangerKey = CodeHighlighter.current.key(for: "print(\"a block this view never showed\")", language: "python")
        postHighlightUpdate(keys: [strangerKey])
        RenderProbe.layout(view)
        #expect(RenderProbe.distinctColors(in: unhighlighted).count == 1)

        let ownKeys = Set(MarkdownParser().parse(doc).document.compactMap { block -> Int? in
            guard case let .codeBlock(language, content) = block else { return nil }
            return CodeHighlighter.current.key(for: content, language: language)
        })
        postHighlightUpdate(keys: ownKeys)
        RenderProbe.layout(view)
        #expect(RenderProbe.distinctColors(in: try #require(view.firstCodeView)).count > 1)
    }

    @Test
    func `Cache keys separate languages and fold language case`() {
        let source = "class Thing: pass"
        let pythonKey = CodeHighlighter.current.key(for: source, language: "python")
        let swiftKey = CodeHighlighter.current.key(for: source, language: "swift")
        #expect(pythonKey != swiftKey)
        _ = CodeHighlighter.current.highlight(key: pythonKey, content: source, language: "python")
        #expect(CodeHighlighter.current.cachedHighlightMap(for: pythonKey) != nil)
        #expect(CodeHighlighter.current.cachedHighlightMap(for: swiftKey) == nil)
        #expect(CodeHighlighter.current.key(for: "let a = 1", language: "Swift") == CodeHighlighter.current.key(for: "let a = 1", language: "swift"))
    }
}
