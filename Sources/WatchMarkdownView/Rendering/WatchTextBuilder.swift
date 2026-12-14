// WatchTextBuilder.swift

import CoreGraphics
import CoreText
import Foundation
import Litext
import MarkdownParser

@MainActor
struct WatchTextBuilder {
    let blocks: [MarkdownBlockNode]
    let theme: WatchMarkdownTheme
    let maxWidth: CGFloat
    let scale: CGFloat

    func build() -> NSAttributedString {
        let result = NSMutableAttributedString()
        appendBlocks(blocks, to: result, context: RenderContext(theme: theme))
        trimTrailingNewlines(from: result)
        return result.length > 0 ? result : NSAttributedString(string: " ", attributes: theme.textAttributes())
    }
}

private extension WatchTextBuilder {
    struct RenderContext {
        var theme: WatchMarkdownTheme
        var leadingInset: CGFloat = 0
    }

    enum ListMarker {
        case bullet(depth: Int), numbered(Int, columnWidth: CGFloat), task(isCompleted: Bool)
        static let gap: CGFloat = 6

        var indent: CGFloat {
            switch self {
            case .bullet: 12 + Self.gap
            case let .numbered(_, columnWidth): columnWidth + Self.gap
            case .task: 10 + Self.gap
            }
        }
    }

    struct FlatListItem {
        enum Kind { case bullet, numbered(Int, ClosedRange<Int>), task(Bool) }
        let depth: Int, kind: Kind, showsMarker: Bool, paragraph: [MarkdownInlineNode]
    }

    func appendBlocks(_ blocks: [MarkdownBlockNode], to result: NSMutableAttributedString, context: RenderContext) {
        for block in blocks { appendBlock(block, to: result, context: context) }
    }

    func appendBlock(_ block: MarkdownBlockNode, to result: NSMutableAttributedString, context: RenderContext) {
        let theme = context.theme, availableWidth = max(1, maxWidth - context.leadingInset)
        switch block {
        case let .paragraph(content):
            result.append(renderTextBlock(content.render(theme: theme, baseFont: theme.fonts.body), font: theme.fonts.body, spacing: theme.blockSpacing, context: context))
        case let .heading(level, content):
            let font = theme.headingFont(level: level)
            result.append(renderTextBlock(content.render(theme: theme, baseFont: font), font: font, spacing: theme.blockSpacing * 1.5, context: context))
        case let .codeBlock(_, code):
            let rendered = WatchBlockImageRenderer.renderCode(code, theme: theme, maxWidth: availableWidth, scale: scale)
            let rep = NSAttributedString(string: code.trimmingTrailingWhitespace + "\n", attributes: theme.codeAttributes)
            result.append(renderImageBlock(rendered, font: theme.fonts.code, representation: rep, context: context))
        case let .blockquote(children):
            result.append(renderBlockquote(children, context: context))
        case let .bulletedList(isTight, _), let .numberedList(isTight, _, _), let .taskList(isTight, _):
            var items: [FlatListItem] = []
            flattenList(block, into: &items)
            appendList(items, to: result, isTight: isTight, context: context)
        case let .table(alignments, rows):
            let rendered = WatchBlockImageRenderer.renderTable(rows: rows, columnAlignments: alignments, theme: theme, maxWidth: availableWidth, scale: scale)
            result.append(renderImageBlock(rendered, font: theme.fonts.body, representation: tableRepresentation(rows: rows), context: context))
        case .thematicBreak:
            let color = theme.separatorColor, leading = context.leadingInset, width = maxWidth
            result.append(renderAttachmentBlock(size: CGSize(width: 1, height: max(8, theme.bodySize)), font: theme.fonts.body, representation: NSAttributedString(string: "\n"), context: context) { ctx, line, origin in
                let y = lineBounds(line, origin: origin).midY
                ctx.setStrokeColor(color)
                ctx.setLineWidth(1)
                ctx.move(to: CGPoint(x: leading, y: y))
                ctx.addLine(to: CGPoint(x: width, y: y))
                ctx.strokePath()
            })
        }
    }

