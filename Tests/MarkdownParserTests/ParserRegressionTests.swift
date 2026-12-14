import MarkdownParser
import Testing

struct ParserRegressionTests {
    @Test(arguments: [
        ("`a`$$x$$ and $$y$$`b`", ["x", "y"], ["a", "b"]),
        ("$$a$$$$b$$", ["a", "b"], []),
        ("Press ` to open.\n\n$$x^2$$\n\nRun `ls`.", ["x^2"], ["ls"]),
        ("- ```\n  a\n\n  b\n  ```\n\n$$x$$\n\n```\nc\n```", ["x"], []),
        ("`a $$x$$\n2024\nb` then $$y$$", ["y"], ["a $$x$$ 2024 b"]),
    ])
    func `Math placeholders stay separate from backticks, fences, and adjacent math`(markdown: String, expectedMath: [String], expectedCodes: [String]) {
        let inlines = allInlines(in: MarkdownParser().parse(markdown).document)
        #expect(mathContents(in: inlines) == expectedMath)
        for code in expectedCodes { #expect(inlines.contains(.code(code))) }
        #expect(!inlines.contains { if case let .code(c) = $0 { c.contains("md://") } else { false } })
    }

    @Test(arguments: [
        ("```\n`\n\n$$x$$\n```", "`\n\n$$x$$\n"),
        ("    `a`$$x$$", "`a`$$x$$\n"),
        ("~~~\n`a`$$x$$\n~~~", "`a`$$x$$\n"),
    ])
    func `Code blocks preserve math source across blank lines and beside backticks`(markdown: String, expected: String) throws {
        #expect(try #require(MarkdownParser().parse(markdown).document.first?.codeContent) == expected)
    }

    @Test
    func `An escaped backtick before math adds no space`() {
        let inlines = allInlines(in: MarkdownParser().parse("\\`$$x$$").document)
        #expect(inlines.first == .text("`"))
        #expect(mathContents(in: inlines) == ["x"])
    }

    @Test
    func `Nested lists mixing task and plain items stay homogeneous`() throws {
        let children = try #require(MarkdownParser().parse("- a\n  - [ ] x\n  - y").document.first?.bulletedItems?.first?.children)
        try #require(children.count == 3)
        #expect(try #require(children[1].taskItems).count == 1)
        #expect(try #require(children[2].bulletedItems).count == 1)
    }

    @Test(arguments: [
        ("> - a\n>\n>   > b", ["a", "b"]),
        ("> - a\n>\n>   | h |\n>   |---|\n>   | c |", ["h", "c"]),
    ])
    func `Nested structures inside a list inside a blockquote keep their text`(markdown: String, expected: [String]) {
        let inlines = allInlines(in: MarkdownParser().parse(markdown).document)
        for text in expected { #expect(inlines.contains(.text(text))) }
    }

    @Test
    func `Blockquote lifted out of a list holds only paragraphs`() {
        let document = MarkdownParser().parse("1. step\n   > quote\n   > - a\n   >   - b").document
        let quotes = document.compactMap(\.blockquoteChildren)
        #expect(quotes.count == 1)
        #expect(quotes.flatMap(\.self).allSatisfy { $0.isParagraph })
        #expect(allInlines(in: document).contains(.text("b")))
    }
}

extension MarkdownBlockNode {
    var paragraphContent: [MarkdownInlineNode]? { if case let .paragraph(c) = self { c } else { nil } }
    var codeContent: String? { if case let .codeBlock(_, c) = self { c } else { nil } }
    var bulletedItems: [RawListItem]? { if case let .bulletedList(_, i) = self { i } else { nil } }
    var taskItems: [RawTaskListItem]? { if case let .taskList(_, i) = self { i } else { nil } }
    var blockquoteChildren: [MarkdownBlockNode]? { if case let .blockquote(c) = self { c } else { nil } }
    var isTable: Bool { if case .table = self { true } else { false } }
}

func allInlines(in blocks: [MarkdownBlockNode]) -> [MarkdownInlineNode] {
    blocks.flatMap { block -> [MarkdownInlineNode] in
        switch block {
        case let .paragraph(content), let .heading(_, content): content.collect { [$0] }
        case let .table(_, rows): rows.flatMap { row in row.cells.flatMap { cell in cell.content.collect { [$0] } } }
        default: allInlines(in: block.children)
        }
    }
}

func mathContents(in nodes: [MarkdownInlineNode]) -> [String] {
    nodes.compactMap { node -> String? in if case let .math(c, _) = node { c } else { nil } }
}
