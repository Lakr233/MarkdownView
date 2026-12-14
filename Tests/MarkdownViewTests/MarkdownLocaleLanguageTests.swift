import CoreText
import MarkdownParser
@testable import MarkdownView
import Testing

#if canImport(UIKit)
    import UIKit
#elseif canImport(AppKit)
    import AppKit
#endif

@MainActor
struct MarkdownLocaleLanguageTests {
    private static let han: String = {
        var scalars = String.UnicodeScalarView()
        for value in 0x4E00 ..< 0x4E00 + 6000 { scalars.append(Unicode.Scalar(value)!) }
        return String(scalars)
    }()

    private func shapeWithRawLanguage(_ identifier: String) -> GlyphShape {
        let theme = MarkdownTheme.default
        let text = NSMutableAttributedString(
            string: Self.han,
            attributes: [.font: theme.fonts.body, .foregroundColor: theme.colors.body, .coreTextLanguage: identifier],
        )
        text.fixAttributes(in: NSRange(location: 0, length: text.length))
        return RenderProbe.shape(of: text)
    }

    private func rendered(_ text: String, locale identifier: String) -> NSAttributedString {
        RenderProbe.content("placeholder", locale: .init(identifier: identifier)).cachedBodyText(text, theme: .default)
    }

    @Test(arguments: [
        ("zh", "zh-Hans"), ("zh_CN", "zh-Hans"), ("zh_SG", "zh-Hans"), ("zh-Hans", "zh-Hans"),
        ("zh-Hans-CN", "zh-Hans"), ("zh-Hans_HK", "zh-Hans"), ("zh_CN@calendar=chinese", "zh-Hans"),
        ("zh-Hant", "zh-Hant"), ("zh_TW", "zh-Hant"), ("zh-Hant-TW", "zh-Hant"),
        ("zh-Hant_US", "zh-Hant-US"), ("zh_HK", "zh-Hant-HK"), ("zh_MO", "zh-Hant-MO"),
        ("ja", "ja"), ("ja_JP", "ja"), ("ko", "ko"), ("ko_KR", "ko"),
        ("en_US", "zh-Hans"), ("jam", "zh-Hans"), ("kok", "zh-Hans"), ("", "zh-Hans"),
    ])
    func `A locale is folded by its language, script and region`(identifier: String, expected: String) {
        #expect(MarkdownContentLocale.normalizedLanguage(Locale(identifier: identifier).language) == expected)
    }

    @Test(arguments: ["zh", "zh_CN", "zh_SG", "zh-Hans-CN", "zh-Hans"])
    func `Simplified Chinese leaves no language attribute, however the locale is spelled`(identifier: String) {
        let text = rendered("简体中文 mixed 汉字。", locale: identifier)
        #expect(text.string == "简体中文 mixed 汉字。")
        #expect(RenderProbe.languages(in: text).isEmpty)
    }

    @Test
    func `Japanese drops coreTextLanguage after resolveFonts while Traditional Chinese, Korean, Arabic, and Hebrew keep it`() {
        #expect(!MarkdownContentLocale.affectsShaping("ja"))
        #expect(!MarkdownContentLocale.affectsShaping("zh-Hans"))
        #expect(["zh-Hant", "ko", "ar", "he"].allSatisfy(MarkdownContentLocale.affectsShaping))

        for jaLocale in ["ja", "ja_JP"] {
            let jaText = NSMutableAttributedString(string: "日本語かな漢字", attributes: [.font: MarkdownTheme.default.fonts.body])
            MarkdownContentLocale.resolveFonts(in: jaText, fallbackLocale: Locale(identifier: jaLocale))
            #expect(RenderProbe.languages(in: jaText).isEmpty)
            #expect(RenderProbe.font(at: "漢", in: jaText) != MarkdownTheme.default.fonts.body)
        }

        #expect(RenderProbe.languages(in: rendered("繁體中文", locale: "zh-Hant")) == ["zh-Hant"])
        #expect(RenderProbe.languages(in: rendered("繁體中文", locale: "zh_TW")) == ["zh-Hant"])
        #expect(RenderProbe.languages(in: rendered("繁體中文", locale: "zh_HK")) == ["zh-Hant-HK"])
        #expect(RenderProbe.languages(in: rendered("繁體中文", locale: "zh_MO")) == ["zh-Hant-MO"])
        #expect(RenderProbe.languages(in: rendered("한글", locale: "ko")) == ["ko"])
        #expect(RenderProbe.languages(in: rendered("العربية עברית", locale: "en_US")) == ["ar", "he"])
    }

