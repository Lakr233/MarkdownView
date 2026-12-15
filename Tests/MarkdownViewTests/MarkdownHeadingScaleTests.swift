@testable import MarkdownView
import Testing

@MainActor
struct MarkdownHeadingScaleTests {
    private static func theme(scales: [CGFloat] = [], beforeScales: [CGFloat] = []) -> MarkdownTheme {
        var theme = MarkdownTheme.default
        theme.fonts.headingScales = scales
        theme.spacings.headingBeforeScales = beforeScales
        return theme
    }

    private static func heading(_ level: Int, theme: MarkdownTheme) -> NSAttributedString {
        RenderProbe.view("para\n\n" + String(repeating: "#", count: level) + " Title", theme: theme).textLabelView.attributedText
    }

    @Test(arguments: 1 ... 6)
    func `Without scales every heading keeps the title font and spacing`(level: Int) throws {
        let theme = Self.theme()
        let text = Self.heading(level, theme: theme)
        #expect(try #require(RenderProbe.font(at: "Title", in: text)).pointSize == theme.fonts.title.pointSize)
        #expect(try #require(RenderProbe.paragraphStyle(at: "Title", in: text)).paragraphSpacingBefore == theme.spacings.headingBefore)
    }

    @Test(arguments: [(1, 2.0), (2, 1.5), (3, 1.25), (4, 1.0), (5, 0.875), (6, 0.85)] as [(Int, CGFloat)])
    func `Heading font is the body size times the scale for its level`(level: Int, scale: CGFloat) throws {
        let theme = Self.theme(scales: [2.0, 1.5, 1.25, 1.0, 0.875, 0.85])
        let font = try #require(RenderProbe.font(at: "Title", in: Self.heading(level, theme: theme)))
        #expect(abs(font.pointSize - theme.fonts.body.pointSize * scale) < 0.001)
    }

    @Test
    func `A level past the end of the scales uses the last one`() throws {
        let theme = Self.theme(scales: [2.0, 1.5])
        let font = try #require(RenderProbe.font(at: "Title", in: Self.heading(6, theme: theme)))
        #expect(abs(font.pointSize - theme.fonts.body.pointSize * 1.5) < 0.001)
    }

    @Test
    func `Space before a heading is scaled per level`() throws {
        let theme = Self.theme(beforeScales: [1.5, 1.5, 1.0])
        let before = theme.spacings.headingBefore
        #expect(try #require(RenderProbe.paragraphStyle(at: "Title", in: Self.heading(1, theme: theme))).paragraphSpacingBefore == before * 1.5)
        #expect(try #require(RenderProbe.paragraphStyle(at: "Title", in: Self.heading(3, theme: theme))).paragraphSpacingBefore == before)
    }

    @Test
    func `Inline code in a scaled heading keeps its monospace font`() throws {
        let text = RenderProbe.view("# Call `foo()`", theme: Self.theme(scales: [2.0])).textLabelView.attributedText
        let code = try #require(RenderProbe.font(at: "foo", in: text))
        #expect(code == MarkdownTheme.default.fonts.codeInline)
    }
}
