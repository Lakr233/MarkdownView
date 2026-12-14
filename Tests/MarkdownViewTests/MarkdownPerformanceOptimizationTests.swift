import Foundation
import Litext
import MarkdownParser
@testable import MarkdownView
import SwiftUI
import Testing

#if canImport(UIKit)
    import UIKit
#elseif canImport(AppKit)
    import AppKit
#endif

@MainActor
struct MarkdownPerformanceOptimizationTests {
    private nonisolated static let richChatMarkdown = """
    排查记录：在 **iPhone 16 Pro** 上验证 `MarkdownTextView` 与 [布局路径](https://example.com/layout)。

    - **中文加粗**：列表第一项带 `inlineCode()`
    - **嵌套列表**：第二项带 [链接](https://example.com/item)
      - 子列表项 *斜体* 与 ~~删除线~~

    > **引用块**：确保 CJK 与 English 混排换行和左侧竖条保持一致。
    """

    private nonisolated static let mixedContextMarkdown = """
    前置中文段落，包含 **加粗** 与 `swift test`。

    ```swift
    func greet(_ name: String) -> String { "Hello, \\(name)!" }
    ```

    | 阶段 | 状态 |
    | :-- | --: |
    | **解析** | `0.01 ms` |
    | **布局** | `0.25 ms` |

    > 结尾引用说明。
    """

    private nonisolated static let allMorphologiesPureMarkdown = """
    # 中文标题 Heading One

    纯文本包含 **中文粗体**、*中文斜体*、~~中文删除线~~、`inlineCode()`、[链接](https://example.com/docs) 与 ![配图](https://example.com/图片.png) 以及 ![icon](https://example.com/a.png)。

    多语种混排：日本語かな、한국어、العربية、Emoji 🚀。内联公式 $E = mc^2$ 与 \\(\\alpha + \\beta\\)：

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

    private nonisolated static let allMorphologiesMixedMarkdown = allMorphologiesPureMarkdown + """


    ---

