import Foundation
import Litext
import MarkdownParser
@testable import MarkdownView
import Testing

#if canImport(UIKit)
    import UIKit
#elseif canImport(AppKit)
    import AppKit
#endif

@MainActor
private final class CountingTextLabelView: MarkdownTextLabelView {
    var layoutsBuilt = 0
    override func makeTextLayout(_ attributedText: NSAttributedString) -> TextLabel.Layout { layoutsBuilt += 1; return super.makeTextLayout(attributedText) }
}

@MainActor
struct MarkdownContextViewCacheTests {
    private static let document = "Intro paragraph.\n\n```swift\nlet first = 1\n```\n\n| Name | Value |\n| :-- | --: |\n| alpha | 1 |\n| beta | 2 |\n\n```python\nprint(\"second\")\n```\n\nClosing paragraph."

    private func countingView(_ markdown: String, width: CGFloat = 480) -> (MarkdownTextView, CountingTextLabelView) {
        let label = CountingTextLabelView(), view = MarkdownTextView(textLabelView: label)
        RenderProbe.show(markdown, in: view, width: width); RenderProbe.show(markdown, in: view, width: width)
        return (view, label)
    }

    private func codeSources(_ markdown: String) -> [String] {
        MarkdownParser().parse(markdown).document.compactMap { if case let .codeBlock(_, content) = $0 { content.deletingSuffix(of: .whitespacesAndNewlines) } else { nil } }
    }

    private func placedCodeViews(in text: NSAttributedString) -> [CodeView] {
        text.attributeRuns(for: .contextView, as: CodeView.self).map(\.value)
    }

    private func expectRebuild(label: CountingTextLabelView, after mutate: () -> Void, sourceLocation: SourceLocation = #_sourceLocation) {
        let before = label.layoutsBuilt; mutate(); #expect(label.layoutsBuilt > before, sourceLocation: sourceLocation)
    }

    // MARK: - Work skipped

    @Test
    func `Unchanged rebuild skips typesetting and finished highlights update code views in place`() throws {
        let (view, label) = countingView(Self.document)
        let digest = RenderProbe.digest(view.textLabelView.attributedText), copied = try #require(view.copiedText())
        let views = view.contextViews.map(ObjectIdentifier.init), layouts = label.layoutsBuilt
        for _ in 0 ..< 3 { RenderProbe.show(Self.document, in: view) }
        #expect(label.layoutsBuilt == layouts && view.copiedText() == copied && view.contextViews.map(ObjectIdentifier.init) == views && view.codeViews.map(\.content) == codeSources(Self.document))
        let after = RenderProbe.digest(view.textLabelView.attributedText)
        #expect(after == digest, "\(RenderProbe.firstDifference(digest, after))")

        let source = "let onlyInHighlightCompletionTest = \"\(UUID().uuidString)\"", markdown = "Before.\n\n```swift\n\(source)\n```\n\nAfter."
        let (hlView, hlLabel) = countingView(markdown), codeView = try #require(hlView.firstCodeView)
        #expect(RenderProbe.distinctColors(in: codeView).count == 1)
        let doc = hlView.textLabelView.attributedText, hlLayouts = hlLabel.layoutsBuilt
        guard case let .codeBlock(language, content) = try #require(MarkdownParser().parse(markdown).document.first { if case .codeBlock = $0 { true } else { false } }) else { return }
        let key = CodeHighlighter.current.key(for: content, language: language)
        _ = CodeHighlighter.current.highlight(key: key, content: content, language: language)
        NotificationCenter.default.post(name: CodeHighlighter.highlightDidUpdateNotification, object: nil, userInfo: [CodeHighlighter.highlightedKeysUserInfoKey: Set([key])])
        RenderProbe.layout(hlView)
        #expect(hlView.textLabelView.attributedText === doc && hlLabel.layoutsBuilt == hlLayouts && hlView.firstCodeView === codeView)
        #expect(RenderProbe.distinctColors(in: codeView).count > 1 && codeView.textView.attributedText.string == source && codeView.highlightedKey == key)

        let reuseSrc = "let pickedUpOnReuse = \"\(UUID().uuidString)\"", reuseMd = "```swift\n\(reuseSrc)\n```"
        let (reuseView, _) = countingView(reuseMd), reuseCode = try #require(reuseView.firstCodeView)
        #expect(RenderProbe.distinctColors(in: reuseCode).count == 1)
        _ = CodeHighlighter.current.highlight(key: reuseCode.highlightKey, content: reuseSrc + "\n", language: "swift")
        RenderProbe.show(reuseMd, in: reuseView)
        #expect(reuseView.firstCodeView === reuseCode && RenderProbe.distinctColors(in: reuseCode).count > 1 && reuseCode.textView.attributedText.string == reuseSrc)
    }

