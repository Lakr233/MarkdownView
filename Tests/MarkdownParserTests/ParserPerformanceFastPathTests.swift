import Foundation
@testable import MarkdownParser
import Testing

struct ParserPerformanceFastPathTests {
    @Test
    func `Math trigger scan classifies math-free and math-bearing strings accurately`() {
        let empty = scanMathTriggers(in: "")
        #expect(!empty.mayContainDelimitedMath)
        #expect(!empty.mayContainInlineMath)

        let plain = scanMathTriggers(in: "中文段落 **加粗** `code` [link](https://example.com) - bullet")
        #expect(!plain.mayContainDelimitedMath)
        #expect(!plain.mayContainInlineMath)

        let inlineDollar = scanMathTriggers(in: "Price is $x + y$ here")
        #expect(!inlineDollar.mayContainDelimitedMath)
        #expect(inlineDollar.mayContainInlineMath)

        let loneDollar = scanMathTriggers(in: "$")
        #expect(!loneDollar.mayContainDelimitedMath)
        #expect(loneDollar.mayContainInlineMath)

        let doubleDollar = scanMathTriggers(in: "Block:\n$$\na^2 + b^2 = c^2\n$$")
        #expect(doubleDollar.mayContainDelimitedMath)
        #expect(doubleDollar.mayContainInlineMath)

        let paren = scanMathTriggers(in: #"Inline \(x^2\) math"#)
        #expect(paren.mayContainDelimitedMath)
        #expect(paren.mayContainInlineMath)

        let doubleBackslashParen = scanMathTriggers(in: #"Inline \\(x^2\\) math"#)
        #expect(doubleBackslashParen.mayContainDelimitedMath)
        #expect(doubleBackslashParen.mayContainInlineMath)

        let bracket = scanMathTriggers(in: #"Display \[x^2\] math"#)
        #expect(bracket.mayContainDelimitedMath)
        #expect(!bracket.mayContainInlineMath)

        let doubleBackslashBracket = scanMathTriggers(in: #"Display \\[x^2\\] math"#)
        #expect(doubleBackslashBracket.mayContainDelimitedMath)
        #expect(!doubleBackslashBracket.mayContainInlineMath)

        let bracketThenDollar = scanMathTriggers(in: #"Display \[x^2\] and inline $y^2$"#)
        #expect(bracketThenDollar.mayContainDelimitedMath)
        #expect(bracketThenDollar.mayContainInlineMath)

        let backslashOnly = scanMathTriggers(in: #"Path C:\Users\name\file.txt\"#)
        #expect(!backslashOnly.mayContainDelimitedMath)
        #expect(!backslashOnly.mayContainInlineMath)

        // Bridged NSString with UTF-16 storage exercises the non-contiguous fallback loop.
        let bridgedNSString = NSMutableString(string: #"展示 \[x^2\] 以及 $y + z$"#)
        let bridged = bridgedNSString as String
        let bridgedScan = scanMathTriggers(in: bridged)
        #expect(bridgedScan.mayContainDelimitedMath)
        #expect(bridgedScan.mayContainInlineMath)

        let bridgedPlain = NSMutableString(string: "纯中文无公式文本") as String
        let bridgedPlainScan = scanMathTriggers(in: bridgedPlain)
        #expect(!bridgedPlainScan.mayContainDelimitedMath)
        #expect(!bridgedPlainScan.mayContainInlineMath)
    }

    @Test
    func `Math-free chat document skips mathContext while keeping full AST`() {
        let markdown = """
        # 排查报告

        普通段落包含 **加粗**、`inlineCode` 与 [链接](https://example.com)。

        - 第一项
        - 第二项
          - 嵌套项

        ```swift
        let value = 42
        ```

        | 列1 | 列2 |
        | --- | --- |
        | A | B |
        """
        let result = MarkdownParser().parse(markdown)
        #expect(result.mathContext.isEmpty)
        #expect(result.document.count == 5)
    }

    @Test
    func `Currency and non-math dollars do not produce false math nodes`() {
        let result = MarkdownParser().parse("Costs $5 today, $10 tomorrow, spaces $ 5 $ and trailing 100$.")
        #expect(result.mathContext.isEmpty)
        #expect(result.document.count == 1)
    }

    @Test
    func `Single dollar inline math and display math forms all parse cleanly alongside code`() {
        let inlineResult = MarkdownParser().parse("Energy $E = mc^2$ in prose.")
        #expect(inlineResult.mathContext.count == 1)
        #expect(inlineResult.mathContext.values.contains("E = mc^2"))

        let displayDollar = MarkdownParser().parse("$$\na^2 + b^2 = c^2\n$$")
        #expect(displayDollar.mathContext.count == 1)
        #expect(displayDollar.mathContext.values.first?.contains("a^2 + b^2 = c^2") == true)

        let bracketResult = MarkdownParser().parse(#"Block: \[\sum_{i=1}^n i\]"#)
        #expect(bracketResult.mathContext.count == 1)

        let parenResult = MarkdownParser().parse(#"Inline: \(\alpha + \beta\)"#)
        #expect(parenResult.mathContext.count == 1)

        let mixed = MarkdownParser().parse("""
        Inline $x^2$, paren \\(a + b\\), bracket \\[c + d\\], and block:

        $$
        \\int_0^1 x\\,dx
        $$

        Literal code `$not_math$` and fenced:

        ```tex
        $$still_literal$$
        ```
        """)
        #expect(mixed.mathContext.count == 4)
        let codeBlocks = mixed.document.compactMap { node -> String? in
            if case let .codeBlock(_, content) = node { return content }
            return nil
        }
        #expect(codeBlocks.count == 1)
        #expect(codeBlocks[0].contains("$$still_literal$$"))
    }

    @Test
    func `SpecializeContext fast paths preserve simple lists and lift complex children`() {
        let simple = MarkdownParser().parse("""
        - alpha
        - beta
          - nested
        """)
        #expect(simple.document.count == 1)
        if case let .bulletedList(_, items) = simple.document[0] {
            #expect(items.count == 2)
        } else {
            Issue.record("Expected single bulletedList")
        }

        let lifted = MarkdownParser().parse("""
        - before

          ```swift
          let x = 1
          ```

        - after
        """)
        #expect(lifted.document.count == 3)
        if case .bulletedList = lifted.document[0],
           case .codeBlock = lifted.document[1],
           case .bulletedList = lifted.document[2]
        {
            // Expected lifted order
        } else {
            Issue.record("Expected codeBlock lifted between split bulleted lists: \(lifted.document)")
        }
    }

    @Test
    func `Cached cmark extensions stay thread-safe under concurrent parsing stress`() async {
        let fixtures: [(markdown: String, isStreaming: Bool)] = [
            (
                """
                # Concurrent Extension Stress

                Autolink https://example.com/path and ~~strikethrough~~ and <script>ignored</script>.

                - [x] finished task
                - [ ] pending task
                - plain item mixed into task list

                | Col A | Col B |
                | :-- | --: |
                | **Bold** | `code` |
                | $x^2$ | $$y^2$$ |

                > Quoted text with \\(\\alpha + \\beta\\) and \\[\\gamma\\]

                ```swift
                let count = 42
                ```
                """,
                false,
            ),
            (
                """
                中文纯文本段落，没有公式，只有 **加粗**、*斜体*、`inline()` 和 https://example.org/docs。

                1. 第一项
                2. 第二项
                   - 嵌套项目
                """,
                false,
            ),
            (
                """
                Streaming tail with **unclosed bold and `code`

                - [x] checked
                - partial
                """,
                true,
            ),
        ]

        let referenceParser = MarkdownParser()
        let expected = fixtures.map { fixture in
            let parsed = referenceParser.parse(fixture.markdown, isStreaming: fixture.isStreaming)
            let ranges = referenceParser.parseBlockRange(fixture.markdown)
            return (
                blocks: parsed.document,
                mathContext: parsed.mathContext,
                rangeTypes: ranges.map(\.type),
            )
        }

        let workerCount = 16
        let iterationsPerWorker = 40
        let mismatches = await withTaskGroup(of: Int.self) { group in
            for worker in 0 ..< workerCount {
                group.addTask {
                    await Task.detached(priority: .userInitiated) {
                        let parser = MarkdownParser()
                        var failures = 0
                        for iteration in 0 ..< iterationsPerWorker {
                            let index = (worker + iteration) % fixtures.count
                            let fixture = fixtures[index]
                            let result = parser.parse(fixture.markdown, isStreaming: fixture.isStreaming)
                            let ranges = parser.parseBlockRange(fixture.markdown)
                            let target = expected[index]
                            if result.document != target.blocks
                                || result.mathContext != target.mathContext
                                || ranges.map(\.type) != target.rangeTypes
                            {
                                failures += 1
                            }
                        }
                        return failures
                    }.value
                }
            }
            var total = 0
            for await count in group {
                total += count
            }
            return total
        }

        #expect(mismatches == 0)
    }
}
