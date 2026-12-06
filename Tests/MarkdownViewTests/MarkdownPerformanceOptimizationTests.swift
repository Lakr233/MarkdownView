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

struct MarkdownPerformanceOptimizationTests {
    private static let richChatMarkdown = """
    排查记录：在 **iPhone 16 Pro** 上验证 `MarkdownTextView` 与 [布局路径](https://example.com/layout)。

    - **中文加粗**：列表第一项带 `inlineCode()`
    - **嵌套列表**：第二项带 [链接](https://example.com/item)
      - 子列表项 *斜体* 与 ~~删除线~~

    > **引用块**：确保 CJK 与 English 混排换行和左侧竖条保持一致。
    """

    private static let mixedContextMarkdown = """
    前置中文段落，包含 **加粗** 与 `swift test`。

    ```swift
    func greet(_ name: String) -> String {
        "Hello, \\(name)!"
    }
    ```

    | 阶段 | 状态 |
    | :-- | --: |
    | **解析** | `0.01 ms` |
    | **布局** | `0.25 ms` |

    > 结尾引用说明。
    """

    // MARK: - Deferred Layout

    @MainActor
    @Test
    func `defersLayoutDuringContentUpdate skips synchronous layout during set and reset`() {
        let view = LayoutCountingMarkdownView()
        view.defersLayoutDuringContentUpdate = true
        view.frame = CGRect(x: 0, y: 0, width: 320, height: 220)
        RenderProbe.layout(view)

        let baselineCount = view.layoutPassCount
        let proseContent = RenderProbe.content(Self.richChatMarkdown, locale: .init(identifier: "zh-Hans"))
        let mixedContent = RenderProbe.content(Self.mixedContextMarkdown, locale: .init(identifier: "zh-Hans"))

        view.setContentImmediately(proseContent, theme: .default)
        view.setContentImmediately(mixedContent, theme: .default)
        view.reset()

        #expect(view.layoutPassCount == baselineCount)
        #expect(view.contextViews.isEmpty)
        #expect(view.blockquoteBars.isEmpty)
        #expect(view.renderedHighlightKeys.isEmpty)
    }

    @MainActor
    @Test
    func `Deferred layout places code, table, and blockquote bars accurately once laid out`() {
        let width: CGFloat = 340
        let content = RenderProbe.content(Self.mixedContextMarkdown, locale: .init(identifier: "zh-Hans"))

        let reference = MarkdownTextView()
        reference.setContentImmediately(content, theme: .default)
        let expectedSize = reference.boundingSize(for: width)
        reference.frame = CGRect(origin: .zero, size: expectedSize)
        RenderProbe.layout(reference)

        let deferred = LayoutCountingMarkdownView()
        deferred.defersLayoutDuringContentUpdate = true
        deferred.frame = CGRect(x: 0, y: 0, width: 120, height: 60)
        RenderProbe.layout(deferred)
        let beforeCount = deferred.layoutPassCount

        deferred.setContentImmediately(content, theme: .default)
        #expect(deferred.layoutPassCount == beforeCount)

        let actualSize = deferred.boundingSize(for: width)
        #expect(actualSize == expectedSize)
        deferred.frame = CGRect(origin: .zero, size: actualSize)
        RenderProbe.layout(deferred)

        #expect(deferred.layoutPassCount == beforeCount + 1)
        #expect(deferred.contextViews.count == reference.contextViews.count)
        #expect(deferred.blockquoteBars.count == reference.blockquoteBars.count)
        for (lhs, rhs) in zip(deferred.contextViews, reference.contextViews) {
            #expect(lhs.superview === deferred)
            #expect(!lhs.isHidden)
            #expect(abs(lhs.frame.minY - rhs.frame.minY) <= 1.0)
            #expect(abs(lhs.frame.height - rhs.frame.height) <= 1.0)
        }
        for (lhs, rhs) in zip(deferred.blockquoteBars, reference.blockquoteBars) {
            #expect(abs(lhs.frame.minY - rhs.frame.minY) <= 1.0)
            #expect(abs(lhs.frame.height - rhs.frame.height) <= 1.0)
        }
    }

