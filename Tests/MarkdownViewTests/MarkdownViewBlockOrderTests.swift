import Litext
import MarkdownParser
@testable import MarkdownView
import SwiftUI
import Testing

@MainActor
struct MarkdownViewBlockOrderTests {
    @Test(arguments: [180.0 as CGFloat, 220, 260, 320, 420])
    func `Narrow layout keeps every block below the previous block`(width: CGFloat) throws {
        let document = try RenderProbe.fixture("ExampleDocument")
        let view = MarkdownTextView()
        let emptySize = view.boundingSize(for: width)
        view.setContentImmediately(RenderProbe.content(document))
        let measured = view.boundingSize(for: width)
        view.frame = CGRect(x: 0, y: 0, width: width, height: max(emptySize.height, measured.height))
        RenderProbe.layout(view)
        RenderProbe.expectOrderedBlocks(in: view, context: "width \(width)")
    }

    @Test
    func `Shrinking width and stale height keep every block below the previous block`() throws {
        let document = try RenderProbe.fixture("ExampleDocument")
        let view = MarkdownTextView()
        let coordinator = MarkdownViewCoordinator()
        view.setContentImmediately(RenderProbe.content(document))

        for width in stride(from: 700.0 as CGFloat, through: 180, by: -40) {
            let size = coordinator.sizeThatFits(ProposedViewSize(width: width, height: nil), for: view)
                ?? CGSize(width: width, height: view.bounds.height)
            view.frame = CGRect(origin: .zero, size: size)
            RenderProbe.layout(view)
            RenderProbe.expectOrderedBlocks(in: view, context: "width \(width)")
        }

        let wide = view.boundingSize(for: 700)
        view.frame = CGRect(x: 0, y: 0, width: 700, height: wide.height)
        RenderProbe.layout(view)
        view.frame = CGRect(x: 0, y: 0, width: 220, height: wide.height)
        RenderProbe.layout(view)
        RenderProbe.expectOrderedBlocks(in: view, context: "stale height")
    }

    @Test
    func `Hosted markdown keeps blocks ordered while the window narrows`() throws {
        let document = try RenderProbe.fixture("ExampleDocument")
        let hosted = RenderProbe.hostInWindow(ScrollView { MarkdownView(document).padding() }, size: CGSize(width: 800, height: 600))
        defer { hosted.close() }
        let view = try #require(hosted.rootPlatformView.firstDescendant(of: MarkdownTextView.self))

        for width in stride(from: 760.0 as CGFloat, through: 200, by: -40) {
            hosted.resize(to: CGSize(width: width, height: 600))
            RenderProbe.expectOrderedBlocks(in: view, context: "window width \(width)")
        }
    }
}
