import MarkdownParser
import Testing

struct StreamingTailTests {
    private static func repaired(_ markdown: String) -> String {
        MarkdownParser.StreamingTail(closing: markdown).applied(to: markdown)
    }

    static let danglingMarkers: [(String, String)] = [
        ("para\n-", "para\n"), ("para\n\n-", "para\n\n"), ("para\n\n- item\n- ", "para\n\n- item\n"),
        ("para\n\n*", "para\n\n"), ("para\n\n+", "para\n\n"), ("para\n\n1.", "para\n\n"),
        ("1. one\n2", "1. one\n"), ("para\n\n#", "para\n\n"), ("para\n\n### ", "para\n\n"),
        ("para\n\n>", "para\n\n"), ("line one\n==", "line one\n"), ("line one\n---", "line one\n"),
        ("para\n\n- [ ]", "para\n\n"), ("Hello **", "Hello"), ("**bold** and **", "**bold** and"),
        ("use `", "use"), ("para\n\n[", "para\n\n"), ("trail \\", "trail"),
        ("x <di", "x"), ("x </sp", "x"), ("x <a href=\"ht", "x"), ("x <https://exa", "x"), ("Tom &amp", "Tom"),
    ]

    static let inlines: [(String, String)] = [
        ("Hello **bold", "Hello **bold**"), ("Hello **bold ", "Hello **bold**"),
        ("Hello *it", "Hello *it*"), ("Hello _it", "Hello _it_"), ("__init", "__init__"),
        ("***both", "***both***"), ("**bold and *nested", "**bold and *nested***"),
        ("**bold*", "**bold**"), ("**Note:** this is *fine", "**Note:** this is *fine*"),
        ("a ~~strike", "a ~~strike~~"), ("use `code", "use `code`"), ("use ``a ` b", "use ``a ` b``"),
        ("Hello `a` and `b", "Hello `a` and `b`"), ("**see `code", "**see `code`**"),
        ("> quote **bo", "> quote **bo**"), ("- item one\n- item **tw", "- item one\n- item **tw**"),
        ("中文**粗体", "中文**粗体**"), ("emoji 😀**bo", "emoji 😀**bo**"), ("## Title **bo", "## Title **bo**"),
        ("- a\n\n    - b **c", "- a\n\n    - b **c**"),
    ]

    @Test(arguments: danglingMarkers)
    func `A dangling marker is held back`(markdown: String, repaired: String) {
        #expect(Self.repaired(markdown) == repaired)
    }

    @Test(arguments: [
        ("Intro\n\n```sw", "Intro\n\n"), ("Intro\n\n- ```py", "Intro\n\n"),
        ("```swift\nlet x = 1\n``", "```swift\nlet x = 1\n"), ("~~~\nlet x = 1\n~", "~~~\nlet x = 1\n"),
        ("```swift\nlet x = 1\n", "```swift\nlet x = 1\n"), ("```swift\nlet x = **1", "```swift\nlet x = **1"),
        ("```sw\n", "```sw\n"),
    ])
    func `A fence is held back only while its line is partial`(markdown: String, repaired: String) {
        #expect(Self.repaired(markdown) == repaired)
    }

    @Test(arguments: inlines)
    func `Emphasis and code spans on the last line are closed`(markdown: String, repaired: String) {
        #expect(Self.repaired(markdown) == repaired)
    }

    @Test(arguments: [
        ("see [docs](https://exa", "see [docs](https://exa)"),
        ("see [docs](https://example.com/a_(b", "see [docs](https://example.com/a_(b))"),
        ("[a](<http://x", "[a](<http://x>)"), ("[a](http://x \"ti", "[a](http://x \"ti\")"),
        ("**see [docs](https://exa", "**see [docs](https://exa)**"),
        ("an ![img](http://x", "an"), ("an ![img", "an"), ("an ![img]", "an"),
    ])
    func `An unfinished link is closed and an unfinished image dropped`(markdown: String, repaired: String) {
        #expect(Self.repaired(markdown) == repaired)
    }

    @Test(arguments: [
        ("| a | b |\n", "| a | b |\n| --- | --- |"), ("| a | b |\n| --", "| a | b |\n| --- | --- |"),
        ("| a | b |\n|", "| a | b |\n| --- | --- |"), ("## T\n| a |\n", "## T\n| a |\n| --- |"),
        ("| a | b |\n|---|---|\n| 1 | **x", "| a | b |\n|---|---|\n| 1 | **x**"),
        ("| a | b |\n|---|---|\n", "| a | b |\n|---|---|\n"), ("text\n| a |\n", "text\n| a |\n"),
    ])
    func `A table header gets its delimiter row early`(markdown: String, repaired: String) {
        #expect(Self.repaired(markdown) == repaired)
    }

    @Test
    func `Repaired markdown parses into the shape it is heading for`() {
        let parser = MarkdownParser()
        #expect(parser.parse("Hello **bold", isStreaming: true).document == [
            .paragraph(content: [.text("Hello "), .strong(children: [.text("bold")])]),
        ])
        #expect(parser.parse("para\n-", isStreaming: true).document == [.paragraph(content: [.text("para")])])
        #expect(parser.parse("Intro\n\n```sw", isStreaming: true).document == [.paragraph(content: [.text("Intro")])])
        #expect(parser.parse("| a | b |\n| --", isStreaming: true).document.first?.isTable == true)
    }

    @Test(arguments: [
        "snake_case", "snake_case_name and more", "2*3", "2*3 = 6 and 2 * 3", "x**2 and",
        "rm *.txt", "rm *.txt then more", "a ** b", "price $5 and $10", "$5 … $10", "range 20~25",
        "see [1]", "see [1] and more", "see [docs", "a < b", "a < b and", "if a <b then",
        "Click <div cla", "AT&T", "text 1.", "Press ` to open", "first *line\nsecond line",
        "Hello **bold\n", "## Ti", "| a | b", "where $x *y", "math $$\\frac{a}{",
        "$$\nx_1 + **y_2", "\\(x^2 *y", "```swift\nlet a = **b", "```\n- ",
        "para\n\n    code **x", "    ```\n    code **x", "Done.", "",
    ])
    func `Text that closes nothing is left alone`(_ markdown: String) {
        #expect(MarkdownParser.StreamingTail(closing: markdown) == .init(keptLength: markdown.utf8.count, suffix: ""))
        #expect(Self.repaired(markdown) == markdown)
    }

    @Test
    func `Not streaming parses exactly as before`() {
        let parser = MarkdownParser()
        for (markdown, _) in Self.danglingMarkers + Self.inlines {
            #expect(parser.parse(markdown, isStreaming: false).document == parser.parse(markdown).document)
        }
    }
}
