import CoreText
@testable import MarkdownView
import Testing

#if canImport(AppKit) && !canImport(UIKit)
    import AppKit

    @MainActor
    struct InlineCodeTests {
        private func renderBitmap(of markdown: String, width: CGFloat, theme: MarkdownTheme) throws -> (NSBitmapImageRep, CGFloat) {
            let view = RenderProbe.view(markdown, width: width, theme: theme)
            let rep = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: rep)
            return (rep, CGFloat(rep.pixelsWide) / view.bounds.width)
        }

        private func isRedPill(_ rep: NSBitmapImageRep, _ x: Int, _ y: Int) -> Bool {
            guard let c = rep.colorAt(x: x, y: y) else { return false }
            return c.alphaComponent > 0.9 && c.redComponent > 0.8 && c.greenComponent < 0.3 && c.blueComponent < 0.3
        }

        private func line(_ text: String) -> CTLine {
            CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: PlatformFont.systemFont(ofSize: 14)]))
        }

        @Test
        func `Inline code preserves line height, copies cleanly, and matches <br> tags only`() {
            let plain = RenderProbe.view("plain words here", width: 480)
            let code = RenderProbe.view("plain `code` here", width: 480)
            #expect(abs(plain.boundingSize(for: 480).height - code.boundingSize(for: 480).height) < 0.5)
            #expect(RenderProbe.view("run `swift test` now", width: 480).copiedText()?.contains("run swift test now") == true)
            #expect(InlineCode.isLineBreak("<br>") && InlineCode.isLineBreak("<BR />") && !InlineCode.isLineBreak("<b>"))
        }

        @Test
        func `A pill reaches past text at wrapped breaks and every pill matches width`() throws {
            var theme = MarkdownTheme.default
            theme.colors.codeBackground = .red
            theme.colors.code = .black
            let (rep, scale) = try renderBitmap(
                of: "narrow layouts: `supercalifragilisticexpialidocious_and_more_n_1145141919810` end",
                width: 220, theme: theme,
            )
            let rows = (0 ..< rep.pixelsHigh).filter { y in stride(from: 0, to: rep.pixelsWide, by: 2).contains { isRedPill(rep, $0, y) } }
            let start = try #require(rows.first)
            let band = rows.prefix { $0 - start == rows.firstIndex(of: $0)! }
            let middle = band[band.startIndex + band.count / 2]
            let pill = (0 ..< rep.pixelsWide).filter { isRedPill(rep, $0, middle) }
            let inkColumns = try (#require(pill.first) ... #require(pill.last)).filter { x in
                band.contains { y in
                    guard let c = rep.colorAt(x: x, y: y) else { return false }
                    return c.alphaComponent > 0.9 && c.redComponent < 0.5
                }
            }
            #expect(CGFloat(try #require(pill.last) - #require(inkColumns.last)) / scale >= InlineCode.wrappedEndInset + 1)

            var uniqueTheme = MarkdownTheme.default
            uniqueTheme.colors.codeBackground = PlatformColor(red: 0.93, green: 0.07, blue: 0.11, alpha: 1)
            uniqueTheme.colors.code = .black
            func pillWidths(_ markdown: String) throws -> [Int] {
                let (bmp, _) = try renderBitmap(of: markdown, width: 480, theme: uniqueTheme)
                var widths: [Int] = [], width = 0
                for x in 0 ..< bmp.pixelsWide {
                    if (0 ..< bmp.pixelsHigh).contains(where: { isRedPill(bmp, x, $0) }) { width += 1 }
                    else if width > 0 { widths.append(width); width = 0 }
                }
                if width > 0 { widths.append(width) }
                return widths
            }

            let first = try pillWidths("first `code` then `code` and `code` again")
            #expect(first.count == 3 && (first.max() ?? 0) - (first.min() ?? 0) <= 1)
            let later = try pillWidths("later `code` once more")
            #expect(later.count == 1 && abs((later.first ?? 0) - (first.first ?? 0)) <= 1)
            let other = try pillWidths("other `edoc` here")
            #expect(abs((other.first ?? 0) - (first.first ?? 0)) <= 1)
        }

        @Test
        func `Horizontal extent matches string offsets for LTR and glyph bounds for RTL runs`() throws {
            let ltr = line("let x = 1 and code here")
            for run in ltr.glyphRuns() {
                let range = CTRunGetStringRange(run)
                let start = CTLineGetOffsetForStringIndex(ltr, range.location, nil)
                let end = CTLineGetOffsetForStringIndex(ltr, range.location + range.length, nil)
                let extent = InlineCode.horizontalExtent(of: run)
                #expect(abs((extent?.0 ?? .nan) - start) < 0.5 && abs((extent?.1 ?? .nan) - end) < 0.5)
            }

            let rtl = line("code مرحبا بالعالم and שלום עולם")
            for run in rtl.glyphRuns() {
                let count = CTRunGetGlyphCount(run)
                var positions = [CGPoint](repeating: .zero, count: count), advances = [CGSize](repeating: .zero, count: count)
                CTRunGetPositions(run, CFRange(location: 0, length: 0), &positions)
                CTRunGetAdvances(run, CFRange(location: 0, length: 0), &advances)
                let start = positions.map(\.x).min() ?? 0
                let end = zip(positions, advances).map { $0.x + $1.width }.max() ?? 0
                let extent = InlineCode.horizontalExtent(of: run)
                #expect(abs((extent?.0 ?? .nan) - start) < 0.5 && abs((extent?.1 ?? .nan) - end) < 0.5)
            }
        }
    }
#endif
