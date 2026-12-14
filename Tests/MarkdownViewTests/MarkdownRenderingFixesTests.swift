@testable import MarkdownView
import Testing

#if canImport(UIKit)
    import UIKit
#elseif canImport(AppKit)
    import AppKit
#endif

@MainActor
struct MarkdownRenderingFixesTests {
    @Test(arguments: ["1. - a\n2. b", "1.\n2. b"])
    func `Ordered items after one without a leading paragraph keep their number`(_ markdown: String) {
        let markers = RenderProbe.attachmentTexts(in: RenderProbe.show(markdown, in: MarkdownTextView()))
        #expect(markers.contains("2. "), "\(markers)")
    }

    @Test
    func `Inline code in headings keeps monospace, headings respect locale, and locale changes invalidate fragments`() {
        let codeFont = RenderProbe.font(at: "foo", in: RenderProbe.show("# Call `foo()`", in: MarkdownTextView()))
        #if canImport(UIKit)
            #expect(codeFont?.fontDescriptor.symbolicTraits.contains(.traitMonoSpace) == true)
        #elseif canImport(AppKit)
            #expect(codeFont?.fontDescriptor.symbolicTraits.contains(.monoSpace) == true)
        #endif

        let ja = Locale(identifier: "ja_JP")
        let heading = RenderProbe.show("# 漢字", in: MarkdownTextView(), locale: ja)
        let body = RenderProbe.show("漢字", in: MarkdownTextView(), locale: ja)
        #expect(RenderProbe.font(at: "漢字", in: heading)?.familyName == RenderProbe.font(at: "漢字", in: body)?.familyName)

        let markdown = "漢字の段落\n\n漢字"
        let reused = MarkdownTextView()
        RenderProbe.show(markdown, in: reused, locale: .init(identifier: "zh_CN"))
        let after = RenderProbe.show(markdown, in: reused, locale: ja)
        let fresh = RenderProbe.show(markdown, in: MarkdownTextView(), locale: ja)
        RenderProbe.expectEqualDigest(after, fresh)
    }

    @Test(arguments: ["x", "a \\dots b", "a \\dotsb b", "a \\dotsc b", "a \\dotsi b", "a \\dotsm b", "a \\dotso b", "\\dots\\dotsc"])
    func `Math renders without NSApp and supports every amsmath dots command`(_ latex: String) {
        #expect(MathRenderer.renderToImage(latex: latex) != nil)
    }

    #if canImport(AppKit) && !canImport(UIKit)
        @Test
        func `Math is drawn in the theme's body colour`() throws {
            var theme = MarkdownTheme.default
            theme.colors.body = NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)
            let view = RenderProbe.view("$x+y=z$", width: 200, theme: theme)
            view.appearance = NSAppearance(named: .aqua)
            let rep = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: rep)

            var red = 0, dark = 0
            for x in 0 ..< rep.pixelsWide {
                for y in 0 ..< rep.pixelsHigh {
                    guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB), c.alphaComponent > 0.5 else { continue }
                    if c.redComponent > 0.6, c.greenComponent < 0.3 { red += 1 }
                    if c.redComponent < 0.3, c.greenComponent < 0.3, c.blueComponent < 0.3 { dark += 1 }
                }
            }
            #expect(red > 0 && dark == 0)
        }
    #endif
}
