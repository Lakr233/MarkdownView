import Foundation
import MarkdownParser
import MarkdownView

extension MarkdownViewBenchmark {
    @MainActor
    static func chatBubbleCases() -> [BenchmarkCase] {
        let theme = MarkdownTheme.default
        let locale = Locale(identifier: "zh-Hans")
        let parser = MarkdownParser()
        let categories: [(String, [String])] = [
            ("prose_list", (0 ..< 20).map(chatProseListMessage)),
            ("blockquote", (0 ..< 20).map(chatBlockquoteMessage)),
            ("code", (0 ..< 20).map(chatCodeMessage)),
            ("table", (0 ..< 20).map(chatTableMessage)),
            ("feed_20", (0 ..< 20).map { $0 % 10 == 2 ? chatBlockquoteMessage($0) : $0 % 10 == 5 ? chatCodeMessage($0) : $0 % 10 == 8 ? chatTableMessage($0) : chatProseListMessage($0) }),
        ]

        func primedView(_ content: MarkdownContent, width: CGFloat, height: CGFloat, defersLayout: Bool = false, make: @MainActor () -> MarkdownTextView = { MarkdownTextView() }) -> MarkdownTextView {
            let view = make()
            view.defersLayoutDuringContentUpdate = defersLayout
            view.frame = CGRect(x: 0, y: 0, width: width, height: height)
            view.setContentImmediately(content, theme: theme)
            layoutNow(view)
            return view
        }

        func recycleSetCase(_ name: String, _ contents: [MarkdownContent], makeView: @escaping @MainActor () -> MarkdownTextView = { MarkdownTextView() }) -> BenchmarkCase {
            BenchmarkCase(name: name, operations: contents.count, iterationLimit: 15) { iterations in
                let view = primedView(contents[0], width: 280, height: 140, make: makeView)
                for _ in 0 ..< iterations {
                    for content in contents { autoreleasepool { view.setContentImmediately(content, theme: theme) } }
                }
            }
        }

        func recycleFullCase(_ name: String, _ contents: [MarkdownContent], _ widths: [CGFloat], _ heights: [CGFloat], defersLayout: Bool = false, makeView: @escaping @MainActor () -> MarkdownTextView = { MarkdownTextView() }) -> BenchmarkCase {
            BenchmarkCase(name: name, operations: contents.count, iterationLimit: 15) { iterations in
                let view = primedView(contents[0], width: widths[0], height: heights[0], defersLayout: defersLayout, make: makeView)
                for _ in 0 ..< iterations {
                    for i in contents.indices {
                        autoreleasepool {
                            view.setContentImmediately(contents[i], theme: theme)
                            view.frame = CGRect(x: 0, y: 0, width: widths[i], height: heights[i])
                            layoutNow(view)
                        }
                    }
                }
            }
        }

        var cases: [BenchmarkCase] = []
        var feed: ([MarkdownContent], [CGFloat], [CGFloat]) = ([], [], [])

        for (name, docs) in categories {
            let contents = docs.map { MarkdownContent(parserResult: parser.parse($0), theme: theme, locale: locale) }
            let widths: [CGFloat] = (0 ..< docs.count).map { 260 + CGFloat(($0 * 17) % 52) }
            let probe = MarkdownTextView()
            let heights = zip(contents, widths).map { c, w -> CGFloat in
                probe.setContentImmediately(c, theme: theme)
                return ceil(probe.boundingSize(for: w).height)
            }
            if name == "feed_20" { feed = (contents, widths, heights) }

            cases += [
                BenchmarkCase(name: "chat/parse/\(name)", operations: docs.count, iterationLimit: 15) { iterations in
                    for _ in 0 ..< iterations {
                        for doc in docs { autoreleasepool { _ = MarkdownContent(markdown: doc, theme: theme, locale: locale) } }
                    }
                },
                recycleSetCase("chat/recycle_set/\(name)", contents),
                BenchmarkCase(name: "chat/sizing_twin/\(name)", operations: contents.count, iterationLimit: 15) { iterations in
                    let twin = MarkdownTextView()
                    for _ in 0 ..< iterations {
                        for i in contents.indices {
                            autoreleasepool {
                                twin.setContentImmediately(contents[i], theme: theme)
                                _ = twin.boundingSize(for: widths[i])
                            }
                        }
                    }
                },
                recycleFullCase("chat/recycle_full/\(name)", contents, widths, heights),
                BenchmarkCase(name: "chat/reset/\(name)", operations: contents.count, iterationLimit: 10) { iterations in
                    let views = contents.indices.map { i -> MarkdownTextView in
                        let v = MarkdownTextView()
                        v.frame = CGRect(x: 0, y: 0, width: widths[i], height: heights[i])
                        return v
                    }
                    for _ in 0 ..< iterations {
                        for i in views.indices {
                            autoreleasepool {
                                views[i].setContentImmediately(contents[i], theme: theme)
                                views[i].setContentImmediately(.init(), theme: theme)
                            }
                        }
                    }
                },
            ]
        }

        let (feedContents, feedWidths, feedHeights) = feed
        cases += [
            BenchmarkCase(name: "chat/measure_only/feed_20", operations: feedContents.count, iterationLimit: 15) { iterations in
                let views = feedContents.map { c -> MarkdownTextView in
                    let v = MarkdownTextView(); v.setContentImmediately(c, theme: theme); return v
                }
                for step in 0 ..< iterations {
                    let jitter = CGFloat((step % 5) * 3)
                    for i in views.indices { autoreleasepool { _ = views[i].boundingSize(for: feedWidths[i] + jitter) } }
                }
            },
            BenchmarkCase(name: "chat/layout_only/feed_20", operations: feedContents.count, iterationLimit: 15) { iterations in
                let views = feedContents.indices.map { primedView(feedContents[$0], width: feedWidths[$0], height: feedHeights[$0]) }
                for step in 0 ..< iterations {
                    let delta: CGFloat = (step % 2 == 0) ? 12 : 0
                    for i in views.indices {
                        autoreleasepool {
                            views[i].frame = CGRect(x: 0, y: 0, width: feedWidths[i] + delta, height: feedHeights[i])
                            layoutNow(views[i])
                        }
                    }
                }
            },
            recycleSetCase("chat/subclass_recycle_set/feed_20", feedContents) { BenchmarkDecoratingView() },
            recycleFullCase("chat/subclass_recycle_full/feed_20", feedContents, feedWidths, feedHeights) { BenchmarkDecoratingView() },
            recycleFullCase("chat/recycle_full_deferred/feed_20", feedContents, feedWidths, feedHeights, defersLayout: true),
            recycleFullCase("chat/subclass_keyed_recycle_full/feed_20", feedContents, feedWidths, feedHeights, defersLayout: true) {
                BenchmarkDecoratingView(cacheKey: "benchmark-mention-v1")
            },
            BenchmarkCase(name: "chat/reset_empty_repeat/feed_20", operations: 20, iterationLimit: 30) { iterations in
                let view = MarkdownTextView()
                view.frame = CGRect(x: 0, y: 0, width: 280, height: 140)
                for _ in 0 ..< iterations * 20 { autoreleasepool { view.setContentImmediately(.init(), theme: theme) } }
            },
        ]
        return cases
    }
}

