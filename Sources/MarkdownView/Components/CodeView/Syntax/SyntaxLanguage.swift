/// Zero-allocation 16-byte bit-packed ASCII identifier (up to 20 chars, 6 bits each).
struct SyntaxWord: Hashable {
    static let maximumLength = 20
    private var low: UInt64 = 0, high: UInt64 = 0

    init?(_ units: UnsafeBufferPointer<UInt16>, from start: Int, to end: Int, foldsCase: Bool) {
        guard end - start <= Self.maximumLength else { return nil }
        for offset in 0 ..< end - start {
            guard let code = Self.code(for: units[start + offset], foldsCase: foldsCase) else { return nil }
            if offset < 10 { low |= code << UInt64(offset * 6) } else { high |= code << UInt64((offset - 10) * 6) }
        }
    }

    init(_ word: Substring) {
        let units = Array(word.utf16)
        guard let packed = units.withUnsafeBufferPointer({ Self($0, from: 0, to: $0.count, foldsCase: false) }) else {
            preconditionFailure("catalog word '\(word)' cannot be packed")
        }
        self = packed
    }

    private static func code(for unit: UInt16, foldsCase: Bool) -> UInt64? {
        switch unit {
        case 0x61 ... 0x7A: UInt64(unit - 0x61 + 1)
        case 0x41 ... 0x5A: foldsCase ? UInt64(unit - 0x41 + 1) : UInt64(unit - 0x41 + 27)
        case 0x30 ... 0x39: UInt64(unit - 0x30 + 53)
        case 0x5F: 63
        default: nil
        }
    }
}

extension Set<SyntaxWord> {
    init(words: String) { self.init(words.split(whereSeparator: \.isWhitespace).map(SyntaxWord.init)) }
}

/// Lexical specification for one language family, with comment delimiters pre-encoded as UTF-16.
struct SyntaxLanguage {
    enum Mode { case code, markup, diff }

    enum CommentStyle {
        case none, cStyle, hash, dash, custom([String], (String, String)?)
        var resolved: (line: [String], block: (String, String)?) {
            switch self {
            case .none: ([], nil); case .cStyle: (["//"], ("/*", "*/")); case .hash: (["#"], nil)
            case .dash: (["--"], ("/*", "*/")); case let .custom(line, block): (line, block)
            }
        }
    }

    struct Flags: OptionSet {
        let rawValue: UInt16
        static let tripleQuotes = Flags(rawValue: 1 << 0), singleQuoteIsCharacter = Flags(rawValue: 1 << 1)
        static let foldsCase = Flags(rawValue: 1 << 2), noCapitalizedTypes = Flags(rawValue: 1 << 3)
        static let directives = Flags(rawValue: 1 << 4), annotations = Flags(rawValue: 1 << 5)
        static let variables = Flags(rawValue: 1 << 6), hyphenatedWords = Flags(rawValue: 1 << 7)
    }

    let mode: Mode
    let lineComments: [[UInt16]], blockOpen: [UInt16], blockClose: [UInt16]
    let quotes: Set<UInt16>, multilineQuotes: Set<UInt16>
    let keywords: Set<SyntaxWord>, types: Set<SyntaxWord>, declarations: Set<SyntaxWord>
    let flags: Flags, keySeparator: UInt16?

    init(
        mode: Mode = .code, comments: CommentStyle = .none,
        quotes: Set<UInt16> = [.doubleQuote, .singleQuote], multiline: Set<UInt16> = [],
        keywords: String = "", types: String = "", declarations: String = "",
        flags: Flags = [], keySeparator: UInt16? = nil,
    ) {
        let resolved = comments.resolved
        self.mode = mode
        lineComments = resolved.line.map { Array($0.utf16) }
        blockOpen = resolved.block.map { Array($0.0.utf16) } ?? []
        blockClose = resolved.block.map { Array($0.1.utf16) } ?? []
        self.quotes = quotes; multilineQuotes = multiline
        self.keywords = Set(words: keywords); self.types = Set(words: types); self.declarations = Set(words: declarations)
        self.flags = flags; self.keySeparator = keySeparator
    }

    func has(_ flag: Flags) -> Bool { flags.contains(flag) }

    static func named(_ info: String?) -> SyntaxLanguage? {
        let name = (info ?? "").split(whereSeparator: { $0.isWhitespace || $0 == "{" || $0 == "," }).first.map { $0.lowercased() } ?? ""
        if let language = catalog[name] { return language }
        return plainTextNames.contains(name) ? nil : .generic
    }

    private static let plainTextNames: Set<String> = ["text", "txt", "plain", "plaintext", "output", "log", "markdown", "md", "mermaid", "latex", "tex"]
}

extension UInt16 {
    static let newline: UInt16 = 0x0A, carriageReturn: UInt16 = 0x0D, space: UInt16 = 0x20, tab: UInt16 = 0x09
    static let doubleQuote: UInt16 = 0x22, singleQuote: UInt16 = 0x27, backtick: UInt16 = 0x60, backslash: UInt16 = 0x5C
    static let hash: UInt16 = 0x23, at: UInt16 = 0x40, dollar: UInt16 = 0x24, colon: UInt16 = 0x3A, equals: UInt16 = 0x3D
    static let openBrace: UInt16 = 0x7B, closeBrace: UInt16 = 0x7D, lessThan: UInt16 = 0x3C, greaterThan: UInt16 = 0x3E
    static let slash: UInt16 = 0x2F, hyphen: UInt16 = 0x2D, period: UInt16 = 0x2E, plus: UInt16 = 0x2B
    static let exclamation: UInt16 = 0x21, question: UInt16 = 0x3F

    var isDigit: Bool { self >= 0x30 && self <= 0x39 }
    var isUppercase: Bool { self >= 0x41 && self <= 0x5A }
    var isLetter: Bool { (self | 0x20) >= 0x61 && (self | 0x20) <= 0x7A }
    var isSpace: Bool { self == .space || self == .tab }
    var isLineBreak: Bool { self == .newline || self == .carriageReturn }
    var startsIdentifier: Bool { isLetter || self == 0x5F || self >= 0x80 }
    var continuesIdentifier: Bool { startsIdentifier || isDigit }
}
