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
struct MarkdownTableTruncationTests {
    private func text(of cell: TextLabelView) -> String {
        cell.attributedText.string.replacingOccurrences(of: TextLabel.Attachment.replacementText, with: "")
    }

    private func drawnRows(of tableView: TableView, columns: Int) -> [[String]] {
        let texts = tableView.cellViews.map(text(of:))
        return stride(from: 0, to: texts.count, by: columns).map { Array(texts[$0 ..< min(texts.count, $0 + columns)]) }
    }

    private static func expectedRows(_ rows: ClosedRange<Int>, columns: Int = 2) -> [[String]] {
        [(1 ... columns).map { "H\($0)" }] + rows.map { row in (1 ... columns).map { "r\(row)c\($0)" } }
    }

    // MARK: - Truncation

    @Test(arguments: [(0, 0, 0), (1, 0, 0), (2, 1, 0), (101, 100, 0), (102, 20, 81), (1001, 20, 980)])
    func `The row limit keeps the first rows and counts the rest exactly`(rowCount: Int, visible: Int, hidden: Int) {
        let limit = TableRowLimit(rowCount: rowCount), rows = Array(0 ..< rowCount)
        #expect(limit.visibleRowCount == visible && limit.hiddenRowCount == hidden && limit.isTruncated == (hidden > 0))
        #expect(limit.visibleRows(of: rows) == Array(rows.prefix(rowCount == 0 ? 0 : 1 + visible)))
        if rowCount > 0 { #expect(visible + hidden == rowCount - 1) }
    }

    @Test
    func `Tables up to 100 rows draw whole while tables past threshold draw 20 rows, keep all rows on copy, and reserve controls to title bar`() throws {
        let hundred = try #require(RenderProbe.view(RenderProbe.tableMarkdown(rows: 100)).firstTableView)
        #expect(drawnRows(of: hundred, columns: 2) == Self.expectedRows(1 ... 100) && !hundred.display.rowLimit.isTruncated)

        let view = RenderProbe.view("Before.\n\n" + RenderProbe.tableMarkdown(rows: 120) + "\nAfter.")
        let table = try #require(view.firstTableView)
        RenderProbe.layout(view); RenderProbe.layout(table)
        #expect(drawnRows(of: table, columns: 2) == Self.expectedRows(1 ... 20) && table.display.rowLimit.hiddenRowCount == 100)
        #expect(table.display.sourceRowIndices == Array(0 ..< 20) && table.cellViews.allSatisfy { $0.isSelectable })

        let twenty = try #require(RenderProbe.view(RenderProbe.tableMarkdown(rows: 20)).firstTableView)
        #expect(table.intrinsicContentHeight == twenty.intrinsicContentHeight)

        let copied = try #require(view.copiedText())
        #expect(copied.contains(Self.expectedRows(1 ... 120).map { $0.joined(separator: "\t") }.joined(separator: "\n")))
        let rep = table.attributedStringRepresentation().string
        for row in Self.expectedRows(1 ... 120) { #expect(rep.contains(row.joined(separator: "\t"))) }

        let controls = table.descendants(of: TableTapControl.self)
        #expect(Set(controls.map(ObjectIdentifier.init)) == Set([table.copyControl, table.expandControl].map(ObjectIdentifier.init)) && table.sortControls.isEmpty)
        for control in controls {
            #expect(control.frame.maxY <= table.titleHeight + table.tableViewPadding + 0.5)
            for cell in table.cellViews { #expect(!control.frame.intersects(cell.convert(cell.bounds, to: table))) }
        }

        let streamView = MarkdownTextView()
        for rows in 98 ... 103 {
            RenderProbe.show(RenderProbe.tableMarkdown(rows: rows), in: streamView)
            let t = try #require(streamView.firstTableView), drawn = rows > 100 ? 20 : rows
            #expect(drawnRows(of: t, columns: 2) == Self.expectedRows(1 ... drawn) && t.display.rowLimit.hiddenRowCount == rows - drawn)
        }
    }

    // MARK: - Header cells & resize

    @Test
    func `Inline headers reserve no accessory space, header slots separate glyph and text, and resizes preserve alignment`() throws {
        let headerView = RenderProbe.view("| Short | A considerably long header title |\n| - | - |\n| 1 | x |")
        let headerTable = try #require(headerView.firstTableView)
        RenderProbe.layout(headerView); RenderProbe.layout(headerTable)
        let header = try #require(headerTable.cellViews[safe: 1]), body = try #require(headerTable.cellViews[safe: 3])
        #expect(abs(header.convert(header.bounds, to: headerTable).minX - body.convert(body.bounds, to: headerTable).minX) < 0.5)
        #expect(ceil(header.intrinsicContentSize.width) <= header.frame.width + 0.5)

        let column = CGRect(x: 10, y: 2, width: 120, height: 38)
        let slot = TableHeaderSlot(columnFrame: column, horizontalPadding: 9, accessoryWidth: TableHeaderAccessory.width)
        #expect(slot.textFrame.minX == 19 && slot.textFrame.maxX == 130 - 9 - TableHeaderAccessory.width)
        #expect(abs(slot.glyphFrame.maxX - (column.maxX - 9)) < 0.001 && slot.glyphFrame.minX >= slot.textFrame.maxX + TableHeaderAccessory.spacing && slot.glyphFrame.midY == column.midY)

        let alignMarkdown = "| Left | Centre | Right |\n| :--- | :----: | ----: |\n| a | b | c |\n| longer left | longer centre | longer right |"
        let view = RenderProbe.view(alignMarkdown, width: 480)
        let table = try #require(view.firstTableView); RenderProbe.layout(table)
        let narrowCells = table.cellViews.map(\.frame), narrow = table.cellViews.map { $0.convert($0.bounds, to: table) }

        RenderProbe.show(alignMarkdown, in: view, width: 900); RenderProbe.layout(table)
        let wideCells = table.cellViews.map(\.frame), wide = table.cellViews.map { $0.convert($0.bounds, to: table) }
        #expect(narrowCells == wideCells && narrow.map(\.size) == wide.map(\.size) && narrow != wide)
        for frames in [narrow, wide] {
            let (short, long) = (Array(frames[3 ..< 6]), Array(frames[6 ..< 9]))
            #expect(abs(short[0].minX - long[0].minX) < 0.5 && abs(short[1].midX - long[1].midX) < 0.5 && abs(short[2].maxX - long[2].maxX) < 0.5)
        }
    }

    // MARK: - Full-table sheet & sorting

    @Test
    func `The sheet shows every row with links, code, alignment, and sorts rows accurately`() throws {
        var markdown = "| Name | Link | Code | Amount |\n| :-- | :-: | -- | --: |\n"
        for row in 1 ... 14 { markdown += "| n\(row) | [site \(row)](https://example.com/\(row)) | `c\(row)` | \(row * 7) |\n" }
        let inline = try #require(RenderProbe.view(markdown).firstTableView)
        let sheet = TableSheetContent(inline).makeTableView()
        #expect(sheet.contents.count == 15 && sheet.cellViews.count == 60 && !sheet.display.rowLimit.isTruncated)
        for (row, rowContent) in inline.contents.enumerated() {
            for (column, source) in rowContent.enumerated() { #expect(sheet.cellViews[row * 4 + column].attributedText.string == source.string) }
        }
        let linkAttr: Any? = sheet.cellViews[9].attributedText.attribute(.link, at: (sheet.cellViews[9].attributedText.string as NSString).range(of: "site 2").location, effectiveRange: nil)
        #expect((linkAttr as? URL)?.absoluteString == "https://example.com/2" || (linkAttr as? String) == "https://example.com/2")
        let codeBg: InlineCodeBackground? = RenderProbe.attribute(.inlineCodeBackground, at: "c3", in: sheet.cellViews[14].attributedText)
        #expect(codeBg != nil)
        let alignments = (0 ..< 4).map { (sheet.cellViews[4 + $0].attributedText.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle)?.alignment }
        #expect(alignments == [.left, .center, .left, .right])

        func order(_ cells: [String], _ dir: TableSort.Direction) -> [Int] { TableSort(column: 0, direction: dir).order(of: cells.map { [$0] }) }
        let nums = ["10", "9", "1,000", "-3", "2.5", "$4", "50%", "−7"]
        let ascNums = order(nums, .ascending).map { nums[$0] }
        #expect(ascNums == ["−7", "-3", "2.5", "$4", "9", "10", "50%", "1,000"] && order(nums, .descending).map { nums[$0] } == ascNums.reversed())
        let names = ["item 10", "item 2", "Banana", "apple", "3", "NaN"]
        #expect(order(names, .ascending).map { names[$0] } == ["3", "apple", "Banana", "item 2", "item 10", "NaN"])
        let blanks = ["", "2", " ", "1", "b", "a"]
        #expect(order(blanks, .ascending).map { blanks[$0] } == ["1", "2", "a", "b", "", " "] && order(blanks, .descending).map { blanks[$0] } == ["b", "a", "2", "1", "", " "])
        let ties = [["1", "first"], ["2", "x"], ["1", "second"], ["2", "y"], ["1", "third"]]
        #expect(TableSort(column: 0, direction: .ascending).order(of: ties) == [0, 2, 4, 1, 3] && TableSort(column: 0, direction: .descending).order(of: ties) == [1, 3, 0, 2, 4])

        let first = TableSort.next(afterTapping: 1, current: nil), second = TableSort.next(afterTapping: 1, current: first)
        #expect(first == TableSort(column: 1, direction: .ascending) && second == TableSort(column: 1, direction: .descending))
        #expect(TableSort.next(afterTapping: 1, current: second) == nil && TableSort.next(afterTapping: 0, current: second) == TableSort(column: 0, direction: .ascending))

        let scores = [30, 4, 100, 4, 57, 12, 99, 4, 0, 21, 8, 75]
        let scoreMd = "| Name | Score | Note |\n| - | - | - |\n" + scores.enumerated().map { "| name\($0.offset) | \($0.element) | note\($0.offset) |" }.joined(separator: "\n")
        let scoreInline = try #require(RenderProbe.view(scoreMd).firstTableView), scoreSheet = TableSheetContent(scoreInline).makeTableView()
        let source = drawnRows(of: scoreSheet, columns: 3)
        var sortChanges = 0; scoreSheet.sortHandler = { _ in sortChanges += 1 }
        #expect(scoreSheet.sortControls.count == 3 && scoreSheet.sortControls.allSatisfy { $0.symbolImage == nil })

        scoreSheet.sortControls[1].performTap()
        #expect(scoreSheet.sort == TableSort(column: 1, direction: .ascending))
        #expect(scoreSheet.sortControls[1].symbolImage != nil && scoreSheet.sortControls[0].symbolImage == nil && scoreSheet.sortControls[2].symbolImage == nil)
        let asc = drawnRows(of: scoreSheet, columns: 3)
        #expect(asc.first == source.first && asc.dropFirst().map { Int($0[1])! } == scores.sorted())
        #expect(asc.dropFirst().filter { $0[1] == "4" }.map { $0[0] } == ["name1", "name3", "name7"])
        for row in asc.dropFirst() {
            let idx = try #require(Int(row[0].dropFirst(4)))
            #expect(row == ["name\(idx)", "\(scores[idx])", "note\(idx)"])
        }
        for (drawn, srcIdx) in zip(scoreSheet.display.rows.dropFirst(), scoreSheet.display.sourceRowIndices) {
            let same = drawn.elementsEqual(scoreSheet.contents[srcIdx + 1], by: ===)
            #expect(same)
        }

        scoreSheet.sortControls[1].performTap()
        let desc = drawnRows(of: scoreSheet, columns: 3)
        #expect(desc.dropFirst().map { Int($0[1])! } == scores.sorted(by: >) && desc.dropFirst().filter { $0[1] == "4" }.map { $0[0] } == ["name1", "name3", "name7"])
        scoreSheet.sortControls[1].performTap()
        #expect(scoreSheet.sort == nil && drawnRows(of: scoreSheet, columns: 3) == source && sortChanges == 3)
        let unchanged = scoreSheet.contents.elementsEqual(scoreInline.contents) { $0.elementsEqual($1, by: ===) }
        #expect(unchanged)
    }

    // MARK: - Cell diffing

    @Test
    func `Streaming edits restyle only changed cells, none past threshold, theme changes restyle all, and diffed cells match fresh`() throws {
        let view = MarkdownTextView(), base = RenderProbe.tableMarkdown(rows: 5, columns: 4)
        RenderProbe.show(base + "| a | b | c | d", in: view)
        let table = try #require(view.firstTableView), before = table.cellViews, beforeTexts = before.map(text(of:))

        RenderProbe.show(base + "| a | b | c | de", in: view)
        let after = table.cellViews, afterTexts = after.map(text(of:))
        #expect(table.lastRestyledCellCount == 1 && after.count == before.count && zip(before, after).allSatisfy { $0 === $1 })
        #expect(afterTexts.last == "de" && Array(afterTexts.dropLast()) == Array(beforeTexts.dropLast()))

        RenderProbe.show(RenderProbe.tableMarkdown(rows: 3, columns: 3), in: view)
        RenderProbe.show(RenderProbe.tableMarkdown(rows: 4, columns: 3), in: view)
        #expect(table.lastRestyledCellCount == 3)

        RenderProbe.show(RenderProbe.tableMarkdown(rows: 110, columns: 3), in: view)
        RenderProbe.show(RenderProbe.tableMarkdown(rows: 111, columns: 3), in: view)
        #expect(table.lastRestyledCellCount == 0 && table.display.rowLimit.hiddenRowCount == 91)

        let themedMd = RenderProbe.tableMarkdown(rows: 3, columns: 2), themedView = RenderProbe.view(themedMd), themedTable = try #require(themedView.firstTableView)
        var theme = MarkdownTheme.default; theme.colors.body = .systemRed
        themedView.theme = theme; RenderProbe.show(themedMd, in: themedView, theme: theme)
        #expect(themedTable.lastRestyledCellCount == 8 && themedTable.cellViews[2].attributedText.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? PlatformColor == .systemRed)

        let final = RenderProbe.tableMarkdown(rows: 11, columns: 3, alignment: "| :-- | :-: | --: |"), streamed = MarkdownTextView()
        for prefix in RenderProbe.prefixes(of: final, step: 3) { RenderProbe.show(prefix, in: streamed) }
        RenderProbe.show(final, in: streamed)
        let lhs = try #require(streamed.firstTableView), rhs = try #require(RenderProbe.view(final).firstTableView)
        #expect(lhs.cellViews.count == rhs.cellViews.count && lhs.intrinsicContentHeight == rhs.intrinsicContentHeight)
        for (l, r) in zip(lhs.cellViews, rhs.cellViews) { RenderProbe.expectEqualDigest(l.attributedText, r.attributedText); #expect(l.frame == r.frame) }
    }
}
