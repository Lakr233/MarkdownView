import MarkdownParser
import Testing

struct MathPreprocessingTests {
    @Test
    func `Inline dollar math splits text nodes`() throws {
        let paragraph = try #require(MarkdownParser().parse("Before $x+y$ after").document.compactMap(\.paragraphContent).first)
        let math = MarkdownInlineNode.math(content: "x+y", replacementIdentifier: MarkdownParser.replacementText(for: .math, identifier: "0"))
        #expect(paragraph == [.text("Before "), math, .text(" after")])
    }

    @Test
    func `Fenced code blocks preserve math source text`() throws {
        let content = try #require(MarkdownParser().parse("```latex\n$$x+y$$\n```").document.compactMap(\.codeContent).first)
        #expect(content == "$$x+y$$\n")
        #expect(!content.contains("md://content"))
    }

    @Test
    func `Inline code spans preserve escaped math source text`() throws {
        let paragraph = try #require(MarkdownParser().parse("`\\(x\\)` and \\(y\\)").document.compactMap(\.paragraphContent).first)
        #expect(paragraph.first == .code("\\(x\\)"))
        #expect(mathContents(in: paragraph).contains("y"))
    }

    @Test(arguments: [
        "**Conclusion: shell mass \\\\(M_s\\\\) remains centered.**",
        "_Inline math \\\\(x+y\\\\) should render._",
        "~~Deprecated \\\\(x_0\\\\) notation~~",
        "[equation \\\\(E=mc^2\\\\)](https://example.com)",
        "_See **\\(a^2+b^2=c^2\\)** for the proof._",
        "| Case | Value |\n| --- | --- |\n| A | **\\(M_s\\)** |",
    ])
    func `Inline math inside nested inline nodes and tables is recovered`(_ markdown: String) {
        let inlines = allInlines(in: MarkdownParser().parse(markdown).document)
        #expect(!inlines.contains {
            if case let .code(content) = $0 { MarkdownParser.typeForReplacementText(content) == .math } else { false }
        })
        #expect(!mathContents(in: inlines).isEmpty)
    }
}
