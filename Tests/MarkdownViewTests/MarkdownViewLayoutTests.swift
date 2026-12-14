import MarkdownParser
@testable import MarkdownView
import QuartzCore
import SwiftUI
import Testing

#if canImport(UIKit)
    import UIKit
#elseif canImport(AppKit)
    import AppKit
#endif

@MainActor
struct MarkdownViewLayoutTests {
    private func makeText(_ string: String) -> NSAttributedString { NSAttributedString(string: string, attributes: [.font: MarkdownTheme.default.fonts.body]) }

    private func configureManager(_ rows: [[String]], manager: TableViewCellManager = TableViewCellManager(), container: PlatformView? = nil, metrics: TableLayoutMetrics? = nil, maxWidth: CGFloat = 180) -> (TableViewCellManager, PlatformView) {
        let host = container ?? PlatformView(frame: CGRect(x: 0, y: 0, width: 400, height: 400))
        let resolved = metrics ?? TableLayoutMetrics(minimumColumnWidth: 20, maximumColumnWidth: maxWidth + 20, horizontalCellPadding: 10, verticalCellPadding: 10, minimumRowHeight: 0)
        manager.configureCells(for: rows.map { $0.map(makeText) }, in: Array(repeating: host, count: max(1, rows.first?.count ?? 1)), metrics: resolved)
        return (manager, host)
    }

    private func columnsSize(of scrollView: HorizontalScrollView) -> CGSize {
        #if canImport(UIKit)
            scrollView.contentSize
        #elseif canImport(AppKit)
            scrollView.documentView?.frame.size ?? .zero
        #endif
    }

    private func paragraphAlignment(in cell: TextLabelView) -> NSTextAlignment? {
        cell.attributedText.length > 0 ? (cell.attributedText.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle)?.alignment : nil
    }

    private func firstCellCenter(in tableView: TableView) throws -> CGPoint {
        let cell = try #require(tableView.cellViews.first)
        return cell.convert(CGPoint(x: cell.bounds.midX, y: cell.bounds.midY), to: tableView)
    }

    private func makeCodeView() -> CodeView {
        let view = CodeView(frame: CGRect(x: 0, y: 0, width: 260, height: 160))
        view.theme = .default; view.content = "let value = 1"; view.flushLayout()
        return view
    }

    // MARK: - TableViewCellManager & Table layout

    @Test
    func `Table cells are reused, trimmed on shrink, refresh width constraints, and follow native point bounds`() throws {
        let (manager, container) = configureManager([["A", "B"], ["C", "D"]])
        let original = manager.cells.map(ObjectIdentifier.init)
        _ = configureManager([["AA", "BB"], ["CC", "DD"]], manager: manager, container: container)
        #expect(manager.cells.count == 4 && manager.cells.map(ObjectIdentifier.init) == original)
        _ = configureManager([["Only one"]], manager: manager, container: container)
        #expect(manager.cells.count == 1 && container.subviews.count == 1)

        _ = configureManager([["Wrapped content that needs width"]], manager: manager, container: container, maxWidth: 220)
        let cell = try #require(manager.cells.first)
        #expect(cell.preferredMaxLayoutWidth == 220)
        _ = configureManager([["Wrapped content that needs width"]], manager: manager, container: container, maxWidth: 120)
        #expect(manager.cells.first === cell && cell.preferredMaxLayoutWidth == 120)

        let (sized, _) = configureManager([["Short", "A much longer value"], ["This cell is tallest\nbecause it wraps", "Mid"]], maxWidth: 140)
        let s = sized.cellSizes
        #expect(sized.widths == [max(s[0].width, s[2].width), max(s[1].width, s[3].width)])
        #expect(sized.heights == [max(s[0].height, s[1].height), max(s[2].height, s[3].height)])

        let (bounded, _) = configureManager([["A", String(repeating: "unbroken", count: 80)], ["", "Value"]], metrics: .compact)
        #expect(bounded.widths.allSatisfy { (88 ... 280).contains($0) } && bounded.heights.allSatisfy { $0 >= 38 })
        #expect(bounded.cells[1].preferredMaxLayoutWidth == 262 && bounded.cells[1].intrinsicContentSize.width <= 262)
        let style = try #require(bounded.cells[1].attributedText.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle)
        #expect(style.lineBreakMode == .byWordWrapping)
    }

