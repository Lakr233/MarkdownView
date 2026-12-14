import Foundation
@testable import MarkdownParser
import Testing

struct ParserPerformanceFastPathTests {
    @Test
    func `Math trigger scan classifies math-free and math-bearing strings accurately`() {
        let cases: [(String, Bool, Bool)] = [
            ("", false, false),
            ("中文段落 **加粗** `code` [link](https://example.com) - bullet", false, false),
            ("Price is $x + y$ here", false, true),
            ("$", false, true),
            ("Block:\n$$\na^2 + b^2 = c^2\n$$", true, true),
            (#"Inline \(x^2\) math"#, true, true),
            (#"Inline \\(x^2\\) math"#, true, true),
            (#"Display \[x^2\] math"#, true, false),
            (#"Display \\[x^2\\] math"#, true, false),
            (#"Display \[x^2\] and inline $y^2$"#, true, true),
            (#"Path C:\Users\name\file.txt\"#, false, false),
            // Bridged NSString with UTF-16 storage exercises the non-contiguous fallback loop.
            (NSMutableString(string: #"展示 \[x^2\] 以及 $y + z$"#) as String, true, true),
            (NSMutableString(string: "纯中文无公式文本") as String, false, false),
        ]
        for (input, delimited, inline) in cases {
            let scan = scanMathTriggers(in: input)
            #expect(scan.mayContainDelimitedMath == delimited, "\(input)")
            #expect(scan.mayContainInlineMath == inline, "\(input)")
        }
    }

    @Test(arguments: [
        ("# 排查报告\n\n普通段落包含 **加粗**、`inlineCode` 与 [链接](https://example.com)。\n\n- 第一项\n- 第二项\n  - 嵌套项\n\n```swift\nlet value = 42\n```\n\n| 列1 | 列2 |\n| --- | --- |\n| A | B |", 5),
        ("Costs $5 today, $10 tomorrow, spaces $ 5 $ and trailing 100$.", 1),
    ])
    func `Math-free documents and currency dollars skip mathContext while keeping full AST`(markdown: String, expectedBlocks: Int) {
        let result = MarkdownParser().parse(markdown)
        #expect(result.mathContext.isEmpty)
        #expect(result.document.count == expectedBlocks)
    }

    @Test
    func `Single dollar inline math and display math forms all parse cleanly alongside code`() {
        let singles: [(String, String?)] = [
            ("Energy $E = mc^2$ in prose.", "E = mc^2"),
            ("$$\na^2 + b^2 = c^2\n$$", "a^2 + b^2 = c^2"),
            (#"Block: \[\sum_{i=1}^n i\]"#, nil),
            (#"Inline: \(\alpha + \beta\)"#, nil),
        ]
        for (markdown, needle) in singles {
            let result = MarkdownParser().parse(markdown)
            #expect(result.mathContext.count == 1)
            if let needle { #expect(result.mathContext.values.first?.contains(needle) == true) }
        }

        let mixed = MarkdownParser().parse(
            "Inline $x^2$, paren \\(a + b\\), bracket \\[c + d\\], and block:\n\n$$\n\\int_0^1 x\\,dx\n$$\n\nLiteral code `$not_math$` and fenced:\n\n```tex\n$$still_literal$$\n```"
        )
        #expect(mixed.mathContext.count == 4)
        let codeBlocks = mixed.document.compactMap(\.codeContent)
        #expect(codeBlocks.count == 1)
        #expect(codeBlocks.first?.contains("$$still_literal$$") == true)
    }

    @Test
    func `SpecializeContext fast paths preserve simple lists and lift complex children`() throws {
        let simple = MarkdownParser().parse("- alpha\n- beta\n  - nested").document
        #expect(simple.count == 1)
        #expect(try #require(simple.first?.bulletedItems).count == 2)

        let lifted = MarkdownParser().parse("- before\n\n  ```swift\n  let x = 1\n  ```\n\n- after").document
        try #require(lifted.count == 3)
        #expect(lifted[0].bulletedItems != nil && lifted[1].codeContent != nil && lifted[2].bulletedItems != nil)
    }

    @Test
    func `Cached cmark extensions stay thread-safe under concurrent parsing stress`() async {
        let fixtures = ParserGoldenCorpus.snippets.flatMap {
            [($0.1, false), (String($0.1.prefix($0.1.count / 2)), true)]
        }
        let reference = MarkdownParser()
        let expected = fixtures.map { markdown, isStreaming in
            let parsed = reference.parse(markdown, isStreaming: isStreaming)
            return (parsed.document, parsed.mathContext, reference.parseBlockRange(markdown).map(\.type))
        }

        let mismatches = await withTaskGroup(of: Int.self) { group in
            for worker in 0 ..< 16 {
                group.addTask {
                    await Task.detached(priority: .userInitiated) {
                        let parser = MarkdownParser()
                        var failures = 0
                        for iteration in 0 ..< 40 {
                            let i = (worker + iteration) % fixtures.count
                            let (markdown, isStreaming) = fixtures[i]
                            let result = parser.parse(markdown, isStreaming: isStreaming)
                            let types = parser.parseBlockRange(markdown).map(\.type)
                            if result.document != expected[i].0 || result.mathContext != expected[i].1 || types != expected[i].2 {
                                failures += 1
                            }
                        }
                        return failures
                    }.value
                }
            }
            return await group.reduce(0) { $0 + $1 }
        }
        #expect(mismatches == 0)
    }
}
