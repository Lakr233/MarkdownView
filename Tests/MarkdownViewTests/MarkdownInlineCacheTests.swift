import MarkdownParser
@testable import MarkdownView
import Testing

#if canImport(UIKit)
    import UIKit
#elseif canImport(AppKit)
    import AppKit
#endif

@MainActor
struct MarkdownInlineCacheTests {
    private static let variantHan = "直骨門今雪類"

    private func theme(fontSize: CGFloat? = nil, color: PlatformColor? = nil) -> MarkdownTheme {
        var theme = MarkdownTheme.default
        if let fontSize { theme.fonts.body = .systemFont(ofSize: fontSize) }
        if let color { theme.colors.body = color }
        return theme
    }

    private func frozenCopy(of color: PlatformColor) -> PlatformColor {
        #if canImport(UIKit)
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            color.getRed(&r, green: &g, blue: &b, alpha: &a)
            return UIColor(red: r, green: g, blue: b, alpha: a)
        #elseif canImport(AppKit)
            guard let c = color.usingColorSpace(.deviceRGB) else { return .black }
            return NSColor(deviceRed: c.redComponent, green: c.greenComponent, blue: c.blueComponent, alpha: c.alphaComponent)
        #endif
    }

    @Test
    func `Body cache separates fonts, colors, dynamic vs literal colors, and texts, while sharing matching entries across contents`() {
        let first = RenderProbe.content("placeholder"), second = RenderProbe.content("placeholder")

        let small = first.cachedBodyText("中文 text", theme: theme(fontSize: 12))
        let large = second.cachedBodyText("中文 text", theme: theme(fontSize: 24))
        #expect((small.attribute(.font, at: 0, effectiveRange: nil) as? PlatformFont)?.pointSize == 12)
        #expect((large.attribute(.font, at: 0, effectiveRange: nil) as? PlatformFont)?.pointSize == 24)

        let red = first.cachedBodyText("中文 text", theme: theme(color: .systemRed))
        let blue = first.cachedBodyText("中文 text", theme: theme(color: .systemBlue))
        let redColor = red.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? PlatformColor
        let blueColor = blue.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? PlatformColor
        #expect(redColor == .systemRed && blueColor == .systemBlue && redColor != blueColor)

        #expect(first.cachedBodyText("中文 text 日本語かな", theme: .default).isEqual(to: first.cachedBodyText("中文 text 日本語かな", theme: .default)))
        #expect(first.cachedBodyText("共享的一段文字 shared run", theme: .default) === second.cachedBodyText("共享的一段文字 shared run", theme: .default))
        #expect(first.cachedBodyText("first", theme: .default).string == "first")
        #expect(first.cachedBodyText("second", theme: .default).string == "second")
        #expect(first.cachedBodyText("", theme: .default).string.isEmpty)

        let dynamic = MarkdownTheme.default.colors.body, literal = frozenCopy(of: dynamic)
        let fromDynamic = first.cachedBodyText("同一段文字", theme: theme(color: dynamic))
        let fromLiteral = first.cachedBodyText("同一段文字", theme: theme(color: literal))
        #expect(fromDynamic.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? PlatformColor === dynamic)
        #expect(fromLiteral.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? PlatformColor === literal)
    }

    @Test
    func `Locale shapes Han text, keeps shaping-sensitive attributes, and caches locales apart`() {
        func drawn(_ locale: String) -> [CGGlyph] {
            RenderProbe.shape(of: RenderProbe.content("p", locale: .init(identifier: locale)).cachedBodyText(Self.variantHan, theme: .default)).glyphs
        }
        let simplified = drawn("zh-Hans")
        #expect(!simplified.isEmpty)
        #expect(drawn("zh-Hant") != simplified && drawn("ja") != simplified && drawn("en_US") == simplified)

        func lang(_ locale: String, _ text: String) -> String? {
            RenderProbe.content("p", locale: .init(identifier: locale)).cachedBodyText(text, theme: .default)
                .attribute(.coreTextLanguage, at: 0, effectiveRange: nil) as? String
        }
        #expect(lang("zh-Hant", "汉字") == "zh-Hant" && lang("ko", "한글") == "ko")
        #expect(lang("zh-Hans", "汉字") == nil && lang("ja", "かな") == nil)

        let ja = RenderProbe.content("p", locale: .init(identifier: "ja")).cachedBodyText(Self.variantHan, theme: .default)
        let zh = RenderProbe.content("p", locale: .init(identifier: "zh-Hans")).cachedBodyText(Self.variantHan, theme: .default)
        #expect(ja !== zh && RenderProbe.shape(of: ja).glyphs != RenderProbe.shape(of: zh).glyphs)
    }

