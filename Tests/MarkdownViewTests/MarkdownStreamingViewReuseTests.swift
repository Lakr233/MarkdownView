@testable import MarkdownView
import SwiftUI
import Testing

#if canImport(UIKit)
    import UIKit
#elseif canImport(AppKit)
    import AppKit
#endif

@MainActor
struct MarkdownStreamingViewReuseTests {
    @Test(arguments: [1, 3, 7])
    func `Streaming keeps every code and table view once it appears`(step: Int) {
        let view = MarkdownTextView()
        var previous: [PlatformView] = []
        var created: Set<ObjectIdentifier> = []

        for (index, prefix) in RenderProbe.prefixes(of: RenderProbeDocument.mixed, step: step).enumerated() {
            RenderProbe.show(prefix, in: view)
            let current = view.contextViews
            created.formUnion(current.map(ObjectIdentifier.init))

            #expect(current.count >= previous.count, "step \(index) dropped a context view")
            for (pos, old) in previous.enumerated() where pos < current.count {
                #expect(current[pos] === old, "step \(index) replaced view at \(pos)")
            }
            for shown in current { #expect(shown.superview === view, "step \(index) detached") }
            #expect(view.subviews.filter { $0 is CodeView || $0 is TableView }.count == current.count)
            previous = current
        }

        #expect(created.count == previous.count)
        #expect(view.codeViews.count == 2 && view.tableViews.count == 2)
        if step == 1 { #expect(view.firstCodeView?.content == "let first = 1\nprint(first)") }
    }

    @Test
    func `Streaming keeps each table's cells and a mid-stream theme change keeps all context views`() {
        let view = MarkdownTextView()
        var cellsByTable: [ObjectIdentifier: [ObjectIdentifier]] = [:]
        for prefix in RenderProbe.prefixes(of: RenderProbeDocument.mixed, step: 2) {
            RenderProbe.show(prefix, in: view)
            for table in view.tableViews {
                let cells = table.cellViews.map(ObjectIdentifier.init)
                let key = ObjectIdentifier(table)
                if let before = cellsByTable[key], before.count <= cells.count, Array(cells.prefix(before.count)) != before {
                    Issue.record("a table swapped cells it already had while streaming")
                }
                cellsByTable[key] = cells
            }
        }
        #expect(cellsByTable.count == 2)

        let before = view.contextViews
        var theme = MarkdownTheme.default; theme.colors.body = .systemRed
        view.theme = theme
        RenderProbe.show(RenderProbeDocument.mixed, in: view, theme: theme)
        #expect(view.contextViews.count == before.count && zip(view.contextViews, before).allSatisfy { $0 === $1 })
    }

    #if canImport(AppKit) && !canImport(UIKit)
        @Test
        func `Streaming through SwiftUI keeps every code and table view once it appears`() throws {
            let prefixes = RenderProbe.prefixes(of: RenderProbeDocument.mixed, step: 5)
            let hosted = RenderProbe.hostInWindow(MarkdownView(RenderProbe.content(prefixes[0])), size: CGSize(width: 480, height: 1200))

            var previous: [PlatformView] = []
            var created: Set<ObjectIdentifier> = []
            var markdownView: MarkdownTextView?
            for (index, prefix) in prefixes.enumerated() {
                hosted.rootView = MarkdownView(RenderProbe.content(prefix))
                hosted.layout()
                let view = try #require(hosted.rootPlatformView.firstDescendant(of: MarkdownTextView.self))
                if let markdownView { #expect(view === markdownView, "step \(index) replaced markdown view") }
                markdownView = view
                let current = view.contextViews
                created.formUnion(current.map(ObjectIdentifier.init))
                #expect(current.count >= previous.count, "step \(index) dropped a context view")
                for (pos, old) in previous.enumerated() where pos < current.count {
                    #expect(current[pos] === old, "step \(index) replaced view at \(pos)")
                }
                let problems = MarkdownStreamingVisibilityTests.problems(in: view)
                #expect(problems.isEmpty, "step \(index): \(problems)")
                previous = current
            }
            #expect(created.count == previous.count && previous.count == 4)
        }
    #endif
}
