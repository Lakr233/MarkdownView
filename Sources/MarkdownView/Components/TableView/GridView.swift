/// Fixed frame of a table: rounded border, title bar, header/stripe backgrounds, and row/column dividers.
final class GridView: FlippedView {
    private var widths: [CGFloat] = [], heights: [CGFloat] = []
    private(set) var scrollOffset: CGFloat = 0
    var columnsOrigin: CGFloat = 0 { didSet { if oldValue != columnsOrigin { markNeedsLayout() } } }
    var titleHeight: CGFloat = 0 { didSet { if oldValue != titleHeight { markNeedsLayout() } } }
    var padding: CGFloat = 2

    private let backgroundLayer = CAShapeLayer(), stripeLayer = CAShapeLayer(), headerBackgroundLayer = CAShapeLayer()
    private let shapeLayer = CAShapeLayer(), columnLineLayer = CAShapeLayer()
    private var theme: MarkdownTheme = .default
    private var hasHeaderRow = false

    /// Exact sublayer order: background, stripes, header, border/rows, columns.
    private var allLayers: [CAShapeLayer] { [backgroundLayer, stripeLayer, headerBackgroundLayer, shapeLayer, columnLineLayer] }

    override init(frame: CGRect) {
        super.init(frame: frame)
        #if canImport(UIKit)
            backgroundColor = .clear; isUserInteractionEnabled = false
        #elseif canImport(AppKit)
            wantsLayer = true
        #endif
        backgroundLayer.strokeColor = PlatformColor.clear.cgColor
        backgroundLayer.lineWidth = 0; stripeLayer.lineWidth = 0; headerBackgroundLayer.lineWidth = 0
        shapeLayer.fillColor = PlatformColor.clear.cgColor; columnLineLayer.fillColor = PlatformColor.clear.cgColor
        let hostLayer: CALayer? = layer
        allLayers.forEach { hostLayer?.addSublayer($0) }
        updateThemeColors()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError("init(coder:) has not been implemented") }

    #if canImport(UIKit)
        override func traitCollectionDidChange(_ previous: UITraitCollection?) { super.traitCollectionDidChange(previous); updateThemeColors() }
        override func layoutSubviews() { super.layoutSubviews(); layoutLayers() }
    #elseif canImport(AppKit)
        override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); updateThemeColors() }
        override func layout() { super.layout(); layoutLayers() }
        override func hitTest(_: NSPoint) -> NSView? { nil }
    #endif

    private func resolvedCGColor(_ color: PlatformColor) -> CGColor {
        #if canImport(UIKit)
            color.resolvedColor(with: traitCollection).cgColor
        #elseif canImport(AppKit)
            var resolved = color
            effectiveAppearance.performAsCurrentDrawingAppearance { resolved = color.usingColorSpace(.sRGB) ?? color }
            return resolved.cgColor
        #endif
    }

    private func updateThemeColors() {
        backgroundLayer.fillColor = resolvedCGColor(theme.table.cellBackgroundColor)
        stripeLayer.fillColor = resolvedCGColor(theme.table.stripeCellBackgroundColor)
        headerBackgroundLayer.fillColor = resolvedCGColor(theme.table.headerBackgroundColor)
        let border = resolvedCGColor(theme.table.borderColor)
        for lineLayer in [shapeLayer, columnLineLayer] { lineLayer.strokeColor = border; lineLayer.lineWidth = theme.table.borderWidth }
    }

    private var totalWidth: CGFloat { max(0, bounds.width - padding * 2) }
    private var totalHeight: CGFloat { titleHeight + heights.reduce(0, +) }
    private var rowsTop: CGFloat { padding + titleHeight }

    var columnLinePositions: [CGFloat] {
        var x = columnsOrigin - scrollOffset
        return widths.dropLast().map { x += $0; return x }
    }

    private static func roundedRectPath(_ rect: CGRect, cornerRadius: CGFloat) -> CGPath {
        guard rect.width > 0, rect.height > 0 else { return CGMutablePath() }
        let r = min(max(0, cornerRadius), rect.width / 2, rect.height / 2)
        #if canImport(UIKit)
            return UIBezierPath(roundedRect: rect, cornerRadius: r).cgPath
        #elseif canImport(AppKit)
            return CGPath(roundedRect: rect, cornerWidth: r, cornerHeight: r, transform: nil)
        #endif
    }

    private func layoutLayers() {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        allLayers.forEach { $0.frame = bounds }
        let lineWidth = theme.table.borderWidth, half = lineWidth / 2
        let inner = Self.roundedRectPath(
            CGRect(x: padding + lineWidth, y: padding + lineWidth, width: totalWidth - lineWidth * 2, height: totalHeight - lineWidth * 2),
            cornerRadius: theme.table.cornerRadius - lineWidth,
        )
        backgroundLayer.path = inner
        for clipped in [stripeLayer, headerBackgroundLayer, columnLineLayer] {
            let mask = (clipped.mask as? CAShapeLayer) ?? CAShapeLayer()
            mask.path = inner; clipped.mask = mask
        }

        let stripes = CGMutablePath(), startRow = hasHeaderRow ? 1 : 0
        var stripeY = rowsTop + heights.prefix(startRow).reduce(0, +)
        for index in startRow ..< heights.count {
            if (index - startRow) % 2 == 1 { stripes.addRect(CGRect(x: padding, y: stripeY, width: totalWidth, height: heights[index])) }
            stripeY += heights[index]
        }
        stripeLayer.path = stripes

        let header = CGMutablePath()
        if titleHeight > 0 { header.addRect(CGRect(x: padding, y: padding, width: totalWidth, height: titleHeight)) }
        if hasHeaderRow, let headerHeight = heights.first { header.addRect(CGRect(x: padding, y: rowsTop, width: totalWidth, height: headerHeight)) }
        headerBackgroundLayer.path = header

        let grid = CGMutablePath()
        grid.addPath(Self.roundedRectPath(
            CGRect(x: padding + half, y: padding + half, width: totalWidth - lineWidth, height: totalHeight - lineWidth),
            cornerRadius: theme.table.cornerRadius,
        ))
        var rowY = rowsTop
        let boundaries = (titleHeight > 0 && !heights.isEmpty ? [rowY] : []) + heights.dropLast().map { rowY += $0; return rowY }
        for y in boundaries {
            grid.move(to: CGPoint(x: padding + half, y: y))
            grid.addLine(to: CGPoint(x: padding + totalWidth - half, y: y))
        }
        shapeLayer.path = grid
        updateColumnLines()
    }

    private func updateColumnLines() {
        let path = CGMutablePath(), bottom = padding + totalHeight
        for x in columnLinePositions where x > padding && x < padding + totalWidth {
            path.move(to: CGPoint(x: x, y: rowsTop)); path.addLine(to: CGPoint(x: x, y: bottom))
        }
        columnLineLayer.path = path
    }

    func update(widths: [CGFloat], heights: [CGFloat]) { self.widths = widths; self.heights = heights; markNeedsLayout() }
    func setTheme(_ theme: MarkdownTheme) { self.theme = theme; updateThemeColors(); markNeedsLayout() }
    func setHeaderRow(_ hasHeader: Bool) { hasHeaderRow = hasHeader; markNeedsLayout() }

    func setScrollOffset(_ offset: CGFloat) {
        guard scrollOffset != offset else { return }
        scrollOffset = offset
        CATransaction.begin(); CATransaction.setDisableActions(true)
        updateColumnLines()
        CATransaction.commit()
    }
}
