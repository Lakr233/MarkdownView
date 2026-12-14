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
struct MarkdownRebuildDeterminismTests {
    private nonisolated static let equalityMarkdown = "Intro with `inline code` and $x^2$ math.\n\n- first item\n- second item\n  1. nested one\n  2. nested two\n- [x] done task\n\n---\n\n```swift\nlet value = 1\n```\n\n| a | b |\n| - | - |\n| 1 | 2 |"

    private func warmedView(_ markdown: String, width: CGFloat = 480) -> MarkdownTextView {
        let view = RenderProbe.view(markdown, width: width); RenderProbe.show(markdown, in: view, width: width); return view
    }

    private func cachedFragment(_ view: MarkdownTextView, at index: Int) -> NSAttributedString? {
        guard view.content.blocks.indices.contains(index), view.blockFragmentCache.isUsable(with: view.theme, for: view.content) else { return nil }
        return view.blockFragmentCache.fragment(at: index, matching: view.content.blocks[index])
    }

    // MARK: - BlockFragmentCache

    @Test
    func `BlockFragmentCache isUsable invalidates on theme, locale, math, and decorationKey changes`() {
        let plain = RenderProbe.content("Hello world", locale: Locale(identifier: "en_US"))
        let otherLocale = RenderProbe.content("Hello world", locale: Locale(identifier: "ja_JP"))
        let math = RenderProbe.content("Inline $x^2$ math", locale: Locale(identifier: "en_US"))
        #expect(!math.rendered.isEmpty)

        var altTheme = MarkdownTheme.default; altTheme.colors.body = .systemRed
        let cache = BlockFragmentCache(theme: .default, content: plain, decorationKey: "key-a")
        #expect(!BlockFragmentCache().isUsable(with: .default, for: plain, decorationKey: nil))
        #expect(cache.isUsable(with: .default, for: plain) && cache.isUsable(with: .default, for: plain, decorationKey: "key-a"))
        #expect(!cache.isUsable(with: altTheme, for: plain, decorationKey: "key-a"))
        #expect(!cache.isUsable(with: .default, for: otherLocale, decorationKey: "key-a"))
        #expect(!cache.isUsable(with: .default, for: math, decorationKey: "key-a"))
        #expect(!cache.isUsable(with: .default, for: plain, decorationKey: "key-b"))
        #expect(!cache.isUsable(with: .default, for: plain, decorationKey: nil))

        let mathCache = BlockFragmentCache(theme: .default, content: math, decorationKey: "key-a")
        #expect(!mathCache.isUsable(with: .default, for: math, decorationKey: "key-a") && !mathCache.isUsable(with: .default, for: plain, decorationKey: "key-a"))
    }

    @Test
    func `Unchanged blocks stay cached while theme changes rebuild all blocks`() {
        let markdown = "第一段 first paragraph stays put.\n\n第二段 second paragraph also stays.\n\n- 列表项 a bullet that stays"
        let view = warmedView(markdown)
        let before = (0 ..< 3).map { cachedFragment(view, at: $0) }
        #expect(before.allSatisfy { $0 != nil })
        RenderProbe.show(markdown + "\n\n新的一段 a paragraph arrives.", in: view)
        #expect(zip(before, (0 ..< 3).map { cachedFragment(view, at: $0) }).allSatisfy { $0 === $1 } && cachedFragment(view, at: 3) != nil)

        let themed = warmedView("一段中文 paragraph with text.")
        let beforeTheme = cachedFragment(themed, at: 0)
        #expect(beforeTheme != nil)
        var theme = themed.theme; theme.fonts.body = .systemFont(ofSize: 28)
        themed.theme = theme; RenderProbe.layout(themed)
        #expect(cachedFragment(themed, at: 0) !== beforeTheme && RenderProbe.font(at: "paragraph", in: themed.textLabelView.attributedText)?.pointSize == 28)
    }

    // MARK: - Rebuild determinism

