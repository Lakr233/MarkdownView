import Foundation

@inline(__always)
private func b(_ scalar: Unicode.Scalar) -> UInt8 { UInt8(scalar.value) }

/// Computes ``MarkdownParser/StreamingTail`` for a document's UTF-8 bytes.
struct StreamingTailScanner {
    let bytes: UnsafeBufferPointer<UInt8>

    private var count: Int { bytes.count }
    private var unchanged: (keep: Int, suffix: String) { (count, "") }

    func repair() -> (keep: Int, suffix: String) {
        guard count > 0 else { return unchanged }
        var openFence: (ch: UInt8, len: Int, lineStart: Int)?
        var doubleDollarCount = 0, tailIsIndentedCode = false, inList = false
        var tailLines: [Range<Int>] = [], lastLine = 0 ..< 0, lineStart = 0

        while lineStart < count {
            let lineEnd = skip(from: lineStart, before: count) { $0 != b("\n") }
            let line = lineStart ..< lineEnd
            lastLine = line; lineStart = lineEnd + 1

            if let fence = openFence {
                let content = contentStart(line), run = runLength(of: fence.ch, from: content, before: line.upperBound)
                if run >= fence.len, bytes[content + run ..< line.upperBound].allSatisfy(\.isLineSpace) {
                    openFence = nil; tailLines.removeAll(keepingCapacity: true)
                }
                continue
            }
            if bytes[line].allSatisfy(\.isLineSpace) { tailLines.removeAll(keepingCapacity: true); continue }
            let indent = leadingColumns(line)
            let afterQuotes = skip(from: line.lowerBound, before: line.upperBound) { $0.isSpaceOrTab || $0 == b(">") }
            if afterQuotes < line.upperBound, listMarkerEnd(at: afterQuotes, in: line) != nil { inList = true }
            else if indent < 2, tailLines.isEmpty { inList = false }
            if inList || indent < 4, let fence = openingFence(line, content: contentStart(line)) {
                openFence = fence; tailLines.removeAll(keepingCapacity: true); continue
            }
            if tailLines.isEmpty { tailIsIndentedCode = !inList && indent >= 4 }
            var i = line.lowerBound
            while i + 1 < line.upperBound {
                if bytes[i] == b("\\") { i += 2 }
                else if bytes[i] == b("$"), bytes[i + 1] == b("$") { doubleDollarCount += 1; i += 2 }
                else { i += 1 }
            }
            tailLines.append(line)
        }

        let endsWithNewline = bytes[count - 1] == b("\n")
        if let fence = openFence {
            guard !endsWithNewline else { return unchanged }
            if fence.lineStart == lastLine.lowerBound { return (lastLine.lowerBound, "") }
            let content = contentStart(lastLine), run = runLength(of: fence.ch, from: content, before: lastLine.upperBound)
            return run > 0 && content + run == lastLine.upperBound ? (lastLine.lowerBound, "") : unchanged
        }
        guard doubleDollarCount % 2 == 0, !tailLines.isEmpty, !tailIsIndentedCode else { return unchanged }

        let headerIndex = endsWithNewline ? tailLines.count - 1 : tailLines.count - 2
        if headerIndex == 0 || (headerIndex == 1 && isATXHeading(tailLines[0])),
           let cells = pipeRowCellCount(tailLines[headerIndex]), !isDelimiterRow(tailLines[headerIndex])
        {
            let row = "|" + String(repeating: " --- |", count: cells)
            if endsWithNewline { return (count, row) }
            let last = tailLines[tailLines.count - 1]
            if isDelimiterRow(last) { return (last.lowerBound, row) }
        }
        guard !endsWithNewline else { return unchanged }

        var keep = count
        if let last = tailLines.last, isMarkerOnly(last) {
            keep = last.lowerBound; tailLines.removeLast()
            guard !tailLines.isEmpty else { return (keep, "") }
        }
        let scopeStart = tailLines.last(where: startsBlock)?.lowerBound ?? tailLines[0].lowerBound
        let scopeEnd = trimEnd(from: scopeStart, to: keep, while: \.isWhitespace)
        let finalLine = tailLines[tailLines.count - 1]
        return repairInline(in: scopeStart ..< scopeEnd, lastLineStart: finalLine.lowerBound, isTableRow: pipeRowCellCount(finalLine) != nil) ?? (keep, "")
    }

