import Foundation

public extension MarkdownParser {
    /// Parses a streamed document, closing unfinished tail syntax via ``StreamingTail``.
    func parse(_ markdown: String, isStreaming: Bool) -> ParseResult {
        guard isStreaming else { return parse(markdown) }
        return parse(StreamingTail(closing: markdown).applied(to: markdown))
    }

    /// How the unfinished end of a streamed document is closed before parsing.
    struct StreamingTail: Equatable, Sendable {
        public let keptLength: Int
        public let suffix: String

        public init(keptLength: Int, suffix: String) {
            self.keptLength = keptLength
            self.suffix = suffix
        }

        public init(closing markdown: String) {
            var markdown = markdown
            let repair = markdown.withUTF8 { StreamingTailScanner(bytes: $0).repair() }
            self.init(keptLength: repair.keep, suffix: repair.suffix)
        }

        public func applied(to markdown: String) -> String {
            let utf8 = markdown.utf8
            guard keptLength < utf8.count || !suffix.isEmpty else { return markdown }
            return String(decoding: utf8.prefix(keptLength), as: UTF8.self) + suffix
        }
    }
}
