/// Single-pass approximate lexical syntax highlighter returning UTF-16 `NSRange` tokens.
enum SyntaxHighlighter {
    static func highlight(_ content: String, language info: String?) -> CodeHighlighter.HighlightMap {
        guard let language = SyntaxLanguage.named(info), !content.isEmpty else { return [:] }
        return Array(content.utf16).withUnsafeBufferPointer { buffer in
            var scanner = SyntaxScanner(units: buffer, language: language)
            scanner.scan()
            return scanner.map
        }
    }
}

private struct SyntaxScanner {
    let units: UnsafeBufferPointer<UInt16>
    let language: SyntaxLanguage
    private(set) var map: CodeHighlighter.HighlightMap = [:]
    private var index = 0, atLineStart = true, expectsDeclaredName = false

    // Explicit, because the private stored properties above make the implicit
    // memberwise initializer private on Swift 6.2 (Xcode 26) toolchains.
    init(units: UnsafeBufferPointer<UInt16>, language: SyntaxLanguage) {
        self.units = units
        self.language = language
    }

    mutating func scan() {
        switch language.mode { case .code: scanCode(); case .markup: scanMarkup(); case .diff: scanDiff() }
    }

    private mutating func scanCode() {
        let count = units.count
        while index < count {
            let unit = units[index]
            if unit.isLineBreak { atLineStart = true; index += 1; continue }
            if unit.isSpace { index += 1; continue }
            let start = index, lineStart = atLineStart
            atLineStart = false

            if unit.startsIdentifier { scanWord(); continue }
            expectsDeclaredName = false

            if language.has(.variables), unit == .dollar, let end = variableEnd(from: start) {
                mark(start, end, .variable)
            } else if !language.blockOpen.isEmpty, matches(language.blockOpen, at: start) {
                mark(start, find(language.blockClose, from: start + language.blockOpen.count).map { $0 + language.blockClose.count } ?? count, .comment)
            } else if startsLineComment(at: start) {
                mark(start, lineEnd(from: start), .comment)
            } else if language.has(.tripleQuotes), unit == .doubleQuote || unit == .singleQuote,
                      start + 2 < count, units[start + 1] == unit, units[start + 2] == unit
            {
                mark(start, find([unit, unit, unit], from: start + 3).map { $0 + 3 } ?? count, .string)
            } else if language.quotes.contains(unit), let end = stringEnd(from: start, quote: unit) {
                mark(start, end, isKey(before: end) ? .attribute : .string)
            } else if unit.isDigit {
                mark(start, numberEnd(from: start), .number)
            } else if language.has(.directives), unit == .hash, let end = directiveEnd(from: start, atLineStart: lineStart) {
                mark(start, end, .meta)
            } else if language.has(.annotations), unit == .at, start + 1 < count, units[start + 1].startsIdentifier {
                mark(start, identifierEnd(from: start + 1), .meta)
            } else {
                index = start + 1
            }
        }
    }

    private mutating func scanWord() {
        let start = index, end = identifierEnd(from: start)
        index = end
        let word = SyntaxWord(units, from: start, to: end, foldsCase: language.has(.foldsCase))
        if let word, language.keywords.contains(word) {
            mark(start, end, .keyword); expectsDeclaredName = language.declarations.contains(word); return
        }
        if expectsDeclaredName { expectsDeclaredName = false; mark(start, end, .number); return }
        if let word, language.types.contains(word) { mark(start, end, .type) }
        else if isKey(before: end) { mark(start, end, .attribute) }
        else if !language.has(.noCapitalizedTypes), units[start].isUppercase { mark(start, end, .type) }
    }

    private func identifierEnd(from start: Int) -> Int {
        var end = start + 1
        while end < units.count {
            let u = units[end]
            if u.continuesIdentifier { end += 1 }
            else if language.has(.hyphenatedWords), u == .hyphen, end + 1 < units.count, units[end + 1].continuesIdentifier { end += 2 }
            else { break }
        }
        return end
    }

    private func isKey(before end: Int) -> Bool {
        guard let sep = language.keySeparator else { return false }
        var cur = end
        while cur < units.count, units[cur].isSpace { cur += 1 }
        return cur < units.count && units[cur] == sep && (cur + 1 >= units.count || units[cur + 1] != sep)
    }

    private func startsLineComment(at start: Int) -> Bool {
        language.lineComments.contains { prefix in
            matches(prefix, at: start) && !(prefix == [.hash] && start > 0 && (units[start - 1].continuesIdentifier || units[start - 1] == .dollar))
        }
    }

    private func stringEnd(from start: Int, quote: UInt16) -> Int? {
        let count = units.count
        if quote == .singleQuote, language.has(.singleQuoteIsCharacter) {
            guard start + 2 < count else { return nil }
            if units[start + 1] != .backslash { return units[start + 2] == .singleQuote ? start + 3 : nil }
            var cur = start + 2
            while cur < min(count, start + 12) {
                if units[cur] == .singleQuote { return cur + 1 }
                if units[cur].isLineBreak { return nil }
                cur += 1
            }
            return nil
        }
        let multiline = language.multilineQuotes.contains(quote)
        var cur = start + 1
        while cur < count {
            let u = units[cur]
            if u == .backslash { cur += 2; continue }
            if u == quote { return cur + 1 }
            if u.isLineBreak, !multiline { return nil }
            cur += 1
        }
        return multiline ? count : nil
    }

