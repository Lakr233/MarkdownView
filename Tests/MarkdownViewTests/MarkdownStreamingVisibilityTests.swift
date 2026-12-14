import Foundation
import MarkdownParser
@testable import MarkdownView
import Testing

#if canImport(UIKit)
    import Combine
    import SwiftUI
    import UIKit
#elseif canImport(AppKit)
    import AppKit
#endif

@MainActor
struct MarkdownStreamingVisibilityTests {
    static func problems(in view: MarkdownTextView) -> [String] {
        var issues: [String] = []
        let runs = view.textLabelView.layoutRuns(matching: .contextView)
        let placed = Set(runs.compactMap { ($0.attributes[.contextView] as? PlatformView).map(ObjectIdentifier.init) })
        for (index, shown) in view.contextViews.enumerated() {
            let name = "\(type(of: shown)) #\(index)"
            if shown.superview !== view { issues.append("\(name) is detached") }
            if shown.isHidden { issues.append("\(name) is hidden") }
            if !placed.contains(ObjectIdentifier(shown)) { issues.append("\(name) has no line in the layout") }
            if shown.frame.height <= 0 || shown.frame.width <= 0 { issues.append("\(name) has no size: \(shown.frame)") }
            if shown.frame.maxY > view.bounds.maxY + 0.5 { issues.append("\(name) sits past bottom: \(shown.frame) in \(view.bounds)") }
        }
        let label = view.textLabelView
        for run in runs {
            guard let shown = run.attributes[.contextView] as? PlatformView else { continue }
            let expectedY = label.frame.minY + label.bounds.height - run.lineRect.maxY
            if abs(shown.frame.minY - expectedY) > 0.5 { issues.append("\(type(of: shown)) at y \(shown.frame.minY), line at \(expectedY)") }
            if !view.contextViews.contains(where: { $0 === shown }) { issues.append("untracked \(type(of: shown))") }
        }
        let boxes = view.verticalLayoutBoxes()
        for (upper, lower) in zip(boxes, boxes.dropFirst()) where upper.frame.maxY > lower.frame.minY + 1 {
            issues.append("\(upper.label) \(upper.frame) overlaps \(lower.label) \(lower.frame)")
        }
        for stray in view.subviews where (stray is CodeView || stray is TableView) && !stray.isHidden && !view.contextViews.contains(where: { $0 === stray }) {
            issues.append("stale \(type(of: stray)) is showing")
        }
        return issues
    }

    @discardableResult
    private static func expectNoProblems(in view: MarkdownTextView, context: String = "", sourceLocation: SourceLocation = #_sourceLocation) -> Bool {
        let issues = problems(in: view)
        #expect(issues.isEmpty, "\(context.isEmpty ? "" : "\(context): ")\(issues)", sourceLocation: sourceLocation)
        return issues.isEmpty
    }

    @Test(arguments: [3, 8])
    func `Streaming the example document ends with every block on screen`(step: Int) throws {
        let view = MarkdownTextView()
        for prefix in RenderProbe.prefixes(of: try RenderProbe.fixture("ExampleDocument"), step: step) {
            RenderProbe.show(prefix, in: view)
            guard Self.expectNoProblems(in: view, context: "after \(prefix.count) chars") else { return }
        }
        #expect(view.tableViews.count == 3 && view.codeViews.count == 3)
    }

