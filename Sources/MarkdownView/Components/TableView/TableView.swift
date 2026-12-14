import LitextAnimation
import MarkdownParser

func fittedTableColumnWidths(_ naturalWidths: [CGFloat], to availableWidth: CGFloat, outerPadding: CGFloat) -> [CGFloat] {
    guard !naturalWidths.isEmpty, availableWidth.isFinite, availableWidth > 0 else { return naturalWidths }
    let minimum = max(0, availableWidth - outerPadding * 2)
    let extra = minimum - naturalWidths.reduce(0, +)
    guard extra > 0 else { return naturalWidths }
    let perColumn = extra / CGFloat(naturalWidths.count)
    var fitted = naturalWidths.map { $0 + perColumn }
    if let last = fitted.indices.last { fitted[last] += minimum - fitted.reduce(0, +) }
    return fitted
}

extension TextLabel.HighlightRegion {
    @MainActor
    func dispatchLink(to handler: ((LinkPayload, NSRange, CGPoint) -> Void)?, from label: TextLabelView, in targetView: PlatformView?, at location: CGPoint) {
        let point = targetView.map { label.convert(location, to: $0) } ?? location
        if let url = attributes[.link] as? URL { handler?(.url(url), stringRange, point) }
        else if let string = attributes[.link] as? String { handler?(.string(string), stringRange, point) }
    }
}

final class TableView: FlippedView {
    typealias Rows = [NSAttributedString]

    let tableViewPadding: CGFloat = 2
    #if canImport(UIKit)
        let layoutMetrics = TableLayoutMetrics.compact
    #elseif canImport(AppKit)
        let layoutMetrics = TableLayoutMetrics.regular
        private lazy var columnsView = FlippedView()
    #endif

    lazy var scrollView = HorizontalScrollView()
    private lazy var gridView = GridView()
    lazy var titleLabel = TableTitleLabel()
    lazy var copyControl: TableTapControl = makeTitleControl(symbol: TableSymbol.copy, title: TableTitleText.copy) { [weak self] in self?.copyTable() }
    lazy var expandControl: TableTapControl = makeTitleControl(symbol: TableSymbol.expand, title: TableTitleText.expand) { [weak self] in self?.openFullTable() }

    private(set) var contents: [Rows] = []
    private(set) var columnAlignments: [RawTableColumnAlignment] = []
    let mode: TableViewMode
    private(set) var display = TableDisplay(contents: [], mode: .inline, sort: nil)
    private(set) var sort: TableSort?
    private(set) var theme: MarkdownTheme = .default
    private(set) var sortControls: [TableTapControl] = []
    private(set) var sourceRows: [RawTableRow]?

    private var cellManager = TableViewCellManager()
    private var columnViews: [PlatformView] = [], widths: [CGFloat] = [], heights: [CGFloat] = []
    private var renderedSource: RenderedSource?

    weak var textSelectionDelegate: TextLabelViewDelegate?
    var linkHandler: ((LinkPayload, NSRange, CGPoint) -> Void)?
    var expandHandler: ((TableView) -> Void)?
    var sortHandler: ((TableView) -> Void)?

    let selectionGroup = TextSelectionGroup()
    var cellPositions: [ObjectIdentifier: TableCellPosition] = [:]

    var lastRestyledCellCount: Int { cellManager.lastRestyledCellCount }
    var cellViews: [TextLabelView] { cellManager.cells }
    var prepareCell: ((LTXAnimatableLabel) -> Void)? {
        get { cellManager.prepareCell }
        set { cellManager.prepareCell = newValue }
    }

    private var numberOfRows: Int { display.rows.count }
    private var numberOfColumns: Int { contents.first?.count ?? 0 }
    private var columnsInset: CGFloat { tableViewPadding + theme.table.borderWidth }
    private var rowsHeight: CGFloat { heights.reduce(0, +) }
    var titleHeight: CGFloat { mode == .inline ? titleLabel.barHeight : 0 }
    var intrinsicContentHeight: CGFloat { ceil(titleHeight + rowsHeight) + tableViewPadding * 2 }
    var naturalContentWidth: CGFloat { widths.reduce(0, +) + columnsInset * 2 }
    override var intrinsicContentSize: CGSize { CGSize(width: Self.noIntrinsicMetric, height: intrinsicContentHeight) }

