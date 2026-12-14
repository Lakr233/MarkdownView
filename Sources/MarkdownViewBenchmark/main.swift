import Foundation
import MarkdownParser
import MarkdownView

struct BenchmarkCase {
    let name: String
    var operations = 1
    var iterationLimit: Int? = nil
    let run: @MainActor (_ iterations: Int) -> Void
}

@main
struct MarkdownViewBenchmark {
    @MainActor
    static func main() {
        let config = Configuration(arguments: CommandLine.arguments)
        let cases = benchmarkCases().filter { bench in
            config.filter.map { bench.name.contains($0) } ?? true
        }
        for benchmark in cases {
            let iterations = min(config.iterations, benchmark.iterationLimit ?? .max)
            for _ in 0 ..< config.warmupIterations { benchmark.run(1) }
            let started = ContinuousClock.now
            benchmark.run(iterations)
            let elapsed = ContinuousClock.now - started
            let total = Double(elapsed.components.seconds) * 1000 + Double(elapsed.components.attoseconds) / 1e15
            let avg = total / Double(iterations)
            let op = avg / Double(benchmark.operations)
            let f: (Double) -> String = { String(format: "%.3f", $0) }
            print(
                "BENCHMARK \(benchmark.name) total_ms=\(f(total)) avg_ms=\(f(avg))"
                    + " op_ms=\(f(op)) iterations=\(iterations) ops=\(benchmark.operations)",
            )
        }
    }

    @MainActor
    private static func benchmarkCases() -> [BenchmarkCase] {
        let theme = MarkdownTheme.default, parser = MarkdownParser()
        return legacyCases(theme: theme, parser: parser) + parserCases() + scalingCases(theme: theme, parser: parser)
            + streamingCases(theme: theme, parser: parser) + shapeCases(theme: theme, parser: parser)
            + drawCases(theme: theme, parser: parser) + localeCases(theme: theme, parser: parser)
            + highlightCases() + chatBubbleCases()
    }

    @MainActor
    static func layoutNow(_ view: MarkdownTextView) {
        #if canImport(UIKit)
            view.setNeedsLayout()
            view.layoutIfNeeded()
        #elseif canImport(AppKit)
            view.needsLayout = true
            view.layoutSubtreeIfNeeded()
        #endif
    }

    @MainActor
    private static func reuseCase(name: String, content: MarkdownContent, width: CGFloat = 600) -> BenchmarkCase {
        BenchmarkCase(name: name) { iterations in
            let view = MarkdownTextView()
            for _ in 0 ..< iterations {
                autoreleasepool {
                    view.setContentImmediately(content)
                    _ = view.boundingSize(for: width)
                }
            }
        }
    }

    @MainActor
    private static func highlightCases() -> [BenchmarkCase] {
        var nextKey = Int.min
        return [("swift", highlightSwiftSample), ("python", highlightPythonSample), ("json", highlightJSONSample)].map { lang, src in
            BenchmarkCase(name: "highlight/\(lang)", operations: 8) { iterations in
                for _ in 0 ..< iterations * 8 {
                    autoreleasepool {
                        nextKey += 1
                        _ = CodeHighlighter.current.highlight(key: nextKey, content: src, language: lang)
                    }
                }
            }
        }
    }

    @MainActor
    private static func legacyCases(theme: MarkdownTheme, parser: MarkdownParser) -> [BenchmarkCase] {
        let markdown = benchmarkMarkdown
        let preprocessed = MarkdownContent(parserResult: parser.parse(markdown), theme: theme)
        let tableHeavyPreprocessed = MarkdownContent(parserResult: parser.parse(benchmarkTableHeavyMarkdown), theme: theme)
        return [
            BenchmarkCase(name: "parse") { iterations in
                for _ in 0 ..< iterations { autoreleasepool { _ = parser.parse(markdown) } }
            },
            BenchmarkCase(name: "preprocess") { iterations in
                for _ in 0 ..< iterations {
                    autoreleasepool { _ = MarkdownContent(parserResult: parser.parse(markdown), theme: theme) }
                }
            },
            BenchmarkCase(name: "layout") { iterations in
                for _ in 0 ..< iterations {
                    autoreleasepool {
                        let view = MarkdownTextView()
                        view.setContentImmediately(preprocessed)
                        for width: CGFloat in [480, 320, 200] { _ = view.boundingSize(for: width) }
                    }
                }
            },
            reuseCase(name: "update_reuse", content: preprocessed, width: 320),
            reuseCase(name: "table_refresh_heavy", content: tableHeavyPreprocessed, width: 320),
        ]
    }

