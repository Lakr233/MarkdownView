import Foundation
@testable import MarkdownView
import Testing

@MainActor
struct CodeHighlighterSchedulingTests {
    private final class Requester {}
    private let highlighter = CodeHighlighter()

    private func request(_ content: String, language: String = "swift") -> CodeHighlightRequest {
        .init(key: highlighter.key(for: content, language: language), content: content, language: language)
    }

    private func waitUntilCached(_ keys: [Int], attempts: Int = 500) async -> Bool {
        for _ in 0 ..< attempts {
            if keys.allSatisfy({ highlighter.cachedHighlightMap(for: $0) != nil }) { return true }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return false
    }

    @Test
    func `A request from one view survives another view scheduling its own`() async {
        let tag = UUID().uuidString
        let first = request("let first = \"\(tag)\""), queued = request("let queued = \"\(tag)\""), other = request("let other = \"\(tag)\"")
        let viewA = Requester(), viewB = Requester()
        highlighter.scheduleHighlight(requests: [first, queued], requester: ObjectIdentifier(viewA))
        highlighter.scheduleHighlight(requests: [other], requester: ObjectIdentifier(viewB))

        let finished = await waitUntilCached([first.key, queued.key, other.key])
        withExtendedLifetime((viewA, viewB)) {}
        #expect(finished, "a queued request from another view was dropped")
    }

    @Test
    func `A view asking again replaces what it asked for before`() async {
        let tag = UUID().uuidString
        let blocker = request("let blocker = \"\(tag)\"")
        let shorter = request("let streamed = \"\(tag)")
        let longer = request("let streamed = \"\(tag)\"\nprint(streamed)")

        let view = Requester()
        highlighter.scheduleHighlight(requests: [blocker, shorter], requester: ObjectIdentifier(view))
        highlighter.scheduleHighlight(requests: [blocker, longer], requester: ObjectIdentifier(view))

        let finished = await waitUntilCached([blocker.key, longer.key])
        withExtendedLifetime(view) {}
        #expect(finished)
        try? await Task.sleep(for: .milliseconds(300))
        #expect(highlighter.cachedHighlightMap(for: shorter.key) == nil)
    }
}