    @Test
    func `Streaming again, stale frames, rotation, and mid-block clears keep every block on screen`() throws {
        let document = try RenderProbe.fixture("ExampleDocument"), view = MarkdownTextView()
        for round in 0 ..< 2 {
            RenderProbe.show("", in: view)
            for prefix in RenderProbe.prefixes(of: document, step: 5 + round) {
                RenderProbe.show(prefix, in: view)
                guard Self.expectNoProblems(in: view, context: "round \(round) at \(prefix.count)") else { return }
            }
        }

        let stale = MarkdownTextView(); stale.frame = CGRect(x: 0, y: 0, width: 700, height: 10)
        for prefix in RenderProbe.prefixes(of: document, step: 7) {
            stale.setContentImmediately(RenderProbe.content(prefix)); RenderProbe.layout(stale)
            stale.frame.size.height = stale.boundingSize(for: stale.bounds.width).height; RenderProbe.layout(stale)
            guard Self.expectNoProblems(in: stale, context: "stale at \(prefix.count)") else { return }
        }

        for width: CGFloat in [1133, 744, 320, 1366, 500, 744] {
            view.frame.size.width = width; RenderProbe.layout(view)
            view.frame.size.height = view.boundingSize(for: width).height; RenderProbe.layout(view)
            Self.expectNoProblems(in: view, context: "width \(width)")
        }

        let cleared = MarkdownTextView(), prefixes = RenderProbe.prefixes(of: document, step: 17)
        for cut in [prefixes.count / 5, prefixes.count / 2, prefixes.count * 4 / 5] {
            RenderProbe.show("", in: cleared)
            for prefix in prefixes.prefix(cut) { RenderProbe.show(prefix, in: cleared) }
            Self.expectNoProblems(in: cleared, context: "cut at \(cut)")
        }
        for prefix in prefixes { RenderProbe.show(prefix, in: cleared) }
        Self.expectNoProblems(in: cleared)
        #expect(cleared.contextViews.count == 6)
    }

    @Test
    func `Throttled streaming, late highlighting, and post-stream theme changes keep every block on screen`() async throws {
        let document = try RenderProbe.fixture("ExampleDocument")
        let throttled = MarkdownTextView(); throttled.frame = CGRect(x: 0, y: 0, width: 640, height: 10)
        for prefix in RenderProbe.prefixes(of: document, step: 6) {
            throttled.setContent(RenderProbe.content(prefix))
            try await Task.sleep(nanoseconds: 1_000_000)
            throttled.frame.size.height = throttled.boundingSize(for: 640).height
        }
        try await Task.sleep(nanoseconds: 300_000_000)
        throttled.frame.size.height = throttled.boundingSize(for: 640).height; RenderProbe.layout(throttled)
        #expect(throttled.textLabelView.attributedText.string.contains("Thank you for using") && throttled.contextViews.count == 6)
        Self.expectNoProblems(in: throttled)

        let highlighted = MarkdownTextView()
        for prefix in RenderProbe.prefixes(of: document, step: 11) { RenderProbe.show(prefix, in: highlighted) }
        let before = highlighted.contextViews
        for _ in 0 ..< 20 { try await Task.sleep(nanoseconds: 50_000_000); RenderProbe.layout(highlighted) }
        Self.expectNoProblems(in: highlighted)
        #expect(highlighted.contextViews.count == before.count && zip(highlighted.contextViews, before).allSatisfy { $0 === $1 })

        var theme = MarkdownTheme.default; theme.colors.body = .systemRed
        highlighted.theme = theme; RenderProbe.show(document, in: highlighted, theme: theme)
        Self.expectNoProblems(in: highlighted)
        #expect(highlighted.contextViews.count == 6)
    }

