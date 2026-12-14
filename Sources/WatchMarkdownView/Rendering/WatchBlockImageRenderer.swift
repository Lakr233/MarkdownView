// WatchBlockImageRenderer.swift

import CoreGraphics
import CoreText
import Foundation
import LRUCache
import MarkdownParser

struct WatchRenderedImage {
    static let empty = WatchRenderedImage(image: nil, size: .zero)
    let image: CGImage?
    let size: CGSize
}

enum WatchBlockImageRenderer {
    @MainActor private static let codeCache = LRUCache<Int, WatchRenderedImage>(countLimit: 32)
    @MainActor private static let tableCache = LRUCache<Int, WatchRenderedImage>(countLimit: 16)
    @MainActor private static let centerStyle = alignmentParagraphStyle(.center)
    @MainActor private static let rightStyle = alignmentParagraphStyle(.right)

    @MainActor
    static func renderCode(_ code: String, theme: WatchMarkdownTheme, maxWidth: CGFloat, scale: CGFloat) -> WatchRenderedImage {
        let key = cacheKey(maxWidth: maxWidth, scale: scale, theme: theme, colors: [theme.codeColor, theme.codeBackgroundColor]) {
            $0.combine(code)
        }
        return cached(in: codeCache, key: key) {
            let trimmed = code.trimmingTrailingWhitespace
            let text = NSAttributedString(string: trimmed.isEmpty ? " " : trimmed, attributes: theme.codeAttributes)
            let framesetter = CTFramesetterCreateWithAttributedString(text as CFAttributedString)
            let padding = theme.tableCellPadding
            let measured = measure(framesetter, maxWidth: max(1, maxWidth - padding * 2))
            let size = CGSize(
                width: min(maxWidth, max(padding * 2 + measured.width, 1)),
                height: max(padding * 2 + measured.height, theme.bodySize + padding * 2)
            )
            return renderOffscreen(size: size, scale: scale) { ctx in
                let bounds = CGRect(origin: .zero, size: size)
                ctx.addPath(CGPath(roundedRect: bounds, cornerWidth: 6, cornerHeight: 6, transform: nil))
                ctx.setFillColor(theme.codeBackgroundColor)
                ctx.fillPath()
                draw(framesetter, in: bounds.insetBy(dx: padding, dy: padding), context: ctx)
            }
        }
    }

    @MainActor
    static func renderTable(rows: [RawTableRow], columnAlignments: [RawTableColumnAlignment], theme: WatchMarkdownTheme, maxWidth: CGFloat, scale: CGFloat) -> WatchRenderedImage {
        let key = cacheKey(
            maxWidth: maxWidth, scale: scale, theme: theme,
            colors: [theme.textColor, theme.linkColor, theme.accentColor, theme.codeColor, theme.tableBorderColor, theme.tableHeaderBackgroundColor, theme.tableStripeColor]
        ) {
            $0.combine(rows)
            $0.combine(columnAlignments)
            $0.combine(theme.tableMaxColumnWidth)
        }
        return cached(in: tableCache, key: key) {
            guard !rows.isEmpty, let numCols = rows.first?.cells.count, numCols > 0 else { return .empty }
            let padding = theme.tableCellPadding, border: CGFloat = 1, numRows = rows.count
            let framesetters: [[CTFramesetter?]] = rows.enumerated().map { rowIndex, row in
                let font = rowIndex == 0 ? theme.fonts.bold : theme.fonts.body
                return row.cells.enumerated().map { colIndex, cell in
                    let text = cell.content.render(theme: theme, baseFont: font)
                    guard text.length > 0 else { return nil }
                    if colIndex < columnAlignments.count {
                        switch columnAlignments[colIndex] {
                        case .center: text.addAttribute(.ctParagraphStyle, value: centerStyle, range: text.fullRange)
                        case .right: text.addAttribute(.ctParagraphStyle, value: rightStyle, range: text.fullRange)
                        default: break
                        }
                    }
                    return CTFramesetterCreateWithAttributedString(text as CFAttributedString)
                }
            }

            let available = maxWidth - border * CGFloat(numCols + 1)
            let maxColWidth = max(padding * 2 + 8, min(theme.tableMaxColumnWidth, available / CGFloat(numCols)))
            let innerWidth = max(1, maxColWidth - padding * 2)
            var colWidths = Array(repeating: CGFloat(0), count: numCols)
            var rowHeights = Array(repeating: CGFloat(0), count: numRows)
            for r in 0 ..< numRows {
                for c in 0 ..< min(numCols, framesetters[r].count) {
                    let measured = measure(framesetters[r][c], maxWidth: innerWidth)
                    colWidths[c] = max(colWidths[c], min(measured.width + padding * 2, maxColWidth))
                    rowHeights[r] = max(rowHeights[r], measured.height + padding * 2)
                }
            }

            let totalWidth = colWidths.reduce(0, +) + border * CGFloat(numCols + 1)
            let totalHeight = rowHeights.reduce(0, +) + border * CGFloat(numRows + 1)
            return renderOffscreen(size: CGSize(width: totalWidth, height: totalHeight), scale: scale) { ctx in
                var topY = totalHeight - border
                for r in 0 ..< numRows {
                    let rowH = rowHeights[r], rowBottomY = topY - rowH
                    if let fill = r == 0 ? theme.tableHeaderBackgroundColor : (r.isMultiple(of: 2) ? theme.tableStripeColor : nil) {
                        ctx.setFillColor(fill)
                        ctx.fill(CGRect(x: border, y: rowBottomY, width: totalWidth - border * 2, height: rowH))
                    }
                    var leftX = border
                    for c in 0 ..< min(numCols, framesetters[r].count) {
                        let colW = colWidths[c]
                        draw(framesetters[r][c], in: CGRect(x: leftX + padding, y: rowBottomY + padding, width: colW - padding * 2, height: rowH - padding * 2), context: ctx)
                        leftX += colW + border
                    }
                    topY -= rowH + border
                }
                ctx.setStrokeColor(theme.tableBorderColor)
                ctx.setLineWidth(1.0 / scale)
                var y = totalHeight
                for r in 0 ... numRows {
                    ctx.move(to: CGPoint(x: 0, y: y))
                    ctx.addLine(to: CGPoint(x: totalWidth, y: y))
                    if r < numRows { y -= rowHeights[r] + border }
                }
                var x: CGFloat = 0
                for c in 0 ... numCols {
                    ctx.move(to: CGPoint(x: x, y: 0))
                    ctx.addLine(to: CGPoint(x: x, y: totalHeight))
                    if c < numCols { x += colWidths[c] + border }
                }
                ctx.strokePath()
            }
        }
    }

