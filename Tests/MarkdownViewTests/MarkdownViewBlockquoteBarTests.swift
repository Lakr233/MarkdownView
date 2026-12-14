import MarkdownParser
@testable import MarkdownView
import Testing

#if canImport(UIKit)
    import UIKit
#elseif canImport(AppKit)
    import AppKit
#endif

@MainActor
struct MarkdownViewBlockquoteBarTests {
    private static let quotesDocument = """
    Intro paragraph.

    > Outer quote with **bold**, `code` and a [link](https://example.com/q) that \
    wraps once the width gets narrow enough to need a second line.
    >
    > > Nested quote inside the outer one.

    Between the quotes.

    > Second quote.

    Trailing paragraph.
    """

    private static let quotesCopiedText = """
    Intro paragraph.
    Outer quote with bold, code and a link that \
    wraps once the width gets narrow enough to need a second line.
    Nested quote inside the outer one.
    Between the quotes.
    Second quote.
    Trailing paragraph.

    """

    private func quoteLineRects(in view: MarkdownTextView) -> [CGRect] {
        var rectsByLine: [Int: CGRect] = [:]
        for run in view.textLabelView.layoutRuns(matching: .blockquoteGroup) {
            rectsByLine[run.lineIndex] = view.convertFromTextLayout(run.lineRect)
        }
        return rectsByLine.sorted { $0.key < $1.key }.map(\.value)
    }

    @Test(arguments: [160.0 as CGFloat, 240, 360, 640])
    func `Each blockquote gets one bar spanning all of its lines`(width: CGFloat) {
        let view = RenderProbe.view("""
        Intro paragraph.

        > A blockquote long enough to wrap into several lines once the available
        > width gets narrow, so a bar that only covers one line is easy to catch.
        >
        > A second paragraph inside the very same quote.

        Between the quotes.

        > A short quote.

        Trailing paragraph.
        """, width: width)

        let bars = view.blockquoteBars.filter { !$0.isHidden }
        #expect(bars.count == 2)
        let quoteLines = quoteLineRects(in: view)
        #expect(quoteLines.count >= 2)
        for lineRect in quoteLines {
            #expect(bars.contains { $0.frame.minY <= lineRect.minY + 0.5 && $0.frame.maxY >= lineRect.maxY - 0.5 })
        }
        for bar in bars { #expect(bar.frame.width == BlockquoteBarView.width && bar.frame.height > 0) }
        #expect(bars[0].frame.maxY <= bars[1].frame.minY && bars[0].frame.height > bars[1].frame.height)
    }

    @Test(arguments: [160.0 as CGFloat, 240, 360, 640])
    func `Quoted text is indented past its bar and never laid out over it`(width: CGFloat) throws {
        let view = RenderProbe.view(Self.quotesDocument, width: width)
        let bars = view.blockquoteBars.filter { !$0.isHidden }
        #expect(bars.count == 2)

        let runs = view.textLabelView.layoutRuns(matching: .blockquoteGroup)
        let string = view.textLabelView.attributedText.string as NSString
        #expect(!runs.isEmpty)
        for run in runs {
            let rect = view.convertFromTextLayout(run.rect)
            let bar = try #require(bars.first { $0.frame.minY <= rect.midY && $0.frame.maxY >= rect.midY })
            #expect(bar.frame.maxX <= rect.minX && rect.maxY <= view.bounds.height + 0.5)

            let runText = string.substring(with: run.stringRange)
            guard !runText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
            let trailingSpaces = runText.reversed().prefix { $0.isWhitespace }.count
            let hanging = NSAttributedString(
                attributedString: view.textLabelView.attributedText.attributedSubstring(
                    from: NSRange(location: NSMaxRange(run.stringRange) - trailingSpaces, length: trailingSpaces),
                ),
            ).size().width
            #expect(rect.maxX - hanging <= view.bounds.width + 0.5, "quoted run [\(runText)] overflows width \(width)")
        }

        let quotedLength = view.textLabelView.attributedText.attributeRuns(for: .blockquoteGroup, as: BlockquoteGroup.self)
            .reduce(0) { $0 + $1.range.length }
        #expect(runs.reduce(0) { $0 + $1.stringRange.length } == quotedLength)
    }

    @Test
    func `Quotes preserve text, indent, copy output, non-negative tail indent, and bar lifecycle`() throws {
        let view = RenderProbe.view(Self.quotesDocument, width: 360)
        let text = view.textLabelView.attributedText
        let rendered = Self.quotesCopiedText.replacingOccurrences(of: " code ", with: " \u{FFFC}code\u{FFFC} ")
        #expect(text.string == rendered)
        #expect(view.copiedText() == Self.quotesCopiedText)

        let link = text.attribute(.link, at: (text.string as NSString).range(of: "link").location, effectiveRange: nil)
        #expect((link as? URL)?.absoluteString ?? (link as? String) == "https://example.com/q")

        for needle in ["Outer quote", "Nested quote", "Second quote"] {
            let style = try #require(RenderProbe.paragraphStyle(at: needle, in: text))
            #expect(style.firstLineHeadIndent == 16 && style.headIndent == 16 && style.tailIndent == 0)
        }

        for markdown in [Self.quotesDocument, RenderProbeDocument.everything] {
            let renderedText = RenderProbe.view(markdown, width: 480).textLabelView.attributedText
            for (range, style) in renderedText.attributeRuns(for: .paragraphStyle, as: NSParagraphStyle.self) {
                #expect(style.tailIndent >= 0, "negative tail indent at \(range)")
            }
        }

        #expect(RenderProbe.view("Just a paragraph.", width: 320).blockquoteBars.isEmpty)
        let removable = RenderProbe.view("> Quoted.", width: 320)
        #expect(removable.blockquoteBars.count == 1)
        RenderProbe.show("Plain text now.", in: removable, width: 320)
        #expect(removable.blockquoteBars.isEmpty)
    }
}