private final class BenchmarkDecoratingView: MarkdownTextView {
    private let cacheKey: AnyHashable?
    init(cacheKey: AnyHashable? = nil) {
        self.cacheKey = cacheKey
        super.init(textLabelView: MarkdownTextLabelView(), viewProvider: .init())
    }
    @available(*, unavailable) required init?(coder _: NSCoder) { fatalError() }
    override var inlineDecorationCacheKey: AnyHashable? { cacheKey }
    override func decorate(inlineText text: NSAttributedString, theme _: MarkdownTheme) -> NSAttributedString {
        _ = text.string.utf8.contains(UInt8(ascii: "@"))
        return text
    }
}

private func chatProseListMessage(_ i: Int) -> String {
    "第 \(i + 1) 条排查结论：刚才在 **iPhone 16 Pro** 上复现了滑动掉帧，核心原因集中在 `MarkdownTextView.setContentImmediately` 与 [布局路径](https://example.com/trace/\(i)) 的重复排版。\n\n"
        + "主要观察如下：\n- **主线程阻塞**：回收 cell 携带旧的 `bounds`，触发同步 `layoutIfNeeded()` 导致二次 CoreText 排版\n"
        + "- **中文加粗字体查找**：每个 **加粗中文片段 \(i)** 都会重复查询 `fontDescriptor`\n"
        + "- **列表标记分配**：每一项都需要重新构建 `NSParagraphStyle` 与绘制回调，详情见 [Issue #\(100 + i)](https://example.com/issues/\(100 + i))\n"
        + "- **建议动作**：优先消除冗余的 Combine 订阅重建，并缓存不可变段落样式\n\n如果确认方向没问题，我可以立刻按这个顺序推进第 \(i + 1) 阶段优化。"
}

private func chatBlockquoteMessage(_ i: Int) -> String {
    "关于第 \(i + 1) 条引用说明，可以参考设计文档原文：\n\n> **性能红线（第 \(i + 1) 版）**：120Hz 屏幕上单帧预算为 `8.33 ms`，> 滑动聊天流时回收单元格的配置、测量与布局总耗时必须控制在预算内，> 具体指标请见 [基准规范](https://example.com/perf/\(i))。\n>\n> 同时需要保证 CJK 与 English 混排时的字形与换行完全一致。\n\n上面这段引用会在窄屏下自动折行，并带有左侧竖条。"
}

private func chatCodeMessage(_ i: Int) -> String {
    "第 \(i + 1) 步可以把复用逻辑收口为下面的辅助方法：\n\n```swift\n@MainActor\nfunc configureBubble\(i)(_ view: MarkdownTextView, content: MarkdownContent, theme: MarkdownTheme) {\n    view.setContentImmediately(content, theme: theme)\n    let size = view.boundingSize(for: 296)\n    view.frame = CGRect(origin: .zero, size: size)\n}\n```\n\n修改后在 `Release` 配置下重跑基准测试即可对比 `op_ms`。"
}

private func chatTableMessage(_ i: Int) -> String {
    "第 \(i + 1) 轮实测对比如下：\n\n| 阶段 | 优化前 | 优化目标 |\n| :-- | :-: | --: |\n| **解析** `parse` | `\(1.2 + Double(i % 4) * 0.1) ms` | `< 0.5 ms` |\n| **配置** `configure` | `\(18.4 + Double(i % 5)) ms` | `< 2.0 ms` |\n| **布局** `layout` | `\(9.6 + Double(i % 3)) ms` | `< 2.0 ms` |\n\n表格支持横向滚动与完整拷贝，不影响正文选区。"
}
