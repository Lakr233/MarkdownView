// WatchMarkdownTheme.swift

import CoreText
import Foundation

public struct WatchMarkdownTheme: @unchecked Sendable {
    struct Fonts {
        let body, bold, italic, code: CTFont
        let headings: [CTFont]

        init(bodySize: CGFloat, codeScale: CGFloat) {
            body = ctFont(size: bodySize)
            bold = ctFont(size: bodySize, traits: .boldTrait, fallback: "Helvetica-Bold")
            italic = ctFont(size: bodySize, traits: .italicTrait, fallback: "Helvetica-Oblique")
            code = monoFont(size: ceil(bodySize * codeScale))
            headings = ([1.6, 1.4, 1.2, 1.1] as [CGFloat]).map {
                ctFont(size: ceil(bodySize * $0), traits: .boldTrait, fallback: "Helvetica-Bold")
            }
        }
    }

    public var bodySize: CGFloat = 16 { didSet { refreshFonts() } }
    public var codeScale: CGFloat = 0.85 { didSet { refreshFonts() } }

    var fonts: Fonts

    public var textColor: CGColor = .init(gray: 1, alpha: 1)
    public var codeColor: CGColor = .init(red: 0.85, green: 0.85, blue: 0.95, alpha: 1)
    public var codeBackgroundColor: CGColor = .init(gray: 0.15, alpha: 1)
    public var linkColor: CGColor = .init(red: 0.35, green: 0.65, blue: 1.0, alpha: 1)
    public var accentColor: CGColor = .init(red: 1.0, green: 0.6, blue: 0.2, alpha: 1)
    public var blockquoteBorderColor: CGColor = .init(gray: 0.45, alpha: 1)
    public var blockquoteTextColor: CGColor = .init(gray: 0.72, alpha: 1)
    public var tableBorderColor: CGColor = .init(gray: 0.35, alpha: 1)
    public var tableHeaderBackgroundColor: CGColor = .init(gray: 0.2, alpha: 1)
    public var tableStripeColor: CGColor = .init(gray: 0.12, alpha: 1)
    public var separatorColor: CGColor = .init(gray: 0.3, alpha: 1)

    public var blockSpacing: CGFloat = 8
    public var tableCellPadding: CGFloat = 8
    public var tableMaxColumnWidth: CGFloat = 180
    public var listIndent: CGFloat = 6
    public var blockquoteBarWidth: CGFloat = 3

    public static let `default` = WatchMarkdownTheme()

    public init() { fonts = Fonts(bodySize: bodySize, codeScale: codeScale) }

    private mutating func refreshFonts() { fonts = Fonts(bodySize: bodySize, codeScale: codeScale) }

    func textAttributes(font: CTFont? = nil, color: CGColor? = nil) -> [NSAttributedString.Key: Any] {
        [.ctFont: font ?? fonts.body, .ctForegroundColor: color ?? textColor]
    }

    var codeAttributes: [NSAttributedString.Key: Any] { textAttributes(font: fonts.code, color: codeColor) }

    func headingFont(level: Int) -> CTFont {
        fonts.headings[(1 ... 3).contains(level) ? level - 1 : 3]
    }
}

extension NSAttributedString.Key {
    static let ctFont = NSAttributedString.Key(kCTFontAttributeName as String)
    static let ctForegroundColor = NSAttributedString.Key(kCTForegroundColorAttributeName as String)
    static let ctParagraphStyle = NSAttributedString.Key(kCTParagraphStyleAttributeName as String)
    static let ctUnderlineStyle = NSAttributedString.Key(kCTUnderlineStyleAttributeName as String)
}

extension NSAttributedString {
    var fullRange: NSRange { NSRange(location: 0, length: length) }
}

private func ctFont(size: CGFloat, traits: CTFontSymbolicTraits = [], fallback: String = "Helvetica") -> CTFont {
    let base = CTFontCreateUIFontForLanguage(.system, size, nil) ?? CTFontCreateWithName("Helvetica" as CFString, size, nil)
    guard !traits.isEmpty else { return base }
    return CTFontCreateCopyWithSymbolicTraits(base, size, nil, traits, traits) ?? CTFontCreateWithName(fallback as CFString, size, nil)
}

private func monoFont(size: CGFloat) -> CTFont {
    let menlo = CTFontCreateWithName("Menlo-Regular" as CFString, size, nil)
    return (CTFontCopyFullName(menlo) as String).localizedCaseInsensitiveContains("menlo")
        ? menlo
        : CTFontCreateWithName("CourierNewPSMT" as CFString, size, nil)
}
