import Foundation
import MarkdownParser
import MarkdownView

#if canImport(UIKit)
    import UIKit
#elseif canImport(AppKit)
    import AppKit
#endif

extension MarkdownViewBenchmark {
    /// Realistic chat-bubble scrolling & recycling benchmarks matching mobile/desktop
    /// transcript feeds (iPhone bubble widths ~260–310 pt, recycled rows with existing
    /// non-zero bounds, sizing twin measurement, layout + context view sync, and reset).
    @MainActor
    static func chatBubbleCases() -> [BenchmarkCase] {
        let theme = MarkdownTheme.default
        let locale = Locale(identifier: "zh-Hans")
        let parser = MarkdownParser()

        let proseListDocs = (0 ..< 20).map(chatProseListMessage)
        let blockquoteDocs = (0 ..< 20).map(chatBlockquoteMessage)
        let codeDocs = (0 ..< 20).map(chatCodeMessage)
        let tableDocs = (0 ..< 20).map(chatTableMessage)
        let feedDocs: [String] = (0 ..< 20).map { index in
            switch index % 10 {
            case 2: chatBlockquoteMessage(index)
            case 5: chatCodeMessage(index)
            case 8: chatTableMessage(index)
            default: chatProseListMessage(index)
            }
        }

        let categories: [(String, [String])] = [
            ("prose_list", proseListDocs),
            ("blockquote", blockquoteDocs),
            ("code", codeDocs),
            ("table", tableDocs),
            ("feed_20", feedDocs),
        ]

        var cases: [BenchmarkCase] = []

        for (name, docs) in categories {
            let contents = docs.map {
                MarkdownContent(parserResult: parser.parse($0), theme: theme, locale: locale)
            }
            let bubbleWidths: [CGFloat] = (0 ..< docs.count).map { 260 + CGFloat(($0 * 17) % 52) }
            // Pre-measure heights once so the isolated `layout` phase uses realistic heights.
            let measuredHeights: [CGFloat] = {
                let probe = MarkdownTextView()
                return zip(contents, bubbleWidths).map { content, width in
                    probe.setContentImmediately(content, theme: theme)
                    return ceil(probe.boundingSize(for: width).height)
                }
            }()

            // Phase 1: Parse + preprocess `MarkdownContent(markdown:theme:locale:)`
            cases.append(BenchmarkCase(
                name: "chat/parse/\(name)",
                operations: docs.count,
                iterationLimit: 15,
            ) { iterations in
                for _ in 0 ..< iterations {
                    for doc in docs {
                        autoreleasepool {
                            _ = MarkdownContent(markdown: doc, theme: theme, locale: locale)
                        }
                    }
                }
            })

            // Phase 2: Recycled `setContentImmediately(content, theme:)` on a view
            // that ALREADY holds the previous message's non-zero bounds (like a
            // recycled transcript row during scrolling).
            cases.append(BenchmarkCase(
                name: "chat/recycle_set/\(name)",
                operations: contents.count,
                iterationLimit: 15,
            ) { iterations in
                let view = MarkdownTextView()
                view.frame = CGRect(x: 0, y: 0, width: 280, height: 140)
                view.setContentImmediately(contents[0], theme: theme)
                layoutViewNow(view)
                for _ in 0 ..< iterations {
                    for index in contents.indices {
                        autoreleasepool {
                            view.setContentImmediately(contents[index], theme: theme)
                        }
                    }
                }
            })

            // Phase 3: Off-screen sizing twin (`setContentImmediately` + `boundingSize(for:)`)
            // on a zero-bounds view switching across 20 distinct chat messages.
            cases.append(BenchmarkCase(
                name: "chat/sizing_twin/\(name)",
                operations: contents.count,
                iterationLimit: 15,
            ) { iterations in
                let twin = MarkdownTextView()
                for _ in 0 ..< iterations {
                    for index in contents.indices {
                        autoreleasepool {
                            twin.setContentImmediately(contents[index], theme: theme)
                            _ = twin.boundingSize(for: bubbleWidths[index])
                        }
                    }
                }
            })

            // Phase 4: Full recycled row cycle (`setContentImmediately` -> `frame = newFrame` -> `layout`)
            // across 20 distinct messages with realistic varying bubble widths & heights.
            cases.append(BenchmarkCase(
                name: "chat/recycle_full/\(name)",
                operations: contents.count,
                iterationLimit: 15,
            ) { iterations in
                let view = MarkdownTextView()
                view.frame = CGRect(x: 0, y: 0, width: bubbleWidths[0], height: measuredHeights[0])
                view.setContentImmediately(contents[0], theme: theme)
                layoutViewNow(view)
                for _ in 0 ..< iterations {
                    for index in contents.indices {
                        autoreleasepool {
                            view.setContentImmediately(contents[index], theme: theme)
                            view.frame = CGRect(
                                x: 0,
                                y: 0,
                                width: bubbleWidths[index],
                                height: measuredHeights[index],
                            )
                            layoutViewNow(view)
                        }
                    }
                }
            })

            // Phase 5: Reset / release-views cost (`setContentImmediately(.init(), theme:)`
            // right after displaying each message, then re-populating).
            // We time only the reset call by excluding setup? Better: measure reset+empty directly
            // alternating message -> empty, and also report pure reset on a pre-populated array of views.
            cases.append(BenchmarkCase(
                name: "chat/reset/\(name)",
                operations: contents.count,
                iterationLimit: 10,
            ) { iterations in
                let views: [MarkdownTextView] = contents.indices.map { index in
                    let view = MarkdownTextView()
                    view.frame = CGRect(x: 0, y: 0, width: bubbleWidths[index], height: measuredHeights[index])
                    return view
                }
                for _ in 0 ..< iterations {
                    // Populate outside timing? BenchmarkCase times the whole closure, so measure
                    // `setContentImmediately(.init(), theme:)` directly after an empty/populated pair,
                    // keeping setup cost minimal or using a dedicated reset-only loop on 20 views.
                    for index in views.indices {
                        autoreleasepool {
                            views[index].setContentImmediately(contents[index], theme: theme)
                            views[index].setContentImmediately(.init(), theme: theme)
                        }
                    }
                }
            })
        }

        // Pure phase-breakdown on `feed_20` (prints individual ms for parse / set / measure / layout / reset
        // and runs a single combined case, plus pure layout-only and pure measure-only cases).
        let feedContents = feedDocs.map {
            MarkdownContent(parserResult: parser.parse($0), theme: theme, locale: locale)
        }
        let feedWidths: [CGFloat] = (0 ..< feedDocs.count).map { 260 + CGFloat(($0 * 17) % 52) }
        let feedHeights: [CGFloat] = {
            let probe = MarkdownTextView()
            return zip(feedContents, feedWidths).map { content, width in
                probe.setContentImmediately(content, theme: theme)
                return ceil(probe.boundingSize(for: width).height)
            }
        }()

        // Isolated `boundingSize(for:)` after content is already loaded on 20 distinct views (cold width each round).
        cases.append(BenchmarkCase(
            name: "chat/measure_only/feed_20",
            operations: feedContents.count,
            iterationLimit: 15,
        ) { iterations in
            let views: [MarkdownTextView] = feedContents.map { content in
                let view = MarkdownTextView()
                view.setContentImmediately(content, theme: theme)
                return view
            }
            for step in 0 ..< iterations {
                let jitter = CGFloat((step % 5) * 3)
                for index in views.indices {
                    autoreleasepool {
                        _ = views[index].boundingSize(for: feedWidths[index] + jitter)
                    }
                }
            }
        })

        // Isolated `layout()` + `syncContextViewLayout()` after content & frame change on 20 views.
        cases.append(BenchmarkCase(
            name: "chat/layout_only/feed_20",
            operations: feedContents.count,
            iterationLimit: 15,
        ) { iterations in
            let views: [MarkdownTextView] = feedContents.indices.map { index in
                let view = MarkdownTextView()
                view.setContentImmediately(feedContents[index], theme: theme)
                view.frame = CGRect(x: 0, y: 0, width: feedWidths[index], height: feedHeights[index])
                layoutViewNow(view)
                return view
            }
            for step in 0 ..< iterations {
                let widthDelta: CGFloat = (step % 2 == 0) ? 12 : 0
                for index in views.indices {
                    autoreleasepool {
                        views[index].frame = CGRect(
                            x: 0,
                            y: 0,
                            width: feedWidths[index] + widthDelta,
                            height: feedHeights[index],
                        )
                        layoutViewNow(views[index])
                    }
                }
            }
        })

        // Realistic subclass overriding `decorate(inlineText:theme:)` (like AirBuild's
        // `ChatMarkdownView` checking for `@mention` in every text run).
        cases.append(BenchmarkCase(
            name: "chat/subclass_recycle_set/feed_20",
            operations: feedContents.count,
            iterationLimit: 15,
        ) { iterations in
            let view = BenchmarkDecoratingView()
            view.frame = CGRect(x: 0, y: 0, width: 280, height: 140)
            view.setContentImmediately(feedContents[0], theme: theme)
            layoutViewNow(view)
            for _ in 0 ..< iterations {
                for index in feedContents.indices {
                    autoreleasepool {
                        view.setContentImmediately(feedContents[index], theme: theme)
                    }
                }
            }
        })

        cases.append(BenchmarkCase(
            name: "chat/subclass_recycle_full/feed_20",
            operations: feedContents.count,
            iterationLimit: 15,
        ) { iterations in
            let view = BenchmarkDecoratingView()
            view.frame = CGRect(x: 0, y: 0, width: feedWidths[0], height: feedHeights[0])
            view.setContentImmediately(feedContents[0], theme: theme)
            layoutViewNow(view)
            for _ in 0 ..< iterations {
                for index in feedContents.indices {
                    autoreleasepool {
                        view.setContentImmediately(feedContents[index], theme: theme)
                        view.frame = CGRect(
                            x: 0,
                            y: 0,
                            width: feedWidths[index],
                            height: feedHeights[index],
                        )
                        layoutViewNow(view)
                    }
                }
            }
        })

        // Opt-in `defersLayoutDuringContentUpdate = true` across full recycled feed (including code/table/blockquote).
        cases.append(BenchmarkCase(
            name: "chat/recycle_full_deferred/feed_20",
            operations: feedContents.count,
            iterationLimit: 15,
        ) { iterations in
            let view = MarkdownTextView()
            view.defersLayoutDuringContentUpdate = true
            view.frame = CGRect(x: 0, y: 0, width: feedWidths[0], height: feedHeights[0])
            view.setContentImmediately(feedContents[0], theme: theme)
            layoutViewNow(view)
            for _ in 0 ..< iterations {
                for index in feedContents.indices {
                    autoreleasepool {
                        view.setContentImmediately(feedContents[index], theme: theme)
                        view.frame = CGRect(
                            x: 0,
                            y: 0,
                            width: feedWidths[index],
                            height: feedHeights[index],
                        )
                        layoutViewNow(view)
                    }
                }
            }
        })

        // Opt-in subclass with `defersLayoutDuringContentUpdate = true` + `inlineDecorationCacheKey`.
        cases.append(BenchmarkCase(
            name: "chat/subclass_keyed_recycle_full/feed_20",
            operations: feedContents.count,
            iterationLimit: 15,
        ) { iterations in
            let view = BenchmarkKeyedDecoratingView()
            view.defersLayoutDuringContentUpdate = true
            view.frame = CGRect(x: 0, y: 0, width: feedWidths[0], height: feedHeights[0])
            view.setContentImmediately(feedContents[0], theme: theme)
            layoutViewNow(view)
            for _ in 0 ..< iterations {
                for index in feedContents.indices {
                    autoreleasepool {
                        view.setContentImmediately(feedContents[index], theme: theme)
                        view.frame = CGRect(
                            x: 0,
                            y: 0,
                            width: feedWidths[index],
                            height: feedHeights[index],
                        )
                        layoutViewNow(view)
                    }
                }
            }
        })

        // Isolated reset (`setContentImmediately(.init(), theme:)`) on an empty view.
        cases.append(BenchmarkCase(
            name: "chat/reset_empty_repeat/feed_20",
            operations: 20,
            iterationLimit: 30,
        ) { iterations in
            let view = MarkdownTextView()
            view.frame = CGRect(x: 0, y: 0, width: 280, height: 140)
            for _ in 0 ..< iterations {
                for _ in 0 ..< 20 {
                    autoreleasepool {
                        view.setContentImmediately(.init(), theme: theme)
                    }
                }
            }
        })

        return cases
    }