    private static func renderOffscreen(size: CGSize, scale: CGFloat, draw: (CGContext) -> Void) -> WatchRenderedImage {
        let pw = Int(ceil(size.width * scale)), ph = Int(ceil(size.height * scale))
        let bitmapInfo = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        guard pw > 0, ph > 0, let ctx = CGContext(
            data: nil, width: pw, height: ph, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: bitmapInfo
        ) else { return .empty }
        ctx.scaleBy(x: scale, y: scale)
        ctx.setAllowsAntialiasing(true)
        ctx.setShouldSmoothFonts(true)
        draw(ctx)
        return ctx.makeImage().map { WatchRenderedImage(image: $0, size: size) } ?? .empty
    }

    private static func measure(_ framesetter: CTFramesetter?, maxWidth: CGFloat) -> CGSize {
        guard let framesetter else { return .zero }
        let size = CTFramesetterSuggestFrameSizeWithConstraints(
            framesetter, CFRangeMake(0, 0), nil, CGSize(width: maxWidth, height: .greatestFiniteMagnitude), nil
        )
        return CGSize(width: ceil(size.width), height: ceil(size.height))
    }

    private static func draw(_ framesetter: CTFramesetter?, in rect: CGRect, context: CGContext) {
        guard let framesetter, rect.width > 0, rect.height > 0 else { return }
        CTFrameDraw(CTFramesetterCreateFrame(framesetter, CFRangeMake(0, 0), CGPath(rect: rect, transform: nil), nil), context)
    }

    private static func cacheKey(maxWidth: CGFloat, scale: CGFloat, theme: WatchMarkdownTheme, colors: [CGColor], extra: (inout Hasher) -> Void) -> Int {
        var hasher = Hasher()
        extra(&hasher)
        hasher.combine(maxWidth)
        hasher.combine(scale)
        hasher.combine(theme.bodySize)
        hasher.combine(theme.codeScale)
        hasher.combine(theme.tableCellPadding)
        hashColors(colors, into: &hasher)
        return hasher.finalize()
    }

    private static func hashColors(_ colors: [CGColor], into hasher: inout Hasher) {
        for color in colors {
            hasher.combine(color.components ?? [])
            hasher.combine((color.colorSpace?.name).map { $0 as String })
        }
    }

    @MainActor
    private static func cached(in cache: LRUCache<Int, WatchRenderedImage>, key: Int, build: () -> WatchRenderedImage) -> WatchRenderedImage {
        if let hit = cache.value(forKey: key) { return hit }
        let result = build()
        cache.setValue(result, forKey: key)
        return result
    }

    private static func alignmentParagraphStyle(_ alignment: CTTextAlignment) -> CTParagraphStyle {
        var value = alignment
        return withUnsafePointer(to: &value) {
            var setting = CTParagraphStyleSetting(spec: .alignment, valueSize: MemoryLayout<CTTextAlignment>.size, value: $0)
            return CTParagraphStyleCreate(&setting, 1)
        }
    }
}

extension String {
    var trimmingTrailingWhitespace: String {
        var copy = self
        while let last = copy.unicodeScalars.last, CharacterSet.whitespacesAndNewlines.contains(last) {
            copy.removeLast()
        }
        return copy
    }
}
