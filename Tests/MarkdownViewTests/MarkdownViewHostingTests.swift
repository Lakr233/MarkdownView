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