    @Test(arguments: [1, 2, 3, 5])
    func `Short tables fill viewport while wide tables scroll and allow shrinking`(columnCount: Int) {
        let tableView = TableView(frame: CGRect(x: 0, y: 0, width: 320, height: 120))
        let row = (0 ..< columnCount).map { makeText("C\($0)") }
        tableView.setContents([row, row]); tableView.flushLayout()

        let scroll = tableView.scrollView
        #expect(tableView.intrinsicContentSize.width == PlatformView.noIntrinsicMetric)
        #if canImport(UIKit)
            #expect(!scroll.showsHorizontalScrollIndicator)
        #endif
        if columnCount <= 3 {
            #expect(abs(columnsSize(of: scroll).width - scroll.frame.width) <= 0.5)
        } else {
            #expect(columnsSize(of: scroll).width > scroll.frame.width)
            tableView.frame.size.width = 160; tableView.flushLayout()
            #expect(tableView.bounds.width == 160 && columnsSize(of: scroll).width > scroll.frame.width)
        }
    }

    @Test
    func `Table cells are vertically centered, viewport shrinks cleanly, and alignment/literal text survive`() throws {
        let centered = TableView(frame: CGRect(x: 0, y: 0, width: 320, height: 160))
        centered.setContents([[makeText("Short"), makeText("First line\nSecond line")]]); centered.flushLayout()
        let cells = centered.cellViews
        #expect(cells.count == 2 && cells.allSatisfy { $0.isDescendant(of: centered.scrollView) })
        #expect(abs(cells[0].frame.midY - cells[1].frame.midY) <= 0.5 && cells[0].frame.minY > cells[1].frame.minY)

        let alignedView = RenderProbe.view("| Left | Center | Right |\n| :--- | :---: | ---: |\n| A | B | C |", width: 390)
        let aligned = try #require(alignedView.firstTableView)
        #expect(aligned.columnAlignments == [.left, .center, .right])
        #expect(aligned.cellViews.allSatisfy { $0.isDescendant(of: aligned.scrollView) })
        #expect(aligned.cellViews.map(paragraphAlignment) == [.left, .center, .right, .left, .center, .right])

        let literal = TableView(frame: CGRect(x: 0, y: 0, width: 240, height: 120))
        literal.setContents([[makeText("Line 1<br>Line 2"), makeText("Line 1\nLine 2")]])
        #expect(literal.contents[0][0].string == "Line 1<br>Line 2" && literal.contents[0][1].string == "Line 1\nLine 2")

        let shrinkable = TableView(frame: CGRect(x: 0, y: 0, width: 140, height: 90))
        shrinkable.setTheme(.default)
        shrinkable.setContents([[makeText("Very long header"), makeText("Another very long header")], [makeText("Large content cell that should exceed the visible width"), makeText("Second column")]])
        shrinkable.flushLayout()
        let scroll = shrinkable.scrollView
        #expect(shrinkable.intrinsicContentSize.width == PlatformView.noIntrinsicMetric)
        #expect(columnsSize(of: scroll).width > scroll.frame.width && columnsSize(of: scroll).height == scroll.frame.height)
        #expect(scroll.frame.maxY <= shrinkable.intrinsicContentHeight)
        shrinkable.frame.size.width = 96; shrinkable.flushLayout()
        #expect(shrinkable.bounds.width == 96 && columnsSize(of: scroll).width > scroll.frame.width && shrinkable.intrinsicContentSize.width == PlatformView.noIntrinsicMetric)
    }

