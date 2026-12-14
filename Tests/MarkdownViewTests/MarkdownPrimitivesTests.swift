import Foundation
import Litext
@testable import MarkdownView
import Testing

#if canImport(UIKit)
    import UIKit
#elseif canImport(AppKit)
    import AppKit
#endif

@MainActor
struct MarkdownPrimitivesTests {
    // MARK: - BarTextLabel

    private func charWidth(_ string: String) -> CGFloat { CGFloat(string.count) }

    @Test
    func `BarTextLabel keeps fitting text and tail-truncates overflowing text`() {
        #expect(BarTextLabel.truncated("Table", toFit: 5, measure: charWidth) == "Table")
        #expect(BarTextLabel.truncated("Table", toFit: 0, measure: charWidth) == "Table")

        let cut = BarTextLabel.truncated("Table (110 more rows)", toFit: 8, measure: charWidth)
        #expect(cut == "Table (…")
        #expect(charWidth(cut) <= 8)
        #expect(BarTextLabel.truncated("Table", toFit: 1, measure: charWidth) == "…")

        let label = BarTextLabel()
        label.text = "A caption much wider than its label"
        let natural = label.intrinsicContentSize
        label.frame = CGRect(x: 0, y: 0, width: natural.width / 3, height: natural.height)
        label.flushLayout()
        #expect(label.attributedText.string.hasSuffix("…"))
        #expect(label.intrinsicContentSize == natural)
        #expect(!label.isSelectable)
    }

    // MARK: - ListMarkerLayout

    @Test
    func `ListMarkerLayout column fills one indent level and aligns symbols on cap height`() {
        let font = PlatformFont.systemFont(ofSize: 17)
        let origin = CGPoint(x: 24, y: 100)

        #expect(ListMarkerLayout.size + ListMarkerLayout.spacing == ListMarkerLayout.indent)
        let column = ListMarkerLayout.column(lineOrigin: origin, font: font)
        #expect(column.maxX == origin.x - ListMarkerLayout.spacing)
        #expect(column.minX == origin.x - ListMarkerLayout.indent)
        #expect(abs(column.midY - (origin.y + font.capHeight / 2)) < 0.001)

        for symbol in [CGSize(width: 16, height: 16), CGSize(width: 15.5, height: 14.5), CGSize(width: 11, height: 13)] {
            let rect = ListMarkerLayout.fit(imageSize: symbol, in: column)
            #expect(abs(rect.midX - column.midX) < 0.001)
            #expect(abs(rect.midY - column.midY) < 0.001)
            #expect(rect.width <= column.width + 0.001 && rect.height <= column.height + 0.001)
            #expect(abs(rect.width / rect.height - symbol.width / symbol.height) < 0.001)
            #expect(abs(max(rect.width, rect.height) - ListMarkerLayout.size) < 0.001)
        }
        #expect(ListMarkerLayout.fit(imageSize: .zero, in: column) == column)

        let large = ListMarkerLayout.column(lineOrigin: origin, font: PlatformFont.systemFont(ofSize: 34))
        #expect(large.midY > column.midY && large.midX == column.midX)
    }

    // MARK: - NSObject attribute equality (iOS 18.0-18.3 FlowDown #452 guard)

    private func expectNSObjectEquality(_ value: Any, label: String, sourceLocation: SourceLocation = #_sourceLocation) {
        let object = value as AnyObject
        #expect(object is NSObject, "\(label) must inherit from NSObject", sourceLocation: sourceLocation)
        #expect(object.isEqual(nil) == false, "\(label) must return false for isEqual(nil)", sourceLocation: sourceLocation)
        #expect(object.isEqual(object) == true, "\(label) must equal itself", sourceLocation: sourceLocation)
    }

    @Test
    func `Custom attributed-string values inherit NSObject and survive nil comparands`() {
        expectNSObjectEquality(TextLabel.Attachment.hold(attrString: NSAttributedString(string: "x")), label: "HolderAttachment")
        expectNSObjectEquality(
            ContextViewAttachment(
                representation: NSAttributedString(string: "x"),
                appearance: .init(kind: .code(language: "swift", content: "let x = 1"), theme: .default, size: CGSize(width: 10, height: 10)),
            ),
            label: "ContextViewAttachment",
        )
        let first = BlockquoteGroup(), second = BlockquoteGroup()
        expectNSObjectEquality(first, label: "BlockquoteGroup")
        #expect((first as AnyObject).isEqual(second) == false)
        #expect(Set([first, second]).count == 2)
    }

    @Test
    func `Every attribute value across a rendered document is an NSObject surviving isEqual(nil)`() {
        let view = RenderProbe.view(RenderProbeDocument.everything + "\n\nInline $E = mc^2$ math.")
        let text = view.textLabelView.attributedText
        var sawHolder = false, sawContext = false, sawQuote = false, sawMark = false, sawInlineCode = false

        text.enumerateAttributes(in: NSRange(location: 0, length: text.length), options: []) { attributes, _, _ in
            for (key, value) in attributes {
                expectNSObjectEquality(value, label: "\(key.rawValue) (\(type(of: value)))")
                if value is ContextViewAttachment { sawContext = true }
                else if value is TextLabel.Attachment { sawHolder = true }
                if value is BlockquoteGroup { sawQuote = true }
                if value is MarkLineDrawingAction { sawMark = true }
                if value is InlineCodeBackground { sawInlineCode = true }
            }
        }

        #expect(sawHolder)
        #expect(sawContext)
        #expect(sawQuote)
        #expect(sawMark)
        #expect(sawInlineCode)
    }

    @Test
    func `Default theme and derived system dynamic colors preserve value equality`() {
        #expect(MarkdownTheme() == MarkdownTheme())
        #expect(PlatformColor.defaultLabel.withAlphaComponent(0.1) == PlatformColor.defaultLabel.withAlphaComponent(0.1))
        #expect(InlineCode.cornerRadius == 5 && CodeView.copyFeedbackDuration == 1.5)
        #if canImport(AppKit) && !targetEnvironment(macCatalyst)
            let dynamic = PlatformColor(light: 0x112233, dark: 0xDDEEFF)
            var lightRed: CGFloat = 0, darkRed: CGFloat = 0
            NSAppearance(named: .aqua)?.performAsCurrentDrawingAppearance { lightRed = dynamic.usingColorSpace(.sRGB)?.redComponent ?? 0 }
            NSAppearance(named: .darkAqua)?.performAsCurrentDrawingAppearance { darkRed = dynamic.usingColorSpace(.sRGB)?.redComponent ?? 0 }
            #expect(darkRed > lightRed + 0.5)
        #endif
    }
}