    @Test
    func `Scripts that name their own language, Han inside kana words, and Latin-only text resolve accurately`() {
        let en = RenderProbe.content("p", locale: .init(identifier: "en_US"))
        let mixed = en.cachedBodyText("かな 한글 العربية עברית plain", theme: .default)
        #expect(RenderProbe.language(at: "한", in: mixed) == "ko")
        #expect(RenderProbe.language(at: "ع", in: mixed) == "ar")
        #expect(RenderProbe.language(at: "ע", in: mixed) == "he")
        #expect(RenderProbe.language(at: "plain", in: mixed) == nil)
        #expect(RenderProbe.font(at: "か", in: mixed) != RenderProbe.font(at: "plain", in: mixed))

        let hanInKana = RenderProbe.content("p", locale: .init(identifier: "zh-Hans")).cachedBodyText("日本語かな 中文", theme: .default)
        #expect(RenderProbe.font(at: "日", in: hanInKana) != RenderProbe.font(at: "中", in: hanInKana))

        let latin = en.cachedBodyText("Plain english sentence.", theme: .default)
        #expect(RenderProbe.languages(in: latin).isEmpty)
    }

    @Test
    func `Changing theme on a live view re-renders text and grows layout`() {
        let markdown = String(repeating: "一段中文 paragraph with text. ", count: 8)
        let view = MarkdownTextView()
        view.theme = theme(fontSize: 12)
        RenderProbe.show(markdown, in: view, width: 320, theme: view.theme)
        let smallFont = RenderProbe.font(at: "paragraph", in: view.textLabelView.attributedText)
        let smallHeight = view.boundingSize(for: 320).height

        view.theme = theme(fontSize: 28)
        RenderProbe.layout(view)
        let largeFont = RenderProbe.font(at: "paragraph", in: view.textLabelView.attributedText)
        let largeHeight = view.boundingSize(for: 320).height

        #expect(smallFont?.pointSize == 12 && largeFont?.pointSize == 28 && largeHeight > smallHeight)
    }

    @Test
    func `Inline styles, bold Han, and repeated words in different contexts keep distinct styling`() {
        let styled = RenderProbe.view("plain **bold** `code` [link](https://example.com) plain again").textLabelView.attributedText
        let plain = RenderProbe.font(at: "plain again", in: styled)
        #expect(plain != nil && RenderProbe.font(at: "bold", in: styled) != plain && RenderProbe.font(at: "code", in: styled) != plain)
        #expect(styled.attribute(.link, at: (styled.string as NSString).range(of: "link").location, effectiveRange: nil) != nil)
        #expect(RenderProbe.color(at: "plain again", in: styled) == MarkdownTheme.default.colors.body)

        let han = RenderProbe.view("普通中文 and **加粗中文** together.").textLabelView.attributedText
        let plainHan = RenderProbe.font(at: "普通中文", in: han), boldHan = RenderProbe.font(at: "加粗中文", in: han)
        #expect(plainHan != nil && boldHan != nil && boldHan != plainHan)

        let repeated = RenderProbe.view("# word\n\nword and **word** and `word`.").textLabelView.attributedText
        let nsText = repeated.string as NSString
        var fonts: [PlatformFont] = [], cursor = 0
        while cursor < nsText.length {
            let range = nsText.range(of: "word", options: [], range: NSRange(location: cursor, length: nsText.length - cursor))
            guard range.location != NSNotFound else { break }
            if let font = repeated.attribute(.font, at: range.location, effectiveRange: nil) as? PlatformFont { fonts.append(font) }
            cursor = range.upperBound
        }
        #expect(fonts.count == 4 && Set(fonts.map { "\($0.fontName) \($0.pointSize)" }).count >= 3)
    }
}
