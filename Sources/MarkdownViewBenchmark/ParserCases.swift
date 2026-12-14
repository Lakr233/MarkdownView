import Foundation
import MarkdownParser

extension MarkdownViewBenchmark {
    @MainActor
    static func parserCases() -> [BenchmarkCase] {
        let parser = MarkdownParser()
        var cases: [BenchmarkCase] = []

        func documentCase(_ name: String, _ markdown: String) {
            let ops = max(1, 65536 / max(1, markdown.utf8.count))
            cases.append(BenchmarkCase(name: "parser/doc/\(name)", operations: ops) { iterations in
                for _ in 0 ..< iterations * ops { autoreleasepool { _ = parser.parse(markdown) } }
            })
        }

        for fixture in ["ExampleDocument", "MultilingualStress"] {
            if let markdown = parserFixture(named: fixture) { documentCase("fixture_\(fixture)", markdown) }
        }

        let shapes = parserShapes()
        let docs64k = shapes.map { ($0.name, parserRepeat(size: 64 * 1024, header: $0.header, section: $0.section)) }
        documentCase("mixed_8k", parserRepeat(size: 8 * 1024, header: shapes[0].header, section: shapes[0].section))
        for (name, markdown) in docs64k { documentCase("\(name)_64k", markdown) }
        for (name, markdown) in docs64k {
            let prefixes = parserPrefixes(of: markdown, step: 256)
            cases.append(BenchmarkCase(
                name: "parser/stream/\(name)_64k",
                operations: prefixes.count,
                iterationLimit: 3,
            ) { iterations in
                for _ in 0 ..< iterations {
                    for prefix in prefixes { autoreleasepool { _ = parser.parse(prefix) } }
                }
            })
        }
        return cases
    }
}

private func parserFixture(named name: String) -> String? {
    let url = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Tests/MarkdownViewTests/Fixtures/\(name).md")
    return try? String(contentsOf: url, encoding: .utf8)
}

private func parserPrefixes(of markdown: String, step: Int) -> [String] {
    var prefixes: [String] = []
    var offset = step
    let utf8 = markdown.utf8
    while offset < utf8.count {
        var index = utf8.index(utf8.startIndex, offsetBy: offset)
        while index.samePosition(in: markdown.unicodeScalars) == nil { index = utf8.index(before: index) }
        prefixes.append(String(markdown[..<index]))
        offset += step
    }
    prefixes.append(markdown)
    return prefixes
}

private func parserRepeat(size: Int, header: String, section: (Int) -> String) -> String {
    var out = header
    var index = 1
    while out.utf8.count < size {
        out += section(index)
        index += 1
    }
    return out
}

private func parserShapes() -> [(name: String, header: String, section: (Int) -> String)] {
    [
        ("mixed", "# Mixed Answer 混合回答\n\n", { i in
            "## Section \(i) 第 \(i) 节\n\n"
                + "A paragraph with **bold**, *emphasis*, `inline code`, ~~struck~~ text and a [link](https://example.com/\(i)). 中文内容与 English 混排，$x_\(i)^2$ 公式。\n\n"
                + "- item \(i).1 with `code`\n- [ ] task \(i).2\n- [x] task \(i).3\n\n"
                + "> Quoted line \(i): a model often quotes the question back.\n\n"
                + "```python\ndef f\(i)(x):\n    return x * \(i)\n```\n\n"
                + "| Key | Value |\n| :-- | --: |\n| k\(i) | \(i * 7) |\n\n"
                + "$$\n\\sum_{i=1}^{\(i)} i = \\frac{n(n+1)}{2}\n$$\n\n"
        }),
        ("prose", "# Prose\n\n", { i in
            "Paragraph \(i) explains the idea at length. It carries **strong words**, *gentle emphasis*, a `symbol_\(i)` and a [reference](https://example.com/p/\(i)) "
                + "so the inline parser has real work, and it keeps going for several sentences because answers do: the costs scale with prose, not with exotic syntax. "
                + "Prices like $5 and $10 must stay text, and so must a lone backslash \\ here.\n"
                + "Soft-wrapped second line of paragraph \(i), ending with a hard break\nand one more line after it.\n\n"
        }),
        ("code", "# Code\n\n", { i in
            "Step \(i): run the following.\n\n```swift\nstruct Model\(i): Codable {\n    let id: Int\n    let name: String\n"
                + "    func matches(_ query: String) -> Bool {\n        name.localizedCaseInsensitiveContains(query) && id > \(i)\n    }\n}\n"
                + "// price is $\(i) and the regex is \\(a|b\\)\n```\n\n```bash\n"
                + "export VALUE_\(i)=\"$HOME/bin\"\necho \"${VALUE_\(i)}\" | grep -E '\\[[0-9]+\\]'\n```\n\n"
        }),
        ("table", "# Tables\n\n", { i in
            "Comparison \(i):\n\n| Name | 名称 | Score | Note |\n| :-- | :-: | --: | --- |\n"
                + (1 ... 12).map { r in "| item \(i).\(r) | 项目 \(r) | \(r * i % 997) | `v\(r)` **ok** |\n" }.joined() + "\n"
        }),
        ("math", "# Math\n\n", { i in
            "Let $a_\(i) = \\alpha + \\beta$ and $b_\(i) = a_\(i)^2$, so \\(c = a + b\\) holds.\n\n"
                + "$$\n\\int_0^{\(i)} x^2 \\, dx = \\frac{\(i)^3}{3}\n$$\n\n"
                + "\\[\nE_\(i) = mc^2 + \\sum_{k=0}^{n} \\binom{n}{k}\n\\]\n\n"
                + "Inline money like $5 stays text, while $\\sqrt{\(i)}$ is math.\n\n"
        }),
        ("list_quote", "# Lists\n\n", { i in
            "1. First \(i)\n   - nested bullet with **bold**\n   - nested bullet with `code`\n     > quote inside a list\n"
                + "2. Second \(i)\n   1. deeper ordered\n   2. deeper again\n- [ ] open task \(i)\n- [x] done task \(i)\n\n"
                + "> Quote \(i) opens here\n> > nested quote with *emphasis*\n> - list in quote\n> - another\n\n"
        }),
        ("cjk", "# 中文长文\n\n", { i in
            "第 \(i) 段：这是一段较长的中文说明，包含**加粗内容**、*强调内容*、`行内代码`以及[一个链接](https://example.com/zh/\(i))。"
                + "日本語のかなも少し混ざり、한국어 문장도 들어갑니다。表情符号 🎉🚀 和全角标点「引号」『书名号』也会出现。\n\n"
                + "- 要点 \(i).1：说明文字\n- 要点 \(i).2：更多说明\n\n"
        }),
    ]
}
