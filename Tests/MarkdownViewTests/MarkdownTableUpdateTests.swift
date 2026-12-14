import Foundation
import Litext
import MarkdownParser
@testable import MarkdownView
import Testing

#if canImport(UIKit)
    import UIKit
#elseif canImport(AppKit)
    import AppKit
#endif

@MainActor
struct MarkdownTableUpdateTests {
    private func table(_ rows: String, alignment: String = "| - | - |") -> String {
        "| A | B |\n\(alignment)\n\(rows)"
    }

    private func cellStrings(in view: MarkdownTextView) -> [String] {
        view.firstTableView?.cellViews.map(\.attributedText.string) ?? []
    }

    private func cellAlignments(in view: MarkdownTextView) -> [NSTextAlignment] {
        view.firstTableView?.cellViews.compactMap {
            ($0.attributedText.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle)?.alignment
        } ?? []
    }

    private func cell(_ text: String, in tableView: TableView) -> TextLabelView? {
        tableView.cellViews.first {
            $0.attributedText.string.replacingOccurrences(of: TextLabel.Attachment.replacementText, with: "") == text
        }
    }

    private func traits(of font: PlatformFont) -> (bold: Bool, monospace: Bool) {
        let traits = font.fontDescriptor.symbolicTraits
        #if canImport(UIKit)
            return (traits.contains(.traitBold), traits.contains(.traitMonoSpace))
        #elseif canImport(AppKit)
            return (traits.contains(.bold), traits.contains(.monoSpace))
        #endif
    }

    @Test
    func `Cell edits, row additions, row removals, and HTML line breaks reach the rendered table`() throws {
        let view = RenderProbe.view(table("| 原始内容 | keep |"))
        #expect(cellStrings(in: view).contains("原始内容"))

        RenderProbe.show(table("| 修改后的内容 | keep |"), in: view)
        let tableView = try #require(view.firstTableView)
        #expect(tableView.lastRestyledCellCount == 1)
        let updated = Set(cellStrings(in: view))
        #expect(updated.contains("修改后的内容") && !updated.contains("原始内容"))

        let beforeHeight = tableView.intrinsicContentHeight
        RenderProbe.show(table("| 1 | one |\n| 2 | two |\n| 3 | three |"), in: view)
        let added = Set(cellStrings(in: view))
        #expect(added.contains("two") && added.contains("three") && tableView.intrinsicContentHeight > beforeHeight)

        RenderProbe.show(table("| 1 | one |"), in: view)
        #expect(!cellStrings(in: view).contains("two"))

        RenderProbe.show(table("| 第一行<br>第二行 | plain |"), in: view)
        let brCells = cellStrings(in: view)
        #expect(brCells.contains("第一行\n第二行") && !brCells.contains { $0.contains("<br>") })
    }

    @Test
    func `A changed column alignment reaches the cells`() {
        let view = RenderProbe.view(table("| 1 | 2 |", alignment: "| :-- | :-- |"))
        let leading = cellAlignments(in: view)

        RenderProbe.show(table("| 1 | 2 |", alignment: "| --: | --: |"), in: view)
        let trailing = cellAlignments(in: view)
        #expect(leading.contains(.left) && trailing.contains(.right) && !trailing.contains(.left))
    }

    @Test
    func `Unchanged updates restyle zero cells while single-cell streaming edits restyle exactly one`() throws {
        let markdown = table("| 1 | 中文单元格 |\n| 2 | another |")
        let view = RenderProbe.view(markdown)
        RenderProbe.show(markdown, in: view)

        let tableView = try #require(view.firstTableView)
        let firstCells = tableView.cellViews
        RenderProbe.show(markdown, in: view)
        let secondCells = tableView.cellViews
        #expect(!firstCells.isEmpty && firstCells.count == secondCells.count)
        #expect(zip(firstCells, secondCells).allSatisfy { $0 === $1 })

        // Single-cell streaming edit restyles exactly 1 cell.
        RenderProbe.show(table("| 1 | 中文单元格 |\n| 2 | another+ |"), in: view)
        #expect(tableView.lastRestyledCellCount == 1)

        // Unchanged reconfiguration of TableViewCellManager restyles 0 cells.
        let manager = TableViewCellManager()
        let host = PlatformView(frame: CGRect(x: 0, y: 0, width: 400, height: 400))
        let rows = [[NSAttributedString(string: "H1"), NSAttributedString(string: "H2")], [NSAttributedString(string: "a"), NSAttributedString(string: "b")]]
        manager.configureCells(for: rows, in: [host, host], metrics: .compact)
        #expect(manager.lastRestyledCellCount == 4)
        manager.configureCells(for: rows, in: [host, host], metrics: .compact)
        #expect(manager.lastRestyledCellCount == 0)

        // Unchanged visible rows on a truncated TableView (hidden row edited) also report lastRestyledCellCount == 0.
        let truncView = RenderProbe.view(RenderProbe.tableMarkdown(rows: 105))
        let truncTable = try #require(truncView.firstTableView)
        RenderProbe.show(RenderProbe.tableMarkdown(rows: 106), in: truncView)
        #expect(truncTable.lastRestyledCellCount == 0)
    }