    func renderTextBlock(_ content: NSAttributedString, font: CTFont, spacing: CGFloat, marker: ListMarker? = nil, context: RenderContext) -> NSAttributedString {
        let result = NSMutableAttributedString()
        let indent = context.leadingInset + (marker?.indent ?? 0)
        if let marker {
            var attrs = context.theme.textAttributes()
            let drawTheme = context.theme
            attrs[.litextLineDrawingAction] = TextLabel.LineDrawingAction { ctx, line, origin in
                drawMarker(marker, font: font, theme: drawTheme, indent: indent, in: ctx, line: line, lineOrigin: origin)
            }
            result.append(NSAttributedString(string: TextLabel.Attachment.replacementText, attributes: attrs))
        }
        result.append(content.length == 0 ? NSAttributedString(string: " ", attributes: context.theme.textAttributes(font: font)) : content)
        result.addAttribute(.ctParagraphStyle, value: makeParagraphStyle(indent: indent, lineSpacing: 4, paragraphSpacing: spacing), range: result.fullRange)
        if !result.string.hasSuffix("\n") { result.append(NSAttributedString(string: "\n")) }
        return result
    }

    func renderImageBlock(_ rendered: WatchRenderedImage, font: CTFont, representation: NSAttributedString, context: RenderContext) -> NSAttributedString {
        guard let image = rendered.image, rendered.size != .zero else { return NSAttributedString() }
        return renderAttachmentBlock(size: rendered.size, font: font, representation: representation, context: context) {
            $0.draw(image, in: CGRect(x: context.leadingInset, y: lineBounds($1, origin: $2).minY, width: rendered.size.width, height: rendered.size.height))
        }
    }

    func renderAttachmentBlock(size: CGSize, font: CTFont, representation: NSAttributedString, context: RenderContext, draw: @escaping (CGContext, CTLine, CGPoint) -> Void) -> NSAttributedString {
        let result = NSMutableAttributedString(string: TextLabel.Attachment.replacementText, attributes: [
            .ctFont: font,
            .litextAttachment: HolderAttachment(attrString: representation, size: size),
            .litextLineDrawingAction: TextLabel.LineDrawingAction(action: draw),
            .ctParagraphStyle: makeParagraphStyle(indent: context.leadingInset, lineHeight: size.height, paragraphSpacing: context.theme.blockSpacing),
        ])
        result.append(NSAttributedString(string: "\n"))
        return result
    }

    func renderBlockquote(_ children: [MarkdownBlockNode], context: RenderContext) -> NSAttributedString {
        var quoteContext = context
        quoteContext.theme.textColor = context.theme.blockquoteTextColor
        quoteContext.leadingInset += context.theme.blockquoteBarWidth + 8
        let result = NSMutableAttributedString()
        appendBlocks(children, to: result, context: quoteContext)
        trimTrailingNewlines(from: result)
        guard result.length > 0 else { return NSAttributedString() }

        func makeMarker(at index: Int, action: @escaping (CGContext, CTLine, CGPoint) -> Void) -> NSAttributedString {
            var attrs: [NSAttributedString.Key: Any] = [
                .ctFont: context.theme.fonts.body,
                .litextLineDrawingAction: TextLabel.LineDrawingAction(action: action),
            ]
            if let style = result.attribute(.ctParagraphStyle, at: index, effectiveRange: nil) { attrs[.ctParagraphStyle] = style }
            return NSAttributedString(string: TextLabel.Attachment.replacementText, attributes: attrs)
        }

        var quoteTopY: CGFloat?
        let barWidth = context.theme.blockquoteBarWidth, barColor = context.theme.blockquoteBorderColor
        let startMarker = makeMarker(at: 0) { _, line, origin in quoteTopY = lineBounds(line, origin: origin).maxY }
        let endMarker = makeMarker(at: result.length - 1) { ctx, line, origin in
            guard let quoteTopY else { return }
            let minY = lineBounds(line, origin: origin).minY
            let rect = CGRect(x: context.leadingInset, y: minY, width: barWidth, height: quoteTopY - minY)
            ctx.addPath(CGPath(roundedRect: rect, cornerWidth: barWidth / 2, cornerHeight: barWidth / 2, transform: nil))
            ctx.setFillColor(barColor)
            ctx.fillPath()
        }
        result.insert(startMarker, at: 0)
        result.append(endMarker)
        result.append(NSAttributedString(string: "\n"))
        return result
    }

