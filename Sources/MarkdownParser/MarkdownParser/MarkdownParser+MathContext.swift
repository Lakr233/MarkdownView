import Foundation

private let backtickCharacterSet = CharacterSet(charactersIn: "`")

struct MathTriggerScan {
    let mayContainDelimitedMath: Bool
    let mayContainInlineMath: Bool
}

func scanMathTriggers(in text: String) -> MathTriggerScan {
    @inline(__always)
    func scan<S: Sequence<UInt8>>(_ bytes: S) -> MathTriggerScan {
        var hasDelimited = false, hasInline = false, prev: UInt8 = 0
        for byte in bytes {
            if byte == UInt8(ascii: "$") {
                hasInline = true
                if prev == UInt8(ascii: "$") || hasDelimited { hasDelimited = true; break }
            } else if prev == UInt8(ascii: "\\") {
                if byte == UInt8(ascii: "(") { hasDelimited = true; hasInline = true; break }
                if byte == UInt8(ascii: "[") { hasDelimited = true; if hasInline { break } }
            }
            prev = byte
        }
        return MathTriggerScan(mayContainDelimitedMath: hasDelimited, mayContainInlineMath: hasInline)
    }
    return text.utf8.withContiguousStorageIfAvailable(scan) ?? scan(text.utf8)
}

private func containerPrefixEnd(in units: [UInt16], from start: Int) -> Int {
    func isSpaceOrEnd(_ i: Int) -> Bool {
        i >= units.count || units[i] == u16(" ") || units[i] == u16("\t") || units[i] == u16("\r") || units[i] == u16("\n")
    }
    let digits = u16("0") ... u16("9")
    var i = start
    while i < units.count {
        switch units[i] {
        case u16(" "), u16("\t"), u16(">"): i += 1
        case u16("-"), u16("*"), u16("+"):
            guard isSpaceOrEnd(i + 1) else { return i }
            i += 1
        case digits:
            var end = i
            while end < units.count, digits.contains(units[end]) { end += 1 }
            guard end < units.count, units[end] == u16(".") || units[end] == u16(")"), isSpaceOrEnd(end + 1) else { return i }
            i = end + 1
        default: return i
        }
    }
    return i
}

private func backtickDelimitedRanges(in units: [UInt16]) -> [NSRange] {
    let bt = u16("`")
    guard units.contains(bt) else { return [] }
    var runs: [(range: NSRange, chunk: Int, isFence: Bool)] = []
    var chunk = 0, lineHasContent = false, i = containerPrefixEnd(in: units, from: 0)
    while i < units.count {
        let u = units[i]
        if u == bt {
            var end = i + 1
            while end < units.count, units[end] == bt { end += 1 }
            runs.append((NSRange(location: i, length: end - i), chunk, !lineHasContent && end - i >= 3))
            lineHasContent = true; i = end
        } else if u == u16("\n") {
            if !lineHasContent { chunk += 1 }
            lineHasContent = false; i = containerPrefixEnd(in: units, from: i + 1)
        } else {
            if u != u16(" "), u != u16("\t"), u != u16("\r") { lineHasContent = true }
            i += 1
        }
    }

    var ranges: [NSRange] = [], open = 0
    while open < runs.count {
        let opener = runs[open]
        if let close = runs[(open + 1)...]
            .prefix(while: { opener.isFence || $0.chunk == opener.chunk })
            .firstIndex(where: { $0.range.length == opener.range.length })
        {
            let c = runs[close].range
            ranges.append(NSRange(location: opener.range.location, length: c.location + c.length - opener.range.location))
            open = close + 1
        } else {
            open += 1
        }
    }
    return ranges
}

private func endsInUnescapedBacktick(_ units: [UInt16], before location: Int) -> Bool {
    var i = location
    while i > 0, units[i - 1] == u16("`") { i -= 1 }
    let run = location - i
    guard run > 0 else { return false }
    var backslashes = 0
    while i > 0, units[i - 1] == u16("\\") { i -= 1; backslashes += 1 }
    return run - backslashes % 2 > 0
}

private struct UTF16Slicer {
    let text: String
    private var index: String.Index
    private var offset = 0

    init(_ text: String) { self.text = text; index = text.startIndex }

    mutating func index(at target: Int) -> String.Index {
        index = text.utf16.index(index, offsetBy: target - offset)
        offset = target
        return index
    }

    mutating func slice(_ range: Range<Int>) -> Substring {
        let start = index(at: range.lowerBound)
        return Substring(text.unicodeScalars[start ..< index(at: range.upperBound)])
    }