    @MainActor
    private static func scalingCases(theme: MarkdownTheme, parser: MarkdownParser) -> [BenchmarkCase] {
        [1, 4, 16, 160].flatMap { sections -> [BenchmarkCase] in
            let markdown = benchmarkDocument(sections: sections)
            let parsed = parser.parse(markdown)
            let content = MarkdownContent(parserResult: parsed, theme: theme)
            return [
                BenchmarkCase(name: "scale/parse/\(sections)") { iterations in
                    for _ in 0 ..< iterations { autoreleasepool { _ = parser.parse(markdown) } }
                },
                BenchmarkCase(name: "scale/content/\(sections)") { iterations in
                    for _ in 0 ..< iterations { autoreleasepool { _ = MarkdownContent(parserResult: parsed, theme: theme) } }
                },
                reuseCase(name: "scale/build/\(sections)", content: content),
                BenchmarkCase(name: "scale/cold_build/\(sections)", iterationLimit: sections > 16 ? 5 : nil) { iterations in
                    for _ in 0 ..< iterations {
                        autoreleasepool {
                            let view = MarkdownTextView()
                            view.setContentImmediately(content)
                            _ = view.boundingSize(for: 600)
                        }
                    }
                },
            ]
        }
    }

    @MainActor
    private static func streamingCases(theme: MarkdownTheme, parser: MarkdownParser) -> [BenchmarkCase] {
        func streamCase(_ name: String, prefixes: [String], isStreaming: Bool = false, hosted: Bool = false, iterationLimit: Int = 3) -> BenchmarkCase {
            BenchmarkCase(name: name, operations: prefixes.count, iterationLimit: iterationLimit) { iterations in
                for _ in 0 ..< iterations {
                    let view = MarkdownTextView()
                    for prefix in prefixes {
                        autoreleasepool {
                            view.setContentImmediately(MarkdownContent(parserResult: parser.parse(prefix, isStreaming: isStreaming), theme: theme))
                            let height = view.boundingSize(for: 600).height
                            if hosted {
                                view.frame = CGRect(x: 0, y: 0, width: 600, height: height)
                                layoutNow(view)
                            }
                        }
                    }
                }
            }
        }

        let prefixes4 = streamingPrefixes(of: benchmarkDocument(sections: 4), updates: 120)
        let prefixes16 = streamingPrefixes(of: benchmarkDocument(sections: 16), updates: 120)
        let hugeContents = streamingPrefixes(of: benchmarkDocument(sections: 160), updates: 480)
            .suffix(60)
            .map { MarkdownContent(parserResult: parser.parse($0, isStreaming: true), theme: theme) }
        let hugeView = MarkdownTextView()
        let quotePrefixes = streamingPrefixes(of: quoteHeavyMarkdown, updates: 120)

        var cases: [BenchmarkCase] = [
            streamCase("stream/4", prefixes: prefixes4),
            streamCase("stream/16", prefixes: prefixes16),
            streamCase("stream/repaired_16", prefixes: prefixes16, isStreaming: true),
        ]
        cases += [false, true].map { isStreaming in
            BenchmarkCase(name: isStreaming ? "stream/parse_repaired_16" : "stream/parse_16", operations: prefixes16.count, iterationLimit: 10) { iterations in
                for _ in 0 ..< iterations {
                    for prefix in prefixes16 { autoreleasepool { _ = parser.parse(prefix, isStreaming: isStreaming) } }
                }
            }
        }
        cases += [
            BenchmarkCase(name: "stream/tail_repair_16", operations: prefixes16.count, iterationLimit: 10) { iterations in
                for _ in 0 ..< iterations {
                    for prefix in prefixes16 { _ = MarkdownParser.StreamingTail(closing: prefix) }
                }
            },
            streamCase("stream/tail_16", prefixes: Array(prefixes16.suffix(20)), iterationLimit: 5),
            BenchmarkCase(name: "stream/tail_160", operations: hugeContents.count, iterationLimit: 5) { iterations in
                for _ in 0 ..< iterations {
                    for content in hugeContents {
                        autoreleasepool {
                            hugeView.setContentImmediately(content)
                            _ = hugeView.boundingSize(for: 600)
                        }
                    }
                }
            },
        ]
        cases += [(20, 5), (8, 5)].map { rows, columns in
            let prefixes = streamingPrefixes(of: streamingTableMarkdown(rows: rows, columns: columns), updates: 120)
            return streamCase("stream/table_\(rows)x\(columns)", prefixes: prefixes, iterationLimit: 5)
        }
        cases += [
            streamCase("stream/quote_heavy", prefixes: quotePrefixes),
            streamCase("stream/hosted/4", prefixes: prefixes4, hosted: true),
            streamCase("stream/hosted/quote_heavy", prefixes: quotePrefixes, hosted: true),
        ]
        return cases
    }