    @Test
    func `TextBuilder skips fixAttributes on cached unchanged blocks`() throws {
        let view = RenderProbe.view("漢字 🚀")
        let node = try #require(view.content.blocks.first)
        let unfixed = NSAttributedString(string: "漢字 🚀\n", attributes: [.font: view.theme.fonts.body])
        var seeded = BlockFragmentCache(theme: view.theme, content: view.content, decorationKey: MarkdownTextView.defaultInlineDecorationCacheKey)
        seeded.record(unfixed, contextView: nil, for: node)
        view.blockFragmentCache = seeded

        let text = RenderProbe.show("漢字 🚀\n\n![配图](https://example.com/图.png)", in: view)
        #expect(view.blockFragmentCache.fragment(at: 0, matching: node) === unfixed)
        #expect(RenderProbe.font(at: "漢字", in: text) == view.theme.fonts.body)
        #expect(RenderProbe.font(at: "🚀", in: text) == view.theme.fonts.body)
        #expect(RenderProbe.font(at: "图", in: text) != view.theme.fonts.body)
    }

    @Test(arguments: [
        "zh", "zh_CN", "zh_SG", "zh-Hans-CN", "zh-Hans_HK",
        "zh-Hant", "zh_TW", "zh-Hant-TW", "zh-Hant_US", "zh_HK", "zh_MO",
    ])
    func `Folding the locale draws every ideograph exactly as the raw locale did`(identifier: String) {
        let before = shapeWithRawLanguage(identifier)
        let after = RenderProbe.shape(of: rendered(Self.han, locale: identifier))
        #expect(before.glyphs.count == Self.han.unicodeScalars.count)
        #expect(after == before)
    }

    @Test
    func `Simplified and Traditional readers never see each other's glyphs`() {
        let simplified = RenderProbe.shape(of: rendered(Self.han, locale: "zh_CN"))
        let taiwan = RenderProbe.shape(of: rendered(Self.han, locale: "zh_TW"))
        let hongKong = RenderProbe.shape(of: rendered(Self.han, locale: "zh_HK"))

        #expect(simplified.glyphs != taiwan.glyphs)
        #expect(simplified.glyphs != hongKong.glyphs)
        #expect(taiwan.glyphs != hongKong.glyphs)
        #expect(RenderProbe.shape(of: rendered(Self.han, locale: "zh_CN")) == simplified)
        #expect(RenderProbe.shape(of: rendered(Self.han, locale: "zh_TW")) == taiwan)
        #expect(simplified == RenderProbe.shape(of: rendered(Self.han, locale: "zh-Hans")))
        #expect(taiwan == RenderProbe.shape(of: rendered(Self.han, locale: "zh-Hant")))
    }

    @Test
    func `A document under zh_CN matches zh-Hans and copies identically across Chinese locales`() {
        let spelled = RenderProbe.show(RenderProbeDocument.everything, in: MarkdownTextView(), locale: Locale(identifier: "zh_CN"))
        let canonical = RenderProbe.show(RenderProbeDocument.everything, in: MarkdownTextView(), locale: Locale(identifier: "zh-Hans"))
        RenderProbe.expectEqualDigest(spelled, canonical)
        #expect(RenderProbe.languages(in: spelled).isEmpty)

        func copied(_ id: String) -> String? {
            RenderProbe.view(RenderProbeDocument.everything, locale: Locale(identifier: id)).copiedText()
        }
        let english = copied("en_US")
        #expect(english?.contains("最后一段 trailing paragraph.") == true && english?.contains("中文单元格") == true)
        for identifier in ["zh_CN", "zh-Hans", "zh_TW", "zh_HK", "ja_JP"] {
            #expect(copied(identifier) == english, "copied text differs under \(identifier)")
        }
    }
}