    // MARK: - Block & Line Helpers

    private func openingFence(_ line: Range<Int>, content: Int) -> (ch: UInt8, len: Int, lineStart: Int)? {
        guard content < line.upperBound else { return nil }
        let ch = bytes[content]
        guard ch == b("`") || ch == b("~") else { return nil }
        let run = runLength(of: ch, from: content, before: line.upperBound)
        guard run >= 3, ch != b("`") || !bytes[content + run ..< line.upperBound].contains(b("`")) else { return nil }
        return (ch, run, line.lowerBound)
    }

    private func pipeRowCellCount(_ line: Range<Int>) -> Int? {
        let first = skip(from: line.lowerBound, before: line.upperBound) { $0 == b(" ") }
        guard first < line.upperBound, bytes[first] == b("|") else { return nil }
        var pipes = 0, i = first
        while i < line.upperBound {
            if bytes[i] == b("\\") { i += 2; continue }
            if bytes[i] == b("|") { pipes += 1 }
            i += 1
        }
        let end = trimEnd(from: first, to: line.upperBound, while: \.isLineSpace)
        let cells = end > first && bytes[end - 1] == b("|") ? pipes - 1 : pipes
        return cells > 0 ? cells : nil
    }

    private func isDelimiterRow(_ line: Range<Int>) -> Bool {
        var sawMarker = false
        for i in line {
            let ch = bytes[i]
            if ch == b("-") || ch == b("|") { sawMarker = true }
            else if ch != b(":"), !ch.isLineSpace { return false }
        }
        return sawMarker
    }

    private func leadingColumns(_ line: Range<Int>) -> Int {
        var cols = 0
        for i in line {
            if bytes[i] == b(" ") { cols += 1 }
            else if bytes[i] == b("\t") { cols += 4 - cols % 4 }
            else { break }
        }
        return cols
    }

    private func contentStart(_ line: Range<Int>) -> Int {
        var i = line.lowerBound
        while i < line.upperBound {
            if bytes[i].isSpaceOrTab || bytes[i] == b(">") { i += 1 }
            else if let next = listMarkerEnd(at: i, in: line) { i = next }
            else { break }
        }
        return i
    }

    private func listMarkerEnd(at index: Int, in line: Range<Int>) -> Int? {
        let ch = bytes[index]
        if ch == b("-") || ch == b("+") || ch == b("*") {
            return index + 1 < line.upperBound && bytes[index + 1].isSpaceOrTab ? index + 2 : nil
        }
        guard ch.isDigit else { return nil }
        let end = skip(from: index, before: min(index + 9, line.upperBound), while: \.isDigit)
        guard end + 1 < line.upperBound, bytes[end] == b(".") || bytes[end] == b(")"), bytes[end + 1].isSpaceOrTab else { return nil }
        return end + 2
    }

    private func isATXHeading(_ line: Range<Int>) -> Bool {
        let i = skip(from: line.lowerBound, before: line.upperBound) { $0 == b(" ") }
        let run = runLength(of: b("#"), from: i, before: line.upperBound)
        return (1 ... 6).contains(run) && (i + run == line.upperBound || bytes[i + run].isSpaceOrTab)
    }

    private func startsBlock(_ line: Range<Int>) -> Bool {
        contentStart(line) != skip(from: line.lowerBound, before: line.upperBound, while: \.isSpaceOrTab)
            || isATXHeading(line) || pipeRowCellCount(line) != nil
    }

    private func isMarkerOnly(_ line: Range<Int>) -> Bool {
        guard !bytes[line].allSatisfy(\.isLineSpace) else { return false }
        var i = line.lowerBound, sawMarker = false
        while i < line.upperBound {
            let ch = bytes[i]
            if ch.isLineSpace { i += 1; continue }
            if ch.isBlockMarker { sawMarker = true; i += 1; continue }
            if (ch == b("x") || ch == b("X")), i > line.lowerBound, bytes[i - 1] == b("[") { i += 1; continue }
            if ch.isDigit {
                let end = skip(from: i, before: line.upperBound, while: \.isDigit)
                guard end - i <= 9 else { return false }
                if end == line.upperBound {
                    guard i == skip(from: line.lowerBound, before: line.upperBound, while: \.isSpaceOrTab) else { return false }
                } else if bytes[end] != b("."), bytes[end] != b(")") { return false }
                sawMarker = true; i = min(end + 1, line.upperBound); continue
            }
            return false
        }
        return sawMarker
    }

