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

    private static let allMorphologiesPureMarkdown = """
    # 中文标题 Heading One

    纯文本包含 **中文粗体**、*中文斜体*、~~中文删除线~~、`inlineCode()`、[链接](https://example.com/docs) 与 ![配图](https://example.com/图片.png) 以及 ![icon](https://example.com/a.png)。

    多语种混排：日本語かな、한국어、العربية、Emoji 🚀。

    内联公式 $E = mc^2$ 与 \\(\\alpha + \\beta\\)，以及块级公式：

    $$
    a^2 + b^2 = c^2
    $$

    \\[
    \\sum_{i=1}^n i = \\frac{n(n+1)}{2}
    \\]

    - 无序项一 **加粗**
    - 无序项二
      - 嵌套项 *斜体*

    1. 编号项一
    2. 编号项二

    - [ ] 待办任务
    - [x] 已完成任务

    > 第一段引用内容
    >
    > > 嵌套引用内容

    > 重复引用内容

    中间段落

    > 重复引用内容
    """

    private static let allMorphologiesMixedMarkdown = allMorphologiesPureMarkdown + """


    ---

    ```swift
    func square(_ x: Int) -> Int {
        x * x
    }
    ```

    ```
    plain code without language
    ```

    | 指标 | 结果 | 链接 |
    | :-- | :-: | --: |
    | **帧率** | `120 fps` | [详情](https://example.com/perf) |
    | *内存* | ~~过高~~ 正常 | $O(1)$ |

    结尾段落 with **bold** and `tail`.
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
        var altTheme = MarkdownTheme.default
        altTheme.scaleFont(by: .large)

        view.setContentImmediately(proseContent, theme: .default)
        view.setContentImmediately(mixedContent, theme: .default)
        view.theme = altTheme
        view.setContent(proseContent)
        view.reset()

        #expect(view.layoutPassCount == baselineCount)
        #expect(view.contextViews.isEmpty)
        #expect(view.blockquoteBars.isEmpty)
        #expect(view.renderedHighlightKeys.isEmpty)
    }

    @MainActor
    @Test
    func `Deferred layout from zero bounds renders non-empty content on first real layout without looping`() {
        let width: CGFloat = 340
        let content = RenderProbe.content(Self.mixedContextMarkdown, locale: .init(identifier: "zh-Hans"))

        let view = LayoutCountingMarkdownView()
        view.defersLayoutDuringContentUpdate = true
        #expect(view.bounds == .zero)

        view.setContentImmediately(content, theme: .default)
        #expect(view.layoutPassCount == 0)

        let measured = view.boundingSize(for: width)
        #expect(measured.width > 0)
        #expect(measured.height > 0)

        view.frame = CGRect(origin: .zero, size: measured)
        // Rely strictly on layout invalidation recorded during `use(_:)`, without manually calling `markNeedsLayout()`.
        flushLayoutIfNeeded(view)

        #expect(view.layoutPassCount == 1)
        #expect(view.textLabelView.frame == view.bounds)
        #expect(view.textLabelView.attributedText.length > 0)
        #expect(view.contextViews.count == 2)
        #expect(view.contextViews.allSatisfy { $0.superview === view && !$0.isHidden && $0.frame.height > 0 && $0.frame.width > 0 })
        #expect(view.blockquoteBars.count == 1)
        #expect(view.blockquoteBars.allSatisfy { $0.superview === view && !$0.isHidden && $0.frame.height > 0 })

        // Calling layout again immediately must be a no-op (guards against layout feedback loops / 0x8BADF00D).
        flushLayoutIfNeeded(view)
        #expect(view.layoutPassCount == 1)
    }

    @MainActor
    @Test
    func `Deferred layout on recycled cell with unchanged frame still lays out once when flushed`() {
        let first = RenderProbe.content(Self.mixedContextMarkdown, locale: .init(identifier: "zh-Hans"))
        let second = RenderProbe.content("""
        更新后的开头段落。

        > 新的引用说明。

        ```swift
        let updated = true
        ```
        """, locale: .init(identifier: "zh-Hans"))

        let view = LayoutCountingMarkdownView()
        view.defersLayoutDuringContentUpdate = true
        let fixedFrame = CGRect(x: 0, y: 0, width: 340, height: 500)
        view.frame = fixedFrame
        view.setContentImmediately(first, theme: .default)
        flushLayoutIfNeeded(view)
        let afterFirstLayout = view.layoutPassCount
        #expect(afterFirstLayout >= 1)
        #expect(view.contextViews.count == 2)

        // Frame stays identical while content changes.
        view.setContentImmediately(second, theme: .default)
        #expect(view.layoutPassCount == afterFirstLayout)
        #expect(view.contextViews.count == 1)

        // `markLayoutAndDisplayDirty()` must trigger exactly one layout pass even without frame changes.
        flushLayoutIfNeeded(view)
        #expect(view.layoutPassCount == afterFirstLayout + 1)
        #expect(view.contextViews.allSatisfy { $0.superview === view && !$0.isHidden && $0.frame.height > 0 })
        #expect(view.blockquoteBars.count == 1)

        flushLayoutIfNeeded(view)
        #expect(view.layoutPassCount == afterFirstLayout + 1)
    }

    @MainActor
    @Test
    func `defersLayoutDuringContentUpdate false preserves synchronous layout for code and table blocks`() {
        let view = LayoutCountingMarkdownView()
        #expect(!view.defersLayoutDuringContentUpdate)
        let content = RenderProbe.content(Self.mixedContextMarkdown, locale: .init(identifier: "zh-Hans"))
        let size = CGSize(width: 340, height: 520)
        view.frame = CGRect(origin: .zero, size: size)
        RenderProbe.layout(view)
        let baselineCount = view.layoutPassCount

        view.setContentImmediately(content, theme: .default)

        // Default `false` triggers synchronous layout immediately for documents with context views.
        #expect(view.layoutPassCount == baselineCount + 1)
        #expect(view.contextViews.count == 2)
        #expect(view.contextViews.allSatisfy { $0.superview === view && !$0.isHidden && $0.frame.height > 0 })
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
    func `inlineDecorationCacheKey strictly isolates keys, shares across sizing twin, and invalidates on theme, font, and scale changes`() {
        let content = RenderProbe.content("Ping @bob in chat with **中文** and `code`", locale: .init(identifier: "zh-Hans"))

        // 1. Interleaved views with different keys and a plain view never cross-contaminate.
        let redSizingTwin = KeyedDecoratingView()
        redSizingTwin.accent = .red
        redSizingTwin.setContentImmediately(content, theme: .default)
        let redSize = redSizingTwin.boundingSize(for: 320)
        #expect(redSizingTwin.decorationCalls > 0)

        let blueView = KeyedDecoratingView()
        blueView.accent = .blue
        blueView.setContentImmediately(content, theme: .default)
        #expect(blueView.decorationCalls > 0)

        let plainView = MarkdownTextView()
        plainView.setContentImmediately(content, theme: .default)

        // Second view with `.red` hits cache populated by `redSizingTwin` (0 decoration calls).
        let redVisible = KeyedDecoratingView()
        redVisible.accent = .red
        redVisible.setContentImmediately(content, theme: .default)
        #expect(redVisible.decorationCalls == 0)
        #expect(redVisible.boundingSize(for: 320) == redSize)

        // Second view with `.blue` hits cache populated by `blueView` (0 decoration calls).
        let blueVisible = KeyedDecoratingView()
        blueVisible.accent = .blue
        blueVisible.setContentImmediately(content, theme: .default)
        #expect(blueVisible.decorationCalls == 0)

        let atOffset = (content.blocks.isEmpty ? 0 : (redVisible.textLabelView.attributedText.string as NSString).range(of: "@bob").location)
        #expect(redVisible.textLabelView.attributedText.attribute(.foregroundColor, at: atOffset, effectiveRange: nil) as? PlatformColor == .systemRed)
        #expect(blueVisible.textLabelView.attributedText.attribute(.foregroundColor, at: atOffset, effectiveRange: nil) as? PlatformColor == .systemBlue)
        #expect(plainView.textLabelView.attributedText.attribute(.foregroundColor, at: atOffset, effectiveRange: nil) as? PlatformColor == MarkdownTheme.default.colors.body)

        // 2. Switching theme color, font, FontScale, or aligned point size invalidates cache even with the same key.
        var largeScaledTheme = MarkdownTheme.default
        largeScaledTheme.scaleFont(by: .huge)
        redVisible.setContentImmediately(content, theme: largeScaledTheme)
        #expect(redVisible.decorationCalls > 0)
        let hugeSize = redVisible.boundingSize(for: 320)
        #expect(hugeSize.height > redSize.height)

        var alignedTheme = MarkdownTheme.default
        alignedTheme.align(to: 26)
        let callsBeforeAlign = redVisible.decorationCalls
        redVisible.setContentImmediately(content, theme: alignedTheme)
        #expect(redVisible.decorationCalls > callsBeforeAlign)
        #expect(RenderProbe.font(at: "Ping", in: redVisible.textLabelView.attributedText)?.pointSize == 26)

        var tintedTheme = MarkdownTheme.default
        tintedTheme.colors.body = .systemPurple
        let callsBeforeColor = redVisible.decorationCalls
        redVisible.setContentImmediately(content, theme: tintedTheme)
        #expect(redVisible.decorationCalls > callsBeforeColor)
        #expect(RenderProbe.color(at: "Ping", in: redVisible.textLabelView.attributedText) == .systemPurple)

        // 3. Mixed document (code + prose) also shares pure blocks for matching key and isolates different keys.
        let mixedContent = RenderProbe.content("Hello @bob\n\n```swift\nlet x = 1\n```\n\nBye @bob")
        let mixedRedTwin = KeyedDecoratingView()
        mixedRedTwin.accent = .red
        mixedRedTwin.setContentImmediately(mixedContent, theme: .default)
        #expect(mixedRedTwin.decorationCalls > 0)

        let mixedRedVisible = KeyedDecoratingView()
        mixedRedVisible.accent = .red
        mixedRedVisible.setContentImmediately(mixedContent, theme: .default)
        #expect(mixedRedVisible.decorationCalls == 0)

        let mixedBlueVisible = KeyedDecoratingView()
        mixedBlueVisible.accent = .blue
        mixedBlueVisible.setContentImmediately(mixedContent, theme: .default)
        #expect(mixedBlueVisible.decorationCalls > 0)
        let bobRange = (mixedBlueVisible.textLabelView.attributedText.string as NSString).range(of: "@bob")
        #expect(mixedBlueVisible.textLabelView.attributedText.attribute(.foregroundColor, at: bobRange.location, effectiveRange: nil) as? PlatformColor == .systemBlue)

        // 4. Plain MarkdownTextView sizing twin and MarkdownStreamView share cache; unkeyed MarkdownStreamView subclass stays isolated.
        let streamShared = RenderProbe.content("Shared between text view and stream view.")
        let textTwin = MarkdownTextView()
        textTwin.setContentImmediately(streamShared, theme: .default)
        let streamView = MarkdownStreamView()
        streamView.setContentImmediately(streamShared, theme: .default)
        #expect(
            RenderProbe.digest(textTwin.textLabelView.attributedText)
                == RenderProbe.digest(streamView.textLabelView.attributedText),
        )
        #expect(textTwin.textLabelView.attributedText === streamView.textLabelView.attributedText)

        let unkeyedStream = UnkeyedStreamDecoratingView()
        unkeyedStream.setContentImmediately(content, theme: .default)
        let streamBobRange = (unkeyedStream.textLabelView.attributedText.string as NSString).range(of: "@bob")
        #expect(unkeyedStream.textLabelView.attributedText.attribute(.foregroundColor, at: streamBobRange.location, effectiveRange: nil) as? PlatformColor == .systemOrange)

        // 5. Cycling more than perContentCacheLimit (4) distinct themes on one MarkdownContent evicts cleanly without stale entries.
        let evictionView = KeyedDecoratingView()
        evictionView.accent = .red
        for pointSize in [12.0, 14.0, 16.0, 18.0, 20.0, 22.0] as [CGFloat] {
            var theme = MarkdownTheme.default
            theme.align(to: pointSize)
            evictionView.setContentImmediately(content, theme: theme)
            #expect(RenderProbe.font(at: "Ping", in: evictionView.textLabelView.attributedText)?.pointSize == pointSize)
        }
    }

    @MainActor
    @Test
    func `MarkdownContent prewarm caches pure and mixed documents identically to cold build`() {
        // Empty content prewarm is a safe no-op.
        let empty = MarkdownContent()
        empty.prewarm(theme: .default)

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
        mixedA.prewarm(theme: .default) // idempotent for mixed documents too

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

    @MainActor
    @Test
    func `MarkdownContent prewarm matches cold render byte-for-byte across all morphologies including math, images, links, and CJK styles`() throws {
        let locale = Locale(identifier: "zh-Hans")
        let width: CGFloat = 360

        for markdown in [Self.allMorphologiesPureMarkdown, Self.allMorphologiesMixedMarkdown] {
            let prewarmed = RenderProbe.content(markdown, theme: .default, locale: locale)
            let cold = RenderProbe.content(markdown, theme: .default, locale: locale)

            #expect(!prewarmed.rendered.isEmpty, "math expressions should populate rendered map")
            prewarmed.prewarm(theme: .default)
            prewarmed.prewarm(theme: .default)

            let prewarmedView = MarkdownTextView()
            prewarmedView.setContentImmediately(prewarmed, theme: .default)
            let prewarmedSize = prewarmedView.boundingSize(for: width)
            prewarmedView.frame = CGRect(origin: .zero, size: prewarmedSize)
            RenderProbe.layout(prewarmedView)

            let coldView = MarkdownTextView()
            coldView.setContentImmediately(cold, theme: .default)
            let coldSize = coldView.boundingSize(for: width)
            coldView.frame = CGRect(origin: .zero, size: coldSize)
            RenderProbe.layout(coldView)

            let prewarmedDigest = RenderProbe.digest(prewarmedView.textLabelView.attributedText)
            let coldDigest = RenderProbe.digest(coldView.textLabelView.attributedText)
            #expect(
                prewarmedDigest == coldDigest,
                "\(RenderProbe.firstDifference(prewarmedDigest, coldDigest))",
            )
            #expect(
                RenderProbe.attachmentTexts(in: prewarmedView.textLabelView.attributedText)
                    == RenderProbe.attachmentTexts(in: coldView.textLabelView.attributedText),
            )
            #expect(prewarmedSize == coldSize)
            #expect(prewarmedView.contextViews.count == coldView.contextViews.count)
            #expect(prewarmedView.blockquoteBars.count == coldView.blockquoteBars.count)

            // Whole-document `fixAttributes` sweep must be a fixed point on prewarmed output.
            let swept = try #require(prewarmedView.textLabelView.attributedText.mutableCopy() as? NSMutableAttributedString)
            swept.fixAttributes(in: NSRange(location: 0, length: swept.length))
            let sweptDigest = RenderProbe.digest(swept)
            #expect(
                prewarmedDigest == sweptDigest,
                "\(RenderProbe.firstDifference(prewarmedDigest, sweptDigest))",
            )
        }
    }

    @MainActor
    @Test
    func `Math-bearing documents render math attachments while math-free documents skip rendering`() {
        let mathFree = RenderProbe.content(Self.richChatMarkdown, locale: .init(identifier: "zh-Hans"))
        #expect(mathFree.rendered.isEmpty)

        let mathDoc = RenderProbe.content("""
        Inline $x^2$ and block:

        $$
        a^2 + b^2 = c^2
        $$
        """)
        #expect(mathDoc.rendered.count == 2)

        let view = MarkdownTextView()
        view.setContentImmediately(mathDoc, theme: .default)
        let size = view.boundingSize(for: 320)
        #expect(size.width > 0)
        #expect(size.height > 0)

        var latexValues: [String] = []
        let text = view.textLabelView.attributedText
        text.enumerateAttribute(.mathLatexContent, in: NSRange(location: 0, length: text.length)) { value, _, _ in
            if let latex = value as? String {
                latexValues.append(latex.trimmingCharacters(in: .whitespacesAndNewlines))
            }
        }
        #expect(latexValues.contains("x^2"))
        #expect(latexValues.contains("a^2 + b^2 = c^2"))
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

        // Once code blocks are cleared, untargeted highlight notifications must not rebuild or mutate the view.
        let pure = RenderProbe.content("Plain after code")
        let applyCounter = ApplyCountingMarkdownView()
        applyCounter.setContentImmediately(RenderProbe.content(Self.mixedContextMarkdown), theme: .default)
        #expect(applyCounter.highlightObserver != nil)
        applyCounter.setContentImmediately(pure, theme: .default)
        #expect(applyCounter.renderedHighlightKeys.isEmpty)
        let countBeforeNotification = applyCounter.applyDocumentCount
        NotificationCenter.default.post(name: CodeHighlighter.highlightDidUpdateNotification, object: nil)
        #expect(applyCounter.applyDocumentCount == countBeforeNotification)
    }

    @MainActor
    @Test
    func `Nil or zero throttleInterval delivers immediately and reset cancels pending updates`() async throws {
        let view = MarkdownTextView()
        view.throttleInterval = nil
        view.setContent(RenderProbe.content("sync-1"))
        view.setContent(RenderProbe.content("sync-2"))
        #expect(view.textLabelView.attributedText.string == "sync-2\n")

        view.throttleInterval = 0
        view.setContent(RenderProbe.content("zero-1"))
        view.setContent(RenderProbe.content("zero-2"))
        #expect(view.textLabelView.attributedText.string == "zero-2\n")

        view.throttleInterval = 0.05
        view.setContent(RenderProbe.content("first"))
        view.setContent(RenderProbe.content("should-be-cancelled"))
        view.reset()
        #expect(view.textLabelView.attributedText.length == 0)

        try await Task.sleep(for: .milliseconds(90))
        #expect(view.textLabelView.attributedText.length == 0)
    }

    @MainActor
    @Test
    func `Background thread CodeHighlighter notification safely updates CodeView on MainActor`() async throws {
        let uniqueCode = "let backgroundNotifyToken_\(UUID().uuidString.replacingOccurrences(of: "-", with: "_")) = 123"
        let markdown = """
        ```swift
        \(uniqueCode)
        ```
        """
        let view = RenderProbe.view(markdown)
        let codeView = try #require(view.contextViews.compactMap { $0 as? CodeView }.first)
        let parsedBlock = MarkdownParser().parse(markdown).document.first
        guard case let .codeBlock(language, rawContent) = parsedBlock else {
            Issue.record("Expected code block")
            return
        }
        let key = CodeHighlighter.current.key(for: rawContent, language: language)
        _ = CodeHighlighter.current.highlight(key: key, content: rawContent, language: language)

        // Post from a background queue to exercise the non-main-thread hop in `ensureHighlightObserverIfNeeded`.
        let notificationName = CodeHighlighter.highlightDidUpdateNotification
        let keysUserInfoKey = CodeHighlighter.highlightedKeysUserInfoKey
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                NotificationCenter.default.post(
                    name: notificationName,
                    object: nil,
                    userInfo: [keysUserInfoKey: Set([key])],
                )
                continuation.resume()
            }
        }
        // Let the dispatched main-queue update execute.
        try await Task.sleep(for: .milliseconds(30))

        #expect(codeView.highlightedKey == key)
    }

    @MainActor
    @Test
    func `Views with lazy observers, active throttles, streaming, and render caches release with zero memory leaks`() async throws {
        let retainedContent = RenderProbe.content("Ping @bob with **中文**")
        let mixedContent = RenderProbe.content(Self.mixedContextMarkdown, locale: .init(identifier: "zh-Hans"))

        weak var weakPlain: MarkdownTextView?
        weak var weakCodeViewHost: MarkdownTextView?
        weak var weakThrottled: MarkdownTextView?
        weak var weakStream: MarkdownStreamView?
        weak var weakKeyed: KeyedDecoratingView?

        autoreleasepool {
            let plain = MarkdownTextView()
            plain.setContentImmediately(retainedContent, theme: .default)
            weakPlain = plain

            let codeHost = MarkdownTextView()
            codeHost.setContentImmediately(mixedContent, theme: .default)
            #expect(codeHost.highlightObserver != nil)
            weakCodeViewHost = codeHost

            let throttled = MarkdownTextView()
            throttled.throttleInterval = 0.2
            throttled.setContent(RenderProbe.content("start"))
            throttled.setContent(RenderProbe.content("in-flight"))
            weakThrottled = throttled

            let stream = MarkdownStreamView()
            stream.isStreaming = true
            stream.setContent(mixedContent)
            weakStream = stream

            let keyed = KeyedDecoratingView()
            keyed.accent = .red
            keyed.setContentImmediately(retainedContent, theme: .default)
            weakKeyed = keyed
        }

        #expect(weakPlain == nil)
        #expect(weakCodeViewHost == nil)
        #expect(weakThrottled == nil)
        #expect(weakStream == nil)
        #expect(weakKeyed == nil)

        // Post notifications (main + background, with & without keys) after views deallocated to verify observer removal.
        NotificationCenter.default.post(name: CodeHighlighter.highlightDidUpdateNotification, object: nil)
        NotificationCenter.default.post(
            name: CodeHighlighter.highlightDidUpdateNotification,
            object: nil,
            userInfo: [CodeHighlighter.highlightedKeysUserInfoKey: Set([42])],
        )
        let notificationName = CodeHighlighter.highlightDidUpdateNotification
        await withCheckedContinuation { continuation in
            DispatchQueue.global().async {
                NotificationCenter.default.post(name: notificationName, object: nil)
                continuation.resume()
            }
        }
        try await Task.sleep(for: .milliseconds(240))
        #expect(retainedContent.blocks.count == 1)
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

private final class UnkeyedStreamDecoratingView: MarkdownStreamView {
    override func decorate(inlineText text: NSAttributedString, theme _: MarkdownTheme) -> NSAttributedString {
        guard let range = text.string.range(of: "@bob") else { return text }
        let mutable = NSMutableAttributedString(attributedString: text)
        mutable.addAttribute(.foregroundColor, value: PlatformColor.systemOrange, range: NSRange(range, in: text.string))
        return mutable
    }
}

private final class ApplyCountingMarkdownView: MarkdownTextView {
    var applyDocumentCount = 0

    override func applyDocument(_ document: NSAttributedString, newContextViews: [PlatformView], animated: Bool) {
        applyDocumentCount += 1
        super.applyDocument(document, newContextViews: newContextViews, animated: animated)
    }
}

@MainActor
private func flushLayoutIfNeeded(_ view: MarkdownTextView) {
    #if canImport(UIKit)
        view.layoutIfNeeded()
    #elseif canImport(AppKit)
        view.layoutSubtreeIfNeeded()
    #endif
}