    @MainActor
    @Test
    func `Pure prose, list, and blockquote updates skip synchronous layout by default`() {
        let view = LayoutCountingMarkdownView()
        view.frame = CGRect(x: 0, y: 0, width: 320, height: 180)
        RenderProbe.layout(view)

        let baselineCount = view.layoutPassCount
        let content = RenderProbe.content(Self.richChatMarkdown, locale: .init(identifier: "zh-Hans"))
        view.setContentImmediately(content, theme: .default)

        #expect(view.layoutPassCount == baselineCount)

        let height = view.boundingSize(for: 320).height
        view.frame = CGRect(x: 0, y: 0, width: 320, height: height)
        RenderProbe.layout(view)
        #expect(view.blockquoteBars.count == 1)
    }

    // MARK: - Render Cache Sharing & Invalidation

    @MainActor
    @Test
    func `Cached document render matches cold build across sizing twin and visible view`() {
        let content = RenderProbe.content(Self.richChatMarkdown, locale: .init(identifier: "zh-Hans"))
        let coldContent = RenderProbe.content(Self.richChatMarkdown, locale: .init(identifier: "zh-Hans"))

        let twin = MarkdownTextView()
        twin.setContentImmediately(content, theme: .default)
        let twinSize = twin.boundingSize(for: 300)

        let visible = MarkdownTextView()
        visible.setContentImmediately(content, theme: .default)
        let visibleSize = visible.boundingSize(for: 300)

        let coldView = MarkdownTextView()
        coldView.setContentImmediately(coldContent, theme: .default)

        #expect(twinSize == visibleSize)
        #expect(
            RenderProbe.digest(visible.textLabelView.attributedText)
                == RenderProbe.digest(coldView.textLabelView.attributedText),
        )
    }

    @MainActor
    @Test
    func `Cached document render stays separated per theme`() {
        let content = RenderProbe.content(Self.richChatMarkdown, locale: .init(identifier: "zh-Hans"))
        let defaultTheme = MarkdownTheme.default
        var altTheme = MarkdownTheme.default
        altTheme.fonts.body = .systemFont(ofSize: 22)
        altTheme.colors.body = .systemBlue

        let view = MarkdownTextView()
        view.setContentImmediately(content, theme: defaultTheme)
        let defaultSize = view.boundingSize(for: 300)
        let defaultDigest = RenderProbe.digest(view.textLabelView.attributedText)

        view.setContentImmediately(content, theme: altTheme)
        let altSize = view.boundingSize(for: 300)
        let altDigest = RenderProbe.digest(view.textLabelView.attributedText)

        #expect(altSize.height > defaultSize.height)
        #expect(altDigest != defaultDigest)

        view.setContentImmediately(content, theme: defaultTheme)
        #expect(RenderProbe.digest(view.textLabelView.attributedText) == defaultDigest)
    }

    @MainActor
    @Test
    func `Two identical blockquotes keep distinct BlockquoteGroup instances when cached`() {
        let markdown = """
        > 相同引用 identical quote

        中间段落

        > 相同引用 identical quote
        """
        let content = RenderProbe.content(markdown, locale: .init(identifier: "zh-Hans"))

        let firstView = MarkdownTextView()
        firstView.setContentImmediately(content, theme: .default)

        let secondView = MarkdownTextView()
        secondView.setContentImmediately(content, theme: .default)
        let height = secondView.boundingSize(for: 320).height
        secondView.frame = CGRect(x: 0, y: 0, width: 320, height: height)
        RenderProbe.layout(secondView)

        #expect(secondView.blockquoteBars.count == 2)
        #expect(secondView.blockquoteBars[0].frame.maxY <= secondView.blockquoteBars[1].frame.minY)
    }

    @MainActor
    @Test
    func `Unkeyed decorate subclass does not leak stale decoration across state changes`() {
        let content = RenderProbe.content("Hello @alice from chat")
        let view = UnkeyedDecoratingView()
        view.highlightColor = .systemRed
        view.setContentImmediately(content, theme: .default)

        let redColor = view.textLabelView.attributedText.attribute(
            .foregroundColor,
            at: 6,
            effectiveRange: nil,
        ) as? PlatformColor
        #expect(redColor == .systemRed)

        // Subclass mutates external state and resets without calling `invalidateInlineDecoration()`.
        view.highlightColor = .systemGreen
        view.setContentImmediately(.init(), theme: .default)
        view.setContentImmediately(content, theme: .default)

        let greenColor = view.textLabelView.attributedText.attribute(
            .foregroundColor,
            at: 6,
            effectiveRange: nil,
        ) as? PlatformColor
        #expect(greenColor == .systemGreen)
    }

    @MainActor
    @Test
    func `Keyed decorate subclass reuses cached document and invalidates when key changes`() {
        let content = RenderProbe.content("Ping @bob right now")
        let view = KeyedDecoratingView()
        view.accent = .red
        view.setContentImmediately(content, theme: .default)
        #expect(view.decorationCalls > 0)

        let callsAfterFirstBuild = view.decorationCalls
        let secondView = KeyedDecoratingView()
        secondView.accent = .red
        secondView.setContentImmediately(content, theme: .default)
        #expect(secondView.decorationCalls == 0)
        #expect(
            RenderProbe.digest(secondView.textLabelView.attributedText)
                == RenderProbe.digest(view.textLabelView.attributedText),
        )

        // Changing the key triggers a fresh build with the new decoration.
        secondView.accent = .blue
        secondView.setContentImmediately(content, theme: .default)
        #expect(secondView.decorationCalls > 0)
        let blueColor = secondView.textLabelView.attributedText.attribute(
            .foregroundColor,
            at: 5,
            effectiveRange: nil,
        ) as? PlatformColor
        #expect(blueColor == .systemBlue)

        // `invalidateInlineDecoration()` flushes the cached entry even with the same key.
        let callsBeforeInvalidate = secondView.decorationCalls
        secondView.invalidateInlineDecoration()
        #expect(secondView.decorationCalls > callsBeforeInvalidate)
        #expect(callsAfterFirstBuild > 0)
    }

    @MainActor
    @Test
    func `MarkdownContent prewarm caches pure and mixed documents identically to cold build`() {
        let pureA = RenderProbe.content(Self.richChatMarkdown, locale: .init(identifier: "zh-Hans"))
        let pureB = RenderProbe.content(Self.richChatMarkdown, locale: .init(identifier: "zh-Hans"))
        pureA.prewarm(theme: .default)
        pureA.prewarm(theme: .default) // idempotent

        let viewA = MarkdownTextView()
        viewA.setContentImmediately(pureA, theme: .default)
        let viewB = MarkdownTextView()
        viewB.setContentImmediately(pureB, theme: .default)
        #expect(
            RenderProbe.digest(viewA.textLabelView.attributedText)
                == RenderProbe.digest(viewB.textLabelView.attributedText),
        )

        let mixedA = RenderProbe.content(Self.mixedContextMarkdown, locale: .init(identifier: "zh-Hans"))
        let mixedB = RenderProbe.content(Self.mixedContextMarkdown, locale: .init(identifier: "zh-Hans"))
        mixedA.prewarm(theme: .default)

        let mixedViewA = MarkdownTextView()
        mixedViewA.setContentImmediately(mixedA, theme: .default)
        let mixedViewB = MarkdownTextView()
        mixedViewB.setContentImmediately(mixedB, theme: .default)

        #expect(mixedViewA.contextViews.count == 2)
        #expect(
            RenderProbe.digest(mixedViewA.textLabelView.attributedText)
                == RenderProbe.digest(mixedViewB.textLabelView.attributedText),
        )
    }

    // MARK: - Throttle & Lazy Highlight Observer

    @MainActor
    @Test
    func `setContent coalesces updates and setContentImmediately cancels pending work`() async throws {
        let view = MarkdownTextView()
        view.throttleInterval = 0.05

        view.setContent(RenderProbe.content("first"))
        #expect(view.textLabelView.attributedText.string == "first\n")

        view.setContent(RenderProbe.content("second"))
        view.setContent(RenderProbe.content("third"))
        #expect(view.textLabelView.attributedText.string == "first\n")

        // Immediate update cancels the pending "third" update.
        view.setContentImmediately(RenderProbe.content("immediate"))
        #expect(view.textLabelView.attributedText.string == "immediate\n")

        try await Task.sleep(for: .milliseconds(90))
        #expect(view.textLabelView.attributedText.string == "immediate\n")

        // Throttled delivery still delivers the latest value after the window.
        view.setContent(RenderProbe.content("stream-1"))
        view.setContent(RenderProbe.content("stream-2"))
        view.setContent(RenderProbe.content("stream-3"))
        #expect(view.textLabelView.attributedText.string == "stream-1\n")

        try await Task.sleep(for: .milliseconds(90))
        #expect(view.textLabelView.attributedText.string == "stream-3\n")
    }

    @MainActor
    @Test
    func `Changing throttleInterval flushes pending streamed content`() {
        let view = MarkdownTextView()
        view.throttleInterval = 1.0

        view.setContent(RenderProbe.content("initial"))
        view.setContent(RenderProbe.content("queued"))
        #expect(view.textLabelView.attributedText.string == "initial\n")

        view.throttleInterval = 0.05
        #expect(view.textLabelView.attributedText.string == "queued\n")
    }

    @MainActor
    @Test
    func `CodeHighlighter observer registers lazily only when a code block is rendered`() {
        let view = MarkdownTextView()
        #expect(view.highlightObserver == nil)

        view.setContentImmediately(RenderProbe.content(Self.richChatMarkdown), theme: .default)
        #expect(view.highlightObserver == nil)
        #expect(view.renderedHighlightKeys.isEmpty)

        view.setContentImmediately(RenderProbe.content(Self.mixedContextMarkdown), theme: .default)
        #expect(view.highlightObserver != nil)
        #expect(!view.renderedHighlightKeys.isEmpty)
    }

    // MARK: - Line Counting & Font Resolution

    @MainActor
    @Test
    func `CodeViewConfiguration lineCount counts LF, CRLF, CR, and Unicode line breaks accurately`() {
        let samples: [(String, Int)] = [
            ("", 1),
            ("single line", 1),
            ("a\nb", 2),
            ("a\nb\n", 3),
            ("a\r\nb\r\nc", 3),
            ("a\rb\rc", 3),
            ("\n\n\n", 4),
            ("line1\u{2028}line2\u{2029}line3", 3),
            ("let x = 1\r\n\r\nlet y = 2\n", 4),
        ]
        for (sample, expected) in samples {
            #expect(
                CodeViewConfiguration.lineCount(in: sample) == expected,
                "mismatch for \(sample.debugDescription)",
            )
        }
    }
}

