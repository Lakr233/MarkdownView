import Foundation

@inline(__always)
func u16(_ scalar: Unicode.Scalar) -> UInt16 { UInt16(scalar.value) }

/// Hand-written UTF-16 matchers matching the reference math regexes over
/// `NSString` ranges (verified by `MathDelimiterScannerTests`).
enum MathDelimiterScanner {
    struct Match: Equatable {
        let range: NSRange
        let contentRange: NSRange
    }

    static func delimitedMath(in units: [UInt16]) -> [Match] {
        var matches: [Match] = []
        var dollars = CloserSlot(), bs2Bracket = CloserSlot(), bs2Paren = CloserSlot(), bsBracket = CloserSlot()
        let dollar = u16("$"), bs = u16("\\"), openB = u16("["), closeB = u16("]")
        let openP = u16("("), closeP = u16(")"), bt = u16("`")
        var i = 0
        while i + 1 < units.count {
            let match: Match? = switch (units[i], units[i + 1]) {
            case (dollar, dollar):
                dollars.next(dollar, dollar, from: i + 2, in: units).map { Match(i, i + 2, $0, 2) }
            case (bs, bs) where i + 2 < units.count && units[i + 2] == openB:
                bs2Bracket.next(bs, bs, closeB, from: i + 3, in: units).map { Match(i, i + 3, $0, 3) }
            case (bs, bs) where i + 2 < units.count && units[i + 2] == openP:
                bs2Paren.next(bs, bs, closeP, from: i + 3, in: units).map { Match(i, i + 3, $0, 3) }
            case (bs, openB):
                bsBracket.next(bs, closeB, from: i + 2, in: units).map { Match(i, i + 2, $0, 2) }
            case (bs, openP):
                parenCloser(from: i + 2, allowEmpty: true, stopOn: bt, in: units).map { Match(i, i + 2, $0, 2) }
            default: nil
            }
            if let match { matches.append(match); i = match.range.location + match.range.length } else { i += 1 }
        }
        return matches
    }

    static func inlineMath(in units: [UInt16]) -> [Match] {
        var matches: [Match] = [], i = 0
        while i + 1 < units.count {
            let match: Match? = switch units[i] {
            case u16("\\") where units[i + 1] == u16("("):
                parenCloser(from: i + 2, allowEmpty: false, stopOn: u16("\r"), in: units).map { Match(i, i + 2, $0, 2) }
            case u16("$"):
                inlineDollarCloser(opener: i, in: units).map { Match(i, i + 1, $0, 1) }
            default: nil
            }
            if let match { matches.append(match); i = match.range.location + match.range.length } else { i += 1 }
        }
        return matches
    }
}

private extension MathDelimiterScanner.Match {
    init(_ start: Int, _ contentStart: Int, _ contentEnd: Int, _ closerLength: Int) {
        range = NSRange(location: start, length: contentEnd + closerLength - start)
        contentRange = NSRange(location: contentStart, length: contentEnd - contentStart)
    }
}

private struct CloserSlot {
    private var start = Int.max
    private var found: Int?

    mutating func next(_ a: UInt16, _ b: UInt16, _ c: UInt16 = 0, from pos: Int, in units: [UInt16]) -> Int? {
        if start <= pos {
            guard let found else { return nil }
            if found >= pos { return found }
        }
        let last = units.count - (c == 0 ? 2 : 3)
        var i = pos, hit: Int?
        while i <= last {
            if units[i] == a, units[i + 1] == b, c == 0 || units[i + 2] == c { hit = i; break }
            i += 1
        }
        start = pos; found = hit
        return hit
    }
}

private func parenCloser(from start: Int, allowEmpty: Bool, stopOn forbidden: UInt16, in units: [UInt16]) -> Int? {
    var i = start
    while i + 1 < units.count {
        if allowEmpty || i > start, units[i] == u16("\\"), units[i + 1] == u16(")") { return i }
        if units[i] == forbidden || units[i] == u16("\n") { return nil }
        i += 1
    }
    return nil
}

private func inlineDollarCloser(opener: Int, in units: [UInt16]) -> Int? {
    if let prev = scalar(endingAt: opener, in: units), prev == "$" || isRegexDigit(prev) { return nil }
    guard let first = scalar(startingAt: opener + 1, in: units), !isRegexWhitespace(first) else { return nil }
    var i = opener + 1
    while i < units.count {
        switch units[i] {
        case u16("\r"), u16("\n"): return nil
        case u16("$"):
            guard i > opener + 1, let last = scalar(endingAt: i, in: units), !isRegexWhitespace(last) else { return nil }
            if let next = scalar(startingAt: i + 1, in: units), isRegexDigit(next) { return nil }
            return i
        default: i += 1
        }
    }
    return nil
}

func isRegexDigit(_ scalar: Unicode.Scalar) -> Bool { scalar.properties.generalCategory == .decimalNumber }
func isRegexWhitespace(_ scalar: Unicode.Scalar) -> Bool { scalar.properties.isWhitespace }

private func scalar(endingAt index: Int, in units: [UInt16]) -> Unicode.Scalar? {
    guard index > 0 else { return nil }
    let unit = units[index - 1]
    if UTF16.isTrailSurrogate(unit), index >= 2, UTF16.isLeadSurrogate(units[index - 2]) {
        return UTF16.decode(UTF16.EncodedScalar([units[index - 2], unit]))
    }
    return Unicode.Scalar(unit) ?? "\u{FFFD}"
}

private func scalar(startingAt index: Int, in units: [UInt16]) -> Unicode.Scalar? {
    guard index < units.count else { return nil }
    let unit = units[index]
    if UTF16.isLeadSurrogate(unit), index + 1 < units.count, UTF16.isTrailSurrogate(units[index + 1]) {
        return UTF16.decode(UTF16.EncodedScalar([unit, units[index + 1]]))
    }
    return Unicode.Scalar(unit) ?? "\u{FFFD}"
}