    @MainActor
    private static func shapeCases(theme: MarkdownTheme, parser: MarkdownParser) -> [BenchmarkCase] {
        let shapes = [
            ("inline_heavy", inlineHeavyMarkdown), ("list_heavy", listHeavyMarkdown),
            ("code_heavy", codeHeavyMarkdown), ("latin_only", latinOnlyMarkdown), ("quote_heavy", quoteHeavyMarkdown),
        ]
        let content = MarkdownContent(parserResult: parser.parse(benchmarkDocument(sections: 4)), theme: theme)
        return shapes.map { name, md in
            reuseCase(name: "shape/\(name)", content: MarkdownContent(parserResult: parser.parse(md), theme: theme))
        } + [
            BenchmarkCase(name: "measure/repeat_width", operations: 8) { iterations in
                let view = MarkdownTextView()
                view.setContentImmediately(content)
                _ = view.boundingSize(for: 600)
                for _ in 0 ..< iterations * 8 { _ = view.boundingSize(for: 600) }
            },
            BenchmarkCase(name: "measure/changing_width", operations: 8) { iterations in
                let view = MarkdownTextView()
                view.setContentImmediately(content)
                for _ in 0 ..< iterations {
                    for step in 0 ..< 8 { _ = view.boundingSize(for: 400 + CGFloat(step) * 37) }
                }
            },
        ]
    }

    @MainActor
    private static func drawCases(theme: MarkdownTheme, parser: MarkdownParser) -> [BenchmarkCase] {
        func prepared(_ markdown: String) -> (MarkdownTextView, CGContext) {
            let view = MarkdownTextView()
            view.setContentImmediately(MarkdownContent(parserResult: parser.parse(markdown), theme: theme))
            view.frame = CGRect(x: 0, y: 0, width: 600, height: view.boundingSize(for: 600).height)
            layoutNow(view)
            let context = CGContext(
                data: nil, width: Int(view.bounds.width), height: Int(view.bounds.height),
                bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue,
            )!
            return (view, context)
        }
        return [("inline_heavy", inlineHeavyMarkdown), ("latin_only", latinOnlyMarkdown)].map { name, md in
            BenchmarkCase(name: "draw/\(name)/repeat") { iterations in
                let (view, context) = prepared(md)
                for _ in 0 ..< iterations { view.textLabelView.textLayout.draw(in: context, visibleRect: view.bounds) }
            }
        } + [
            BenchmarkCase(name: "draw/inline_heavy/first", iterationLimit: 200) { iterations in
                let (view, context) = prepared(inlineHeavyMarkdown)
                for _ in 0 ..< iterations {
                    autoreleasepool {
                        view.textLabelView.reloadTextLayout()
                        layoutNow(view)
                        view.textLabelView.textLayout.draw(in: context, visibleRect: view.bounds)
                    }
                }
            },
        ]
    }

    @MainActor
    private static func localeCases(theme: MarkdownTheme, parser: MarkdownParser) -> [BenchmarkCase] {
        let parsed = parser.parse(benchmarkDocument(sections: 4))
        return ["en_US", "zh-Hans", "zh_CN", "zh-Hant", "zh_TW", "ja_JP"].map { id in
            reuseCase(name: "locale/\(id)", content: MarkdownContent(parserResult: parsed, theme: theme, locale: Locale(identifier: id)))
        }
    }
}