private final class LayoutCountingMarkdownView: MarkdownTextView {
    var layoutPassCount = 0

    #if canImport(UIKit)
        override func layoutSubviews() {
            layoutPassCount += 1
            super.layoutSubviews()
        }
    #elseif canImport(AppKit)
        override func layout() {
            layoutPassCount += 1
            super.layout()
        }
    #endif
}

private final class UnkeyedDecoratingView: MarkdownTextView {
    var highlightColor: PlatformColor = .systemRed

    override func decorate(inlineText text: NSAttributedString, theme _: MarkdownTheme) -> NSAttributedString {
        guard let range = text.string.range(of: "@alice") else { return text }
        let mutable = NSMutableAttributedString(attributedString: text)
        mutable.addAttribute(.foregroundColor, value: highlightColor, range: NSRange(range, in: text.string))
        return mutable
    }
}

private final class KeyedDecoratingView: MarkdownTextView {
    enum Accent: Hashable {
        case red
        case blue

        var color: PlatformColor {
            switch self {
            case .red: .systemRed
            case .blue: .systemBlue
            }
        }
    }

    var accent: Accent = .red
    var decorationCalls = 0

    override var inlineDecorationCacheKey: AnyHashable? {
        accent
    }

    override func decorate(inlineText text: NSAttributedString, theme _: MarkdownTheme) -> NSAttributedString {
        decorationCalls += 1
        guard let range = text.string.range(of: "@bob") else { return text }
        let mutable = NSMutableAttributedString(attributedString: text)
        mutable.addAttribute(.foregroundColor, value: accent.color, range: NSRange(range, in: text.string))
        return mutable
    }
}