    @Test
    func `Rebuilds match across fresh/reused content, streaming, pools, shrinking, reset, and widths`() {
        let doc = RenderProbeDocument.everything
        let view = warmedView(doc), first = view.textLabelView.attributedText, second = RenderProbe.show(doc, in: view)
        RenderProbe.expectEqualDigest(first, second)

        let reused = RenderProbe.content(doc)
        view.setContentImmediately(reused); _ = view.boundingSize(for: 480); let pass1 = view.textLabelView.attributedText
        view.setContentImmediately(reused); _ = view.boundingSize(for: 480); let pass2 = view.textLabelView.attributedText
        RenderProbe.expectEqualDigest(pass1, pass2)
        RenderProbe.expectEqualDigest(pass2, RenderProbe.show(doc, in: view))
        RenderProbe.expectEqualDigest(warmedView(doc).textLabelView.attributedText, second)

        let streamed = MarkdownTextView()
        for prefix in RenderProbe.prefixes(of: doc, step: max(1, doc.count / 24)) { RenderProbe.show(prefix, in: streamed) }
        RenderProbe.show(doc, in: streamed)
        let oneShot = warmedView(doc)
        RenderProbe.expectEqualDigest(streamed.textLabelView.attributedText, oneShot.textLabelView.attributedText)
        #expect(streamed.boundingSize(for: 480).height == oneShot.boundingSize(for: 480).height)

        let pooled = warmedView(doc), initialCodes = pooled.codeViews, initialTables = pooled.tableViews
        #expect(initialCodes.count == 1 && initialTables.count == 1)
        for _ in 0 ..< 5 { RenderProbe.show(doc, in: pooled) }
        #expect(pooled.contextViews.count == 2 && pooled.codeViews.count == 1 && pooled.codeViews[0] === initialCodes[0] && pooled.tableViews.count == 1 && pooled.tableViews[0] === initialTables[0])
        #expect(pooled.subviews.filter { $0 is CodeView }.count == 1 && pooled.subviews.filter { $0 is TableView }.count == 1)

        pooled.reset(); RenderProbe.layout(pooled)
        #expect(pooled.contextViews.isEmpty && pooled.textLabelView.attributedText.length == 0 && pooled.subviews.filter { $0 is CodeView || $0 is TableView }.isEmpty)

        let prefix = "# 标题\n\n一段中文 paragraph.\n\n```swift\nlet answer = 42\n```"
        let shrunk = warmedView(prefix + "\n\n| A | B |\n| - | - |\n| 1 | 2 |\n\nTrailing.")
        RenderProbe.show(prefix, in: shrunk)
        RenderProbe.expectEqualDigest(shrunk.textLabelView.attributedText, warmedView(prefix).textLabelView.attributedText)
        #expect(shrunk.tableViews.isEmpty)

        let wide = warmedView(doc, width: 900), narrow = warmedView(doc, width: 320)
        #expect(wide.textLabelView.attributedText.string == narrow.textLabelView.attributedText.string && wide.boundingSize(for: 900).height < narrow.boundingSize(for: 320).height)
    }

    // MARK: - Rebuild equality & layout retention

    @Test(arguments: [
        "- first\n- second\n- third", "1. one\n2. two\n3. three", "- [ ] open\n- [x] done",
        "Before\n\n---\n\nAfter", "Run `swift test` now", "Math $x^2$ inline",
        "```swift\nlet value = 1\n```", "| a | b |\n| - | - |\n| 1 | 2 |",
        "- first item\n- second item\n  1. nested one\n  2. nested two\n- [x] done task",
        "- a\n  1. b\n  2. c", "Intro with `inline code` and $x^2$ math.", "Intro with $x^2$ math.",
        "Intro with $x^2$ math.\n\n- item", "Intro.\n\n```swift\nlet value = 1\n```\n\n| a | b |\n| - | - |\n| 1 | 2 |",
        "Intro.\n\n---\n\n```swift\nlet value = 1\n```", equalityMarkdown,
    ])
    func `Rebuilding unchanged content keeps the label's layout`(_ markdown: String) {
        let view = MarkdownTextView(); view.frame = CGRect(x: 0, y: 0, width: 400, height: 800)
        view.setContentImmediately(MarkdownContent(markdown: markdown, theme: .default))
        let layout = view.textLabelView.textLayout
        view.setContentImmediately(MarkdownContent(markdown: markdown, theme: .default))
        #expect(view.textLabelView.textLayout === layout)
    }

    @Test
    func `Markers compare by drawn appearance and per-block font resolution matches whole-document sweep`() throws {
        let owner = ObjectIdentifier(MarkdownTextView.self)
        let first = MarkLineDrawingAction(mark: .bullet(depth: 1), theme: .default, owner: owner) { _, _, _ in }
        let same = MarkLineDrawingAction(mark: .bullet(depth: 1), theme: .default, owner: owner) { _, _, _ in }
        let deeper = MarkLineDrawingAction(mark: .bullet(depth: 2), theme: .default, owner: owner) { _, _, _ in }
        var theme = MarkdownTheme.default; theme.colors.body = .systemRed
        let recolored = MarkLineDrawingAction(mark: .bullet(depth: 1), theme: theme, owner: owner) { _, _, _ in }
        #expect(first.isEqual(same) && !first.isEqual(deeper) && !first.isEqual(recolored))

        let view = RenderProbe.view(RenderProbeDocument.everything)
        var checked = 0
        for (index, node) in view.content.blocks.enumerated() {
            guard let fragment = view.blockFragmentCache.fragment(at: index, matching: node) else { continue }
            checked += 1; #expect(fragment.string.hasSuffix("\n"), "block \(index)")
        }
        #expect(checked > 0)
        try RenderProbe.expectFixedAttributes(view.textLabelView.attributedText)

        for sample in ["中文段落 with English mixed in.", "日本語の段落です。", "한국어 문단입니다.", "emoji 🎉 in a paragraph 🚀", "# 标题里的中文 heading", "> 引用里的中文 quote", "- 列表里的中文 bullet"] {
            try RenderProbe.expectFixedAttributes(RenderProbe.show(sample, in: MarkdownTextView()))
        }

        let reuseMd = "中文第一段 stays put.\n\n中文第二段 also stays."
        let reuseView = RenderProbe.view(reuseMd)
        RenderProbe.show(reuseMd + "\n\n新的一段 arrives.", in: reuseView)
        try RenderProbe.expectFixedAttributes(reuseView.textLabelView.attributedText)
    }
}
