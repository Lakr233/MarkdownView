import Foundation
import Litext

public struct MarkdownTheme: Equatable, @unchecked Sendable {
    public struct Fonts: Equatable, @unchecked Sendable {
        public var body: PlatformFont
        public var codeInline: PlatformFont
        public var bold: PlatformFont
        public var italic: PlatformFont
        public var code: PlatformFont
        public var largeTitle: PlatformFont
        public var title: PlatformFont
        public var footnote: PlatformFont
        /// Heading size per level (h1 first) as a multiple of `body`; empty keeps every heading at `title`.
        /// A level past the end uses the last entry.
        public var headingScales: [CGFloat] = []

        public init() {
            let body = PlatformFont.defaultBody
            let bold = body.bold
            self.body = body
            codeInline = .monospacedSystemFont(ofSize: body.pointSize * MarkdownTheme.codeInlineScale, weight: .regular)
            self.bold = bold
            italic = body.italic
            code = .monospacedSystemFont(ofSize: ceil(body.pointSize * MarkdownTheme.codeScale), weight: .regular)
            largeTitle = bold
            title = bold
            footnote = .defaultFootnote
        }
    }

    public struct Colors: Equatable, @unchecked Sendable {
        public var body: PlatformColor
        public var highlight: PlatformColor
        public var emphasis: PlatformColor
        public var code: PlatformColor
        public var codeBackground = CodeBlockDefaults.background
        public var codeBlockBackground = CodeBlockDefaults.background
        public var codeBlockBarBackground = CodeBlockDefaults.barBackground
        public var selectionBackground: PlatformColor?

        public init() {
            let label = PlatformColor.defaultLabel
            let accent = PlatformColor.defaultAccent
            body = label
            highlight = accent
            emphasis = accent
            code = label
            selectionBackground = accent.withAlphaComponent(0.2)
        }
    }

    public struct Spacings: Equatable, Sendable {
        public var final: CGFloat = 16
        public var general: CGFloat = 8
        public var list: CGFloat = 8
        public var cell: CGFloat = 32
        public var paragraph: CGFloat = 16
        public var headingBefore: CGFloat = 16
        /// Multiplier on `headingBefore` per level (h1 first); empty keeps it the same for every level.
        /// A level past the end uses the last entry.
        public var headingBeforeScales: [CGFloat] = []
    }

    public struct Sizes: Equatable, Sendable {
        public var bullet: CGFloat = 4
    }

    public struct Table: Equatable, @unchecked Sendable {
        public var cornerRadius: CGFloat = 8
        public var borderWidth: CGFloat = 1
        public var borderColor: PlatformColor = .defaultSeparator
        public var headerBackgroundColor: PlatformColor = .defaultTableHeader
        public var cellBackgroundColor: PlatformColor = .clear
        public var stripeCellBackgroundColor: PlatformColor = PlatformColor.systemGray.withAlphaComponent(0.03)
    }

    /// Code highlight colours, one per ``SyntaxToken``; shared defaults ensure default themes compare equal.
    public struct Syntax: Equatable, @unchecked Sendable {
        enum Defaults {
            static let comment = PlatformColor(light: 0x84919E, dark: 0xA5AFBA)
            static let keyword = PlatformColor(light: 0xB96BCB, dark: 0xD094DD)
            static let string = PlatformColor(light: 0x51A556, dark: 0x7BC27E)
            static let number = PlatformColor(light: 0xCF752D, dark: 0xE49B68)
            static let type = PlatformColor(light: 0x04A3AA, dark: 0x53C1C7)
            static let attribute = PlatformColor(light: 0x5591DD, dark: 0x82B1ED)
            static let meta = PlatformColor(light: 0xB3880F, dark: 0xCEA856)
            static let variable = PlatformColor(light: 0xDB6468, dark: 0xF08E8E)
        }

        public var comment = Defaults.comment
        public var keyword = Defaults.keyword
        public var string = Defaults.string
        public var number = Defaults.number
        public var type = Defaults.type
        public var attribute = Defaults.attribute
        public var meta = Defaults.meta
        public var variable = Defaults.variable

        public init() {}

        public func color(for token: SyntaxToken) -> PlatformColor {
            switch token {
            case .comment: comment
            case .keyword: keyword
            case .string: string
            case .number: number
            case .type: type
            case .attribute: attribute
            case .meta: meta
            case .variable: variable
            }
        }
    }

    public var fonts: Fonts = .init()
    public var colors: Colors = .init()
    public var spacings: Spacings = .init()
    public var sizes: Sizes = .init()
    public var table: Table = .init()
    public var syntax: Syntax = .init()

    public init() {}
}

enum CodeBlockDefaults {
    static let background = PlatformColor(light: PlatformColor.black.withAlphaComponent(0.05), dark: PlatformColor.white.withAlphaComponent(0.1))
    static let barBackground = background
}

public extension MarkdownTheme {
    @MainActor static var `default`: MarkdownTheme = .init()
    static let codeScale = 0.85
    static let codeInlineScale = 1.0

    static var defaultValueFont: Fonts { Fonts() }
    static var defaultValueColor: Colors { Colors() }
    static var defaultValueSpacing: Spacings { Spacings() }
    static var defaultValueSize: Sizes { Sizes() }
    static var defaultValueTable: Table { Table() }
    static var defaultValueSyntax: Syntax { Syntax() }

    @available(*, deprecated, message: "Set `syntax` to change code colours.")
    var codeHighlightTheme: String { "xcode" }

    enum FontScale: String, CaseIterable {
        case tiny, small, middle, large, huge

        public var offset: Int {
            switch self {
            case .tiny: -4
            case .small: -2
            case .middle: 0
            case .large: 2
            case .huge: 4
            }
        }

        public func scale(_ font: PlatformFont) -> PlatformFont { font.withSize(max(4, font.pointSize + CGFloat(offset))) }
    }

    mutating func scaleFont(by scale: FontScale) {
        let base = Self.defaultValueFont
        fonts.body = scale.scale(base.body)
        fonts.codeInline = scale.scale(base.codeInline)
        fonts.bold = scale.scale(base.bold)
        fonts.italic = scale.scale(base.italic)
        fonts.code = scale.scale(base.code)
        fonts.largeTitle = scale.scale(base.largeTitle)
        fonts.title = scale.scale(base.title)
    }

    mutating func align(to pointSize: CGFloat) {
        fonts.body = fonts.body.withSize(pointSize)
        fonts.codeInline = fonts.codeInline.withSize(pointSize * Self.codeInlineScale)
        fonts.bold = fonts.bold.withSize(pointSize).bold
        fonts.italic = fonts.italic.withSize(pointSize)
        fonts.code = fonts.code.withSize(pointSize * Self.codeScale)
        fonts.largeTitle = fonts.largeTitle.withSize(pointSize).bold
        fonts.title = fonts.title.withSize(pointSize).bold
    }
}