    init(frame: CGRect, mode: TableViewMode) {
        self.mode = mode
        super.init(frame: frame)
        configureSelectionGroup()
        addSubview(gridView); addSubview(scrollView)
        #if canImport(UIKit)
            scrollView.delegate = self
        #elseif canImport(AppKit)
            scrollView.documentView = columnsView
            scrollView.contentView.postsBoundsChangedNotifications = true
            NotificationCenter.default.addObserver(self, selector: #selector(clipViewBoundsDidChange(_:)), name: NSView.boundsDidChangeNotification, object: scrollView.contentView)
        #endif
        if mode == .inline { ([titleLabel, copyControl, expandControl] as [PlatformView]).forEach { addSubview($0) } }
    }

    override convenience init(frame: CGRect) { self.init(frame: frame, mode: .inline) }
    convenience init(mode: TableViewMode) { self.init(frame: .zero, mode: mode) }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private var cellContainer: PlatformView {
        #if canImport(UIKit)
            scrollView
        #elseif canImport(AppKit)
            columnsView
        #endif
    }

    func setContents(_ contents: [Rows], columnAlignments: [RawTableColumnAlignment] = []) {
        guard !contentsEqual(self.contents, contents) || self.columnAlignments != columnAlignments else { return }
        self.contents = contents; self.columnAlignments = columnAlignments
        configureCells(); markNeedsLayout()
    }

    func setTheme(_ theme: MarkdownTheme) {
        guard self.theme != theme else { return }
        self.theme = theme
        gridView.setTheme(theme); cellManager.setTheme(theme); titleLabel.setTheme(theme)
        guard !contents.isEmpty else { return }
        configureCells(); markNeedsLayout()
    }

    func applySort(_ sort: TableSort?) {
        guard mode == .sheet, self.sort != sort else { return }
        self.sort = sort
        guard !contents.isEmpty else { return }
        configureCells(); markNeedsLayout(); sortHandler?(self)
    }

    func openFullTable() { if let expandHandler { expandHandler(self) } else { TableSheetPresenter.present(self) } }

    #if canImport(UIKit)
        override func layoutSubviews() { super.layoutSubviews(); layoutContent() }
        override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
            isUserInteractionEnabled && !isHidden && alpha > 0.01 && bounds.contains(point) ? interactionTarget(at: point, event: event) : nil
        }
    #elseif canImport(AppKit)
        override func layout() { super.layout(); layoutContent() }
        override func hitTest(_ point: NSPoint) -> NSView? {
            let local = superview.map { convert(point, from: $0) } ?? point
            return !isHidden && bounds.contains(local) ? interactionTarget(at: local) : nil
        }
    #endif

    func interactionTarget(at point: CGPoint, event: PlatformEvent? = nil) -> PlatformView? {
        if let control = control(at: point) { return control }
        #if canImport(UIKit)
            let fallback = false
        #elseif canImport(AppKit)
            let fallback = true
        #endif
        for cell in cellManager.cells.reversed() where !fallback || cell.isSelectable {
            if let target = cell.hitTestChild(at: point, in: self, event: event, fallbackToSelf: fallback) { return target }
        }
        let scrollPoint = scrollView.convert(point, from: self)
        return scrollView.bounds.contains(scrollPoint) && scrollView.canScrollHorizontally ? scrollView : nil
    }

    private func control(at point: CGPoint) -> TableTapControl? {
        let candidates = (mode == .inline ? [copyControl, expandControl] : []) + sortControls
        return candidates.first { !$0.isHidden && $0.superview != nil && $0.bounds.contains($0.convert(point, from: self)) }
    }