    @Test
    func `Removing, swapping, sharing providers, and crossing table truncation threshold keep blocks visible`() throws {
        let mixed = RenderProbeDocument.mixed, view = MarkdownTextView()
        RenderProbe.show(mixed, in: view)
        #expect(view.tableViews.count == 2)

        RenderProbe.show(mixed.replacingOccurrences(of: "| Name | Value |\n| :-- | --: |\n| alpha | 1 |\n| beta | 2 |\n", with: ""), in: view)
        Self.expectNoProblems(in: view)
        #expect(view.contextViews.count == 3 && view.subviews.filter { ($0 is CodeView || $0 is TableView) && !$0.isHidden }.count == 3)

        RenderProbe.show(mixed, in: view); Self.expectNoProblems(in: view); #expect(view.contextViews.count == 4)

        let parts = mixed.components(separatedBy: "Middle."), swapped = parts[1] + "\n\nMiddle.\n\n" + parts[0]
        for doc in [swapped, mixed, swapped, "Nothing here.", mixed] { RenderProbe.show(doc, in: view); Self.expectNoProblems(in: view) }
        #expect(view.contextViews.count == 4)

        let provider = ReusableViewProvider()
        let first = MarkdownTextView(viewProvider: provider), second = MarkdownTextView(viewProvider: provider)
        let prefixes = RenderProbe.prefixes(of: try RenderProbe.fixture("ExampleDocument"), step: 23)
        for (idx, prefix) in prefixes.enumerated() {
            RenderProbe.show(prefix, in: first); RenderProbe.show(prefixes[max(0, idx - 3)], in: second)
            Self.expectNoProblems(in: first, context: "first \(idx)"); Self.expectNoProblems(in: second, context: "second \(idx)")
            #expect(Set(first.contextViews.map(ObjectIdentifier.init)).isDisjoint(with: Set(second.contextViews.map(ObjectIdentifier.init))))
        }
        RenderProbe.show(mixed, in: second); RenderProbe.show("", in: second); RenderProbe.layout(first)
        Self.expectNoProblems(in: first); #expect(first.contextViews.count == 6)

        let truncDoc = "Before.\n\n" + RenderProbe.tableMarkdown(rows: 130) + "\nAfter.\n\n```swift\nlet x = 1\n```\n"
        let truncView = MarkdownTextView(); var tracked: TableView?
        for prefix in RenderProbe.prefixes(of: truncDoc, step: 29) {
            RenderProbe.show(prefix, in: truncView)
            guard Self.expectNoProblems(in: truncView, context: "trunc at \(prefix.count)") else { return }
            if let shown = truncView.firstTableView { if let tracked { #expect(shown === tracked) }; tracked = shown }
        }
        #expect(truncView.contextViews.count == 2)
    }

    #if canImport(UIKit)
        @MainActor private final class Feed: ObservableObject { @Published var text = "" }
        private struct Host: View {
            @ObservedObject var feed: Feed
            var body: some View { ScrollView { MarkdownView(feed.text).padding() } }
        }

        @Test(arguments: [1, 4])
        func `UIKit SwiftUI streaming ends with every block on screen`(step: Int) async throws {
            let feed = Feed(), hosted = RenderProbe.hostInWindow(Host(feed: feed), size: CGSize(width: 1000, height: 700), makeKey: true)
            defer { hosted.close() }
            for prefix in RenderProbe.prefixes(of: try RenderProbe.fixture("ExampleDocument"), step: step) {
                feed.text = prefix; try? await Task.sleep(nanoseconds: 500_000)
            }
            try? await Task.sleep(nanoseconds: 500_000_000); hosted.layout(); try? await Task.sleep(nanoseconds: 100_000_000)
            let view = try #require(hosted.rootPlatformView.firstDescendant(of: MarkdownTextView.self))
            #expect(view.tableViews.count == 3 && view.codeViews.count == 3)
            Self.expectNoProblems(in: view)
        }

        @Test
        func `UIKit update that keeps frame height keeps every block on screen`() async throws {
            let document = try RenderProbe.fixture("ExampleDocument"), view = MarkdownTextView(), controller = UIViewController()
            controller.view.addSubview(view)
            let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
            let window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow()
            window.frame = CGRect(x: 0, y: 0, width: 800, height: 700); window.rootViewController = controller; window.makeKeyAndVisible()
            defer { window.isHidden = true }

            view.setContentImmediately(RenderProbe.content(document))
            view.frame = CGRect(x: 0, y: 0, width: 800, height: view.boundingSize(for: 800).height + 200)
            let chars = Array(document)
            for end in stride(from: chars.count - 40, through: chars.count, by: 4) {
                view.setContentImmediately(RenderProbe.content(String(chars[0 ..< end])))
                try? await Task.sleep(nanoseconds: 20_000_000)
                guard Self.expectNoProblems(in: view, context: "after \(end) chars") else { return }
            }
        }
    #endif
}