    @MainActor
    private static func layoutViewNow(_ view: MarkdownTextView) {
        #if canImport(UIKit)
            view.setNeedsLayout()
            view.layoutIfNeeded()
        #elseif canImport(AppKit)
            view.needsLayout = true
            view.layoutSubtreeIfNeeded()
        #endif
    }
}

private final class BenchmarkDecoratingView: MarkdownTextView {
    override func decorate(inlineText text: NSAttributedString, theme _: MarkdownTheme) -> NSAttributedString {
        guard text.string.utf8.contains(UInt8(ascii: "@")) else { return text }
        return text
    }
}

private final class BenchmarkKeyedDecoratingView: MarkdownTextView {
    override var inlineDecorationCacheKey: AnyHashable? {
        "benchmark-mention-v1"
    }

    override func decorate(inlineText text: NSAttributedString, theme _: MarkdownTheme) -> NSAttributedString {
        guard text.string.utf8.contains(UInt8(ascii: "@")) else { return text }
        return text
    }
}

// MARK: - Realistic Chat Message Fixtures

private func chatProseListMessage(_ index: Int) -> String {
    """
    第 \(index + 1) 条排查结论：刚才在 **iPhone 16 Pro** 上复现了滑动掉帧，核心原因集中在 \
    `MarkdownTextView.setContentImmediately` 与 [布局路径](https://example.com/trace/\(index)) 的重复排版。

    主要观察如下：
    - **主线程阻塞**：回收 cell 携带旧的 `bounds`，触发同步 `layoutIfNeeded()` 导致二次 CoreText 排版
    - **中文加粗字体查找**：每个 **加粗中文片段 \(index)** 都会重复查询 `fontDescriptor`
    - **列表标记分配**：每一项都需要重新构建 `NSParagraphStyle` 与绘制回调，详情见 [Issue #\(100 + index)](https://example.com/issues/\(100 + index))
    - **建议动作**：优先消除冗余的 Combine 订阅重建，并缓存不可变段落样式

    如果确认方向没问题，我可以立刻按这个顺序推进第 \(index + 1) 阶段优化。
    """
}