    // MARK: - Inlines

    private enum Opener {
        case delimiter(character: UInt8, count: Int, position: Int)
        case bracket(position: Int, isImage: Bool)
    }

    private func repairInline(in scope: Range<Int>, lastLineStart: Int, isTableRow: Bool) -> (keep: Int, suffix: String)? {
        let end = scope.upperBound
        var stack: [Opener] = [], keep = end, closer = "", index = scope.lowerBound

        scan: while index < end {
            let ch = bytes[index]
            switch ch {
            case b("|") where isTableRow:
                stack.removeAll(); index += 1
            case b("\\"):
                guard index + 1 < end else { keep = index; break scan }
                var next = index + 1
                if bytes[next] == b("\\"), next + 1 < end, bytes[next + 1] == b("(") || bytes[next + 1] == b("[") { next += 1 }
                let opened = bytes[next]
                if opened == b("(") || opened == b("[") {
                    guard let close = find(b("\\"), then: opened == b("(") ? b(")") : b("]"), from: next + 1, before: end) else { break scan }
                    index = close + 2; continue
                }
                index += 2
            case b("$"):
                if index + 1 < end, bytes[index + 1] == b("$") {
                    guard let close = find(b("$"), then: b("$"), from: index + 2, before: end) else { break scan }
                    index = close + 2; continue
                }
                guard index + 1 < end, !bytes[index + 1].isDigit, !bytes[index + 1].isWhitespace,
                      index == scope.lowerBound || !bytes[index - 1].isDigit
                else { index += 1; continue }
                guard let close = inlineMathClose(after: index, before: end) else { break scan }
                index = close + 1
            case b("`"):
                let run = runLength(of: ch, from: index, before: end)
                if let close = findRun(of: ch, length: run, from: index + run, before: end) { index = close + run; continue }
                if index + run == end, index >= lastLineStart { keep = index; break scan }
                guard index >= lastLineStart, !bytes[index + run].isWhitespace else { index += run; continue }
                closer = String(repeating: "`", count: run); break scan
            case b("*"), b("_"), b("~"):
                let run = runLength(of: ch, from: index, before: end), start = index
                index += run
                let before = characterClass(before: start, scopeStart: scope.lowerBound)
                guard index < end else {
                    if before != .whitespace, closeDelimiter(ch, run: run, in: &stack) { continue }
                    if before != .other, start >= lastLineStart { keep = start; break scan }
                    continue
                }
                if ch == b("~"), run != 2 { continue }
                let after = characterClass(at: index)
                let left = after != .whitespace && (after != .punctuation || before != .other)
                let right = before != .whitespace && (before != .punctuation || after != .other)
                let canOpen = ch == b("_") ? left && (!right || before == .punctuation) : left
                let canClose = ch == b("_") ? right && (!left || after == .punctuation) : right
                if canClose, closeDelimiter(ch, run: run, in: &stack) { continue }
                guard canOpen, start >= lastLineStart, speculates(after: index, runStart: start, scopeStart: scope.lowerBound) else { continue }
                stack.append(.delimiter(character: ch, count: min(run, 3), position: start))
            case b("!") where index + 1 < end && bytes[index + 1] == b("["):
                stack.append(.bracket(position: index, isImage: true)); index += 2
            case b("["):
                stack.append(.bracket(position: index, isImage: false)); index += 1
            case b("]"):
                guard let opener = stack.lastIndex(where: { if case .bracket = $0 { true } else { false } }),
                      case let .bracket(start, isImage) = stack[opener]
                else { index += 1; continue }
                if isImage, index + 1 == end, start >= lastLineStart { keep = start; break scan }
                guard index + 1 < end, bytes[index + 1] == b("(") else { stack.remove(at: opener); index += 1; continue }
                stack.removeSubrange(opener...)
                let dest = scanDestination(from: index + 1, before: end)
                if let close = dest.end { index = close + 1 } else {
                    if isImage, start >= lastLineStart { keep = start } else { closer = dest.closer }
                    break scan
                }
            case b("<"):
                if heldBackTag(at: index, end: end, lastLineStart: lastLineStart) { keep = index; break scan }
                index += 1
            case b("&"):
                let afterHash = index + 1 < end && bytes[index + 1] == b("#") ? index + 2 : index + 1
                let entityEnd = skip(from: afterHash, before: end, while: \.isASCIIAlphanumeric)
                if entityEnd == end, entityEnd - index > 1, entityEnd - index <= 32,
                   index >= lastLineStart, characterClass(before: index, scopeStart: scope.lowerBound) != .other
                { keep = index; break scan }
                index = max(entityEnd, index + 1)
            default: index += 1
            }
        }

        let scanKeep = keep
        for opener in stack.reversed() {
            switch opener {
            case let .delimiter(character, count, pos) where pos < scanKeep && pos >= lastLineStart:
                let contentEnd = trimEnd(from: pos + count, to: keep, while: \.isSpaceOrTab)
                if closer.isEmpty {
                    if contentEnd <= pos + count { keep = pos; continue }
                    keep = contentEnd
                }
                closer += String(repeating: String(UnicodeScalar(character)), count: count)
            case let .bracket(pos, isImage: true) where pos < scanKeep && pos >= lastLineStart:
                keep = pos; closer = ""
            default: break
            }
        }
        if closer.isEmpty { keep = trimEnd(from: scope.lowerBound, to: keep, while: \.isSpaceOrTab) }
        return keep < end || !closer.isEmpty ? (keep, closer) : nil
    }