    ```swift
    func square(_ x: Int) -> Int { x * x }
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

    private func renderAndLayout(_ content: MarkdownContent, theme: MarkdownTheme = .default, width: CGFloat) -> (MarkdownTextView, CGSize) {
        let view = MarkdownTextView()
        view.setContentImmediately(content, theme: theme)
        let size = view.boundingSize(for: width)
        view.frame = CGRect(origin: .zero, size: size)
        RenderProbe.layout(view)
        return (view, size)
    }

    // MARK: - Deferred Layout

    @Test
    func `defersLayoutDuringContentUpdate skips synchronous layout during set and reset`() {
        let view = LayoutCountingMarkdownView()
        view.defersLayoutDuringContentUpdate = true
        view.frame = CGRect(x: 0, y: 0, width: 320, height: 220)
        RenderProbe.layout(view)
        let baseline = view.layoutPassCount

        let prose = RenderProbe.content(Self.richChatMarkdown, locale: .init(identifier: "zh-Hans"))
        let mixed = RenderProbe.content(Self.mixedContextMarkdown, locale: .init(identifier: "zh-Hans"))
        var altTheme = MarkdownTheme.default; altTheme.scaleFont(by: .large)

        view.setContentImmediately(prose, theme: .default)
        view.setContentImmediately(mixed, theme: .default)
        view.theme = altTheme
        view.setContent(prose)
        view.reset()

        #expect(view.layoutPassCount == baseline && view.contextViews.isEmpty && view.blockquoteBars.isEmpty && view.renderedHighlightKeys.isEmpty)
    }

    @Test(arguments: [CGRect.zero, CGRect(x: 0, y: 0, width: 120, height: 60)])
    func `Deferred layout places code, table, and blockquote bars accurately once laid out without looping`(initialFrame: CGRect) {
        let width: CGFloat = 340
        let content = RenderProbe.content(Self.mixedContextMarkdown, locale: .init(identifier: "zh-Hans"))
        let (reference, expectedSize) = renderAndLayout(content, width: width)

        let view = LayoutCountingMarkdownView()
        view.defersLayoutDuringContentUpdate = true
        view.frame = initialFrame
        if initialFrame != .zero { RenderProbe.layout(view) }
        let beforeCount = view.layoutPassCount

        view.setContentImmediately(content, theme: .default)
        #expect(view.layoutPassCount == beforeCount)

        let measured = view.boundingSize(for: width)
        #expect(measured == expectedSize && measured.width > 0 && measured.height > 0)

        view.frame = CGRect(origin: .zero, size: measured)
        view.flushLayout() // relies on invalidation recorded during use(_:) without marking dirty again

        #expect(view.layoutPassCount == beforeCount + 1)
        #expect(view.textLabelView.frame == view.bounds && view.textLabelView.attributedText.length > 0)
        #expect(view.contextViews.count == reference.contextViews.count && view.blockquoteBars.count == reference.blockquoteBars.count)
        for (lhs, rhs) in zip(view.contextViews, reference.contextViews) {
            #expect(lhs.superview === view && !lhs.isHidden && lhs.frame.width > 0 && lhs.frame.height > 0)
            #expect(abs(lhs.frame.minY - rhs.frame.minY) <= 1.0 && abs(lhs.frame.height - rhs.frame.height) <= 1.0)
        }
        for (lhs, rhs) in zip(view.blockquoteBars, reference.blockquoteBars) {
            #expect(lhs.superview === view && !lhs.isHidden && abs(lhs.frame.minY - rhs.frame.minY) <= 1.0 && abs(lhs.frame.height - rhs.frame.height) <= 1.0)
        }
        view.flushLayout()
        #expect(view.layoutPassCount == beforeCount + 1)
    }

    @Test
    func `Deferred layout on recycled cell lays out once, while default layout runs sync for context views and skips pure prose`() {
        let first = RenderProbe.content(Self.mixedContextMarkdown, locale: .init(identifier: "zh-Hans"))
        let second = RenderProbe.content("更新后的开头段落。\n\n> 新的引用说明。\n\n```swift\nlet updated = true\n```", locale: .init(identifier: "zh-Hans"))

        let deferred = LayoutCountingMarkdownView()
        deferred.defersLayoutDuringContentUpdate = true
        deferred.frame = CGRect(x: 0, y: 0, width: 340, height: 500)
        deferred.setContentImmediately(first, theme: .default); deferred.flushLayout()
        let afterFirst = deferred.layoutPassCount
        #expect(afterFirst >= 1 && deferred.contextViews.count == 2)

        deferred.setContentImmediately(second, theme: .default)
        #expect(deferred.layoutPassCount == afterFirst && deferred.contextViews.count == 1)
        deferred.flushLayout()
        #expect(deferred.layoutPassCount == afterFirst + 1 && deferred.blockquoteBars.count == 1)
        #expect(deferred.contextViews.allSatisfy { $0.superview === deferred && !$0.isHidden && $0.frame.height > 0 })
        deferred.flushLayout()
        #expect(deferred.layoutPassCount == afterFirst + 1)

        let sync = LayoutCountingMarkdownView()
        #expect(!sync.defersLayoutDuringContentUpdate)
        sync.frame = CGRect(x: 0, y: 0, width: 340, height: 520)
        RenderProbe.layout(sync)
        let baseline = sync.layoutPassCount
        sync.setContentImmediately(RenderProbe.content(Self.richChatMarkdown, locale: .init(identifier: "zh-Hans")), theme: .default)
        #expect(sync.layoutPassCount == baseline)
        sync.frame = CGRect(x: 0, y: 0, width: 340, height: sync.boundingSize(for: 340).height)
        RenderProbe.layout(sync)
        #expect(sync.blockquoteBars.count == 1)

        let beforeMixed = sync.layoutPassCount
        sync.setContentImmediately(first, theme: .default)
        #expect(sync.layoutPassCount == beforeMixed + 1 && sync.contextViews.count == 2)
        #expect(sync.contextViews.allSatisfy { $0.superview === sync && !$0.isHidden && $0.frame.height > 0 })
    }

    // MARK: - Single-build theme + content

    @Test
    func `Theme and content update in a single build across MarkdownTextView, Coordinator, and SwiftUI`() async throws {
        var altTheme = MarkdownTheme.default; altTheme.align(to: 24); altTheme.colors.body = .systemBlue
        let first = RenderProbe.content("First message body."), second = RenderProbe.content("Second message body.")

        let combined = ApplyCountingMarkdownView()
        combined.setContentImmediately(first, theme: .default)
        let beforeCombined = combined.applyDocumentCount
        combined.setContentImmediately(second, theme: altTheme)
        #expect(combined.applyDocumentCount == beforeCombined + 1)

        let separate = ApplyCountingMarkdownView()
        separate.setContentImmediately(first, theme: .default)
        let beforeSeparate = separate.applyDocumentCount
        separate.theme = altTheme; separate.setContentImmediately(second)
        #expect(separate.applyDocumentCount == beforeSeparate + 2)

        let coordView = ApplyCountingMarkdownView(), coordinator = MarkdownViewCoordinator()
        coordinator.setTextThrottled("First", theme: .default, on: coordView)
        #expect(coordView.applyDocumentCount == 1)
        try await Task.sleep(for: .milliseconds(70))
        coordinator.setTextThrottled("Second", theme: altTheme, on: coordView)
        #expect(coordView.applyDocumentCount == 2)

        let s1 = RenderProbe.content("SwiftUI initial content."), s2 = RenderProbe.content("SwiftUI updated content.")
        let hosted = RenderProbe.hostInWindow(MarkdownView(s1, theme: .default), size: CGSize(width: 360, height: 400))
        defer { hosted.close() }
        let hostedView = try #require(hosted.rootPlatformView.firstDescendant(of: MarkdownTextView.self))
        hosted.rootView = MarkdownView(s2, theme: altTheme)
        hosted.rootPlatformView.markNeedsLayout(); hosted.layout()

        let key = MarkdownTextView.defaultInlineDecorationCacheKey
        #expect(hostedView.content === s2 && hostedView.theme == altTheme)
        #expect(s1.cachedRender(theme: altTheme, decorationKey: key) == nil && s2.cachedRender(theme: .default, decorationKey: key) == nil && s2.cachedRender(theme: altTheme, decorationKey: key) != nil)
    }

    // MARK: - Render Cache Sharing & Invalidation

    @Test
    func `Cached document render shares across views, separates themes, and isolates identical blockquotes`() {
        let content = RenderProbe.content(Self.richChatMarkdown, locale: .init(identifier: "zh-Hans"))
        let cold = RenderProbe.content(Self.richChatMarkdown, locale: .init(identifier: "zh-Hans"))

        let twin = MarkdownTextView(); twin.setContentImmediately(content, theme: .default)
        let twinSize = twin.boundingSize(for: 300)
        let visible = MarkdownTextView(); visible.setContentImmediately(content, theme: .default)
        #expect(visible.boundingSize(for: 300) == twinSize)

        let coldView = MarkdownTextView(); coldView.setContentImmediately(cold, theme: .default)
        RenderProbe.expectEqualDigest(visible.textLabelView.attributedText, coldView.textLabelView.attributedText)

        var altTheme = MarkdownTheme.default; altTheme.fonts.body = .systemFont(ofSize: 22); altTheme.colors.body = .systemBlue
        let defaultDigest = RenderProbe.digest(visible.textLabelView.attributedText)
        visible.setContentImmediately(content, theme: altTheme)
        #expect(visible.boundingSize(for: 300).height > twinSize.height && RenderProbe.digest(visible.textLabelView.attributedText) != defaultDigest)
        visible.setContentImmediately(content, theme: .default)
        #expect(RenderProbe.digest(visible.textLabelView.attributedText) == defaultDigest)

        let quotes = RenderProbe.content("> 相同引用 identical quote\n\n中间段落\n\n> 相同引用 identical quote", locale: .init(identifier: "zh-Hans"))
        let q1 = MarkdownTextView(); q1.setContentImmediately(quotes, theme: .default)
        let (q2, _) = renderAndLayout(quotes, width: 320)
        #expect(q2.blockquoteBars.count == 2 && q2.blockquoteBars[0].frame.maxY <= q2.blockquoteBars[1].frame.minY)
    }

    @Test
    func `inlineDecorationCacheKey isolates keys, shares across twins, invalidates on theme or flush, and keeps unkeyed subclasses isolated`() {
        let alice = RenderProbe.content("Hello @alice from chat")
        let unkeyed = UnkeyedDecoratingView(); unkeyed.highlightColor = .systemRed
        unkeyed.setContentImmediately(alice, theme: .default)
        #expect(RenderProbe.color(at: "@alice", in: unkeyed.textLabelView.attributedText) == .systemRed)
        unkeyed.highlightColor = .systemGreen
        unkeyed.setContentImmediately(.init(), theme: .default); unkeyed.setContentImmediately(alice, theme: .default)
        #expect(RenderProbe.color(at: "@alice", in: unkeyed.textLabelView.attributedText) == .systemGreen)

        let content = RenderProbe.content("Ping @bob in chat with **中文** and `code`", locale: .init(identifier: "zh-Hans"))
        func colorAtBob(_ view: MarkdownTextView) -> PlatformColor? { RenderProbe.color(at: "@bob", in: view.textLabelView.attributedText) }

        let redTwin = KeyedDecoratingView(); redTwin.accent = .red; redTwin.setContentImmediately(content, theme: .default)
        let redSize = redTwin.boundingSize(for: 320)
        let blueView = KeyedDecoratingView(); blueView.accent = .blue; blueView.setContentImmediately(content, theme: .default)
        let plainView = MarkdownTextView(); plainView.setContentImmediately(content, theme: .default)
        #expect(redTwin.decorationCalls > 0 && blueView.decorationCalls > 0)

        let redVisible = KeyedDecoratingView(); redVisible.accent = .red; redVisible.setContentImmediately(content, theme: .default)
        let blueVisible = KeyedDecoratingView(); blueVisible.accent = .blue; blueVisible.setContentImmediately(content, theme: .default)
        #expect(redVisible.decorationCalls == 0 && redVisible.boundingSize(for: 320) == redSize && blueVisible.decorationCalls == 0)
        RenderProbe.expectEqualDigest(redVisible.textLabelView.attributedText, redTwin.textLabelView.attributedText)
        #expect(colorAtBob(redVisible) == .systemRed && colorAtBob(blueVisible) == .systemBlue && colorAtBob(plainView) == MarkdownTheme.default.colors.body)

        blueVisible.accent = .red; blueVisible.setContentImmediately(content, theme: .default)
        #expect(colorAtBob(blueVisible) == .systemRed)
        let beforeInvalidate = blueVisible.decorationCalls
        blueVisible.invalidateInlineDecoration()
        #expect(blueVisible.decorationCalls > beforeInvalidate)

        let themeMutations: [(inout MarkdownTheme) -> Void] = [{ $0.scaleFont(by: .huge) }, { $0.align(to: 26) }, { $0.colors.body = .systemPurple }]
        for (idx, mutate) in themeMutations.enumerated() {
            var theme = MarkdownTheme.default; mutate(&theme)
            let before = redVisible.decorationCalls
            redVisible.setContentImmediately(content, theme: theme)
            #expect(redVisible.decorationCalls > before)
            if idx == 0 { #expect(redVisible.boundingSize(for: 320).height > redSize.height) }
            if idx == 1 { #expect(RenderProbe.font(at: "Ping", in: redVisible.textLabelView.attributedText)?.pointSize == 26) }
            if idx == 2 { #expect(RenderProbe.color(at: "Ping", in: redVisible.textLabelView.attributedText) == .systemPurple) }
        }

        let mixed = RenderProbe.content("Hello @bob\n\n```swift\nlet x = 1\n```\n\nBye @bob")
        let mixedRedTwin = KeyedDecoratingView(); mixedRedTwin.accent = .red; mixedRedTwin.setContentImmediately(mixed, theme: .default)
        let mixedRedVisible = KeyedDecoratingView(); mixedRedVisible.accent = .red; mixedRedVisible.setContentImmediately(mixed, theme: .default)
        let mixedBlueVisible = KeyedDecoratingView(); mixedBlueVisible.accent = .blue; mixedBlueVisible.setContentImmediately(mixed, theme: .default)
        #expect(mixedRedTwin.decorationCalls > 0 && mixedRedVisible.decorationCalls == 0 && mixedBlueVisible.decorationCalls > 0 && colorAtBob(mixedBlueVisible) == .systemBlue)

        let shared = RenderProbe.content("Shared between text view and stream view.")
        let textTwin = MarkdownTextView(); textTwin.setContentImmediately(shared, theme: .default)
        let streamView = MarkdownStreamView(); streamView.setContentImmediately(shared, theme: .default)
        #expect(textTwin.textLabelView.attributedText === streamView.textLabelView.attributedText)

        let unkeyedStream = UnkeyedStreamDecoratingView(); unkeyedStream.setContentImmediately(content, theme: .default)
        #expect(colorAtBob(unkeyedStream) == .systemOrange)

        let evictionView = KeyedDecoratingView(); evictionView.accent = .red
        for pointSize in [12.0, 14.0, 16.0, 18.0, 20.0, 22.0] as [CGFloat] {
            var theme = MarkdownTheme.default; theme.align(to: pointSize)
            evictionView.setContentImmediately(content, theme: theme)
            #expect(RenderProbe.font(at: "Ping", in: evictionView.textLabelView.attributedText)?.pointSize == pointSize)
        }
    }

    @Test(arguments: [richChatMarkdown, mixedContextMarkdown, allMorphologiesPureMarkdown, allMorphologiesMixedMarkdown])
    func `MarkdownContent prewarm matches cold render byte-for-byte across all morphologies`(markdown: String) throws {
        MarkdownContent().prewarm(theme: .default)
        let locale = Locale(identifier: "zh-Hans")
        let prewarmed = RenderProbe.content(markdown, theme: .default, locale: locale)
        let cold = RenderProbe.content(markdown, theme: .default, locale: locale)
        if markdown.contains("$E = mc^2$") { #expect(!prewarmed.rendered.isEmpty) }
        prewarmed.prewarm(theme: .default); prewarmed.prewarm(theme: .default)

        let (prewarmedView, prewarmedSize) = renderAndLayout(prewarmed, width: 360)
        let (coldView, coldSize) = renderAndLayout(cold, width: 360)

        RenderProbe.expectEqualDigest(prewarmedView.textLabelView.attributedText, coldView.textLabelView.attributedText)
        #expect(RenderProbe.attachmentTexts(in: prewarmedView.textLabelView.attributedText) == RenderProbe.attachmentTexts(in: coldView.textLabelView.attributedText))
        #expect(prewarmedSize == coldSize && prewarmedView.contextViews.count == coldView.contextViews.count && prewarmedView.blockquoteBars.count == coldView.blockquoteBars.count)
        try RenderProbe.expectFixedAttributes(prewarmedView.textLabelView.attributedText)
    }

    @Test
    func `Math-bearing documents render math attachments while math-free documents skip rendering`() {
        #expect(RenderProbe.content(Self.richChatMarkdown, locale: .init(identifier: "zh-Hans")).rendered.isEmpty)
        let mathDoc = RenderProbe.content("Inline $x^2$ and block:\n\n$$\na^2 + b^2 = c^2\n$$")
        #expect(mathDoc.rendered.count == 2)

        let view = MarkdownTextView(); view.setContentImmediately(mathDoc, theme: .default)
        let size = view.boundingSize(for: 320)
        #expect(size.width > 0 && size.height > 0)
        let latex = view.textLabelView.attributedText.attributeRuns(for: .mathLatexContent, as: String.self).map { $0.value.trimmingCharacters(in: .whitespacesAndNewlines) }
        #expect(latex.contains("x^2") && latex.contains("a^2 + b^2 = c^2"))
    }

    // MARK: - Throttle, Lazy Observer & Memory

    @Test
    func `setContent coalesces updates, flushes on interval change, delivers sync for nil or zero, and cancels on immediate or reset`() async throws {
        let view = MarkdownTextView(); view.throttleInterval = 0.05
        view.setContent(RenderProbe.content("first"))
        #expect(view.textLabelView.attributedText.string == "first\n")
        view.setContent(RenderProbe.content("second")); view.setContent(RenderProbe.content("third"))
        #expect(view.textLabelView.attributedText.string == "first\n")

        view.setContentImmediately(RenderProbe.content("immediate"))
        #expect(view.textLabelView.attributedText.string == "immediate\n")
        try await Task.sleep(for: .milliseconds(90))
        #expect(view.textLabelView.attributedText.string == "immediate\n")

        view.setContent(RenderProbe.content("stream-1")); view.setContent(RenderProbe.content("stream-2")); view.setContent(RenderProbe.content("stream-3"))
        #expect(view.textLabelView.attributedText.string == "stream-1\n")
        try await Task.sleep(for: .milliseconds(90))
        #expect(view.textLabelView.attributedText.string == "stream-3\n")

        view.throttleInterval = 1.0
        view.setContent(RenderProbe.content("initial")); view.setContent(RenderProbe.content("queued"))
        #expect(view.textLabelView.attributedText.string == "initial\n")
        view.throttleInterval = 0.05
        #expect(view.textLabelView.attributedText.string == "queued\n")

        view.throttleInterval = 1.0
        view.setContent(RenderProbe.content("before-nil")); view.setContent(RenderProbe.content("flushed-on-nil"))
        view.throttleInterval = nil
        #expect(view.textLabelView.attributedText.string == "flushed-on-nil\n")

        view.setContent(RenderProbe.content("sync-1")); view.setContent(RenderProbe.content("sync-2"))
        #expect(view.textLabelView.attributedText.string == "sync-2\n")

        view.throttleInterval = 0
        view.setContent(RenderProbe.content("zero-1")); view.setContent(RenderProbe.content("zero-2"))
        #expect(view.textLabelView.attributedText.string == "zero-2\n")

        view.throttleInterval = 0.05
        view.setContent(RenderProbe.content("first")); view.setContent(RenderProbe.content("cancelled"))
        view.reset()
        #expect(view.textLabelView.attributedText.length == 0)
        try await Task.sleep(for: .milliseconds(90))
        #expect(view.textLabelView.attributedText.length == 0)
    }

    @Test
    func `CodeHighlighter observer registers lazily and safely handles background notifications`() async throws {
        let view = MarkdownTextView()
        #expect(view.highlightObserver == nil)
        view.setContentImmediately(RenderProbe.content(Self.richChatMarkdown), theme: .default)
        #expect(view.highlightObserver == nil && view.renderedHighlightKeys.isEmpty)
        view.setContentImmediately(RenderProbe.content(Self.mixedContextMarkdown), theme: .default)
        #expect(view.highlightObserver != nil && !view.renderedHighlightKeys.isEmpty)

        let counter = ApplyCountingMarkdownView()
        counter.setContentImmediately(RenderProbe.content(Self.mixedContextMarkdown), theme: .default)
        counter.setContentImmediately(RenderProbe.content("Plain after code"), theme: .default)
        let before = counter.applyDocumentCount
        NotificationCenter.default.post(name: CodeHighlighter.highlightDidUpdateNotification, object: nil)
        #expect(counter.renderedHighlightKeys.isEmpty && counter.applyDocumentCount == before)

        let markdown = "```swift\nlet backgroundNotifyToken_\(UUID().uuidString.replacingOccurrences(of: "-", with: "_")) = 123\n```"
        let bgView = RenderProbe.view(markdown)
        let codeView = try #require(bgView.firstCodeView)
        guard case let .codeBlock(language, rawContent) = MarkdownParser().parse(markdown).document.first else {
            Issue.record("Expected code block"); return
        }
        let key = CodeHighlighter.current.key(for: rawContent, language: language)
        _ = CodeHighlighter.current.highlight(key: key, content: rawContent, language: language)

        let name = CodeHighlighter.highlightDidUpdateNotification, keysKey = CodeHighlighter.highlightedKeysUserInfoKey
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                NotificationCenter.default.post(name: name, object: nil, userInfo: [keysKey: Set([key])])
                continuation.resume()
            }
        }
        try await Task.sleep(for: .milliseconds(30))
        #expect(codeView.highlightedKey == key)
        _ = bgView
    }

    @Test
    func `Views with lazy observers, active throttles, streaming, and render caches release with zero memory leaks`() async throws {
        let retained = RenderProbe.content("Ping @bob with **中文**"), mixed = RenderProbe.content(Self.mixedContextMarkdown, locale: .init(identifier: "zh-Hans"))
        weak var weakPlain: MarkdownTextView?, weakCodeHost: MarkdownTextView?, weakThrottled: MarkdownTextView?, weakStream: MarkdownStreamView?, weakKeyed: KeyedDecoratingView?

        autoreleasepool {
            let plain = MarkdownTextView(); plain.setContentImmediately(retained, theme: .default); weakPlain = plain
            let codeHost = MarkdownTextView(); codeHost.setContentImmediately(mixed, theme: .default)
            #expect(codeHost.highlightObserver != nil); weakCodeHost = codeHost
            let throttled = MarkdownTextView(); throttled.throttleInterval = 0.2
            throttled.setContent(RenderProbe.content("start")); throttled.setContent(RenderProbe.content("in-flight")); weakThrottled = throttled
            let stream = MarkdownStreamView(); stream.isStreaming = true; stream.setContent(mixed); weakStream = stream
            let keyed = KeyedDecoratingView(); keyed.accent = .red; keyed.setContentImmediately(retained, theme: .default); weakKeyed = keyed
        }

        #expect(weakPlain == nil && weakCodeHost == nil && weakThrottled == nil && weakStream == nil && weakKeyed == nil)
        let name = CodeHighlighter.highlightDidUpdateNotification
        NotificationCenter.default.post(name: name, object: nil)
        NotificationCenter.default.post(name: name, object: nil, userInfo: [CodeHighlighter.highlightedKeysUserInfoKey: Set([42])])
        await withCheckedContinuation { continuation in DispatchQueue.global().async { NotificationCenter.default.post(name: name, object: nil); continuation.resume() } }
        try await Task.sleep(for: .milliseconds(240))
        #expect(retained.blocks.count == 1)
    }

    @Test
    func `CodeViewConfiguration lineCount counts LF, CRLF, CR, and Unicode line breaks accurately`() {
        let samples: [(String, Int)] = [
            ("", 1), ("single line", 1), ("a\nb", 2), ("a\nb\n", 3), ("a\r\nb\r\nc", 3),
            ("a\rb\rc", 3), ("\n\n\n", 4), ("line1\u{2028}line2\u{2029}line3", 3), ("let x = 1\r\n\r\nlet y = 2\n", 4),
        ]
        for (sample, expected) in samples { #expect(CodeViewConfiguration.lineCount(in: sample) == expected, "mismatch for \(sample.debugDescription)") }
    }
}

@MainActor
private func tint(_ needle: String, color: PlatformColor, in text: NSAttributedString) -> NSAttributedString {
    guard let range = text.string.range(of: needle) else { return text }
    let mutable = NSMutableAttributedString(attributedString: text)
    mutable.addAttribute(.foregroundColor, value: color, range: NSRange(range, in: text.string))
    return mutable
}

@MainActor
private final class LayoutCountingMarkdownView: MarkdownTextView {
    var layoutPassCount = 0
    #if canImport(UIKit)
        override func layoutSubviews() { layoutPassCount += 1; super.layoutSubviews() }
    #elseif canImport(AppKit)
        override func layout() { layoutPassCount += 1; super.layout() }
    #endif
}

@MainActor
private final class UnkeyedDecoratingView: MarkdownTextView {
    var highlightColor: PlatformColor = .systemRed
    override func decorate(inlineText text: NSAttributedString, theme _: MarkdownTheme) -> NSAttributedString { tint("@alice", color: highlightColor, in: text) }
}

@MainActor
private final class KeyedDecoratingView: MarkdownTextView {
    enum Accent: Hashable { case red, blue; var color: PlatformColor { self == .red ? .systemRed : .systemBlue } }
    var accent: Accent = .red, decorationCalls = 0
    override var inlineDecorationCacheKey: AnyHashable? { accent }
    override func decorate(inlineText text: NSAttributedString, theme _: MarkdownTheme) -> NSAttributedString { decorationCalls += 1; return tint("@bob", color: accent.color, in: text) }
}

@MainActor
private final class UnkeyedStreamDecoratingView: MarkdownStreamView {
    override func decorate(inlineText text: NSAttributedString, theme _: MarkdownTheme) -> NSAttributedString { tint("@bob", color: .systemOrange, in: text) }
}

@MainActor
private final class ApplyCountingMarkdownView: MarkdownTextView {
    var applyDocumentCount = 0
    override func applyDocument(_ document: NSAttributedString, newContextViews: [PlatformView], animated: Bool) {
        applyDocumentCount += 1
        super.applyDocument(document, newContextViews: newContextViews, animated: animated)
    }
}