    func appendList(_ items: [FlatListItem], to result: NSMutableAttributedString, isTight: Bool, context: RenderContext) {
        let spacing = isTight ? 2 : context.theme.blockSpacing
        var columnWidths: [ClosedRange<Int>: CGFloat] = [:]
        for item in items {
            var itemContext = context
            itemContext.leadingInset += CGFloat(item.depth) * (context.theme.bodySize + context.theme.listIndent)
            let marker: ListMarker = switch item.kind {
            case .bullet: .bullet(depth: item.depth)
            case let .numbered(index, siblings): .numbered(index, columnWidth: numberColumnWidth(for: siblings, cache: &columnWidths, theme: context.theme))
            case let .task(done): .task(isCompleted: done)
            }
            if !item.showsMarker { itemContext.leadingInset += marker.indent }
            result.append(renderTextBlock(
                item.paragraph.render(theme: context.theme, baseFont: context.theme.fonts.body),
                font: context.theme.fonts.body, spacing: spacing, marker: item.showsMarker ? marker : nil, context: itemContext
            ))
        }
    }

    func drawMarker(_ marker: ListMarker, font: CTFont, theme: WatchMarkdownTheme, indent: CGFloat, in ctx: CGContext, line: CTLine, lineOrigin: CGPoint) {
        let lineRect = lineBounds(line, origin: lineOrigin), rightEdge = indent - ListMarker.gap
        switch marker {
        case let .bullet(depth):
            let d: CGFloat = depth == 0 ? 5 : 4
            ctx.setFillColor(theme.textColor)
            ctx.fillEllipse(in: CGRect(x: rightEdge - d, y: lineRect.midY - d / 2, width: d, height: d))
        case let .numbered(index, _):
            let ctLine = CTLineCreateWithAttributedString(NSAttributedString(string: "\(index).", attributes: theme.textAttributes(font: font)) as CFAttributedString)
            let width = CGFloat(CTLineGetTypographicBounds(ctLine, nil, nil, nil))
            ctx.textPosition = CGPoint(x: rightEdge - width, y: lineOrigin.y)
            CTLineDraw(ctLine, ctx)
        case let .task(isCompleted):
            let rect = CGRect(x: rightEdge - 10, y: lineRect.midY - 5, width: 10, height: 10)
            ctx.setLineWidth(1.25)
            ctx.setStrokeColor(isCompleted ? theme.accentColor : theme.textColor)
            ctx.stroke(rect)
            guard isCompleted else { return }
            ctx.move(to: CGPoint(x: rect.minX + 2, y: rect.midY))
            ctx.addLine(to: CGPoint(x: rect.minX + 4.5, y: rect.minY + 2))
            ctx.addLine(to: CGPoint(x: rect.maxX - 1.5, y: rect.maxY - 2))
            ctx.strokePath()
        }
    }

    func makeParagraphStyle(indent: CGFloat, lineSpacing: CGFloat = 0, lineHeight: CGFloat = 0, paragraphSpacing: CGFloat = 0) -> CTParagraphStyle {
        let specs: [CTParagraphStyleSpecifier] = [.firstLineHeadIndent, .headIndent, .lineSpacingAdjustment, .minimumLineHeight, .maximumLineHeight, .paragraphSpacing]
        let values: [CGFloat] = [indent, indent, lineSpacing, lineHeight, lineHeight, paragraphSpacing]
        return values.withUnsafeBufferPointer { buffer in
            guard let base = buffer.baseAddress else { return CTParagraphStyleCreate(nil, 0) }
            var settings = specs.indices.map {
                CTParagraphStyleSetting(spec: specs[$0], valueSize: MemoryLayout<CGFloat>.size, value: base.advanced(by: $0))
            }
            return CTParagraphStyleCreate(&settings, settings.count)
        }
    }

