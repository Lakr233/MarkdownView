@testable import Litext
@testable import MarkdownView
import Testing

#if canImport(UIKit)
    import UIKit
#elseif canImport(AppKit)
    import AppKit
#endif

@MainActor
struct TableSelectionTests {
    private static let table = """
    before

    | Name | Status | Note |
    | :- | :-: | -: |
    | Alpha | ok | first |
    | Beta | a\\|b | second |
    | Gamma | done | third |

    after
    """

    private func select(in table: TableView, from start: (cell: Int, offset: Int), to end: (cell: Int, offset: Int)) {
        let group = table.selectionGroup
        group.setSelection(
            group.normalizedSelection(from: .init(member: start.cell, offset: start.offset), to: .init(member: end.cell, offset: end.offset)),
            presentsMenu: false,
        )
    }

    @Test
    func `Every cell joins the table's selection group, row by row`() throws {
        let table = try #require(RenderProbe.view(Self.table).firstTableView)
        let cells = table.cellViews
        #expect(cells.count == 12)
        let same = table.selectionGroup.labels.elementsEqual(cells, by: ===)
        #expect(same)
        #expect(cells.allSatisfy { $0.selectionGroup === table.selectionGroup && $0.isSelectable })
    }

    @Test
    func `A selection across cells copies tabs between cells and line breaks between rows`() throws {
        let table = try #require(RenderProbe.view(Self.table).firstTableView)
        select(in: table, from: (3, 2), to: (6, 2))
        #expect(table.selectionGroup.selectedPlainText() == "pha\tok\tfirst\nBe")
        #expect(table.cellViews[4].selectionRange == NSRange(location: 0, length: 2))

        table.selectionGroup.selectAll()
        #expect(table.selectionGroup.selectedPlainText() == "Name\tStatus\tNote\nAlpha\tok\tfirst\nBeta\ta|b\tsecond\nGamma\tdone\tthird")
    }

    @Test
    func `Selecting in the table clears the document's selection, and the other way round`() throws {
        let view = RenderProbe.view(Self.table)
        let table = try #require(view.firstTableView)
        let text = view.textLabelView.attributedText.string as NSString

        view.textLabelView.selectionRange = text.range(of: "before")
        table.selectionGroup.selectAll()
        #expect(view.textLabelView.selectionRange == nil)

        view.textLabelView.selectAll()
        #expect(!table.selectionGroup.hasSelection)
    }

    @Test
    func `Streaming into one cell keeps a selection in the others and new rows join in order`() throws {
        let view = RenderProbe.view(Self.table)
        let table = try #require(view.firstTableView)
        let cells = table.cellViews
        select(in: table, from: (3, 0), to: (4, 2))
        #expect(table.selectionGroup.selectedPlainText() == "Alpha\tok")

        RenderProbe.show(Self.table.replacingOccurrences(of: "third", with: "third and more"), in: view)
        let sameCells = table.cellViews.elementsEqual(cells, by: ===)
        #expect(sameCells)
        #expect(table.selectionGroup.selectedPlainText() == "Alpha\tok")

        RenderProbe.show(Self.table.replacingOccurrences(of: "| Gamma | done | third |", with: "| Gamma | done | third |\n| Delta | new | fourth |"), in: view)
        #expect(table.cellViews.count == 15)
        let sameLabels = table.selectionGroup.labels.elementsEqual(table.cellViews, by: ===)
        #expect(sameLabels)
        table.selectionGroup.selectAll()
        #expect(table.selectionGroup.selectedPlainText()?.hasSuffix("third\nDelta\tnew\tfourth") == true)
    }

    @Test
    func `Copy as Markdown gives selected cells with header, links, and code`() throws {
        let table = try #require(RenderProbe.view(Self.table).firstTableView)
        select(in: table, from: (4, 0), to: (7, 3))
        #expect(table.selectedMarkdown() == "| Name | Status | Note |\n| :--- | :---: | ---: |\n|  | ok | first |\n| Beta | a\\|b |  |")

        select(in: table, from: (0, 0), to: (1, 6))
        #expect(table.selectedMarkdown() == "| Name | Status |\n| :--- | :---: |")

        let rich = try #require(RenderProbe.view("| A | B |\n| - | - |\n| [site](https://example.com) | `code` and more |").firstTableView)
        select(in: rich, from: (2, 0), to: (3, 3))
        #expect(rich.selectedMarkdown() == "| A | B |\n| --- | --- |\n| [site](https://example.com) | co |")
    }

    @Test
    func `A truncated table selects only the rows it draws`() throws {
        let table = try #require(RenderProbe.view(RenderProbe.tableMarkdown(rows: 120)).firstTableView)
        #expect(table.cellViews.count == 42)
        table.selectionGroup.selectAll()
        let copied = try #require(table.selectionGroup.selectedPlainText())
        #expect(copied.hasPrefix("H1\tH2\nr1c1\tr1c2") && copied.hasSuffix("r20c1\tr20c2"))
    }

    #if canImport(UIKit)
        @Test
        func `The UIKit edit menu adds Copy as Markdown after the system commands`() throws {
            guard #available(iOS 16.0, macCatalyst 16.0, *) else { return }
            let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 600))
            let controller = UIViewController()
            window.rootViewController = controller
            window.isHidden = false
            defer { window.isHidden = true }

            let view = MarkdownTextView()
            view.frame = CGRect(x: 16, y: 60, width: 358, height: 400)
            controller.view.addSubview(view)
            view.setMarkdown(Self.table)
            view.frame.size.height = view.boundingSize(for: 358).height
            view.layoutIfNeeded()

            let table = try #require(view.firstTableView)
            select(in: table, from: (4, 0), to: (7, 3))
            let copy = UIAction(title: "Copy") { _ in }
            let menu = try #require(table.textSelectionGroup(table.selectionGroup, editMenuForSuggestedActions: [copy]))
            #expect(menu.children.first === copy)
            let markdownAction = try #require(menu.children.last as? UIAction)
            #expect(markdownAction.image != nil)

            UIPasteboard.general.string = ""
            markdownAction.performWithSender(nil, target: nil)
            #expect(UIPasteboard.general.string == "| Name | Status | Note |\n| :--- | :---: | ---: |\n|  | ok | first |\n| Beta | a\\|b |  |")
        }
    #endif
}