    @Test
    func `Default table appearance reaches rendered GridView CAShapeLayers`() throws {
        let tableView = TableView(frame: CGRect(x: 0, y: 0, width: 320, height: 180))
        tableView.setTheme(.default)
        tableView.setContents([[makeText("Feature"), makeText("Status")], [makeText("Bold"), makeText("Done")], [makeText("Italic"), makeText("Done")]])
        tableView.flushLayout()

        let gridView = try #require(tableView.firstDescendant(of: GridView.self))
        gridView.flushLayout()
        let hostLayer: CALayer? = gridView.layer
        let shapes = try #require(hostLayer?.sublayers).compactMap { $0 as? CAShapeLayer }
        #expect(shapes.count == 5)
        let (bgLayer, stripeLayer, headerLayer, borderLayer, columnLayer) = (shapes[0], shapes[1], shapes[2], shapes[3], shapes[4])

        #expect(stripeLayer.mask is CAShapeLayer && headerLayer.mask is CAShapeLayer && columnLayer.mask is CAShapeLayer)
        #expect(colorsMatch(rendered: try #require(bgLayer.fillColor), expected: .clear, in: gridView))
        #expect(colorsMatch(rendered: try #require(stripeLayer.fillColor), expected: MarkdownTheme.default.table.stripeCellBackgroundColor, in: gridView))
        #expect(colorsMatch(rendered: try #require(headerLayer.fillColor), expected: MarkdownTheme.default.table.headerBackgroundColor, in: gridView))
        #expect(colorsMatch(rendered: try #require(borderLayer.strokeColor), expected: MarkdownTheme.default.table.borderColor, in: gridView))
        let stripePath = try #require(stripeLayer.path)
        #expect(!stripePath.isEmpty)
        let borderPath = try #require(borderLayer.path)
        #expect(borderPath.boundingBox.width > 0 && pathContainsCurve(borderPath) && MarkdownTheme.default.table.cornerRadius == 8)
        #expect(MarkdownTheme.default.table.cellBackgroundColor.isEqual(PlatformColor.clear) && !MarkdownTheme.default.table.stripeCellBackgroundColor.isEqual(PlatformColor.clear))

        #if canImport(AppKit) && !canImport(UIKit)
            var dynamicTheme = MarkdownTheme.default
            dynamicTheme.table.headerBackgroundColor = NSColor(name: nil) { appearance in
                appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                    ? NSColor(srgbRed: 0.2, green: 0.3, blue: 0.4, alpha: 1)
                    : NSColor(srgbRed: 0.9, green: 0.8, blue: 0.7, alpha: 1)
            }
            tableView.setTheme(dynamicTheme)
            gridView.appearance = NSAppearance(named: .aqua); gridView.viewDidChangeEffectiveAppearance()
            let aquaHeader = try #require(headerLayer.fillColor)
            #expect(colorsMatch(rendered: aquaHeader, expected: NSColor(srgbRed: 0.9, green: 0.8, blue: 0.7, alpha: 1), in: gridView))
            gridView.appearance = NSAppearance(named: .darkAqua); gridView.viewDidChangeEffectiveAppearance()
            let darkHeader = try #require(headerLayer.fillColor)
            #expect(colorsMatch(rendered: darkHeader, expected: NSColor(srgbRed: 0.2, green: 0.3, blue: 0.4, alpha: 1), in: gridView))
            #expect(!colorsMatch(rendered: aquaHeader, expected: NSColor(cgColor: darkHeader) ?? .clear, in: gridView))
        #endif
    }

    // MARK: - Sizing, Context Views, Multilingual & Hit Testing

    @Test
    func `MarkdownTextView height grows as width shrinks, coordinator fits tall documents, and context views reuse cleanly`() throws {
        let view = MarkdownTextView(); view.frame = CGRect(x: 0, y: 0, width: 320, height: 1)
        view.setContentImmediately(RenderProbe.content("This is a long paragraph with enough words to wrap several times when the width becomes narrow."))
        let wide = view.boundingSize(for: 320), medium = view.boundingSize(for: 180), narrow = view.boundingSize(for: 100)
        #expect(wide.height > 0 && wide.height <= medium.height && medium.height <= narrow.height)

        let tall = MarkdownTextView(); tall.frame = CGRect(x: 0, y: 0, width: 388, height: 925)
        let filler = Array(repeating: "This paragraph keeps the table below the first viewport so sizing must grow beyond the initial view height.", count: 18).joined(separator: "\n\n")
        tall.setContentImmediately(RenderProbe.content("\(filler)\n\n```swift\nlet value = 1\n```\n\n| Feature | Status |\n| --- | --- |\n| Table | Visible |"))
        let tableView = try #require(tall.firstTableView)
        let size = try #require(MarkdownViewCoordinator().sizeThatFits(ProposedViewSize(width: 388, height: nil), for: tall))
        #expect(size.width == 388 && size.height > tall.bounds.height)
        tall.frame = CGRect(origin: .zero, size: size); RenderProbe.layout(tall)
        #expect(tableView.superview === tall && tableView.frame.maxY <= tall.bounds.maxY)

        let reuse = MarkdownTextView(); reuse.frame = CGRect(x: 0, y: 0, width: 320, height: 400)
        reuse.setContentImmediately(RenderProbe.content("| Name | Value |\n| --- | --- |\n| Alpha | One |\n\n```swift\nlet value = 1\n```"))
        let origTable = try #require(reuse.firstTableView), origCode = try #require(reuse.firstCodeView)
        RenderProbe.layout(reuse)
        for ctx in [origTable as PlatformView, origCode as PlatformView] {
            #expect(ctx.superview === reuse && ctx.frame.width == reuse.bounds.width && ctx.frame.height > 0)
        }
        reuse.setContentImmediately(RenderProbe.content("| Name | Value |\n| --- | --- |\n| Beta | Two |\n\n```swift\nlet value = 2\n```"))
        #expect(reuse.firstTableView === origTable && reuse.firstCodeView === origCode)
    }