    @discardableResult
    private func closeDelimiter(_ character: UInt8, run: Int, in stack: inout [Opener]) -> Bool {
        guard let opener = stack.lastIndex(where: {
            if case let .delimiter(ch, _, _) = $0 { ch == character } else { false }
        }), case let .delimiter(_, count, position) = stack[opener] else { return false }
        if run < count {
            stack.removeSubrange((opener + 1)...)
            stack[opener] = .delimiter(character: character, count: count - run, position: position)
        } else { stack.removeSubrange(opener...) }
        return true
    }

    private func speculates(after index: Int, runStart: Int, scopeStart: Int) -> Bool {
        let next = bytes[index]
        guard next < 0x80 else { return characterClass(at: index) == .other }
        guard next.isASCIIAlphanumeric || next.isSpeculativeFollower else { return false }
        return !(next.isASCIIAlphanumeric && runStart > scopeStart && bytes[runStart - 1].isASCIIAlphanumeric)
    }

    // MARK: - Spans & Cursors

    @inline(__always)
    private func skip(from start: Int, before end: Int, while predicate: (UInt8) -> Bool) -> Int {
        var i = start; while i < end, predicate(bytes[i]) { i += 1 }; return i
    }

    @inline(__always)
    private func trimEnd(from start: Int, to end: Int, while predicate: (UInt8) -> Bool) -> Int {
        var i = end; while i > start, predicate(bytes[i - 1]) { i -= 1 }; return i
    }

    private func runLength(of byte: UInt8, from start: Int, before end: Int) -> Int {
        skip(from: start, before: end) { $0 == byte } - start
    }

    private func find(_ first: UInt8, then second: UInt8, from start: Int, before end: Int) -> Int? {
        var i = start
        while i + 1 < end { if bytes[i] == first, bytes[i + 1] == second { return i }; i += 1 }
        return nil
    }

    private func findRun(of byte: UInt8, length: Int, from start: Int, before end: Int) -> Int? {
        var i = start
        while i < end {
            guard bytes[i] == byte else { i += 1; continue }
            let run = runLength(of: byte, from: i, before: end)
            if run == length { return i }
            i += run
        }
        return nil
    }

    private func inlineMathClose(after open: Int, before end: Int) -> Int? {
        var i = open + 2
        while i < end {
            let ch = bytes[i]
            if ch == b("\n") { return nil }
            if ch == b("$"), !bytes[i - 1].isWhitespace, i + 1 == end || !bytes[i + 1].isDigit { return i }
            i += 1
        }
        return nil
    }