    mutating func slice(_ range: NSRange) -> Substring {
        slice(range.location ..< range.location + range.length)
    }
}

public extension MarkdownParser {
    enum ReplacementContentType: String { case unknown, math }

    static func replacementText(for contentType: String, identifier: String) -> String {
        "`md://content?type=\(contentType)&identifier=\(identifier)`"
    }

    static func replacementText(for contentType: ReplacementContentType, identifier: String) -> String {
        replacementText(for: contentType.rawValue, identifier: identifier)
    }

    static func typeForReplacementText(_ text: String, allowEnclosingCharacterMismatch: Bool = true) -> ReplacementContentType {
        replacementQueryItem("type", in: text, allowEnclosingCharacterMismatch: allowEnclosingCharacterMismatch)
            .flatMap(ReplacementContentType.init(rawValue:)) ?? .unknown
    }

    static func identifierForReplacementText(_ text: String, allowEnclosingCharacterMismatch: Bool = true) -> String? {
        replacementQueryItem("identifier", in: text, allowEnclosingCharacterMismatch: allowEnclosingCharacterMismatch)
    }

    private static func replacementQueryItem(_ name: String, in text: String, allowEnclosingCharacterMismatch: Bool) -> String? {
        if !allowEnclosingCharacterMismatch, !(text.hasPrefix("`") && text.hasSuffix("`")) { return nil }
        let trimmed = text.trimmingCharacters(in: backtickCharacterSet)
        guard trimmed.hasPrefix("md://content?"), let comps = URLComponents(string: trimmed) else { return nil }
        return comps.queryItems?.first(where: { $0.name == name })?.value
    }

    final class MathContext {
        private var sourceContents: [Int: String] = [:]
        private var paddedPlaceholders: [Int: String] = [:]
        public fileprivate(set) var contents: [Int: String] = [:]

        init() {}

        func process(_ document: String) -> String? {
            let units = Array(document.utf16)
            var scanned = MathDelimiterScanner.delimitedMath(in: units)
            guard !scanned.isEmpty else { return nil }
            let literalRanges = backtickDelimitedRanges(in: units)
            scanned.removeAll { match in literalRanges.contains { NSIntersectionRange($0, match.range).length > 0 } }
            guard !scanned.isEmpty else { return nil }

            var slicer = UTF16Slicer(document), result = "", lastEnd = 0
            result.reserveCapacity(document.utf8.count)
            for match in scanned {
                let start = match.range.location, end = start + match.range.length
                if start > lastEnd { result += slicer.slice(lastEnd ..< start) }
                let srcStart = slicer.index(at: start)
                let content = String(slicer.slice(match.contentRange))
                let source = String(document.unicodeScalars[srcStart ..< slicer.index(at: end)])

                let spaceBefore = (start == lastEnd && lastEnd > 0) || endsInUnescapedBacktick(units, before: start)
                let spaceAfter = end < units.count && units[end] == u16("`")
                let placeholder = register(content: content, source: source)
                let inserted = (spaceBefore ? " " : "") + placeholder + (spaceAfter ? " " : "")
                if spaceBefore || spaceAfter { paddedPlaceholders[contents.count - 1] = inserted }
                result += inserted
                lastEnd = end
            }
            if lastEnd < units.count { result += slicer.slice(lastEnd ..< units.count) }
            return result
        }

        func register(content: String, source: String? = nil) -> String {
            let id = contents.count
            contents[id] = content
            sourceContents[id] = source
            return MarkdownParser.replacementText(for: .math, identifier: String(id))
        }

        func inlineNode(forReplacementText text: String) -> MarkdownInlineNode? {
            guard !contents.isEmpty, text.utf8Contains("md://content?") else { return nil }
            let id = Self.placeholderIdentifier(in: text)
                ?? (MarkdownParser.typeForReplacementText(text) == .math ? MarkdownParser.identifierForReplacementText(text) : nil)
            guard let id, let value = Int(id), let content = contents[value] else { return nil }
            return .math(content: content, replacementIdentifier: MarkdownParser.replacementText(for: .math, identifier: id))
        }

        private static func placeholderIdentifier(in text: String) -> String? {
            let prefix = "md://content?type=math&identifier=".utf8, utf8 = text.utf8
            guard utf8.count > prefix.count, utf8.starts(with: prefix) else { return nil }
            let digits = utf8.dropFirst(prefix.count)
            return digits.allSatisfy({ $0 >= UInt8(ascii: "0") && $0 <= UInt8(ascii: "9") }) ? String(digits) : nil
        }

