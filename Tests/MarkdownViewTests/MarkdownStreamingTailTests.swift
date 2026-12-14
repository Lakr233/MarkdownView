import Foundation
import MarkdownParser
@testable import MarkdownView
import SwiftUI
import Testing

@MainActor
struct MarkdownStreamingTailTests {
    private static func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0 ..< 100 where !condition() { try await Task.sleep(nanoseconds: 20_000_000) }
    }

    @Test(arguments: ["ExampleDocument", "MultilingualStress"])
    func `Every prefix is only cut and extended at its end`(fixture: String) throws {
        let document = try RenderProbe.fixture(fixture)
        let parser = MarkdownParser()
        var repairedCount = 0
        for prefix in RenderProbe.prefixes(of: document, step: 1) {
            let tail = MarkdownParser.StreamingTail(closing: prefix)
            let repaired = tail.applied(to: prefix)
            #expect(tail.keptLength <= prefix.utf8.count)
            #expect(repaired.utf8.starts(with: prefix.utf8.prefix(tail.keptLength)))
            guard repaired != prefix else { continue }
            repairedCount += 1
            let plain = parser.parse(prefix).document, streamed = parser.parse(repaired).document
            let settled = min(plain.count, streamed.count) - 1
            if settled > 0 {
                #expect(Array(plain.prefix(settled)) == Array(streamed.prefix(settled)), "after \(prefix.count) chars")
            }
        }
        #expect(repairedCount > 0)
        #expect(parser.parse(document, isStreaming: true).document == parser.parse(document).document)
    }

    @Test
    func `Streaming with the repair keeps reusing every settled block`() throws {
        let document = try RenderProbe.fixture("ExampleDocument")
        var totals: [Bool: Int] = [:]
        for isStreaming in [false, true] {
            let view = MarkdownTextView()
            view.frame = CGRect(x: 0, y: 0, width: 480, height: 10)
            var total = 0
            for prefix in RenderProbe.prefixes(of: document, step: 7) {
                let content = RenderProbe.content(prefix, isStreaming: isStreaming)
                if view.blockFragmentCache.isUsable(with: view.theme, for: content) {
                    let hits = content.blocks.indices.count { view.blockFragmentCache.hit(at: $0, matching: content.blocks[$0]) != nil }
                    total += hits
                    if isStreaming { #expect(hits >= content.blocks.count - 2, "after \(prefix.count) chars") }
                }
                view.setContentImmediately(content)
                RenderProbe.layout(view)
            }
            totals[isStreaming] = total
        }
        let plain = try #require(totals[false]), streamed = try #require(totals[true])
        #expect(streamed >= plain * 95 / 100, "\(streamed) hits streaming, \(plain) plain")
    }

    @Test
    func `The repaired stream mostly only appends text`() {
        let document = "Hello **bold** and *it* with `code`, and ~~gone~~ at the end."
        let prefixes = RenderProbe.prefixes(of: document, step: 1)
        var appends: [Bool: Int] = [:]
        for isStreaming in [false, true] {
            let view = MarkdownTextView()
            var previous = "", count = 0
            for prefix in prefixes {
                view.setContentImmediately(RenderProbe.content(prefix, isStreaming: isStreaming))
                let shown = view.textLabelView.attributedText.string
                    .replacingOccurrences(of: "\u{FFFC}", with: "")
                    .trimmingCharacters(in: .newlines)
                if shown.hasPrefix(previous) { count += 1 }
                previous = shown
            }
            appends[isStreaming] = count
        }
        #expect(appends[true] == prefixes.count && (appends[false] ?? 0) < prefixes.count)
    }

    @Test
    func `Ending a stream reparses only when repair modified the text`() async throws {
        let reparsedView = MarkdownTextView(), reparsedCoord = MarkdownViewCoordinator()
        reparsedCoord.setTextThrottled("Hello **bold", theme: .default, isStreaming: true, on: reparsedView)
        #expect(reparsedView.content.blocks == [.paragraph(content: [.text("Hello "), .strong(children: [.text("bold")])])])

        reparsedCoord.setTextThrottled("Hello **bold", theme: .default, isStreaming: false, on: reparsedView)
        let plain: [MarkdownBlockNode] = [.paragraph(content: [.text("Hello **bold")])]
        try await Self.waitUntil { reparsedView.content.blocks == plain }
        #expect(reparsedView.content.blocks == plain)

        let keptView = MarkdownTextView(), keptCoord = MarkdownViewCoordinator()
        keptCoord.setTextThrottled("Hello **bold**.", theme: .default, isStreaming: true, on: keptView)
        let shown = keptView.content
        keptCoord.setTextThrottled("Hello **bold**.", theme: .default, isStreaming: false, on: keptView)
        try await Self.waitUntil { !keptCoord.lastIsStreaming }
        #expect(!keptCoord.lastIsStreaming && !keptCoord.targetIsStreaming && keptView.content === shown)
    }
}