    @Test
    func `Mixed CJK and RTL text, explicit locale, and MultilingualStress fixture render cleanly`() throws {
        let context = MarkdownContent(blocks: [], rendered: [:], highlightMaps: [:], locale: Locale(identifier: "zh-Hans"))
        let rendered = MarkdownInlineNode.text("中文段落 日本語かな العربية").render(theme: .default, context: context)
        #expect(RenderProbe.font(at: "中", in: rendered) != RenderProbe.font(at: "日", in: rendered))
        #expect(RenderProbe.font(at: "日", in: rendered) == RenderProbe.font(at: "か", in: rendered))
        #expect(RenderProbe.language(at: "ع", in: rendered) == "ar")
        #expect(RenderProbe.content("中文と日本語かな", locale: Locale(identifier: "ja")).locale.identifier == "ja")

        let content = RenderProbe.content(try RenderProbe.fixture("MultilingualStress"), locale: Locale(identifier: "zh-Hans"))
        let view = MarkdownTextView(); view.setContentImmediately(content)
        let size = view.boundingSize(for: 320)
        #expect(content.blocks.count >= 5 && content.blocks.contains { if case .table = $0 { true } else { false } } && content.blocks.contains { if case .codeBlock = $0 { true } else { false } })
        #expect(view.firstTableView != nil && view.firstCodeView != nil && size.width > 0 && size.height > 0)
    }

    @Test
    func `Code toolbar remains interactive`() {
        #expect(makeCodeView().interactionTarget(at: CGPoint(x: 240, y: 20)) != nil)
    }

    #if canImport(UIKit)
        @Test
        func `MarkdownTextView keeps root text hittable through plain table and code`() throws {
            let view = MarkdownTextView(); view.frame = CGRect(x: 0, y: 0, width: 320, height: 480)
            view.setContentImmediately(RenderProbe.content("Before\n\n| Name | Value |\n| --- | --- |\n| Alpha | Beta |\n\n```swift\nlet value = 1\n```\n\nAfter"))
            let tableView = try #require(view.firstTableView), codeView = try #require(view.firstCodeView)
            let tableProbe = CGPoint(x: tableView.frame.midX, y: tableView.frame.midY), codeProbe = CGPoint(x: codeView.frame.midX, y: codeView.frame.midY)
            #expect(tableView.interactionTarget(at: tableView.convert(tableProbe, from: view)) == nil && codeView.interactionTarget(at: codeView.convert(codeProbe, from: view)) == nil)
            #expect(view.textLabelView.hitTest(view.textLabelView.convert(tableProbe, from: view), with: nil) != nil)
            #expect(view.textLabelView.hitTest(view.textLabelView.convert(codeProbe, from: view), with: nil) != nil)
        }
    #endif