        func restore(content: String) -> String {
            guard content.utf8Contains("md://content?type=math") else { return content }
            var out = content
            for id in 0 ..< contents.count {
                guard let value = contents[id] else { continue }
                let source = sourceContents[id] ?? value
                if let padded = paddedPlaceholders[id] { out = out.replacingOccurrences(of: padded, with: source) }
                out = out.replacingOccurrences(of: MarkdownParser.replacementText(for: .math, identifier: String(id)), with: source)
            }
            return out
        }
    }
}

extension MarkdownParser {
    func restoreCodeBlocks(in nodes: [MarkdownBlockNode], mathContext: MathContext) -> [MarkdownBlockNode] {
        guard !mathContext.contents.isEmpty,
              nodes.containsBlock(where: {
                  if case let .codeBlock(_, content) = $0 { content.utf8Contains("md://content?type=math") } else { false }
              })
        else { return nodes }
        return nodes.rewrite { (node: MarkdownBlockNode) in
            guard case let .codeBlock(language, content) = node else { return [node] }
            return [.codeBlock(fenceInfo: language, content: mathContext.restore(content: content))]
        }
    }

    func finalizeMathBlocks(_ nodes: [MarkdownBlockNode], mathContext: MathContext) -> [MarkdownBlockNode] {
        if mathContext.contents.isEmpty, !nodes.containsBlock(where: { block in
            switch block {
            case let .paragraph(content), let .heading(_, content):
                content.containsText { scanMathTriggers(in: $0).mayContainInlineMath }
            case let .table(_, rows):
                rows.contains { $0.cells.contains { $0.content.containsText { scanMathTriggers(in: $0).mayContainInlineMath } } }
            default: false
            }
        }) { return nodes }

        let inlineFinalized = nodes.rewrite { (node: MarkdownInlineNode) -> [MarkdownInlineNode] in
            switch node {
            case let .text(text): processInlineMath(in: text, mathContext: mathContext)
            case let .code(content):
                mathContext.inlineNode(forReplacementText: content).map { [$0] } ?? [.code(mathContext.restore(content: content))]
            default: [node]
            }
        }
        return restoreCodeBlocks(in: inlineFinalized, mathContext: mathContext)
    }

    private func processInlineMath(in text: String, mathContext: MathContext) -> [MarkdownInlineNode] {
        guard scanMathTriggers(in: text).mayContainInlineMath else { return [.text(text)] }
        let units = Array(text.utf16), scanned = MathDelimiterScanner.inlineMath(in: units)
        guard !scanned.isEmpty else { return [.text(text)] }

        var slicer = UTF16Slicer(text), result: [MarkdownInlineNode] = [], lastEnd = 0
        for match in scanned {
            let start = match.range.location
            if start > lastEnd {
                let before = String(slicer.slice(lastEnd ..< start))
                if !before.isEmpty { result.append(.text(before)) }
            }
            let content = String(slicer.slice(match.contentRange))
            result.append(.math(content: content, replacementIdentifier: mathContext.register(content: content)))
            lastEnd = start + match.range.length
        }
        if lastEnd < units.count {
            let remaining = String(slicer.slice(lastEnd ..< units.count))
            if !remaining.isEmpty { result.append(.text(remaining)) }
        }
        return result
    }
}

extension [MarkdownBlockNode] {
    func containsBlock(where predicate: (MarkdownBlockNode) -> Bool) -> Bool {
        contains { block in
            if predicate(block) { return true }
            switch block {
            case let .blockquote(children): return children.containsBlock(where: predicate)
            case let .bulletedList(_, items), let .numberedList(_, _, items): return items.contains { $0.children.containsBlock(where: predicate) }
            case let .taskList(_, items): return items.contains { $0.children.containsBlock(where: predicate) }
            default: return false
            }
        }
    }
}

private extension [MarkdownInlineNode] {
    func containsText(where predicate: (String) -> Bool) -> Bool {
        contains { if case let .text(text) = $0 { predicate(text) } else { $0.children.containsText(where: predicate) } }
    }
}

extension String {
    func utf8Contains(_ needle: StaticString) -> Bool {
        var haystack = self
        return haystack.withUTF8 { h in
            needle.withUTF8Buffer { n in
                guard n.count <= h.count else { return false }
                guard let hb = h.baseAddress, let nb = n.baseAddress else { return n.isEmpty }
                return memmem(hb, h.count, nb, n.count) != nil
            }
        }
    }
}
