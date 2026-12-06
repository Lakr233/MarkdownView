@testable import MarkdownParser
import Testing

struct ParserPerformanceFastPathTests {
    @Test
    func `Math trigger scan classifies math-free and math-bearing strings accurately`() {
        let plain = scanMathTriggers(in: "中文段落 **加粗** `code` [link](https://example.com) - bullet")
        #expect(!plain.mayContainDelimitedMath)
        #expect(!plain.mayContainInlineMath)

        let inlineDollar = scanMathTriggers(in: "Price is $x + y$ here")
        #expect(!inlineDollar.mayContainDelimitedMath)
        #expect(inlineDollar.mayContainInlineMath)

        let doubleDollar = scanMathTriggers(in: "Block:\n$$\na^2 + b^2 = c^2\n$$")
        #expect(doubleDollar.mayContainDelimitedMath)
        #expect(doubleDollar.mayContainInlineMath)

        let paren = scanMathTriggers(in: #"Inline \(x^2\) math"#)
        #expect(paren.mayContainDelimitedMath)
        #expect(paren.mayContainInlineMath)

        let bracket = scanMathTriggers(in: #"Display \[x^2\] math"#)
        #expect(bracket.mayContainDelimitedMath)
        #expect(!bracket.mayContainInlineMath)

        let backslashOnly = scanMathTriggers(in: #"Path C:\Users\name\file.txt"#)
        #expect(!backslashOnly.mayContainDelimitedMath)
        #expect(!backslashOnly.mayContainInlineMath)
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
    func `Single dollar inline math and bracket display math still parse cleanly`() {
        let inlineResult = MarkdownParser().parse("Energy $E = mc^2$ in prose.")
        #expect(inlineResult.mathContext.count == 1)

        let bracketResult = MarkdownParser().parse(#"Block: \[\sum_{i=1}^n i\]"#)
        #expect(bracketResult.mathContext.count == 1)

        let parenResult = MarkdownParser().parse(#"Inline: \(\alpha + \beta\)"#)
        #expect(parenResult.mathContext.count == 1)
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
}
