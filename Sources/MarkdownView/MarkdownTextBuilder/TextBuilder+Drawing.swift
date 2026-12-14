import CoreText
import Foundation
import Litext

@MainActor private var markerSymbolCache: [String: PlatformImage] = [:]

/// Rasterizes an SF Symbol at the marker column's fitted size so CGContext masking never scales a vector image.
@MainActor
private func markerSymbol(_ name: String) -> PlatformImage {
    if let cached = markerSymbolCache[name] { return cached }
    #if canImport(UIKit)
        guard let image = UIImage(systemName: name, withConfiguration: UIImage.SymbolConfiguration(scale: .small)) else { return .init() }
        let template = image.withTintColor(.defaultLabel, renderingMode: .alwaysTemplate)
    #elseif canImport(AppKit)
        guard let image = NSImage(systemSymbolName: name, accessibilityDescription: nil) else { return .init() }
        let template = image.withSymbolConfiguration(.init(scale: .small)) ?? image
    #endif
    let rasterized = template.resized(to: ListMarkerLayout.fittedSize(for: template.size))
    markerSymbolCache[name] = rasterized
    return rasterized
}

extension TextBuilder {
    static func drawMarker(_ mark: MarkLineDrawingAction.Mark, theme: MarkdownTheme, in context: CGContext, line: CTLine, lineOrigin: CGPoint) {
        let style = markerStyle(of: line, theme: theme)
        let column = ListMarkerLayout.column(lineOrigin: lineOrigin, font: style.font)
        switch mark {
        case let .bullet(depth):
            context.setStrokeColor(style.color.cgColor)
            context.setFillColor(style.color.cgColor)
            let rect = CGRect(x: column.midX - 3, y: column.midY - 3, width: 6, height: 6)
            if depth == 0 { context.fillEllipse(in: rect) }
            else if depth == 1 { context.strokeEllipse(in: rect) }
            else { context.fill(rect) }
        case let .numbered(num):
            context.saveGState()
            defer { context.restoreGState() }
            if (0 ... 50).contains(num) {
                drawSymbol(markerSymbol("\(num).circle.fill"), in: column, color: style.color, context: context)
                return
            }
            let font = PlatformFont.monospacedDigitSystemFont(ofSize: theme.fonts.footnote.pointSize, weight: .regular)
            let textLine = CTLineCreateWithAttributedString(NSAttributedString(string: "\(num).", attributes: [.font: font, .foregroundColor: style.color]))
            var ascent: CGFloat = 0, descent: CGFloat = 0
            let width = CTLineGetTypographicBounds(textLine, &ascent, &descent, nil)
            context.textMatrix = .identity
            context.textPosition = CGPoint(x: column.maxX - width, y: column.midY - (ascent - descent) / 2)
            CTLineDraw(textLine, context)
        case let .checkbox(isDone):
            context.saveGState()
            defer { context.restoreGState() }
            drawSymbol(markerSymbol(isDone ? "checkmark.square.fill" : "square"), in: column, color: style.color.withAlphaComponent(0.24), context: context)
        case .thematicBreak:
            assertionFailure()
        }
    }

    static func drawThematicBreak(for view: MarkdownTextView?, in context: CGContext, line: CTLine, lineOrigin: CGPoint) {
        guard let view else { return }
        var ascent: CGFloat = 0, descent: CGFloat = 0
        CTLineGetTypographicBounds(line, &ascent, &descent, nil)
        let midY = lineOrigin.y + (ascent - descent) / 2
        context.setLineWidth(1)
        context.setStrokeColor(PlatformColor.defaultLabel.withAlphaComponent(0.1).cgColor)
        context.move(to: CGPoint(x: lineOrigin.x, y: midY))
        context.addLine(to: CGPoint(x: lineOrigin.x + view.bounds.width, y: midY))
        context.strokePath()
    }

    private static func markerStyle(of line: CTLine, theme: MarkdownTheme) -> (color: PlatformColor, font: PlatformFont) {
        var color = theme.colors.body
        var font = theme.fonts.body
        if let run = line.glyphRuns().first {
            if let runColor = run.attributeValue(for: NSAttributedString.Key.foregroundColor.rawValue as CFString) as? PlatformColor { color = runColor }
            if let runFont = run.attributeValue(for: NSAttributedString.Key.font.rawValue as CFString) as? PlatformFont { font = runFont }
        }
        return (color, font)
    }

    private static func drawSymbol(_ image: PlatformImage, in column: CGRect, color: PlatformColor, context: CGContext) {
        guard let cgImage = image.cgImageRepresentation else { return }
        let targetRect = ListMarkerLayout.fit(imageSize: image.size, in: column)
        context.clip(to: targetRect, mask: cgImage)
        context.setFillColor(color.cgColor)
        context.fill(targetRect)
    }
}
