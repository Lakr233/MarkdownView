import MarkdownParser
import Testing

struct BlockRangeTests {
    @Test(arguments: [
        ("# Hi\n\nHello world", ["# Hi", "Hello world"]),
        ("# 你好🌍\n\n段落 emoji 🎉 end", ["# 你好🌍", "段落 emoji 🎉 end"]),
        ("# a\r\n\r\nb\r\nc\r\n\r\nd", ["# a", "b\r\nc", "d"]),
    ])
    func `Block ranges slice ASCII, UTF-8, and CRLF blocks`(markdown: String, expected: [String]) {
        let ranges = MarkdownParser().parseBlockRange(markdown)
        #expect(ranges.map { String(markdown[$0.startIndex ..< $0.endIndex]) } == expected)
    }
}
