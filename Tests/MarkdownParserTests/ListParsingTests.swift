import MarkdownParser
import Testing

struct ListParsingTests {
    @Test
    func `Lists mixing task and plain items stay homogeneous`() throws {
        let document = MarkdownParser().parse("- [ ] task\n- plain\n- [x] done").document
        try #require(document.count == 3)
        #expect(try #require(document[0].taskItems).map(\.isCompleted) == [false])
        #expect(try #require(document[1].bulletedItems).count == 1)
        #expect(try #require(document[2].taskItems).map(\.isCompleted) == [true])
    }
}