    func numberColumnWidth(for indices: ClosedRange<Int>, cache: inout [ClosedRange<Int>: CGFloat], theme: WatchMarkdownTheme) -> CGFloat {
        if let cached = cache[indices] { return cached }
        let attrs = theme.textAttributes()
        let width = indices.reduce(CGFloat(0)) { widest, index in
            let ctLine = CTLineCreateWithAttributedString(NSAttributedString(string: "\(index).", attributes: attrs) as CFAttributedString)
            return max(widest, CGFloat(CTLineGetTypographicBounds(ctLine, nil, nil, nil)))
        }
        cache[indices] = width
        return width
    }

    nonisolated func lineBounds(_ line: CTLine, origin: CGPoint) -> CGRect {
        var ascent: CGFloat = 0, descent: CGFloat = 0, leading: CGFloat = 0
        let width = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))
        return CGRect(x: origin.x, y: origin.y - descent, width: width, height: ascent + descent + leading)
    }

    func trimTrailingNewlines(from string: NSMutableAttributedString) {
        while string.string.hasSuffix("\n") {
            string.deleteCharacters(in: NSRange(location: string.length - 1, length: 1))
        }
    }

    func tableRepresentation(rows: [RawTableRow]) -> NSAttributedString {
        let text = rows.map { $0.cells.map { $0.content.map(\.plainText).joined() }.joined(separator: "\t") }.joined(separator: "\n")
        return NSAttributedString(string: text + "\n")
    }

    func flattenList(_ block: MarkdownBlockNode, depth: Int = 0, into result: inout [FlatListItem]) {
        func appendChildren(_ nodes: [MarkdownBlockNode], kind: FlatListItem.Kind) {
            var isFirst = true
            for child in nodes {
                switch child {
                case let .paragraph(contents):
                    result.append(FlatListItem(depth: depth, kind: kind, showsMarker: isFirst, paragraph: contents))
                    isFirst = false
                case .bulletedList, .numberedList, .taskList:
                    flattenList(child, depth: depth + 1, into: &result)
                default:
                    assertionFailure("Unsupported list child: \(child)")
                }
            }
        }
        switch block {
        case let .bulletedList(_, items):
            for item in items { appendChildren(item.children, kind: .bullet) }
        case let .numberedList(_, start, items):
            let siblings = start ... start + max(items.count - 1, 0)
            for (offset, item) in items.enumerated() { appendChildren(item.children, kind: .numbered(start + offset, siblings)) }
        case let .taskList(_, items):
            for item in items { appendChildren(item.children, kind: .task(item.isCompleted)) }
        default: break
        }
    }
}

// Keep HolderAttachment an NSObject subclass (never Swift Equatable) to avoid the
// Swift 6.0 runtime bridging crash when NSAttributedString passes nil to -isEqual:.
private final class HolderAttachment: TextLabel.Attachment {
    private let attrString: NSAttributedString

    init(attrString: NSAttributedString, size: CGSize) {
        self.attrString = attrString
        super.init()
        self.size = size
    }

    override func attributedStringRepresentation() -> NSAttributedString { attrString }
}

private extension MarkdownInlineNode {
    var plainText: String {
        switch self {
        case let .text(s), let .code(s), let .html(s), let .math(s, _), let .image(s, _): s
        case .softBreak, .lineBreak: "\n"
        case let .emphasis(c), let .strong(c), let .strikethrough(c), let .link(_, c): c.map(\.plainText).joined()
        }
    }
}
