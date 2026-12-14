import MarkdownParser
@testable import MarkdownView
import QuartzCore
import Testing

#if canImport(UIKit)
    import UIKit
#elseif canImport(AppKit)
    import AppKit
#endif

@MainActor
struct SharedPlatformViewTests {
    private static let codeSource = "let tab =\t\"x\"\nprint(\"日本語 🎉\")"

    private static let document = """
    Intro paragraph.

    ```swift
    \(codeSource)
    ```

    | Left | Center | Right |
    | :-- | :-: | --: |
    | a<br>b | [link](https://example.com/c) | c |
    | 1 | 2 | 3 |
    | 4 | 5 | 6 |

    Outro paragraph.
    """

    @Test
    func `Code blocks keep their source byte for byte`() throws {
        let view = RenderProbe.view(Self.document)
        let codeView = try #require(view.firstCodeView)

        #expect(codeView.content == Self.codeSource)
        #expect(codeView.textView.attributedText.string == Self.codeSource)
        #expect(codeView.attributedStringRepresentation().string == Self.codeSource)
        #expect(codeView.languageLabel.text == "swift")
        #expect(codeView.lineNumberView.lineCount == 2)
        #expect(try #require(view.copiedText()).contains(Self.codeSource))
    }

    @Test
    func `Tables keep cell text, links and column alignment`() throws {
        let tableView = try #require(RenderProbe.view(Self.document).firstTableView)
        #expect(tableView.columnAlignments == [.left, .center, .right])
        #expect(tableView.cellViews.map(\.attributedText.string) == [
            "Left", "Center", "Right", "a\nb", "link", "c", "1", "2", "3", "4", "5", "6",
        ])
        let expected: [NSTextAlignment] = [.left, .center, .right]
        for (index, cell) in tableView.cellViews.enumerated() {
            let style = cell.attributedText.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle
            #expect(style?.alignment == expected[index % 3], "cell \(index)")
        }
        let link = tableView.cellViews[4].attributedText.attribute(.link, at: 0, effectiveRange: nil)
        #expect(String(describing: link ?? "nil") == "https://example.com/c")
        #expect(tableView.attributedStringRepresentation().string == "Left\tCenter\tRight\t\na\nb\tlink\tc\t\n1\t2\t3\t\n4\t5\t6\t")
    }

    @Test
    func `The grid draws the header and every other data row`() throws {
        let tableView = try #require(RenderProbe.view(Self.document).firstTableView)
        let gridView = try #require(tableView.firstDescendant(of: GridView.self))
        let hostLayer: CALayer? = gridView.layer
        let shapes = (hostLayer?.sublayers ?? []).compactMap { $0 as? CAShapeLayer }
        #expect(shapes.count == 5)
        guard shapes.count == 5 else { return }

        let cells = tableView.cellViews
        let headerRow = try #require(shapes[2].path).boundingBoxOfPath
        let stripeRows = try #require(shapes[1].path).boundingBoxOfPath
        #expect(shapes[1].mask != nil && shapes[4].mask != nil)

        let firstData = cells[3].convert(cells[3].bounds, to: gridView)
        let secondData = cells[6].convert(cells[6].bounds, to: gridView)
        let thirdData = cells[9].convert(cells[9].bounds, to: gridView)
        #expect(headerRow.minY < cells[0].convert(cells[0].bounds, to: gridView).minY && headerRow.maxY <= firstData.minY)
        #expect(stripeRows.minY > firstData.maxY && stripeRows.minY <= secondData.minY)
        #expect(stripeRows.maxY >= secondData.maxY && stripeRows.maxY <= thirdData.minY)
    }

    @Test
    func `Context views sit in document order, wire delegates, and detach on rebuild`() throws {
        let view = RenderProbe.view(Self.document)
        #expect(view.contextViews.count == 2 && view.contextViews.allSatisfy { !$0.isHidden })
        let frames = view.contextViews.map(\.frame)
        for frame in frames {
            #expect(frame.minX == view.textLabelView.frame.minX && frame.width == view.textLabelView.bounds.width)
            #expect(frame.height > 0 && frame.maxY <= view.bounds.height)
        }
        #expect(frames[0].maxY <= frames[1].minY)

        let tableView = try #require(view.firstTableView)
        #expect(tableView.superview === view && tableView.textSelectionDelegate === view)

        RenderProbe.show("```swift\n\(Self.codeSource)\n```", in: view)
        #expect(tableView.superview == nil)
        let codeView = try #require(view.firstCodeView)
        #expect(codeView.superview === view && codeView.textView.delegate === view && codeView.content == Self.codeSource)
    }
}