private func chatBlockquoteMessage(_ index: Int) -> String {
    """
    关于第 \(index + 1) 条引用说明，可以参考设计文档原文：

    > **性能红线（第 \(index + 1) 版）**：120Hz 屏幕上单帧预算为 `8.33 ms`，\
    > 滑动聊天流时回收单元格的配置、测量与布局总耗时必须控制在预算内，\
    > 具体指标请见 [基准规范](https://example.com/perf/\(index))。
    >
    > 同时需要保证 CJK 与 English 混排时的字形与换行完全一致。

    上面这段引用会在窄屏下自动折行，并带有左侧竖条。
    """
}

private func chatCodeMessage(_ index: Int) -> String {
    """
    第 \(index + 1) 步可以把复用逻辑收口为下面的辅助方法：

    ```swift
    @MainActor
    func configureBubble\(index)(_ view: MarkdownTextView, content: MarkdownContent, theme: MarkdownTheme) {
        view.setContentImmediately(content, theme: theme)
        let size = view.boundingSize(for: 296)
        view.frame = CGRect(origin: .zero, size: size)
    }
    ```

    修改后在 `Release` 配置下重跑基准测试即可对比 `op_ms`。
    """
}

private func chatTableMessage(_ index: Int) -> String {
    """
    第 \(index + 1) 轮实测对比如下：

    | 阶段 | 优化前 | 优化目标 |
    | :-- | :-: | --: |
    | **解析** `parse` | `\(1.2 + Double(index % 4) * 0.1) ms` | `< 0.5 ms` |
    | **配置** `configure` | `\(18.4 + Double(index % 5)) ms` | `< 2.0 ms` |
    | **布局** `layout` | `\(9.6 + Double(index % 3)) ms` | `< 2.0 ms` |

    表格支持横向滚动与完整拷贝，不影响正文选区。
    """
}
