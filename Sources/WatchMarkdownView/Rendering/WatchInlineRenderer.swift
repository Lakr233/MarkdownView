// WatchInlineRenderer.swift

import CoreText
import Foundation
import MarkdownParser

extension [MarkdownInlineNode] {
    func render(theme: WatchMarkdownTheme, baseFont: CTFont? = nil) -> NSMutableAttributedString {
        let font = baseFont ?? theme.fonts.body
        return reduce(into: NSMutableAttributedString()) { $0.append($1.render(theme: theme, baseFont: font)) }
    }
}

extension MarkdownInlineNode {
    func render(theme: WatchMarkdownTheme, baseFont: CTFont) -> NSAttributedString {
        switch self {
        case .text, .softBreak, .lineBreak:
            let text = switch self {
            case let .text(string): string
            case .softBreak: " "
            default: "\n"
            }
            return NSAttributedString(string: text, attributes: theme.textAttributes(font: baseFont))
        case let .code(string), let .html(string), let .math(string, _):
            return NSAttributedString(string: string, attributes: theme.codeAttributes)
        case let .emphasis(children):
            return children.render(theme: theme, baseFont: derivedFont(from: baseFont, adding: .italicTrait, fallback: theme.fonts.italic))
        case let .strong(children):
            return children.render(theme: theme, baseFont: derivedFont(from: baseFont, adding: .boldTrait, fallback: theme.fonts.bold))
        case let .strikethrough(children):
            let rendered = children.render(theme: theme, baseFont: baseFont)
            // CTFrameDraw has no native strikethrough on watchOS; underline is the visible fallback.
            rendered.addAttribute(.ctUnderlineStyle, value: CTUnderlineStyle.single.rawValue, range: rendered.fullRange)
            return rendered
        case let .link(destination, children):
            let rendered = children.render(theme: theme, baseFont: baseFont)
            rendered.addAttributes([.link: destination, .ctForegroundColor: theme.linkColor], range: rendered.fullRange)
            return rendered
        case let .image(source, _):
            return NSAttributedString(string: "[\(source)]", attributes: theme.textAttributes(font: baseFont, color: theme.linkColor))
        }
    }
}

private func derivedFont(from base: CTFont, adding trait: CTFontSymbolicTraits, fallback: CTFont) -> CTFont {
    let combined = CTFontGetSymbolicTraits(base).union(trait)
    return CTFontCreateCopyWithSymbolicTraits(base, CTFontGetSize(base), nil, combined, combined) ?? fallback
}