    private func layoutContent() {
        let inset = columnsInset
        scrollView.frame = CGRect(x: inset, y: tableViewPadding + titleHeight, width: max(0, bounds.width - inset * 2), height: rowsHeight)
        let layoutWidths = fittedTableColumnWidths(widths, to: scrollView.frame.width, outerPadding: 0)
        scrollView.setHorizontalContentSize(CGSize(width: layoutWidths.reduce(0, +), height: rowsHeight))

        gridView.frame = bounds; gridView.padding = tableViewPadding; gridView.titleHeight = titleHeight; gridView.columnsOrigin = inset
        gridView.update(widths: layoutWidths, heights: heights); gridView.setScrollOffset(scrollView.horizontalScrollOffset)

        layoutCells(using: layoutWidths); layoutControls(using: layoutWidths); layoutTitleBar()
    }

    private func configureColumnViews(count: Int) {
        while columnViews.count < count {
            let view = FlippedView()
            if let control = sortControls.first { cellContainer.insertPlatformSubview(view, below: control) } else { cellContainer.addSubview(view) }
            columnViews.append(view)
        }
        while columnViews.count > count { columnViews.removeLast().removeFromSuperview() }
    }

    private func layoutCells(using layoutWidths: [CGFloat]) {
        guard !cellManager.cellSizes.isEmpty, !cellManager.cells.isEmpty else { return }
        guard layoutWidths.count == numberOfColumns, columnViews.count == numberOfColumns else {
            assertionFailure("Table layout width count must match its column count."); return
        }
        var y: CGFloat = 0
        let rowOffsets = heights.map { h -> CGFloat in defer { y += h }; return y }
        var x: CGFloat = 0
        for col in 0 ..< numberOfColumns {
            let colW = layoutWidths[col], align = columnAlignments[safe: col] ?? .none
            let textW = max(0, colW - layoutMetrics.horizontalCellPadding * 2)
            let placements = (0 ..< numberOfRows).map { row -> (cell: TextLabelView, size: CGSize, acc: CGFloat) in
                let cell = cellManager.cells[row * numberOfColumns + col]
                let acc = row == 0 ? (display.headerAccessoryWidths[safe: col] ?? 0) : 0
                let size = cell.intrinsicContentSize
                return (cell, CGSize(width: min(ceil(size.width), max(0, textW - acc)), height: ceil(size.height)), acc)
            }
            let contentW = placements.map { $0.size.width + $0.acc }.max() ?? 0
            columnViews[col].applyFrame(CGRect(x: x + layoutMetrics.horizontalCellPadding + Self.offset(of: align, in: textW - contentW), y: 0, width: contentW, height: y))
            for (row, p) in placements.enumerated() {
                p.cell.applyFrame(CGRect(x: Self.offset(of: align, in: contentW - p.acc - p.size.width), y: rowOffsets[row] + max(0, (heights[row] - p.size.height) / 2), width: p.size.width, height: p.size.height))
            }
            x += colW
        }
    }

    private static func offset(of alignment: RawTableColumnAlignment, in space: CGFloat) -> CGFloat {
        switch alignment { case .center: space / 2; case .right: space; case .left, .none: 0 }
    }

    private func configureCells() {
        display = TableDisplay(contents: contents, mode: mode, sort: sort)
        cellManager.setTheme(theme); cellManager.setDelegate(self)
        configureColumnViews(count: display.rows.first?.count ?? 0)
        cellManager.configureCells(for: display.rows, columnAlignments: columnAlignments, headerAccessoryWidths: display.headerAccessoryWidths, in: columnViews, metrics: layoutMetrics)
        updateSelectionGroup()
        widths = cellManager.widths; heights = cellManager.heights
        gridView.padding = tableViewPadding; gridView.update(widths: widths, heights: heights); gridView.setHeaderRow(numberOfRows > 0)
        titleLabel.setHiddenRowCount(display.rowLimit.hiddenRowCount)
        configureControls(in: cellContainer)
    }

    private func configureControls(in container: PlatformView) {
        guard mode == .sheet else { return }
        while sortControls.count < numberOfColumns {
            let col = sortControls.count, control = TableTapControl()
            control.handler = { [weak self] in guard let self else { return }; applySort(TableSort.next(afterTapping: col, current: sort)) }
            container.addSubview(control); sortControls.append(control)
        }
        while sortControls.count > numberOfColumns { sortControls.removeLast().removeFromSuperview() }
        for (col, control) in sortControls.enumerated() {
            let dir = sort?.column == col ? sort?.direction : nil
            control.setSymbol(dir.map { $0 == .ascending ? TableSymbol.sortAscending : TableSymbol.sortDescending })
            control.setAccessibleTitle(display.rows.first?[safe: col]?.string)
        }
    }

