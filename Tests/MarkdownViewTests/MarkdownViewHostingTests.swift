@testable import MarkdownView
import QuartzCore
import SwiftUI
import Testing

#if canImport(UIKit)
    import UIKit
#elseif canImport(AppKit)
    import AppKit
#endif

@MainActor
struct MarkdownViewHostingTests {
    private static let codeAndTable = """
    ```swift
    let answer = 42
    ```

    | A | B |
    | - | - |
    | [link](https://example.com) | 2 |
    """

    private static let wrappingParagraph = """
    This is a demo paragraph with enough words to wrap several times when the \
    hosting window becomes narrow, so a stale layout width is easy to detect.
    """

    @Test
    func `Handlers set after content reach the code and table views`() throws {
        let view = RenderProbe.view(Self.codeAndTable)
        let codeView = try #require(view.firstCodeView)
        let tableView = try #require(view.firstTableView)
        #expect(codeView.previewAction == nil)

        view.codePreviewHandler = { _, _ in }
        view.linkHandler = { _, _, _ in }
        #expect(codeView.previewAction != nil)
        #expect(tableView.linkHandler != nil)

        view.codePreviewHandler = nil
        #expect(codeView.previewAction == nil)
    }

    @Test
    func `A selection across a code block or table tints them, and only while it covers them`() throws {
        let view = RenderProbe.view("before\n\n" + Self.codeAndTable + "\n\nafter")
        let codeView = try #require(view.firstCodeView)
        let tableView = try #require(view.firstTableView)
        func isTinted(_ target: PlatformView) -> Bool {
            let hostLayer: CALayer? = target.layer
            return hostLayer?.sublayers?.contains { $0.name == "MarkdownView.selectionTint" } ?? false
        }
        let text = view.textLabelView.attributedText.string as NSString

        view.textLabelView.selectionRange = NSRange(location: 0, length: text.length)
        #expect(isTinted(codeView))
        #expect(isTinted(tableView))

        view.textLabelView.selectionRange = text.range(of: "before")
        #expect(!isTinted(codeView))
        #expect(!isTinted(tableView))

        view.textLabelView.selectionRange = NSRange(location: 0, length: text.length)
        view.textLabelView.selectionRange = nil
        #expect(!isTinted(tableView))
    }

    @Test
    func `Zero-width probe does not report the concrete width as a minimum, while nil and infinity do`() throws {
        let view = MarkdownTextView()
        view.setContentImmediately(.init(markdown: Self.wrappingParagraph))
        let coordinator = MarkdownViewCoordinator()

        let concrete = try #require(coordinator.sizeThatFits(ProposedViewSize(width: 800, height: nil), for: view))
        #expect(concrete.width == 800)

        if let minimum = coordinator.sizeThatFits(ProposedViewSize(width: 0, height: nil), for: view) {
            #expect(minimum.width < 300)
        }

        let ideal = try #require(coordinator.sizeThatFits(ProposedViewSize(width: nil, height: nil), for: view))
        #expect(ideal.width == 800)

        let infinite = try #require(coordinator.sizeThatFits(ProposedViewSize(width: .infinity, height: nil), for: view))
        #expect(infinite.width == 800)
        #expect(infinite.height == concrete.height)
    }

    #if canImport(AppKit) && !canImport(UIKit)
        @Test
        func `An Auto Layout host grows with new content`() {
            let container = NSView(frame: CGRect(x: 0, y: 0, width: 300, height: 2000))
            let view = MarkdownTextView()
            view.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(view)
            NSLayoutConstraint.activate([
                view.leadingAnchor.constraint(equalTo: container.leadingAnchor),
                view.trailingAnchor.constraint(equalTo: container.trailingAnchor),
                view.topAnchor.constraint(equalTo: container.topAnchor),
            ])
            view.setContentImmediately(RenderProbe.content("short"))
            container.layoutSubtreeIfNeeded()
            let shortHeight = view.frame.height

            let longText = Array(repeating: "A paragraph long enough to wrap and add real height.", count: 12).joined(separator: "\n\n")
            view.setContentImmediately(RenderProbe.content(longText))
            container.layoutSubtreeIfNeeded()

            #expect(view.frame.height > shortHeight)
            #expect(abs(view.frame.height - view.boundingSize(for: 300).height) < 1)
        }