    #if canImport(AppKit) && !canImport(UIKit)
        @Test
        func `AppKit table and code surfaces route hits and forward cell selection and vertical scroll`() throws {
            let tableView = TableView(frame: CGRect(x: 0, y: 0, width: 260, height: 120))
            let probe = TextSelectionProbe(); tableView.textSelectionDelegate = probe
            tableView.setContents([[makeText("Plain header"), makeText("Value")], [makeText("Plain cell"), makeText("Another cell")]]); tableView.flushLayout()
            let target = try #require(tableView.interactionTarget(at: try firstCellCenter(in: tableView)) as? TextLabelView)
            #expect(target.isDescendant(of: tableView))

            let selection = NSRange(location: 0, length: 4), dragLocation = CGPoint(x: 6, y: 8)
            tableView.textLabelView(target, didChangeSelection: selection)
            tableView.textLabelView(target, didDragSelectionAt: dragLocation)
            #expect(probe.changedLabel === target && probe.changedSelection == selection && probe.draggedLabel === target && probe.dragLocation == dragLocation)

            let narrow = TableView(frame: CGRect(x: 0, y: 0, width: 80, height: 120))
            narrow.setContents([[makeText("A very long header"), makeText("Another very long header")], [makeText("A very long value"), makeText("Another very long value")]]); narrow.flushLayout()
            #expect(narrow.interactionTarget(at: try firstCellCenter(in: narrow)) != nil)

            let codeView = makeCodeView()
            let codeTarget = try #require(codeView.interactionTarget(at: codeView.convert(CGPoint(x: codeView.textView.bounds.midX, y: codeView.textView.bounds.midY), from: codeView.textView)))
            #expect(codeTarget === codeView.textView || codeTarget.isDescendant(of: codeView.textView))

            let docView = MarkdownTextView(); docView.frame = CGRect(x: 0, y: 0, width: 320, height: 400)
            docView.setContentImmediately(RenderProbe.content("Before\n\n| Name | Value |\n| --- | --- |\n| Alpha | Beta |\n\n```swift\nlet value = 1\n```\n\nAfter"))
            let docTable = try #require(docView.firstTableView), docCode = try #require(docView.firstCodeView)
            docTable.flushLayout(); docCode.flushLayout()
            #expect(try #require(docTable.interactionTarget(at: try firstCellCenter(in: docTable))).isDescendant(of: docTable))
            let docCodeTarget = try #require(docCode.interactionTarget(at: docCode.convert(CGPoint(x: docCode.textView.bounds.midX, y: docCode.textView.bounds.midY), from: docCode.textView)))
            #expect(docCodeTarget === docCode.textView || docCodeTarget.isDescendant(of: docCode.textView))

            let container = ScrollWheelProbe(frame: CGRect(x: 0, y: 0, width: 260, height: 160))
            let scrollCode = makeCodeView(); container.addSubview(scrollCode); scrollCode.flushLayout()
            let cgEvent = try #require(CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: 1, wheel2: 0, wheel3: 0))
            scrollCode.scrollView.scrollWheel(with: try #require(NSEvent(cgEvent: cgEvent)))
            #expect(container.eventCount == 1)
        }
    #endif

    // MARK: - Layer helpers

    private func pathContainsCurve(_ path: CGPath) -> Bool {
        var found = false
        path.applyWithBlock { if $0.pointee.type == .addCurveToPoint || $0.pointee.type == .addQuadCurveToPoint { found = true } }
        return found
    }

    private func colorsMatch(rendered: CGColor, expected: PlatformColor, in view: GridView) -> Bool {
        var r1: CGFloat = 0, g1: CGFloat = 0, b1: CGFloat = 0, a1: CGFloat = 0, r2: CGFloat = 0, g2: CGFloat = 0, b2: CGFloat = 0, a2: CGFloat = 0
        #if canImport(UIKit)
            let c1 = UIColor(cgColor: rendered), c2 = expected.resolvedColor(with: view.traitCollection)
            guard c1.getRed(&r1, green: &g1, blue: &b1, alpha: &a1), c2.getRed(&r2, green: &g2, blue: &b2, alpha: &a2) else { return false }
        #elseif canImport(AppKit)
            guard let c1 = NSColor(cgColor: rendered)?.usingColorSpace(.sRGB) else { return false }
            var c2 = expected
            view.effectiveAppearance.performAsCurrentDrawingAppearance { c2 = expected.usingColorSpace(.sRGB) ?? expected }
            c1.getRed(&r1, green: &g1, blue: &b1, alpha: &a1); c2.getRed(&r2, green: &g2, blue: &b2, alpha: &a2)
        #endif
        return abs(r1 - r2) <= 0.001 && abs(g1 - g2) <= 0.001 && abs(b1 - b2) <= 0.001 && abs(a1 - a2) <= 0.001
    }
}

#if canImport(AppKit) && !canImport(UIKit)
    @MainActor
    private final class TextSelectionProbe: TextLabelViewDelegate {
        weak var changedLabel: TextLabelView?, draggedLabel: TextLabelView?
        var changedSelection: NSRange?, dragLocation: CGPoint?
        func textLabelView(_ label: TextLabelView, didChangeSelection selection: NSRange?) { changedLabel = label; changedSelection = selection }
        func textLabelView(_ label: TextLabelView, didDragSelectionAt location: CGPoint) { draggedLabel = label; dragLocation = location }
    }

    @MainActor
    private final class ScrollWheelProbe: NSView {
        private(set) var eventCount = 0
        override func scrollWheel(with _: NSEvent) { eventCount += 1 }
    }
#endif
