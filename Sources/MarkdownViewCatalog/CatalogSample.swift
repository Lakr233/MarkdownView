import Foundation

struct CatalogSample: Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let systemImage: String
    let summary: String
    let markdown: String

    init(_ id: String, _ title: String, _ systemImage: String, _ summary: String, _ markdown: String) {
        self.id = id
        self.title = title
        self.systemImage = systemImage
        self.summary = summary
        self.markdown = markdown
    }
}

extension CatalogSample {
    static let groups: [(title: String, samples: [CatalogSample])] = {
        let headings = (1 ... 6).map { "\(String(repeating: "#", count: $0)) Heading level \($0)\nBody text under level \($0)." }
            .joined(separator: "\n\n")
            + "\n\n## A second-level heading with `code`, **bold** and a title long enough to wrap onto a second line\n\n"
            + "Setext headings\n===============\n\nAlso supported\n--------------"

        let languages: [(String, String, String)] = [
            ("Swift", "67,800", "`async`/`await`"), ("Rust", "98,100", "[rust-lang.org](https://www.rust-lang.org)"),
            ("Go", "123,000", "中文社区活跃"), ("Kotlin", "49,300", ""),
            ("TypeScript", "101,000", "**typed** JavaScript"), ("Zig", "35,200", "`comptime`"),
            ("Python", "63,400", "日本語のドキュメント"), ("C", "9,800", ""),
            ("Haskell", "3,000", "*lazy*"), ("Elixir", "24,100", "BEAM"),
            ("Dart", "10,300", "Flutter"), ("Julia", "45,600", "科学计算"),
        ]
        let longTable = "| Rank | Language | Stars | Notes |\n| ---: | :------- | ----: | :---- |\n"
            + languages.enumerated().map { "| \($0 + 1) | \($1.0) | \($1.1) | \($1.2) |" }.joined(separator: "\n")
        let wideCols = ["A", "wide", "table", "with", "many", "columns", "that", "should", "scroll", "sideways", "instead", "of", "squeezing"]
        let wideTable = "| " + wideCols.joined(separator: " | ") + " |\n|"
            + String(repeating: " --- |", count: wideCols.count) + "\n| "
            + (1 ... wideCols.count).map(String.init).joined(separator: " | ") + " |"

        let text: [CatalogSample] = [
            CatalogSample(
                "paragraphs", "Paragraphs", "text.alignleft",
                "Body copy, line height and the gap between paragraphs.",
                "Typography makes a long answer readable. This paragraph wraps several times so the line height, measure and body color are visible at once.\n\n"
                    + "A second paragraph shows the gap between paragraphs, smaller than before a heading and larger than between lines.\n"
                    + "A soft break stays in the same block,\\\nwhile a hard break starts a new line.\n\n*A closing line in italics, as a footer would be.*",
            ),
            CatalogSample(
                "inline-styles", "Inline Styles", "bold",
                "Emphasis, strong, strikethrough, inline code and escapes inside running text.",
                "Plain text, **bold**, *italic*, ***bold italic***, ~~strikethrough~~ and `inline code` side by side.\n\n"
                    + "**A whole sentence in bold, with `code` and *italic* nested inside it.**\n\n"
                    + "Inline code: `x`, `let value = 42`, and `URLSession.shared.dataTask(with:completionHandler:)`.\n\n"
                    + "Escapes: \\*not italic\\*, \\`not code\\`, \\# not a heading. Entities: &copy; &amp; &rarr; &mdash; &nbsp;and “quotes”.",
            ),
            CatalogSample("headings", "Headings", "number", "All six levels, each followed by body text to show the rhythm.", headings),
            CatalogSample(
                "links", "Links", "link",
                "Inline, reference and autolinks, and links carrying other styles.",
                "An [inline link](https://example.com), a [reference link][ref], and an autolink <https://example.com/a/rather/long/path?with=query&and=more>.\n\n"
                    + "Styled links: [**bold link**](https://example.com), [*italic link*](https://example.com), [`code link`](https://example.com).\n\n"
                    + "Bare URL: https://github.com/Lakr233/MarkdownView\n\n[ref]: https://example.com",
            ),
        ]

        let blocks: [CatalogSample] = [
            CatalogSample(
                "lists", "Lists", "list.bullet",
                "Ordered, unordered and nested lists, and list items with several paragraphs.",
                "- First bullet\n- Second bullet, long enough to wrap onto the next line so the hanging indent is visible against the marker\n"
                    + "- Third bullet\n  - Nested bullet\n    - Third level bullet\n      - Fourth level bullet\n\n"
                    + "1. First ordered item\n2. Second ordered item\n   1. Nested ordered item\n   2. Another nested item\n3. Third ordered item\n\n"
                    + "8. Starts at eight\n9. Nine\n10. Ten — wider marker\n11. Eleven\n\n"
                    + "- A list item with two paragraphs.\n\n  Second paragraph in the same item.\n- A list item holding code:\n\n  ```sh\n  swift build\n  ```",
            ),
            CatalogSample(
                "tasks", "Task Lists", "checklist",
                "Checked and unchecked items, nested tasks.",
                "- [x] Parse the document\n- [x] Build the attributed string\n- [ ] Draw the table\n  - [x] Header row\n  - [ ] Sorting\n"
                    + "- [ ] A task long enough to wrap onto a second line so the checkbox aligns with the first line of text",
            ),
            CatalogSample(
                "blockquotes", "Blockquotes", "text.quote",
                "Quotes, nested quotes, and quotes holding other blocks.",
                "> A one-line quote.\n\n> A quote with **inline styles**, `code` and a [link](https://example.com), long enough to wrap alongside its bar.\n"
                    + ">\n> A second paragraph inside the same quote.\n\nText between two quotes, which must not share a bar.\n\n"
                    + "> Outer quote\n> > Nested quote\n> > > Third level\n\n"
                    + "> A quote holding a list and code:\n>\n> - one\n> - two\n>\n> ```js\n> console.log(\"quoted\")\n> ```",
            ),
            CatalogSample(
                "code-blocks", "Code Blocks", "chevron.left.forwardslash.chevron.right",
                "Highlighted languages, a plain block, and a line too long to wrap.",
                "```swift\nimport SwiftUI\n\n/// A view that greets someone.\nstruct Greeting: View {\n    let name: String\n    @State private var count = 0\n"
                    + "    var body: some View { Button(\"Hello, \\(name)! (\\(count))\") { count += 1 } }\n}\n```\n\n"
                    + "```python\ndef fibonacci(n: int) -> list[int]:\n    # Returns the first n numbers.\n    values = [0, 1]\n"
                    + "    while len(values) < n:\n        values.append(values[-1] + values[-2])\n    return values[:n]\n```\n\n"
                    + "```json\n{ \"name\": \"MarkdownView\", \"stars\": 1024, \"tags\": [\"swift\", \"markdown\"], \"archived\": false }\n```\n\n"
                    + "```\nA plain fenced block without a language.\n```\n\n"
                    + "```typescript\nexport const veryLongLine = (input: ReadonlyArray<number>): number => input.filter((v) => v % 2 === 0).map((v) => v * 2).reduce((sum, v) => sum + v, 0)\n```\n\n"
                    + "    An indented code block.",
            ),
            CatalogSample(
                "tables", "Tables", "tablecells",
                "Alignment, wrapping cells, inline styles in cells and a long table.",
                "| Feature | Status | Comment |\n|---------|--------|---------|\n| Bold | ✅ | N/A |\n| Italic | ✅ | --- |\n| Code | ✅ | 1145141919810 |\n\n"
                    + "| Left aligned | Centered | Right aligned |\n| :----------- | :------: | ------------: |\n"
                    + "| short | mid | 1 |\n| a considerably longer cell that has to wrap | **bold** and `code` | 1145141919810 |\n"
                    + "| 中文单元格内容 | [link](https://example.com) | -42 |\n\n\(longTable)\n\n\(wideTable)",
            ),
            CatalogSample(
                "math", "Math", "function",
                "Inline and display LaTeX.",
                "Inline math sits on the baseline: $E = mc^2$, and $\\sum_{i=1}^{n} i = \\frac{n(n+1)}{2}$.\n\n"
                    + "$$\n\\int_{0}^{\\infty} e^{-x^2} \\, dx = \\frac{\\sqrt{\\pi}}{2}\n$$\n\n"
                    + "$$\n\\mathbf{A} = \\begin{pmatrix} a & b \\\\ c & d \\end{pmatrix}, \\quad \\det \\mathbf{A} = ad - bc\n$$",
            ),
            CatalogSample(
                "thematic-breaks", "Thematic Breaks", "minus",
                "Horizontal rules between paragraphs.",
                "Text above the rule.\n\n---\n\nText between two rules.\n\n***\n\nText below the rule.",
            ),
        ]

        let overview: [CatalogSample] = [
            CatalogSample(
                "chat-answer", "Chat Answer", "bubble.left",
                "A typical assistant reply: prose, a list, a code block and a short table.",
                "Short answer: **use an `actor`** when state is shared across tasks, and keep UI on `@MainActor`.\n\n"
                    + "1. An actor serializes access so two tasks can't interleave reads and writes.\n"
                    + "2. Calls into it are `await`ed, making suspension points visible.\n3. Cross-boundary values must be `Sendable`.\n\n"
                    + "```swift\nactor Counter {\n    private var value = 0\n    func increment() -> Int { value += 1; return value }\n}\n"
                    + "let next = await Counter().increment()\n```\n\n"
                    + "| Approach | Data-race safe | Blocks a thread |\n| :------- | :------------: | :-------------: |\n"
                    + "| `actor` | ✅ | No |\n| `NSLock` | ✅ | Yes |\n| `DispatchQueue` | ✅ | Sometimes |\n\n"
                    + "> If the type is only touched from the UI, `@MainActor` alone is enough.",
            ),
            CatalogSample(
                "everything", "Everything", "doc.richtext",
                "Every sample on one page, in sidebar order.",
                (text + blocks).map { "# \($0.title)\n\n\($0.markdown)" }.joined(separator: "\n\n---\n\n"),
            ),
        ]

        let stress: [CatalogSample] = [
            CatalogSample(
                "narrow", "Long Tokens", "arrow.left.and.right",
                "Unbreakable tokens and long URLs; pick a narrow width in the toolbar.",
                "Long token: `supercalifragilisticexpialidocious_token_1145141919810_and_then_some`.\n\n"
                    + "Long URL: https://example.com/a/very/long/path/that/keeps/going/and/going/without/any/spaces/to/break/at\n\n"
                    + "Pneumonoultramicroscopicsilicovolcanoconiosis is a long word too.",
            ),
            CatalogSample(
                "multilingual", "Multilingual", "globe",
                "CJK, emoji, right-to-left text and mixed scripts.",
                "## 中文排版\n\n中文段落的行高与标点挤压需要单独检查。这是一段会自动换行的中文文本，混有 English words、`代码`、**加粗** 和 *斜体*。\n\n"
                    + "## 日本語\n\n日本語のかなと漢字が混ざった文章です。句読点の位置も確認します。\n\n"
                    + "## 한국어\n\n한국어 문장도 줄바꿈이 자연스러워야 합니다.\n\n"
                    + "## العربية\n\nهذا نص عربي يُكتب من اليمين إلى اليسار.\n\n"
                    + "## Emoji\n\n🎉 🚀 👩‍💻 🇯🇵 ❤️‍🔥 — emoji in a sentence:\n\n- 🍎 Apple\n- 🍊 Orange",
            ),
            CatalogSample(
                "nesting", "Deep Nesting", "list.bullet.indent",
                "Lists inside quotes inside lists, and code inside both.",
                "1. A top-level step\n   > A quote inside the step\n   > - with a list\n   >   - and a nested item\n"
                    + "2. Another step with code:\n   ```bash\n   echo \"nested in a list\"\n   ```\n   | in | a | list |\n   |----|---|------|\n   | 1 | 2 | 3 |\n3. Final step",
            ),
        ]

        return [("Overview", overview), ("Text", text), ("Blocks", blocks), ("Stress", stress)]
    }()

    static let all: [CatalogSample] = groups.flatMap(\.samples)
}