        @Test
        func `Switching from content to empty text clears the document`() throws {
            let hosted = RenderProbe.hostInWindow(MarkdownView(RenderProbe.content("old document")), size: CGSize(width: 400, height: 600))
            let view = try #require(hosted.rootPlatformView.firstDescendant(of: MarkdownTextView.self))
            #expect(view.textLabelView.attributedText.string.contains("old document"))

            hosted.rootView = MarkdownView("")
            hosted.layout()
            #expect(!view.textLabelView.attributedText.string.contains("old document"))
        }

        @Test
        func `Drag-select autoscroll honours the scroll view's content insets`() {
            let scrollView = NSScrollView(frame: CGRect(x: 0, y: 0, width: 300, height: 200))
            scrollView.automaticallyAdjustsContentInsets = false
            scrollView.contentInsets = NSEdgeInsets(top: 40, left: 0, bottom: 40, right: 0)
            let longText = Array(repeating: "A paragraph long enough to wrap and add real height.", count: 20).joined(separator: "\n\n")
            let view = RenderProbe.view(longText, width: 300)
            scrollView.documentView = view
            view.trackedScrollView = scrollView
            let clipView = scrollView.contentView

            clipView.scroll(to: CGPoint(x: 0, y: -40))
            scrollView.reflectScrolledClipView(clipView)
            #expect(clipView.bounds.minY == -40)
            view.textLabelView(view.textLabelView, didDragSelectionAt: CGPoint(x: 10, y: -200))
            #expect(clipView.bounds.minY == -40)

            let edge = scrollView.documentVisibleRect.maxY - 16
            view.textLabelView(view.textLabelView, didDragSelectionAt: CGPoint(x: 10, y: edge + 5))
            #expect(abs(clipView.bounds.minY - (-40 + 5)) < 0.5)

            view.textLabelView(view.textLabelView, didDragSelectionAt: CGPoint(x: 10, y: view.bounds.height + 1000))
            let bottom = view.bounds.height + 40 - clipView.bounds.height
            #expect(abs(clipView.bounds.minY - bottom) < 0.5)
        }

        @Test
        func `SwiftUI host reflows markdown text when the window shrinks`() throws {
            let hosted = RenderProbe.hostInWindow(ScrollView { MarkdownView(Self.wrappingParagraph) }, size: CGSize(width: 800, height: 600))
            let view = try #require(hosted.rootPlatformView.firstDescendant(of: MarkdownTextView.self))
            let wideFrame = view.frame
            #expect(wideFrame.width > 0)

            hosted.resize(to: CGSize(width: 400, height: 600))
            let narrowFrame = view.frame
            #expect(narrowFrame.width <= 400)
            #expect(narrowFrame.height > wideFrame.height || wideFrame.width <= 400)
            #expect(view.textLabelView.frame.width <= narrowFrame.width + 0.5)
        }

        @Test
        func `Deferred throttled apply still grows the hosted height`() async throws {
            let hosted = RenderProbe.hostInWindow(ScrollView { MarkdownView("short") }, size: CGSize(width: 400, height: 600))
            let view = try #require(hosted.rootPlatformView.firstDescendant(of: MarkdownTextView.self))
            let initialHeight = view.frame.height
            #expect(initialHeight > 0)

            let longText = Array(repeating: "A paragraph long enough to wrap and add real height.", count: 12).joined(separator: "\n\n")
            hosted.rootView = ScrollView { MarkdownView("short but changed") }
            hosted.layout()
            hosted.rootView = ScrollView { MarkdownView(longText) }
            hosted.layout()

            for _ in 0 ..< 30 { try await Task.sleep(nanoseconds: 10_000_000) }
            hosted.layout()

            #expect(view.frame.height >= view.textLabelView.intrinsicContentSize.height - 0.5)
            #expect(view.frame.height > initialHeight)
        }
    #endif

    private struct LinkHost: View {
        var showsMarkdown = true
        var markdown: String
        var handler: ((LinkPayload, NSRange, CGPoint) -> Void)?
        var onOpenURL: (URL) -> Void

        var body: some View {
            Group {
                if showsMarkdown {
                    MarkdownView(markdown)
                        .linkHandler(handler)
                }
            }
            .environment(\.openURL, OpenURLAction { url in
                onOpenURL(url)
                return .handled
            })
        }
    }