    private func scanDestination(from open: Int, before end: Int) -> (end: Int?, closer: String) {
        var rawDepth = 0, unquotedDepth = 0, quotes = 0, i = open
        var angled = open + 1 < end && bytes[open + 1] == b("<")
        while i < end {
            switch bytes[i] {
            case b("\\"): i += 1
            case b("("): rawDepth += 1; if quotes % 2 == 0 { unquotedDepth += 1 }
            case b(")"):
                rawDepth -= 1
                if rawDepth == 0 { return (i, "") }
                if quotes % 2 == 0 { unquotedDepth -= 1 }
            case b("\""): quotes += 1
            case b(">"): angled = false
            default: break
            }
            i += 1
        }
        return (nil, (quotes % 2 == 1 ? "\"" : "") + (angled ? ">" : "") + String(repeating: ")", count: max(unquotedDepth, 1)))
    }

    private func heldBackTag(at index: Int, end: Int, lastLineStart: Int) -> Bool {
        guard index >= lastLineStart else { return false }
        guard index + 1 < end else { return true }
        let nameStart = bytes[index + 1] == b("/") ? index + 2 : index + 1
        let cursor = skip(from: nameStart, before: end) { $0.isASCIIAlphanumeric || $0 == b("-") }
        guard cursor > nameStart, bytes[nameStart].isASCIILetter else { return false }
        if cursor == end { return true }
        var sawEquals = false, sawSpace = false
        for i in cursor ..< end {
            switch bytes[i] {
            case b(">"): return false
            case b("="): sawEquals = true
            case b(" "), b("\t"): sawSpace = true
            default: break
            }
        }
        return bytes[cursor] == b(":") ? !sawSpace : (sawEquals && bytes[cursor].isSpaceOrTab)
    }

    // MARK: - Characters

    private enum CharacterClass { case whitespace, punctuation, other }

    private func characterClass(before index: Int, scopeStart: Int) -> CharacterClass {
        guard index > scopeStart else { return .whitespace }
        var start = index - 1
        while start > scopeStart, bytes[start] & 0xC0 == 0x80 { start -= 1 }
        return characterClass(at: start)
    }

    private func characterClass(at index: Int) -> CharacterClass {
        let byte = bytes[index]
        if byte < 0x80 { return byte.isWhitespace ? .whitespace : (byte.isASCIIAlphanumeric ? .other : .punctuation) }
        let length = byte >= 0xF0 ? 4 : byte >= 0xE0 ? 3 : byte >= 0xC0 ? 2 : 1
        guard index + length <= count else { return .other }
        var iterator = bytes[index ..< index + length].makeIterator(), decoder = UTF8()
        guard case let .scalarValue(scalar) = decoder.decode(&iterator) else { return .other }
        if scalar.properties.isWhitespace { return .whitespace }
        switch scalar.properties.generalCategory {
        case .connectorPunctuation, .dashPunctuation, .openPunctuation, .closePunctuation,
             .initialPunctuation, .finalPunctuation, .otherPunctuation: return .punctuation
        default: return .other
        }
    }
}

private extension UInt8 {
    var isSpaceOrTab: Bool { self == b(" ") || self == b("\t") }
    var isLineSpace: Bool { isSpaceOrTab || self == b("\r") }
    var isWhitespace: Bool { isLineSpace || self == b("\n") }
    var isDigit: Bool { self >= b("0") && self <= b("9") }
    var isASCIILetter: Bool { (self | 0x20) >= b("a") && (self | 0x20) <= b("z") }
    var isASCIIAlphanumeric: Bool { isDigit || isASCIILetter }

    var isBlockMarker: Bool {
        switch self {
        case b("#"), b("-"), b("="), b("*"), b("+"), b("_"), b(">"),
             b("|"), b("`"), b("~"), b(":"), b("["), b("]"): true
        default: false
        }
    }

    var isSpeculativeFollower: Bool {
        switch self {
        case b("`"), b("["), b("("), b("\""), b("'"): true
        default: false
        }
    }
}
