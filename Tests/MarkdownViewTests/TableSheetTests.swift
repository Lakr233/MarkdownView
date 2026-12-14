import Foundation
@testable import MarkdownView
import Testing

#if canImport(UIKit)
    import QuartzCore
    import UIKit
#endif

@MainActor
struct TableSheetTests {
    private static let table = """
    | Name | Count | Note |
    | :-- | --: | :-: |
    | beta | 10 | second |
    | alpha | 2 | first |
    | gamma | | none |
    | delta | 7 | a much longer note that wraps onto a second line in its column |
    """

    private func content(_ markdown: String = Self.table) throws -> TableSheetContent {
        TableSheetContent(try #require(RenderProbe.view(markdown, width: 480).firstTableView))
    }

    // MARK: - Geometry

    @Test
    func `Columns stretch to fill narrower viewports and keep widths when wider, margins included`() {
        let stretched = TableSheetGeometry.columnWidths(natural: [100, 60], viewportWidth: 400, edgeInset: 10)
        #expect(stretched.reduce(0, +) == 400 && stretched[0] - 10 == stretched[1] - 10 + 40)
        #expect(TableSheetGeometry.columnWidths(natural: [300, 300], viewportWidth: 400, edgeInset: 6) == [306, 306])
        #expect(TableSheetGeometry.columnWidths(natural: [80], viewportWidth: 50, edgeInset: 6) == [92])
    }

    @Test
    func `Cells sit edge to edge, headers pin to viewport top, and rect queries exclude header`() {
        let small = TableSheetGeometry(columnWidths: [100, 50], rowHeights: [40, 30, 20])
        #expect(small.contentSize == CGSize(width: 150, height: 90))
        #expect(small.frame(row: 2, column: 1) == CGRect(x: 100, y: 70, width: 50, height: 20))
        #expect(small.rowFrame(1) == CGRect(x: 0, y: 40, width: 150, height: 30))
        #expect(small.headerFrame(column: 0, viewportTop: 55).minY == 55)
        #expect(small.headerFrame(column: 0, viewportTop: -20).minY == 0)

        let grid = TableSheetGeometry(columnWidths: [100, 100, 100], rowHeights: [40, 30, 30, 30, 30])
        #expect(grid.bodyRows(in: CGRect(x: 0, y: 0, width: 10, height: 10)).isEmpty)
        #expect(grid.bodyRows(in: CGRect(x: 0, y: 0, width: 10, height: 45)) == 1 ..< 2)
        #expect(grid.bodyRows(in: CGRect(x: 0, y: 75, width: 10, height: 30)) == 2 ..< 4)
        #expect(grid.bodyRows(in: CGRect(x: 0, y: 500, width: 10, height: 30)) == 4 ..< 5)
        #expect(grid.columns(in: CGRect(x: 150, y: 0, width: 60, height: 10)) == 1 ..< 3)
        #expect(grid.columns(in: CGRect(x: -50, y: 0, width: 20, height: 10)) == 0 ..< 1)
        #expect(TableSheetGeometry.empty.bodyRows(in: CGRect(x: 0, y: 0, width: 10, height: 10)).isEmpty)
    }

    // MARK: - Model

    @Test
    func `Model measures cells once and sorts rows with empty cells last`() throws {
        let model = try TableSheetModel(content: content("| Name | Count |\n| :-- | --: |\n| beta | 10 |\n| alpha | 2 |\n| gamma | |"), metrics: .compact)
        #expect(model.columnCount == 2 && model.header.map(\.text.string) == ["Name", "Count"])
        #expect(model.body.count == 3 && model.bodyHeights.count == 3)
        #expect(model.naturalWidths.allSatisfy { (TableLayoutMetrics.compact.minimumColumnWidth ... TableLayoutMetrics.compact.maximumColumnWidth).contains($0) })
        #expect(model.headerHeight >= TableLayoutMetrics.compact.minimumRowHeight)
        #expect(model.body.joined().allSatisfy { $0.textHeight > 0 || $0.text.length == 0 })

        #expect(model.order(for: TableSort(column: 1, direction: .ascending)) == [1, 0, 2])
        #expect(model.order(for: TableSort(column: 1, direction: .descending)) == [0, 1, 2])
        #expect(model.order(for: TableSort(column: 0, direction: .ascending)) == [1, 0, 2])
        #expect(model.order(for: nil) == [0, 1, 2])
        #expect(model.rowHeights(in: [2, 0, 1]) == [model.headerHeight, model.bodyHeights[2], model.bodyHeights[0], model.bodyHeights[1]])
    }

    // MARK: - UIKit TableSheetViewController

    #if canImport(UIKit)
        private func makeSheet(size: CGSize = CGSize(width: 600, height: 500)) throws -> (UIWindow, TableSheetViewController) {
            let sheet = TableSheetViewController(content: try content())
            let window = UIWindow(frame: CGRect(origin: .zero, size: size))
            window.rootViewController = UINavigationController(rootViewController: sheet)
            window.isHidden = false
            window.layoutIfNeeded()
            sheet.collectionView.layoutIfNeeded()
            return (window, sheet)
        }

        private func cell(_ sheet: TableSheetViewController, row: Int, column: Int) -> TableSheetCell? {
            sheet.collectionView.cellForItem(at: IndexPath(item: column, section: row)) as? TableSheetCell
        }

        @Test
        func `UIKit sheet lays out every row on margins, pins header on scroll, and sorts on tap`() throws {
            let (window, sheet) = try makeSheet()
            defer { window.isHidden = true }
            let collection = sheet.collectionView
            #expect(collection.numberOfSections == 5 && collection.numberOfItems(inSection: 0) == 3)
            let width = collection.bounds.width - collection.adjustedContentInset.left - collection.adjustedContentInset.right
            #expect(abs(collection.collectionViewLayout.collectionViewContentSize.width - width) < 0.5)
            let first = try #require(cell(sheet, row: 1, column: 0))
            #expect(first.label.frame.minX >= sheet.systemMinimumLayoutMargins.leading - 0.5 && first.frame.minX == 0)

            let headerPath = IndexPath(item: 1, section: 0)
            sheet.collectionView(collection, didSelectItemAt: headerPath)
            #expect(sheet.sort == TableSort(column: 1, direction: .ascending) && sheet.order == [1, 3, 0, 2])
            sheet.collectionView(collection, didSelectItemAt: headerPath)
            #expect(sheet.order == [0, 3, 1, 2])
            sheet.collectionView(collection, didSelectItemAt: headerPath)
            #expect(sheet.sort == nil && sheet.order == [0, 1, 2, 3])
            #expect(!sheet.collectionView(collection, shouldSelectItemAt: IndexPath(item: 0, section: 1)))

            let (shortWin, shortSheet) = try makeSheet(size: CGSize(width: 600, height: 220))
            defer { shortWin.isHidden = true }
            let shortCol = shortSheet.collectionView
            shortCol.contentOffset.y = 60 - shortCol.adjustedContentInset.top
            shortCol.layoutIfNeeded()
            let header = try #require(cell(shortSheet, row: 0, column: 0))
            #expect(abs(header.frame.minY - 60) < 0.5 && header.layer.zPosition >= 0)
        }

        @Test
        func `UIKit sheet renders in light and dark appearance`() throws {
            for style in [UIUserInterfaceStyle.light, .dark] {
                let (window, sheet) = try makeSheet()
                defer { window.isHidden = true }
                window.overrideUserInterfaceStyle = style
                sheet.collectionView(sheet.collectionView, didSelectItemAt: IndexPath(item: 1, section: 0))
                window.layoutIfNeeded()
                sheet.collectionView.layoutIfNeeded()
                let image = UIGraphicsImageRenderer(bounds: window.bounds).image { window.layer.render(in: $0.cgContext) }
                #expect(image.size == window.bounds.size)
            }
        }
    #endif
}