    @Test
    func `SwiftUI links fall back to openURL, honour linkHandler across body and tables, and update without rebuilding`() throws {
        let markdown = """
        Read [docs](https://example.com/docs) and [file](file:///tmp/demo.swift).

        | A | B |
        | - | - |
        | [cell](https://example.com/table) | 2 |
        """

        var openedURLs: [URL] = []
        let hosted = RenderProbe.hostInWindow(
            LinkHost(markdown: markdown, handler: nil, onOpenURL: { openedURLs.append($0) }),
            size: CGSize(width: 480, height: 600),
        )
        defer { hosted.close() }

        let view = try #require(hosted.rootPlatformView.firstDescendant(of: MarkdownTextView.self))
        let tableView = try #require(view.firstTableView)
        let bodyRegions = view.textLabelView.textLayout.highlightRegions.filter { $0.kind == .link }
        let docsRegion = try #require(bodyRegions.first { ($0.attributes[.link] as? String) == "https://example.com/docs" })
        let fileRegion = try #require(bodyRegions.first { ($0.attributes[.link] as? String) == "file:///tmp/demo.swift" })
        let tableCell = try #require(tableView.cellViews.first { $0.attributedText.string == "cell" })
        let tableRegion = try #require(tableCell.textLayout.highlightRegions.first { $0.kind == .link })

        // Default behavior: forwards links in both body text and tables to SwiftUI's openURL environment action.
        view.textLabelView(view.textLabelView, didTapHighlightRegion: docsRegion, at: CGPoint(x: 12, y: 14))
        tableView.textLabelView(tableCell, didTapHighlightRegion: tableRegion, at: CGPoint(x: 8, y: 6))
        #expect(openedURLs.map(\.absoluteString) == ["https://example.com/docs", "https://example.com/table"])

        // Installing a custom linkHandler suppresses openURL and does not rebuild the rendered document.
        let contentBefore = view.content
        let attributedBefore = view.textLabelView.attributedText
        let expandedTable = TableSheetContent(tableView).makeTableView()
        expandedTable.frame = CGRect(x: 0, y: 0, width: 480, height: expandedTable.intrinsicContentHeight)
        RenderProbe.layout(expandedTable)
        var firstHandled: [(destination: String, range: NSRange, point: CGPoint)] = []
        hosted.rootView = LinkHost(
            markdown: markdown,
            handler: { payload, range, point in
                if case let .string(destination) = payload {
                    firstHandled.append((destination, range, point))
                }
            },
            onOpenURL: { openedURLs.append($0) },
        )
        hosted.layout()
        #expect(view.content === contentBefore)
        #expect(view.textLabelView.attributedText === attributedBefore)

        view.textLabelView(view.textLabelView, didTapHighlightRegion: fileRegion, at: CGPoint(x: 20, y: 24))
        tableView.textLabelView(tableCell, didTapHighlightRegion: tableRegion, at: CGPoint(x: 4, y: 5))
        #expect(openedURLs.count == 2)
        #expect(firstHandled.map(\.destination) == ["file:///tmp/demo.swift", "https://example.com/table"])
        let first = try #require(firstHandled.first)
        #expect(first.range == fileRegion.stringRange)
        #expect(first.point == CGPoint(x: 20, y: 24))

        // Replacing the handler routes subsequent taps—including from an already-opened table sheet—to the latest closure.
        var secondHandled: [String] = []
        hosted.rootView = LinkHost(
            markdown: markdown,
            handler: { payload, _, _ in
                if case let .string(destination) = payload { secondHandled.append(destination) }
            },
            onOpenURL: { openedURLs.append($0) },
        )
        hosted.layout()
        #expect(view.content === contentBefore)

        view.textLabelView(view.textLabelView, didTapHighlightRegion: docsRegion, at: .zero)
        let expandedCell = try #require(expandedTable.cellViews.first { $0.attributedText.string == "cell" })
        let expandedRegion = try #require(expandedCell.textLayout.highlightRegions.first { $0.kind == .link })
        expandedTable.textLabelView(expandedCell, didTapHighlightRegion: expandedRegion, at: .zero)
        #expect(firstHandled.count == 2)
        #expect(secondHandled == ["https://example.com/docs", "https://example.com/table"])

        // Clearing the handler restores the openURL fallback without rebuilding.
        hosted.rootView = LinkHost(markdown: markdown, handler: nil, onOpenURL: { openedURLs.append($0) })
        hosted.layout()
        #expect(view.content === contentBefore)

        view.textLabelView(view.textLabelView, didTapHighlightRegion: docsRegion, at: .zero)
        #expect(openedURLs.count == 3)
        #expect(openedURLs.last?.absoluteString == "https://example.com/docs")

        // Replacing only the environment openURL action routes taps to the new action without rebuilding.
        var reboundOpenedURLs: [URL] = []
        hosted.rootView = LinkHost(markdown: markdown, handler: nil, onOpenURL: { reboundOpenedURLs.append($0) })
        hosted.layout()
        #expect(view.content === contentBefore)

        view.textLabelView(view.textLabelView, didTapHighlightRegion: docsRegion, at: .zero)
        #expect(openedURLs.count == 3)
        #expect(reboundOpenedURLs.map(\.absoluteString) == ["https://example.com/docs"])
    }

