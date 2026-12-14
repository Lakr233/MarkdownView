import CoreText
import Litext

// Deliberately not `@testable`: these subclasses see only what a client module sees,
// so this file stops compiling if any overridable hook stops being open/public.
import MarkdownView
import Testing

#if canImport(UIKit)
    import UIKit
#elseif canImport(AppKit)
    import AppKit
#endif

@MainActor
struct MarkdownPublicAPISubclassingTests {
    @Test
    func `A subclass hears delegate calls and theme changes`() {
        let view = SelectionObservingView()
        view.frame = CGRect(x: 0, y: 0, width: 320, height: 200)
        view.setMarkdown("Some words")
        view.textLabelView.delegate?.textLabelView(view.textLabelView, didChangeSelection: nil)
        #expect(view.selectionChanges == 1)

        var theme = MarkdownTheme.default
        theme.fonts.body = .systemFont(ofSize: 21)
        view.theme = theme
        #expect(view.themeChanges == 1)
    }

    @Test
    func `A label subclass with its own layout keeps inline code pills`() throws {
        let label = OwnLayoutLabel()
        let view = MarkdownTextView(textLabelView: label)
        view.frame = CGRect(x: 0, y: 0, width: 320, height: 200)
        view.setMarkdown("run `swift test` now")
        flush(view)

        let layout = try #require(label.textLayout as? LineCountingLayout)
        let withPills = try render(layout, size: label.bounds.size)
        #expect(layout.drawnLines > 0)
        layout.lineRenderer = nil
        #expect(try render(layout, size: label.bounds.size) != withPills)
    }

    @Test
    func `A plain label gets the inline code renderer and a custom renderer is preserved`() throws {
        let defaultView = MarkdownTextView(textLabelView: TextLabelView())
        #expect(defaultView.textLabelView.lineRenderer is InlineCodeLineRenderer)

        let label = TextLabelView()
        let renderer = CountingRenderer()
        label.lineRenderer = renderer
        let view = MarkdownTextView(textLabelView: label)
        view.frame = CGRect(x: 0, y: 0, width: 320, height: 200)
        view.setMarkdown("run `swift test` now")
        flush(view)
        #expect(label.lineRenderer === renderer)
        _ = try render(label.textLayout, size: label.bounds.size)
        #expect(renderer.backgrounds > 0)
    }

    @Test
    func `A subclass decorates only body text while the default view leaves text alone`() {
        let view = ChipTextView()
        view.frame = CGRect(x: 0, y: 0, width: 400, height: 200)
        view.setMarkdown("hello @agent, not `@agent`, not [x](https://e.com/@agent)")
        #expect(markedRangeCount(in: view) == 1)

        let plain = MarkdownTextView()
        plain.frame = CGRect(x: 0, y: 0, width: 400, height: 200)
        plain.setMarkdown("hello @agent")
        #expect(markedRangeCount(in: plain) == 0)
    }

    @Test
    func `Invalidating inline decoration rebuilds cached fragments`() {
        let view = ChipTextView()
        view.frame = CGRect(x: 0, y: 0, width: 400, height: 200)
        view.rosterLoaded = false
        view.setMarkdown("hello @agent")
        #expect(markedRangeCount(in: view) == 0)

        view.rosterLoaded = true
        view.invalidateInlineDecoration()
        #expect(markedRangeCount(in: view) == 1)
    }

    private func flush(_ view: PlatformView) {
        #if canImport(UIKit)
            view.layoutIfNeeded()
        #elseif canImport(AppKit)
            view.layoutSubtreeIfNeeded()
        #endif
    }

    private func markedRangeCount(in view: MarkdownTextView) -> Int {
        let text = view.textLabelView.attributedText
        var count = 0
        text.enumerateAttribute(ChipTextView.marker, in: NSRange(location: 0, length: text.length)) { value, _, _ in
            if value != nil { count += 1 }
        }
        return count
    }

    private func render(_ layout: TextLabel.Layout, size: CGSize) throws -> [UInt8] {
        let width = Int(size.width), height = Int(size.height)
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        try bytes.withUnsafeMutableBytes { buffer in
            let context = try #require(CGContext(
                data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue,
            ))
            layout.draw(in: context)
        }
        return bytes
    }
}

@MainActor
private final class SelectionObservingView: MarkdownTextView {
    var selectionChanges = 0
    var themeChanges = 0
    override var theme: MarkdownTheme { didSet { themeChanges += 1 } }
    override func textLabelView(_ label: TextLabelView, didChangeSelection selection: NSRange?) {
        super.textLabelView(label, didChangeSelection: selection)
        selectionChanges += 1
    }
}

@MainActor
private final class OwnLayoutLabel: MarkdownTextLabelView {
    override func makeTextLayout(_ attributedText: NSAttributedString) -> TextLabel.Layout {
        LineCountingLayout(attributedString: attributedText)
    }
}

@MainActor
private final class LineCountingLayout: TextLabel.Layout {
    var drawnLines = 0
    override func draw(line: CTLine, at index: Int, in context: CGContext) {
        drawnLines += 1
        super.draw(line: line, at: index, in: context)
    }
}

@MainActor
private final class CountingRenderer: InlineCodeLineRenderer {
    var backgrounds = 0
    override func drawBackground(of line: CTLine, at index: Int, in context: CGContext, layout: TextLabel.Layout) {
        backgrounds += 1
        super.drawBackground(of: line, at: index, in: context, layout: layout)
    }
}

@MainActor
private final class ChipTextView: MarkdownTextView {
    static let marker = NSAttributedString.Key("inlineDecorationTestMarker")
    var rosterLoaded = true

    override func decorate(inlineText text: NSAttributedString, theme _: MarkdownTheme) -> NSAttributedString {
        guard rosterLoaded else { return text }
        let range = (text.string as NSString).range(of: "@agent")
        guard range.location != NSNotFound else { return text }
        let decorated = NSMutableAttributedString(attributedString: text)
        decorated.addAttribute(Self.marker, value: true, range: range)
        return decorated
    }
}
