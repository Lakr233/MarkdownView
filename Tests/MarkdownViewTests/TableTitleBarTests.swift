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
struct TableTitleBarTests {
    private static let table = "| Name | Note | Amount |\n| :-- | :-: | --: |\n| `swift test` | a \\| b | 1,200 |\n| \"quoted\" | two<br>lines | 3 |"
    private static let scrollerMarkdown = "| Left aligned | Centered | Right aligned |\n| :-- | :-: | --: |\n| short | mid | 1 |\n| a considerably longer cell that has to wrap | **bold** and code | 1145141919810 |\n| 中文单元格内容 | [link](https://a.b) | -42 |"

    private func tableView(_ markdown: String, width: CGFloat = 480) throws -> (MarkdownTextView, TableView) {
        let view = RenderProbe.view(markdown, width: width), table = try #require(view.firstTableView)
        RenderProbe.layout(view); RenderProbe.layout(table)
        return (view, table)
    }

    // MARK: - Title bar & controls

    @Test
    func `Title bar names table, counts hidden rows, places controls above cells, and resizes cleanly`() throws {
        let (_, table) = try tableView(Self.table)
        #expect(table.titleLabel.text == TableTitleText.table && table.titleHeight > 0)
        let (_, long) = try tableView(RenderProbe.tableMarkdown(rows: 130))
        #expect(long.titleLabel.text == TableTitleText.table(hiddenRowCount: 110) && long.titleLabel.text.contains("110"))

        let barBottom = table.tableViewPadding + table.titleHeight, scroll = table.scrollView
        #expect(abs(scroll.frame.minY - barBottom) < 0.001 && table.intrinsicContentHeight >= barBottom + scroll.frame.height)
        #if canImport(UIKit)
            #expect(!scroll.showsHorizontalScrollIndicator)
        #endif
        for cell in table.cellViews { #expect(cell.convert(cell.bounds, to: table).minY >= barBottom) }
        for control in [table.copyControl, table.expandControl] {
            #expect(control.superview === table && control.frame.maxY <= barBottom + 0.5 && control.frame.maxX <= table.bounds.width)
            #expect(table.interactionTarget(at: CGPoint(x: control.frame.midX, y: control.frame.midY)) === control)
        }
        #expect(table.copyControl.frame.maxX <= table.expandControl.frame.minX + 0.5)

        var opened: [TableView] = []
        table.expandHandler = { opened.append($0) }; table.expandControl.performTap()
        #expect(opened.count == 1 && opened.first === table)

        let titleWidth = table.titleLabel.frame.width
        #expect(abs(titleWidth - table.titleLabel.intrinsicContentSize.width) < 0.5)
        table.frame.size.width = 900; RenderProbe.layout(table)
        #expect(table.titleLabel.frame.width == titleWidth && table.titleLabel.text == TableTitleText.table)
        table.frame.size.width = 80; RenderProbe.layout(table)
        #expect(table.titleLabel.frame.width < titleWidth && table.titleLabel.frame.maxX <= table.bounds.width)
    }

    @Test(arguments: [40 as CGFloat, 80, 120, 200])
    func `A narrow table hides buttons it has no room for without overflowing`(width: CGFloat) throws {
        let (_, table) = try tableView(Self.table)
        table.frame.size.width = width; RenderProbe.layout(table)
        let visible = [table.expandControl, table.copyControl].filter { !$0.isHidden }
        for control in visible { #expect(control.frame.minX >= table.tableViewPadding && control.frame.maxX <= width) }
        if !visible.isEmpty { #expect(!table.expandControl.isHidden) }
    }

    @Test
    func `In the sheet, header taps hit sort controls, title bar is omitted, and export matches inline table`() throws {
        let (_, inline) = try tableView(Self.table)
        let content = TableSheetContent(inline)
        #expect(content.markdown == inline.markdown() && content.csv == TableExport.csvData(rows: inline.plainTextRows))
        let sheet = content.makeTableView()
        #expect(sheet.titleHeight == 0 && sheet.copyControl.superview == nil)
        sheet.frame = CGRect(x: 0, y: 0, width: 480, height: sheet.intrinsicContentHeight); RenderProbe.layout(sheet)
        #expect(sheet.sortControls.count == 3)
        for (column, control) in sheet.sortControls.enumerated() {
            let frame = sheet.cellViews[column].convert(sheet.cellViews[column].bounds, to: sheet)
            #expect(sheet.interactionTarget(at: CGPoint(x: frame.midX, y: frame.midY)) === control)
        }
    }

    // MARK: - Frame and scrolling

    @Test
    func `The frame stays put and the column lines follow the scroll`() throws {
        let markdown = "| Column one | Column two | Column three | Column four | Column five |\n| - | - | - | - | - |\n| a considerably long cell | b considerably long cell | c | d | e |"
        let (_, table) = try tableView(markdown, width: 300)
        let grid = try #require(table.firstDescendant(of: GridView.self)), scroll = table.scrollView
        #expect(grid.frame == table.bounds && scroll.frame.minX >= table.tableViewPadding && scroll.frame.maxX <= table.bounds.width - table.tableViewPadding)

        let before = grid.columnLinePositions
        #if canImport(UIKit)
            #expect(!scroll.showsHorizontalScrollIndicator && scroll.contentSize.width > scroll.bounds.width)
            scroll.contentOffset.x = 40
        #elseif canImport(AppKit)
            scroll.contentView.scroll(to: CGPoint(x: 40, y: 0)); scroll.reflectScrolledClipView(scroll.contentView)
            #expect(!scroll.hasHorizontalScroller && !scroll.hasVerticalScroller)
        #endif
        #expect(before.count == 4 && zip(before, grid.columnLinePositions).allSatisfy { abs($0 - $1 - 40) < 0.001 } && grid.frame == table.bounds)
    }

    #if canImport(AppKit) && !canImport(UIKit)
        @Test(arguments: [180.0 as CGFloat, 240, 320, 400, 480, 540, 720])
        func `A scrolling table keeps its last row`(width: CGFloat) throws {
            let (_, table) = try tableView(Self.scrollerMarkdown, width: width)
            let scroll = table.scrollView, documentView = try #require(scroll.documentView)
            scroll.scrollerStyle = .legacy
            #expect(scroll.scrollerStyle == .overlay)
            scroll.tile()
            #expect(scroll.contentView.bounds.height == documentView.frame.height)
        }

        @Test
        func `A table only scrolls when its columns outgrow the viewport`() throws {
            let (_, narrow) = try tableView(Self.scrollerMarkdown, width: 320)
            #expect(try #require(narrow.scrollView.documentView).frame.width > narrow.scrollView.contentView.bounds.width)
            let (_, wide) = try tableView(Self.scrollerMarkdown, width: 720)
            #expect(try #require(wide.scrollView.documentView).frame.width == wide.scrollView.contentView.bounds.width)
        }
    #endif

    // MARK: - Export

    @Test
    func `Markdown and CSV exports preserve syntax, round-trip cleanly, include hidden rows, and strip inline code spacers`() throws {
        let (_, table) = try tableView(Self.table)
        #expect(table.markdown() == "| Name | Note | Amount |\n| :--- | :---: | ---: |\n| `swift test` | a \\| b | 1,200 |\n| \"quoted\" | two<br>lines | 3 |")

        let csv = TableExport.csv(rows: table.plainTextRows)
        #expect(csv == "Name,Note,Amount\r\nswift test,a | b,\"1,200\"\r\n\"\"\"quoted\"\"\",\"two\nlines\",3\r\n")
        let data = TableExport.csvData(rows: table.plainTextRows)
        #expect(Array(data.prefix(3)) == [0xEF, 0xBB, 0xBF] && String(data: data.dropFirst(3), encoding: .utf8) == csv)

        let code = try #require(table.contents[safe: 1]?.first)
        #expect(code.string.contains(TextLabel.Attachment.replacementText) && TableExport.plainText(code) == "swift test")

        let (_, brTable) = try tableView("| A | B |\n| - | - |\n| one<br>two | `x<br>y` |")
        #expect(brTable.plainTextRows[1] == ["one\ntwo", "x<br>y"] && TableExport.csv(rows: brTable.plainTextRows).contains("\"one\ntwo\",x<br>y"))

        let (_, longTable) = try tableView(RenderProbe.tableMarkdown(rows: 130))
        #expect(longTable.markdown().hasSuffix("| r130c1 | r130c2 |") && TableExport.csv(rows: longTable.plainTextRows).hasSuffix("r130c1,r130c2\r\n"))

        let rich = """
        | Kind | Example | Value |
        | :-- | :-: | --: |
        | link | [site](https://example.com/a?b=1&c=2) | **bold** and *it* |
        | code | `a|b` and ``x`y`` | ~~gone~~ |
        | math | $x^2 + y$ | $4 and 5 dollars |
        | escapes | 1 * 2 * 3, snake_case, \\[x\\] | back\\\\slash |
        | break | one<br>two | `<br>` stays |
        | 中文 | 单元格 **粗体** | 表格 |
        |  | empty cells |  |
        | literal | a \\~\\~not struck\\~\\~ and \\<b\\> | &amp;lt; ok, A & B, 1 < 2 |
        | spaced code | `  a  ` and ` b` | `  ` |
        | destinations | [a](<https://x.com/a b>) [c](<x)y>) | ![i](<img (1).png>) [p](x(y)z) |
        | brackets | see [1] and [TODO], price [USD] 5 | C:\\(x) and 2\\[y] |
        | adjacent | *a*_b_ and **a**__b__ | **_x_** and _**y**_ |
        | backslashes | [d](<a\\\\)>) [g](<a\\\\>) | [f](a\\\\b) [h](a\\b) |
        """
        let (_, richTable) = try tableView(rich)
        let source = try #require(richTable.sourceRows), copied = richTable.markdown()
        let reparsed = MarkdownParser().parse(copied).document.compactMap { if case let .table(_, rows) = $0 { rows } else { nil } }.first
        func normalized(_ rows: [RawTableRow]?) -> [[[MarkdownInlineNode]]]? {
            rows?.map { $0.cells.map { $0.content.map(Self.withoutMathIdentifiers) } }
        }
        #expect(normalized(reparsed) == normalized(source), "copied:\n\(copied)")
    }

    private static func withoutMathIdentifiers(_ node: MarkdownInlineNode) -> MarkdownInlineNode {
        switch node {
        case let .math(content, _): .math(content: content, replacementIdentifier: "")
        case let .emphasis(c): .emphasis(children: c.map(withoutMathIdentifiers))
        case let .strong(c): .strong(children: c.map(withoutMathIdentifiers))
        case let .strikethrough(c): .strikethrough(children: c.map(withoutMathIdentifiers))
        case let .link(d, c): .link(destination: d, children: c.map(withoutMathIdentifiers))
        case let .image(s, c): .image(source: s, children: c.map(withoutMathIdentifiers))
        default: node
        }
    }
}