    @Test
    func `A table streamed row by row completes and releasing it detaches its view`() {
        let final = table("| 1 | one |\n| 2 | two |\n| 3 | three |")
        let view = MarkdownTextView()
        for prefix in RenderProbe.prefixes(of: final, step: max(1, final.count / 12)) {
            RenderProbe.show(prefix, in: view)
        }
        let texts = Set(cellStrings(in: view))
        #expect(texts.contains("one") && texts.contains("two") && texts.contains("three"))
        #expect(view.firstTableView != nil)

        RenderProbe.show("Just a paragraph now.", in: view)
        #expect(view.firstTableView == nil)
        #expect(view.subviews.compactMap { $0 as? TableView }.filter { !$0.isHidden }.isEmpty)
    }

    @Test
    func `Inline styling and header bold preserve inline fonts`() throws {
        let styledView = RenderProbe.view(table("| **bold** | `code` |"))
        let bodyFont = MarkdownTheme.default.fonts.body
        let fonts = try #require(styledView.firstTableView).cellViews.compactMap {
            $0.attributedText.length > 0 ? $0.attributedText.attribute(.font, at: 0, effectiveRange: nil) as? PlatformFont : nil
        }
        #expect(!fonts.isEmpty && fonts.contains { $0 != bodyFont })

        var theme = MarkdownTheme.default
        let size = theme.fonts.body.pointSize
        let serif = try #require(PlatformFont(name: "Georgia", size: size))
        let serifBold = try #require(PlatformFont(name: "Georgia-Bold", size: size))
        theme.fonts.body = serif
        theme.fonts.bold = serifBold

        let tableView = try #require(RenderProbe.view("| `code` | plain |\n| - | - |\n| 1 | 2 |", theme: theme).firstTableView)
        func font(_ text: String) throws -> PlatformFont {
            let target = try #require(cell(text, in: tableView))
            return try #require(RenderProbe.font(at: text, in: target.attributedText))
        }
        let code = try font("code"), plain = try font("plain")
        #expect(traits(of: code).monospace && traits(of: code).bold)
        #expect(plain.familyName == serif.familyName && traits(of: plain).bold)
    }

    @Test
    func `A changed locale reaches cells of an unchanged table`() throws {
        let markdown = table("| 漢字內容 | keep |")
        let view = RenderProbe.view(markdown, locale: .init(identifier: "zh-Hant"))
        let tableBefore = try #require(view.firstTableView)
        let before = try #require(cell("漢字內容", in: tableBefore))
        #expect(before.attributedText.attribute(.coreTextLanguage, at: 0, effectiveRange: nil) as? String == "zh-Hant")

        RenderProbe.show(markdown, in: view, locale: .init(identifier: "ko_KR"))
        let tableAfter = try #require(view.firstTableView)
        let after = try #require(cell("漢字內容", in: tableAfter))
        #expect(after.attributedText.attribute(.coreTextLanguage, at: 0, effectiveRange: nil) as? String == "ko")
    }

    @Test
    func `Math arriving reaches table cells while math elsewhere still lets a plain table reuse cells`() throws {
        let mathTable = table("| $x^2$ | keep |")
        let parsed = MarkdownParser().parse(mathTable)
        let view = MarkdownTextView()
        view.setContentImmediately(.init(blocks: parsed.document, rendered: [:], highlightMaps: [:]))
        view.frame = CGRect(x: 0, y: 0, width: 480, height: view.boundingSize(for: 480).height)
        RenderProbe.layout(view)
        let withoutMath = cellStrings(in: view)

        RenderProbe.show(mathTable, in: view)
        #expect(cellStrings(in: view) == cellStrings(in: RenderProbe.view(mathTable)), "before: \(withoutMath)")

        let besideMath = "$x^2$\n\n" + table("| 1 | one |")
        let content = RenderProbe.content(besideMath)
        #expect(!content.rendered.isEmpty)
        let plainTable = try #require(RenderProbe.view(besideMath).firstTableView)
        guard case let .table(alignments, rows) = content.blocks.first(where: { if case .table = $0 { true } else { false } }) else {
            Issue.record("no table block"); return
        }
        #expect(plainTable.representedText(reusingRows: rows, columnAlignments: alignments, theme: .default, content: content) != nil)
    }
}