    // MARK: - Inputs that change size or appearance still rebuild

    @Test
    func `Code content, language, and code font changes rebuild and reserve updated heights`() throws {
        let (view, label) = countingView(Self.document)
        let changedCode = Self.document.replacingOccurrences(of: "let first = 1", with: "let first = 1\nlet more = 2")
        expectRebuild(label: label) { RenderProbe.show(changedCode, in: view) }
        #expect(view.codeViews.map(\.content) == codeSources(changedCode) && RenderProbe.attachmentTexts(in: view.textLabelView.attributedText).contains("let first = 1\nlet more = 2\n"))
        let first = try #require(view.firstCodeView)
        #expect(RenderProbe.reservedHeight(for: first, in: view.textLabelView.attributedText) == first.intrinsicContentSize.height)

        let (langView, langLabel) = countingView(Self.document)
        expectRebuild(label: langLabel) { RenderProbe.show(Self.document.replacingOccurrences(of: "```swift", with: "```kotlin"), in: langView) }
        let kotlin = try #require(langView.firstCodeView)
        #expect(kotlin.language == "kotlin" && kotlin.content == "let first = 1")
        let attachment = try #require(langView.textLabelView.attributedText.attributeRuns(for: .litextAttachment, as: ContextViewAttachment.self).first?.value)
        #expect(attachment.appearance == .of(kotlin))

        let (fontView, fontLabel) = countingView(Self.document)
        let heightBefore = try #require(fontView.firstCodeView).intrinsicContentSize.height
        var theme = fontView.theme; theme.fonts.code = .monospacedSystemFont(ofSize: 30, weight: .regular)
        expectRebuild(label: fontLabel) { fontView.theme = theme; RenderProbe.layout(fontView) }
        let rebuilt = try #require(fontView.firstCodeView)
        #expect(rebuilt.intrinsicContentSize.height > heightBefore && RenderProbe.reservedHeight(for: rebuilt, in: fontView.textLabelView.attributedText) == rebuilt.intrinsicContentSize.height)
        #expect((rebuilt.textView.attributedText.attribute(.font, at: 0, effectiveRange: nil) as? PlatformFont)?.pointSize == 30 && rebuilt.content == "let first = 1")
    }