    private func layoutControls(using layoutWidths: [CGFloat]) {
        guard mode == .sheet, let headerHeight = heights.first, layoutWidths.count == numberOfColumns else { return }
        var x: CGFloat = 0
        for (col, control) in sortControls.enumerated() {
            guard let width = layoutWidths[safe: col] else { continue }
            let frame = CGRect(x: x, y: 0, width: width, height: headerHeight)
            let slot = TableHeaderSlot(columnFrame: frame, horizontalPadding: layoutMetrics.horizontalCellPadding, accessoryWidth: TableHeaderAccessory.width)
            control.applyFrame(frame); control.glyphFrame = slot.glyphFrame.offsetBy(dx: -frame.minX, dy: -frame.minY)
            x += width
        }
    }

    private struct RenderedSource {
        let rows: [RawTableRow], columnAlignments: [RawTableColumnAlignment], theme: MarkdownTheme
        let localeIdentifier: String, carriesMath: Bool, representedText: NSAttributedString
    }

    func representedText(reusingRows rows: [RawTableRow], columnAlignments: [RawTableColumnAlignment], theme: MarkdownTheme, content: MarkdownContent) -> NSAttributedString? {
        guard let src = renderedSource, !src.carriesMath, src.theme == theme,
              src.localeIdentifier == content.locale.identifier, src.columnAlignments == columnAlignments, src.rows == rows
        else { return nil }
        return src.representedText
    }

    func rememberRenderedSource(rows: [RawTableRow], columnAlignments: [RawTableColumnAlignment], theme: MarkdownTheme, content: MarkdownContent, representedText: NSAttributedString) {
        sourceRows = rows
        renderedSource = RenderedSource(
            rows: rows, columnAlignments: columnAlignments, theme: theme,
            localeIdentifier: content.locale.identifier, carriesMath: rows.contains(where: \.carriesMath), representedText: representedText,
        )
    }

    func forgetRenderedSource() { renderedSource = nil }

    private func contentsEqual(_ lhs: [Rows], _ rhs: [Rows]) -> Bool {
        lhs.elementsEqual(rhs) { $0.elementsEqual($1) { $0 === $1 || $0.isEqual(to: $1) } }
    }
}

extension TableView: TextLabelViewDelegate {
    func textLabelView(_ label: TextLabelView, didChangeSelection selection: NSRange?) { textSelectionDelegate?.textLabelView(label, didChangeSelection: selection) }
    func textLabelView(_ label: TextLabelView, didDragSelectionAt location: CGPoint) { textSelectionDelegate?.textLabelView(label, didDragSelectionAt: location) }
    func textLabelView(_ label: TextLabelView, didTapHighlightRegion highlightRegion: TextLabel.HighlightRegion, at location: CGPoint) {
        highlightRegion.dispatchLink(to: linkHandler, from: label, in: superview, at: location)
    }
}

extension TableView: TextLabel.AttachmentRepresentable {
    func attributedStringRepresentation() -> NSAttributedString {
        let result = NSMutableAttributedString(), tab = NSAttributedString(string: "\t"), nl = NSAttributedString(string: "\n")
        for (i, row) in contents.enumerated() {
            for cell in row { result.append(cell); result.append(tab) }
            if i < contents.count - 1 { result.append(nl) }
        }
        return result
    }
}

private extension RawTableRow {
    var carriesMath: Bool { cells.contains { !$0.content.collect { if case .math = $0 { [()] } else { [] } }.isEmpty } }
}

#if canImport(UIKit)
    extension TableView: UIScrollViewDelegate {
        func scrollViewDidScroll(_: UIScrollView) { gridView.setScrollOffset(scrollView.horizontalScrollOffset) }
    }
#elseif canImport(AppKit)
    private extension TableView {
        @objc func clipViewBoundsDidChange(_: Notification) { gridView.setScrollOffset(scrollView.horizontalScrollOffset) }
    }
#endif