private struct Configuration {
    let iterations: Int
    let warmupIterations: Int
    let filter: String?

    init(arguments: [String]) {
        func arg(_ flag: String) -> String? {
            guard let i = arguments.firstIndex(of: flag), arguments.indices.contains(i + 1) else { return nil }
            return arguments[i + 1]
        }
        iterations = max(1, arg("--iterations").flatMap(Int.init) ?? 30)
        warmupIterations = max(0, arg("--warmup").flatMap(Int.init) ?? 3)
        filter = arg("--filter")
    }
}

private func streamingPrefixes(of markdown: String, updates: Int) -> [String] {
    let chars = Array(markdown)
    let step = max(1, chars.count / max(1, updates))
    var prefixes: [String] = []
    var cursor = 0
    while cursor < chars.count {
        cursor = min(chars.count, cursor + step)
        prefixes.append(String(chars[0 ..< cursor]))
    }
    return prefixes
}

private func streamingTableMarkdown(rows: Int, columns: Int) -> String {
    var out = "下面是对比结果：\n\n| " + (1 ... columns).map { "列 \($0) Column" }.joined(separator: " | ") + " |\n|" + String(repeating: " --- |", count: columns) + "\n"
    for row in 1 ... rows {
        let cells = (1 ... columns).map { c in c % 3 == 0 ? "`v\(row).\(c)`" : c % 3 == 1 ? "\(row * 37 % 101).\(c)" : "中文 \(row) English" }
        out += "| " + cells.joined(separator: " | ") + " |\n"
    }
    return out
}

private func benchmarkDocument(sections: Int) -> String {
    "# 性能基准文档 Performance Baseline\n\n" + (1 ... max(1, sections)).map { i in
        "## 第 \(i) 节 Section \(i)\n\n"
            + "这是一个中等长度的段落，包含 **加粗**、*强调*、`inline code` 以及 [链接](https://example.com/\(i))。English prose follows so the language splitter has to switch scripts inside one paragraph, which is what an assistant reply looks like in practice.\n\n"
            + "- 列表项 \(i).1 with trailing English\n- 列表项 \(i).2 与另外一些中文内容\n- 列表项 \(i).3 `code span` inside a bullet\n\n"
            + "1. 有序列表第一项\n2. 有序列表第二项\n3. 有序列表第三项\n\n"
            + "> 引用块 \(i)：这里是一段被引用的文字，用于测试 blockquote 的排版开销。\n\n"
            + "```swift\nfunc handle\(i)(_ input: String) -> Int {\n    let trimmed = input.trimmingCharacters(in: .whitespaces)\n    return trimmed.count &* \(i)\n}\n```\n\n"
            + "| 列 A | 列 B | 列 C |\n| :-- | :-: | --: |\n| 行 \(i) 单元格 | value \(i) | \(i * 1000) |\n| 第二行内容 | another | \(i * 2000) |\n\n"
    }.joined()
}

private let inlineHeavyMarkdown = (1 ... 40).map { i in
    "第 \(i) 段中文与 English mixed prose，带有 **加粗\(i)**、*强调\(i)*、`code\(i)`、[链接\(i)](https://example.com/\(i)) 和 ~~删除线\(i)~~，日本語かなも少し混ざっています。The paragraph is deliberately long so that the inline renderer has plenty of text nodes to walk through on every rebuild."
}.joined(separator: "\n\n")

private let listHeavyMarkdown = (1 ... 30).map { i in
    "- 第 \(i) 项 bullet item with trailing English text\n  - 嵌套第 \(i) 项 nested item\n1. 有序第 \(i) 项\n- [\(i % 2 == 0 ? "x" : " ")] 任务第 \(i) 项"
}.joined(separator: "\n\n")

private let codeHeavyMarkdown = (1 ... 12).map { i in
    "段落 \(i) before the code block.\n\n```swift\nstruct Model\(i): Codable, Sendable {\n    let identifier: Int\n    let title: String\n    let tags: [String]\n\n    func matches(_ query: String) -> Bool {\n        title.localizedCaseInsensitiveContains(query)\n            || tags.contains { $0.localizedCaseInsensitiveContains(query) }\n    }\n}\n```"
}.joined(separator: "\n\n")