    @Test
    func `Table cell, alignment, theme, and width changes rebuild or reflow cleanly`() throws {
        let (view, label) = countingView(Self.document)
        expectRebuild(label: label) { RenderProbe.show(Self.document.replacingOccurrences(of: "| beta | 2 |", with: "| beta | 2 |\n| gamma | 3 |"), in: view) }
        let table = try #require(view.firstTableView)
        #expect(table.contents.map { $0.map(\.string) } == [["Name", "Value"], ["alpha", "1"], ["beta", "2"], ["gamma", "3"]])
        #expect(RenderProbe.attachmentTexts(in: view.textLabelView.attributedText).contains("Name\tValue\nalpha\t1\nbeta\t2\ngamma\t3\n"))
        #expect(RenderProbe.reservedHeight(for: table, in: view.textLabelView.attributedText) == table.intrinsicContentHeight)

        let (alignView, alignLabel) = countingView(Self.document)
        expectRebuild(label: alignLabel) { RenderProbe.show(Self.document.replacingOccurrences(of: "| :-- | --: |", with: "| :-: | :-- |"), in: alignView) }
        let aligned = try #require(alignView.firstTableView)
        #expect(aligned.columnAlignments == [.center, .left] && aligned.contents.map { $0.map(\.string) } == [["Name", "Value"], ["alpha", "1"], ["beta", "2"]])

        let (themeView, themeLabel) = countingView(Self.document)
        let heightBefore = try #require(themeView.firstTableView).intrinsicContentHeight
        var theme = themeView.theme; theme.fonts.body = .systemFont(ofSize: 34)
        expectRebuild(label: themeLabel) { themeView.theme = theme; RenderProbe.layout(themeView) }
        let themed = try #require(themeView.firstTableView)
        #expect(themed.theme == theme && themed.intrinsicContentHeight > heightBefore && RenderProbe.reservedHeight(for: themed, in: themeView.textLabelView.attributedText) == themed.intrinsicContentHeight)

        let (widthView, _) = countingView(Self.document, width: 480), narrowHeight = widthView.boundingSize(for: 240).height
        RenderProbe.show(Self.document, in: widthView, width: 240)
        for c in widthView.codeViews { #expect(abs(c.frame.width - 240) < 1 && RenderProbe.reservedHeight(for: c, in: widthView.textLabelView.attributedText) == c.intrinsicContentSize.height) }
        for t in widthView.tableViews { #expect(abs(t.frame.width - 240) < 1 && RenderProbe.reservedHeight(for: t, in: widthView.textLabelView.attributedText) == t.intrinsicContentHeight) }
        #expect(widthView.frame.height == narrowHeight)
        let fresh = RenderProbe.view(Self.document, width: 240); RenderProbe.show(Self.document, in: fresh, width: 240)
        #expect(widthView.boundingSize(for: 240).height == fresh.boundingSize(for: 240).height && widthView.codeViews.map(\.frame) == fresh.codeViews.map(\.frame) && widthView.tableViews.map(\.frame) == fresh.tableViews.map(\.frame))
    }

    // MARK: - Identity, streaming & value equality

    @Test
    func `Identical blocks never share views, external mutations invalidate cache, and shared providers isolate views`() throws {
        let block = "```swift\nlet same = 1\n```", table = "| A | B |\n| - | - |\n| 1 | 2 |"
        let markdown = [block, table, block, table].joined(separator: "\n\n")
        let (view, _) = countingView(markdown)
        func check(_ md: String) {
            let codes = view.codeViews, tables = view.tableViews
            #expect(Set(codes.map(ObjectIdentifier.init)).count == codes.count && Set(tables.map(ObjectIdentifier.init)).count == tables.count)
            #expect(codes.map(\.content) == codeSources(md) && placedCodeViews(in: view.textLabelView.attributedText).map(ObjectIdentifier.init) == codes.map(ObjectIdentifier.init))
            #expect(view.subviews.compactMap { $0 as? CodeView }.filter { !$0.isHidden }.count == codes.count && Set(codes.map(\.frame.minY)).count == codes.count)
        }
        check(markdown)
        for _ in 0 ..< 3 { RenderProbe.show(markdown, in: view); check(markdown) }
        let shifted = block + "\n\n" + markdown
        RenderProbe.show(shifted, in: view); check(shifted); RenderProbe.show(markdown, in: view); check(markdown)

        let (mutatedView, _) = countingView(Self.document)
        try #require(mutatedView.firstCodeView).setContent("something else entirely\nover two lines", highlightMap: nil)
        RenderProbe.show(Self.document, in: mutatedView)
        let rebuilt = try #require(mutatedView.firstCodeView)
        #expect(mutatedView.codeViews.map(\.content) == codeSources(Self.document) && RenderProbe.reservedHeight(for: rebuilt, in: mutatedView.textLabelView.attributedText) == rebuilt.intrinsicContentSize.height)

        let provider = ReusableViewProvider()
        let left = MarkdownTextView(viewProvider: provider), right = MarkdownTextView(viewProvider: provider)
        let leftDoc = "```swift\nlet left = 1\n```\n\n| L |\n| - |\n| l |", rightDoc = "```swift\nlet right = 2\n```\n\n| R |\n| - |\n| r |"
        for _ in 0 ..< 3 { RenderProbe.show(leftDoc, in: left); RenderProbe.show(rightDoc, in: right) }
        #expect(Set(left.contextViews.map(ObjectIdentifier.init)).isDisjoint(with: Set(right.contextViews.map(ObjectIdentifier.init))))
        #expect(left.codeViews.map(\.content) == ["let left = 1"] && right.codeViews.map(\.content) == ["let right = 2"])
        #expect(left.firstTableView?.contents.map { $0.map(\.string) } == [["L"], ["l"]] && right.firstTableView?.contents.map { $0.map(\.string) } == [["R"], ["r"]])
    }

    @Test
    func `Streaming into the last code block shows the right code at every step`() {
        let final = "Some text.\n\n```swift\nlet settled = \"unchanged while the next block streams\"\n```\n\n| K | V |\n| - | - |\n| a | 1 |\n\n```swift\nfunc streamed() {\n    print(\"arriving token by token\")\n}\n```\n\nDone."
        let view = MarkdownTextView()
        var settled: CodeView?
        for (cursor, prefix) in RenderProbe.prefixes(of: final, step: 1).enumerated() {
            RenderProbe.show(prefix, in: view)
            let codes = view.codeViews
            #expect(codes.map(\.content) == codeSources(prefix) && placedCodeViews(in: view.textLabelView.attributedText).map(ObjectIdentifier.init) == codes.map(ObjectIdentifier.init) && Set(codes.map(ObjectIdentifier.init)).count == codes.count, "at \(cursor)")
            if codes.count >= 2 { if let settled { #expect(codes[0] === settled, "at \(cursor)") }; settled = codes[0] }
            for codeView in codes { #expect(RenderProbe.reservedHeight(for: codeView, in: view.textLabelView.attributedText) == codeView.intrinsicContentSize.height, "at \(cursor)") }
        }
        RenderProbe.show(final, in: view)
        let oneShot = RenderProbe.view(final); RenderProbe.show(final, in: oneShot)
        RenderProbe.expectEqualDigest(view.textLabelView.attributedText, oneShot.textLabelView.attributedText)
        #expect(view.copiedText() == oneShot.copiedText() && view.boundingSize(for: 480).height == oneShot.boundingSize(for: 480).height)
    }

    @Test
    func `Attachments compare equal exactly when everything they show matches`() {
        let theme = MarkdownTheme.default
        func makeCode(_ lang: String = "swift", _ code: String = "let a = 1", theme: MarkdownTheme = theme, size: CGSize = CGSize(width: 100, height: 40)) -> ContextViewAttachment {
            .init(representation: .init(string: code + "\n"), appearance: .init(kind: .code(language: lang, content: code), theme: theme, size: size))
        }
        func makeTable(_ cell: String = "a", alignment: RawTableColumnAlignment = .left) -> ContextViewAttachment {
            .init(representation: .init(string: cell + "\n"), appearance: .init(kind: .table(cells: [[NSAttributedString(string: cell)]], columnAlignments: [alignment]), theme: theme, size: CGSize(width: 10, height: 10)))
        }
        var otherTheme = theme; otherTheme.fonts.code = .monospacedSystemFont(ofSize: 22, weight: .regular)
        #expect(makeCode() == makeCode() && NSAttributedString(string: "x", attributes: [.litextAttachment: makeCode()]).isEqual(to: NSAttributedString(string: "x", attributes: [.litextAttachment: makeCode()])))
        #expect(makeCode() != makeCode("python") && makeCode() != makeCode("swift", "let a = 2") && makeCode() != makeCode(theme: otherTheme))
        #expect(makeCode() != makeCode(size: CGSize(width: 100, height: 41)) && makeCode() != makeCode(size: CGSize(width: 101, height: 40)))
        #expect(makeTable() != makeTable(alignment: .right) && makeTable() != makeTable("b") && makeTable() != makeCode())
    }
}