    @Test
    func `Expanded table links keep working after the source SwiftUI MarkdownView disappears`() async throws {
        let markdown = """
        | A | B |
        | - | - |
        | [cell](https://example.com/table) | 2 |
        """

        func makeDetachedTable(
            handler: ((LinkPayload, NSRange, CGPoint) -> Void)?,
            onOpenURL: @escaping (URL) -> Void,
        ) async throws -> (table: TableView, cell: TextLabelView, region: TextLabel.HighlightRegion, sourceView: () -> MarkdownTextView?) {
            weak var weakSourceView: MarkdownTextView?
            let result: (TableView, TextLabelView, TextLabel.HighlightRegion) = try autoreleasepool {
                let hosted = RenderProbe.hostInWindow(
                    LinkHost(markdown: markdown, handler: handler, onOpenURL: onOpenURL),
                    size: CGSize(width: 480, height: 300),
                )
                defer { hosted.close() }
                let sourceView = try #require(hosted.rootPlatformView.firstDescendant(of: MarkdownTextView.self))
                weakSourceView = sourceView
                let sourceTable = try #require(sourceView.firstTableView)
                let expandedTable = TableSheetContent(sourceTable).makeTableView()
                expandedTable.frame = CGRect(x: 0, y: 0, width: 480, height: expandedTable.intrinsicContentHeight)
                RenderProbe.layout(expandedTable)
                let expandedCell = try #require(expandedTable.cellViews.first { $0.attributedText.string == "cell" })
                let expandedRegion = try #require(expandedCell.textLayout.highlightRegions.first { $0.kind == .link })
                hosted.rootView = LinkHost(showsMarkdown: false, markdown: markdown, handler: handler, onOpenURL: onOpenURL)
                hosted.layout()
                #if canImport(UIKit)
                    hosted.window.rootViewController = nil
                #elseif canImport(AppKit)
                    hosted.window.contentView = nil
                #endif
                return (expandedTable, expandedCell, expandedRegion)
            }
            for _ in 0 ..< 50 where weakSourceView != nil {
                try await Task.sleep(for: .milliseconds(10))
            }
            return (result.0, result.1, result.2, { weakSourceView })
        }

        var openedURLs: [URL] = []
        let detachedDefault = try await makeDetachedTable(handler: nil, onOpenURL: { openedURLs.append($0) })
        #expect(detachedDefault.sourceView() == nil)
        detachedDefault.table.textLabelView(detachedDefault.cell, didTapHighlightRegion: detachedDefault.region, at: .zero)
        #expect(openedURLs.map(\.absoluteString) == ["https://example.com/table"])

        var handled: [String] = []
        let detachedCustom = try await makeDetachedTable(
            handler: { payload, _, _ in
                if case let .string(destination) = payload { handled.append(destination) }
            },
            onOpenURL: { _ in },
        )
        #expect(detachedCustom.sourceView() == nil)
        detachedCustom.table.textLabelView(detachedCustom.cell, didTapHighlightRegion: detachedCustom.region, at: .zero)
        #expect(handled == ["https://example.com/table"])
    }

    @Test
    func `Coordinator link fallback handles URL payloads and ignores empty string destinations`() throws {
        var opened: [URL] = []
        let coordinator = MarkdownViewCoordinator()
        coordinator.linkDispatch.openURL = OpenURLAction { url in
            opened.append(url)
            return .handled
        }

        let directURL = try #require(URL(string: "https://example.com/direct"))
        coordinator.linkDispatch.handle(.url(directURL), range: NSRange(location: 0, length: 4), at: .zero)
        coordinator.linkDispatch.handle(.string(""), range: NSRange(location: 0, length: 0), at: .zero)
        #expect(opened == [directURL])
    }

    @Test
    func `boundingSize is deterministic across repeated widths and updates when content grows`() {
        let view = RenderProbe.view(Self.wrappingParagraph, width: 480)
        let wide1 = view.boundingSize(for: 480)
        let wide2 = view.boundingSize(for: 480)
        let narrow = view.boundingSize(for: 200)
        #expect(wide1 == wide2)
        #expect(narrow.height > wide1.height)

        RenderProbe.show(Self.wrappingParagraph + "\n\n" + Self.wrappingParagraph, in: view, width: 480)
        #expect(view.boundingSize(for: 480).height > wide1.height)
    }
}