private let quoteHeavyMarkdown = (1 ... 20).map { i in
    "段落 \(i) between the quotes, with English prose to wrap.\n\n> 引用 \(i)：a quoted paragraph long enough to wrap into several lines\n> at the measured width, with **加粗** and `code` inside.\n>\n> > 嵌套引用 \(i) nested inside the outer quote."
}.joined(separator: "\n\n")

private let highlightSwiftSample = (1 ... 6).map { i in
    "/// Loads model \(i) and reports how long it took.\n@MainActor\nfinal class Loader\(i): Sendable {\n    private let url = URL(string: \"https://example.com/\(i)\")!\n    var retries = \(i) // retried before giving up\n\n    func load(_ query: String) async throws -> [Model\(i)] {\n        guard !query.isEmpty else { return [] }\n        let (data, _) = try await URLSession.shared.data(from: url)\n        return try JSONDecoder().decode([Model\(i)].self, from: data)\n    }\n}"
}.joined(separator: "\n\n")

private let highlightPythonSample = (1 ... 6).map { i in
    "@dataclass\nclass Loader\(i):\n    \"\"\"Loads model \(i) and reports how long it took.\"\"\"\n    url: str = \"https://example.com/\(i)\"\n    retries: int = \(i)  # retried before giving up\n\n    def load(self, query: str) -> list[dict]:\n        if not query:\n            return []\n        response = requests.get(self.url, params={\"q\": query}, timeout=3.5)\n        return [item for item in response.json() if item.get(\"ok\") is True]"
}.joined(separator: "\n\n")

private let highlightJSONSample = "[\n" + (1 ... 12).map { i in
    "  {\n    \"id\": \(i),\n    \"title\": \"Model \(i)\",\n    \"score\": \(Double(i) * 1.5),\n    \"tags\": [\"alpha\", \"beta\", null],\n    \"enabled\": \(i % 2 == 0 ? "true" : "false")\n  }"
}.joined(separator: ",\n") + "\n]"

private let latinOnlyMarkdown = (1 ... 40).map { i in
    "Paragraph \(i) of plain latin prose with **bold\(i)**, *emphasis\(i)*, `code\(i)`, [a link\(i)](https://example.com/\(i)) and ~~strike\(i)~~. The paragraph is deliberately long so that the inline renderer has plenty of text nodes to walk through on every single rebuild of the document."
}.joined(separator: "\n\n")

private let benchmarkMarkdown = "# 多语言レンダリング Benchmark\n\n"
    + "中文段落保持稳定。日本語かな交じりの文も同じ段落で扱う。English words stay selectable. العربية داخل الفقرة.\n\n"
    + "## 表格\n\n| 语言 | 内容 | 备注 |\n| --- | --- | --- |\n"
    + "| zh-Hans | 中文单元格<br>第二行 | 表格前后要连续选择 |\n| ja | 日本語かなと漢字 | レイアウトの再利用 |\n"
    + "| mixed | ChatGPT 回复: 这是中文 / これは日本語かな / مرحبا | Mixed locale |\n\n"
    + "## Code\n\n```swift\nstruct Message {\n    let text: String\n    let locale: String\n}\n\n"
    + "let samples = [\n    Message(text: \"中文 日本語かな العربية\", locale: \"mixed\"),\n    Message(text: \"第二行用于测试换行\", locale: \"zh-Hans\"),\n]\n\n"
    + "for sample in samples {\n    print(sample.locale, sample.text)\n}\n```\n\n- 第一项 with English\n- 第二項目かな\n- بند عربي\n\n> 引用块里也要稳定。"

private let benchmarkTableHeavyMarkdown = "# Table Heavy\n\n| 列1 | 列2 | 列3 | 列4 |\n| --- | --- | --- | --- |\n"
    + (1 ... 12).map { i -> String in
        let n = i < 10 ? "0\(i)" : "\(i)"
        return "| 中文 \(n) | 日本語かな \(n) | العربية \(n) | English \(n) |"
    }.joined(separator: "\n")