    private func numberEnd(from start: Int) -> Int {
        let count = units.count, isHex = start + 1 < count && units[start] == 0x30 && (units[start + 1] | 0x20) == 0x78
        var end = start + 1
        while end < count {
            let u = units[end]
            if u.continuesIdentifier, u < 0x80 { end += 1 }
            else if u == .period, end + 1 < count, units[end + 1].isDigit { end += 1 }
            else if (u == .plus || u == .hyphen), (units[end - 1] | 0x20) == 0x65, end + 1 < count, units[end + 1].isDigit, !isHex { end += 1 }
            else { break }
        }
        return end
    }

    private func directiveEnd(from start: Int, atLineStart: Bool) -> Int? {
        let count = units.count
        var cur = start + 1
        if cur < count, units[cur] == .exclamation { cur += 1 }
        if cur < count, units[cur] == 0x5B {
            let line = lineEnd(from: cur); var depth = 0
            while cur < line {
                if units[cur] == 0x5B { depth += 1 }; if units[cur] == 0x5D { depth -= 1 }; cur += 1
                if depth == 0 { return cur }
            }
            return line
        }
        if atLineStart { while cur < count, units[cur].isSpace { cur += 1 } }
        return cur < count && units[cur].isLetter ? identifierEnd(from: cur) : nil
    }

    private func variableEnd(from start: Int) -> Int? {
        guard start + 1 < units.count else { return nil }
        let next = units[start + 1]
        if next == .openBrace {
            let line = lineEnd(from: start)
            for cur in (start + 2) ..< line where units[cur] == .closeBrace { return cur + 1 }
            return nil
        }
        if next.startsIdentifier, next < 0x80 { return identifierEnd(from: start + 1) }
        return (next.isDigit || next == .at || next == .hash || next == .question || next == .exclamation || next == .dollar || next == 0x2A) ? start + 2 : nil
    }

    private static let markupCommentOpen = Array("<!--".utf16), markupCommentClose = Array("-->".utf16)

    private mutating func scanMarkup() {
        let count = units.count; var insideTag = false
        while index < count {
            let start = index, u = units[start]
            if matches(Self.markupCommentOpen, at: start) {
                mark(start, find(Self.markupCommentClose, from: start + 4).map { $0 + 3 } ?? count, .comment); continue
            }
            if !insideTag {
                if u == .lessThan, start + 1 < count {
                    var cur = start + 1; let next = units[cur]
                    if next == .question || next == .exclamation {
                        mark(start, find([.greaterThan], from: cur).map { $0 + 1 } ?? lineEnd(from: cur), .meta); continue
                    }
                    if next == .slash { cur += 1 }
                    if cur < count, units[cur].startsIdentifier {
                        let end = markupNameEnd(from: cur)
                        mark(cur, end, .keyword); insideTag = true; index = end; continue
                    }
                }
                index = start + 1
            } else if u == .greaterThan {
                insideTag = false; index = start + 1
            } else if u == .doubleQuote || u == .singleQuote {
                mark(start, find([u], from: start + 1).map { $0 + 1 } ?? count, .string)
            } else if u.startsIdentifier {
                mark(start, markupNameEnd(from: start), .attribute)
            } else {
                index = start + 1
            }
        }
    }

    private func markupNameEnd(from start: Int) -> Int {
        var end = start + 1
        while end < units.count {
            let u = units[end]
            guard u.continuesIdentifier || u == .hyphen || u == .colon || u == .period else { break }
            end += 1
        }
        return end
    }

    private mutating func scanDiff() {
        let count = units.count
        while index < count {
            let start = index, end = lineEnd(from: start)
            switch units[start] {
            case .plus: mark(start, end, .comment)
            case .hyphen: mark(start, end, .string)
            case .at: mark(start, end, .meta)
            default: break
            }
            index = end
            while index < count, units[index].isLineBreak { index += 1 }
        }
    }

    private mutating func mark(_ start: Int, _ end: Int, _ token: SyntaxToken) {
        index = max(index, end)
        if end > start { map[NSRange(location: start, length: end - start)] = token }
    }

    private func matches(_ pattern: [UInt16], at start: Int) -> Bool {
        guard start + pattern.count <= units.count else { return false }
        for offset in 0 ..< pattern.count where units[start + offset] != pattern[offset] { return false }
        return true
    }

    private func find(_ pattern: [UInt16], from start: Int) -> Int? {
        guard let first = pattern.first else { return nil }
        var cur = start
        while cur + pattern.count <= units.count {
            if units[cur] == first, matches(pattern, at: cur) { return cur }
            cur += 1
        }
        return nil
    }

    private func lineEnd(from start: Int) -> Int {
        var cur = start
        while cur < units.count, !units[cur].isLineBreak { cur += 1 }
        return cur
    }
}
