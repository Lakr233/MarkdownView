import Foundation
import Litext
import MarkdownParser
@testable import MarkdownView
import Testing

#if canImport(UIKit)
    import UIKit

    struct MarkdownPerformanceUIKitTests {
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

        private static let allMorphologiesMixedMarkdown = allMorphologiesPureMarkdown + """


        ---

        ```swift
        func square(_ x: Int) -> Int {
            x * x
        }
        ```

        | 指标 | 结果 | 链接 |
        | :-- | :-: | --: |
        | **帧率** | `120 fps` | [详情](https://example.com/perf) |
        | *内存* | ~~过高~~ 正常 | $O(1)$ |

        结尾段落 with **bold** and `tail`.
        """

        // MARK: - Deferred Layout (UIKit)

        @MainActor
        @Test
        func `UIKit defersLayoutDuringContentUpdate skips stale-bounds layout and renders cleanly on first real layoutSubviews`() {
            let width: CGFloat = 340
            let content = makeContent(Self.mixedContextMarkdown, locale: .init(identifier: "zh-Hans"))

            let reference = MarkdownTextView()
            reference.setContentImmediately(content, theme: .default)
            let expectedSize = reference.boundingSize(for: width)
            reference.frame = CGRect(origin: .zero, size: expectedSize)
            reference.setNeedsLayout()
            reference.layoutIfNeeded()

            // Starting from zero bounds with deferred layout enabled.
            let view = UIKitLayoutCountingView()
            view.defersLayoutDuringContentUpdate = true
            #expect(view.bounds == .zero)

            view.setContentImmediately(content, theme: .default)
            #expect(view.layoutPassCount == 0)

            let measured = view.boundingSize(for: width)
            #expect(measured == expectedSize)
            #expect(measured.width > 0)
            #expect(measured.height > 0)

            // Assign real frame and flush layout relying strictly on invalidation from `use(_:)`.
            view.frame = CGRect(origin: .zero, size: measured)
            view.layoutIfNeeded()

            #expect(view.layoutPassCount == 1)
            #expect(view.textLabelView.frame == view.bounds)
            #expect(view.textLabelView.attributedText.length > 0)
            #expect(view.contextViews.count == reference.contextViews.count)
            #expect(view.blockquoteBars.count == reference.blockquoteBars.count)
            for (lhs, rhs) in zip(view.contextViews, reference.contextViews) {
                #expect(lhs.superview === view)
                #expect(!lhs.isHidden)
                #expect(lhs.frame.width > 0 && lhs.frame.height > 0)
                #expect(abs(lhs.frame.minY - rhs.frame.minY) <= 1.0)
                #expect(abs(lhs.frame.height - rhs.frame.height) <= 1.0)
            }
            for (lhs, rhs) in zip(view.blockquoteBars, reference.blockquoteBars) {
                #expect(lhs.superview === view)
                #expect(!lhs.isHidden)
                #expect(abs(lhs.frame.minY - rhs.frame.minY) <= 1.0)
                #expect(abs(lhs.frame.height - rhs.frame.height) <= 1.0)
            }

            // Immediate second layoutIfNeeded must not trigger a feedback loop.
            view.layoutIfNeeded()
            #expect(view.layoutPassCount == 1)
        }

        @MainActor
        @Test
        func `UIKit deferred layout on recycled cell with unchanged frame lays out once when flushed`() {
            let first = makeContent(Self.mixedContextMarkdown, locale: .init(identifier: "zh-Hans"))
            let second = makeContent("""
            更新段落。

            > 新的引用。

            ```swift
            let x = 2
            ```
            """, locale: .init(identifier: "zh-Hans"))

            let view = UIKitLayoutCountingView()
            view.defersLayoutDuringContentUpdate = true
            view.frame = CGRect(x: 0, y: 0, width: 340, height: 500)
            view.setContentImmediately(first, theme: .default)
            view.layoutIfNeeded()
            let countAfterFirst = view.layoutPassCount
            #expect(countAfterFirst >= 1)

            view.setContentImmediately(second, theme: .default)
            #expect(view.layoutPassCount == countAfterFirst)

            view.layoutIfNeeded()
            #expect(view.layoutPassCount == countAfterFirst + 1)
            #expect(view.contextViews.count == 1)
            #expect(view.contextViews.allSatisfy { $0.superview === view && !$0.isHidden && $0.frame.height > 0 })
            #expect(view.blockquoteBars.count == 1)

            view.layoutIfNeeded()
            #expect(view.layoutPassCount == countAfterFirst + 1)
        }

        @MainActor
        @Test
        func `UIKit defersLayoutDuringContentUpdate false triggers synchronous layoutIfNeeded for context views`() {
            let view = UIKitLayoutCountingView()
            #expect(!view.defersLayoutDuringContentUpdate)
            view.frame = CGRect(x: 0, y: 0, width: 340, height: 520)
            view.setNeedsLayout()
            view.layoutIfNeeded()
            let baseline = view.layoutPassCount

            let content = makeContent(Self.mixedContextMarkdown, locale: .init(identifier: "zh-Hans"))
            view.setContentImmediately(content, theme: .default)

            #expect(view.layoutPassCount == baseline + 1)
            #expect(view.contextViews.count == 2)
            #expect(view.contextViews.allSatisfy { $0.superview === view && !$0.isHidden && $0.frame.height > 0 })
        }

        // MARK: - Inline Decoration Cache Key (UIKit)

        @MainActor
        @Test
        func `UIKit inlineDecorationCacheKey isolates keys, shares across sizing twin, and invalidates on theme, font, and scale changes`() {
            let content = makeContent("Ping @bob with **中文** and `code`", locale: .init(identifier: "zh-Hans"))

            let redTwin = UIKitKeyedDecoratingView()
            redTwin.accent = .red
            redTwin.setContentImmediately(content, theme: .default)
            let redSize = redTwin.boundingSize(for: 320)
            #expect(redTwin.decorationCalls > 0)

            let blueView = UIKitKeyedDecoratingView()
            blueView.accent = .blue
            blueView.setContentImmediately(content, theme: .default)
            #expect(blueView.decorationCalls > 0)

            let plainView = MarkdownTextView()
            plainView.setContentImmediately(content, theme: .default)

            let redVisible = UIKitKeyedDecoratingView()
            redVisible.accent = .red
            redVisible.setContentImmediately(content, theme: .default)
            #expect(redVisible.decorationCalls == 0)
            #expect(redVisible.boundingSize(for: 320) == redSize)

            let bobLoc = (redVisible.textLabelView.attributedText.string as NSString).range(of: "@bob").location
            #expect(redVisible.textLabelView.attributedText.attribute(.foregroundColor, at: bobLoc, effectiveRange: nil) as? UIColor == .systemRed)
            #expect(blueView.textLabelView.attributedText.attribute(.foregroundColor, at: bobLoc, effectiveRange: nil) as? UIColor == .systemBlue)
            #expect(plainView.textLabelView.attributedText.attribute(.foregroundColor, at: bobLoc, effectiveRange: nil) as? UIColor == MarkdownTheme.default.colors.body)

            // Scale, font, and color theme mutations invalidate cache even with the same decoration key.
            var scaledTheme = MarkdownTheme.default
            scaledTheme.scaleFont(by: .huge)
            redVisible.setContentImmediately(content, theme: scaledTheme)
            #expect(redVisible.decorationCalls > 0)
            #expect(redVisible.boundingSize(for: 320).height > redSize.height)

            var alignedTheme = MarkdownTheme.default
            alignedTheme.align(to: 25)
            let callsBeforeAlign = redVisible.decorationCalls
            redVisible.setContentImmediately(content, theme: alignedTheme)
            #expect(redVisible.decorationCalls > callsBeforeAlign)
            let fontAtPing = redVisible.textLabelView.attributedText.attribute(.font, at: 0, effectiveRange: nil) as? UIFont
            #expect(fontAtPing?.pointSize == 25)
        }

        // MARK: - Prewarm & Math Rendering (UIKit)

        @MainActor
        @Test
        func `UIKit prewarm matches cold build across all morphologies including math, images, links, and CJK bold`() throws {
            let locale = Locale(identifier: "zh-Hans")
            let width: CGFloat = 360

            for markdown in [Self.allMorphologiesPureMarkdown, Self.allMorphologiesMixedMarkdown] {
                let prewarmed = makeContent(markdown, theme: .default, locale: locale)
                let cold = makeContent(markdown, theme: .default, locale: locale)
                #expect(!prewarmed.rendered.isEmpty)

                prewarmed.prewarm(theme: .default)
                prewarmed.prewarm(theme: .default)

                let prewarmedView = MarkdownTextView()
                prewarmedView.setContentImmediately(prewarmed, theme: .default)
                let prewarmedSize = prewarmedView.boundingSize(for: width)
                prewarmedView.frame = CGRect(origin: .zero, size: prewarmedSize)
                prewarmedView.setNeedsLayout()
                prewarmedView.layoutIfNeeded()

                let coldView = MarkdownTextView()
                coldView.setContentImmediately(cold, theme: .default)
                let coldSize = coldView.boundingSize(for: width)
                coldView.frame = CGRect(origin: .zero, size: coldSize)
                coldView.setNeedsLayout()
                coldView.layoutIfNeeded()

                let prewarmedDigest = attributeDigest(prewarmedView.textLabelView.attributedText)
                let coldDigest = attributeDigest(coldView.textLabelView.attributedText)
                #expect(prewarmedDigest == coldDigest)
                #expect(prewarmedSize == coldSize)
                #expect(prewarmedView.contextViews.count == coldView.contextViews.count)
                #expect(prewarmedView.blockquoteBars.count == coldView.blockquoteBars.count)

                let swept = try #require(prewarmedView.textLabelView.attributedText.mutableCopy() as? NSMutableAttributedString)
                swept.fixAttributes(in: NSRange(location: 0, length: swept.length))
                #expect(prewarmedDigest == attributeDigest(swept))
            }
        }

        // MARK: - Lazy Observer, Throttle & Zero Memory Leaks (UIKit)

        @MainActor
        @Test
        func `UIKit lazy highlight observer, throttle, and view deallocation leak zero memory`() async throws {
            let pureContent = makeContent("Pure prose without code blocks.")
            let mixedContent = makeContent(Self.mixedContextMarkdown, locale: .init(identifier: "zh-Hans"))

            weak var weakPlain: MarkdownTextView?
            weak var weakCodeHost: MarkdownTextView?
            weak var weakThrottled: MarkdownTextView?
            weak var weakKeyed: UIKitKeyedDecoratingView?

            autoreleasepool {
                let plain = MarkdownTextView()
                plain.setContentImmediately(pureContent, theme: .default)
                #expect(plain.highlightObserver == nil)
                weakPlain = plain

                let codeHost = MarkdownTextView()
                codeHost.setContentImmediately(mixedContent, theme: .default)
                #expect(codeHost.highlightObserver != nil)
                weakCodeHost = codeHost

                let throttled = MarkdownTextView()
                throttled.throttleInterval = 0.15
                throttled.setContent(makeContent("first"))
                throttled.setContent(makeContent("pending"))
                weakThrottled = throttled

                let keyed = UIKitKeyedDecoratingView()
                keyed.accent = .red
                keyed.setContentImmediately(pureContent, theme: .default)
                weakKeyed = keyed
            }

            #expect(weakPlain == nil)
            #expect(weakCodeHost == nil)
            #expect(weakThrottled == nil)
            #expect(weakKeyed == nil)

            NotificationCenter.default.post(name: CodeHighlighter.highlightDidUpdateNotification, object: nil)
            try await Task.sleep(for: .milliseconds(180))
            #expect(pureContent.blocks.count == 1)
        }

        // MARK: - Helpers

        @MainActor
        private func makeContent(
            _ markdown: String,
            theme: MarkdownTheme = .default,
            locale: Locale = .init(identifier: "en_US"),
        ) -> MarkdownContent {
            MarkdownContent(
                parserResult: MarkdownParser().parse(markdown),
                theme: theme,
                locale: locale,
            )
        }

        @MainActor
        private func attributeDigest(_ text: NSAttributedString) -> [String] {
            let keys: [NSAttributedString.Key] = [
                .font,
                .foregroundColor,
                .paragraphStyle,
                .link,
                .underlineStyle,
                .strikethroughStyle,
                .coreTextLanguage,
                .mathLatexContent,
            ]
            var lines = ["string: \(text.string)"]
            let whole = NSRange(location: 0, length: text.length)
            for key in keys {
                text.enumerateAttribute(key, in: whole, options: []) { value, range, _ in
                    guard let value else { return }
                    let desc: String
                    if let font = value as? UIFont {
                        desc = "\(font.fontName) \(String(format: "%.2f", font.pointSize))"
                    } else if let style = value as? NSParagraphStyle {
                        desc = [
                            style.firstLineHeadIndent,
                            style.headIndent,
                            style.paragraphSpacing,
                            style.paragraphSpacingBefore,
                            style.lineSpacing,
                            style.minimumLineHeight,
                        ].map { String(format: "%.2f", $0) }.joined(separator: ",")
                    } else {
                        desc = String(describing: value)
                    }
                    lines.append("\(key.rawValue)@\(range.location)+\(range.length)=\(desc)")
                }
            }
            return lines
        }
    }

    private final class UIKitLayoutCountingView: MarkdownTextView {
        var layoutPassCount = 0

        override func layoutSubviews() {
            layoutPassCount += 1
            super.layoutSubviews()
        }
    }

    private final class UIKitKeyedDecoratingView: MarkdownTextView {
        enum Accent: Hashable {
            case red
            case blue

            var color: UIColor {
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
#endif
