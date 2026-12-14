#if !targetEnvironment(macCatalyst)
    import Litext
    import LitextAnimation
    @testable import MarkdownView
    import Testing

    #if canImport(UIKit)
        import UIKit
        private typealias HostWindow = UIWindow
    #elseif canImport(AppKit)
        import AppKit
        private typealias HostWindow = NSWindow
    #endif

    @MainActor
    struct MarkdownStreamViewTests {
        private static let paragraphs = (0 ..< 6).map { "Paragraph \($0) of an answer that streams in." }
        private static let table = "Intro.\n\n| Name | Value |\n| --- | --- |\n| alpha | 1"

        private func content(_ markdown: String, isStreaming: Bool = false) -> MarkdownContent {
            MarkdownContent(markdown: markdown, theme: .default, isStreaming: isStreaming)
        }

        private func makeHostedView(_ view: MarkdownStreamView = MarkdownStreamView(), identity: AnyHashable? = nil, streaming: Bool = false, intervals: ClosedRange<TimeInterval>? = nil) -> (MarkdownStreamView, HostWindow) {
            let frame = CGRect(x: 0, y: 0, width: 400, height: 600); view.frame = frame
            #if canImport(UIKit)
                let window = UIWindow(frame: frame); window.addSubview(view)
            #elseif canImport(AppKit)
                let window = NSWindow(contentRect: frame, styleMask: [.titled, .resizable], backing: .buffered, defer: true); window.contentView = view
            #endif
            view.streamIdentity = identity; view.setContentImmediately(content(Self.paragraphs[0]))
            if streaming { view.isStreaming = true }
            if let intervals { view.rebuildIntervals = intervals }
            return (view, window)
        }

        private func animatableCells(of table: TableView) throws -> [LTXAnimatableLabel] { try table.cellViews.map { try #require($0 as? LTXAnimatableLabel) } }

        private func makeStreamedTable() throws -> (MarkdownStreamView, HostWindow, TableView) {
            let (view, window) = makeHostedView(streaming: true, intervals: 0 ... 0)
            view.setContent(content(Self.table))
            let table = try #require(view.firstTableView)
            view.setContent(content(Self.table + "23"))
            #expect(view.firstTableView === table)
            return (view, window, table)
        }

        private func waitForPendingRebuild() async throws { for _ in 0 ..< 30 { try await Task.sleep(nanoseconds: 10_000_000) } }

        @Test
        func `Streamed text and repaired emphasis fade in, while immediate, idle, offscreen, and identity-switched updates do not`() {
            let (view, window) = makeHostedView(streaming: true, intervals: 0 ... 0)
            view.setContent(content(Self.paragraphs[0 ... 1].joined(separator: "\n\n")))
            #expect(view.streamLabel.isAnimating && view.content.blocks.count == 2)

            let intro = Self.paragraphs[0] + "\n\n"
            view.setContent(content(intro + "Hello **bo", isStreaming: true))
            view.setContent(content(intro + "Hello **bold", isStreaming: true))
            #expect(view.streamLabel.isAnimating && view.textLabelView.attributedText.string.hasSuffix("Hello bold\n"))
            view.setContentImmediately(content(Self.paragraphs[0 ... 1].joined(separator: "\n\n")))
            #expect(!view.streamLabel.isAnimating); _ = window

            let (idle, idleWin) = makeHostedView(); idle.throttleInterval = nil
            idle.setContent(content(Self.paragraphs[0 ... 1].joined(separator: "\n\n")))
            #expect(idle.content.blocks.count == 2 && !idle.streamLabel.isAnimating); _ = idleWin

            let offscreen = MarkdownStreamView(); offscreen.frame = CGRect(x: 0, y: 0, width: 400, height: 600)
            offscreen.setContentImmediately(content(Self.paragraphs[0])); offscreen.isStreaming = true
            offscreen.setContent(content(Self.paragraphs[0 ... 1].joined(separator: "\n\n")))
            #expect(offscreen.content.blocks.count == 2 && !offscreen.streamLabel.isAnimating && offscreen.textLabelView.lineRenderer is InlineCodeLineRenderer)

            let (switched, switchWin) = makeHostedView(identity: "first", streaming: true)
            switched.setContent(content(Self.paragraphs[0 ... 1].joined(separator: "\n\n")))
            #expect(switched.streamLabel.isAnimating)
            switched.streamIdentity = "second"; #expect(!switched.streamLabel.isAnimating); _ = switchWin
        }

        @Test
        func `Rebuilds are cost-paced, flush when streaming ends, and cancel on immediate set`() async throws {
            let range: ClosedRange<TimeInterval> = (1.0 / 30) ... (1.0 / 8)
            #expect(MarkdownStreamView.rebuildInterval(forCost: 0.0005, load: 0.15, within: range) == 1.0 / 30)
            #expect(abs(MarkdownStreamView.rebuildInterval(forCost: 0.009, load: 0.15, within: range) - 0.06) < 1e-9)
            #expect(MarkdownStreamView.rebuildInterval(forCost: 0.05, load: 0.15, within: range) == 1.0 / 8)

            let (paced, pacedWin) = makeHostedView(streaming: true, intervals: 1000 ... 1000)
            paced.setContent(content(Self.paragraphs[0 ... 1].joined(separator: "\n\n")))
            #expect(paced.content.blocks.count == 2)
            paced.setContent(content(Self.paragraphs[0 ... 2].joined(separator: "\n\n")))
            paced.setContent(content(Self.paragraphs[0 ... 3].joined(separator: "\n\n")))
            try await waitForPendingRebuild(); #expect(paced.content.blocks.count == 2)
            paced.isStreaming = false; #expect(paced.content.blocks.count == 4); _ = pacedWin

            let (cancelled, cancelWin) = makeHostedView(streaming: true, intervals: 0.05 ... 0.05)
            cancelled.setContent(content(Self.paragraphs[0 ... 1].joined(separator: "\n\n")))
            cancelled.setContent(content(Self.paragraphs[0 ... 2].joined(separator: "\n\n")))
            cancelled.setContentImmediately(content("Replaced."))
            try await waitForPendingRebuild(); #expect(cancelled.content.blocks.count == 1); _ = cancelWin
        }

        @Test
        func `Streamed code fades in inside its block and keeps fading when a highlight arrives`() throws {
            let (view, window) = makeHostedView(streaming: true, intervals: 0 ... 0)
            view.setContent(content("Intro.\n\n```swift\nlet a = 1\n"))
            let codeView = try #require(view.firstCodeView); #expect(codeView.textView.animator != nil)
            view.setContent(content("Intro.\n\n```swift\nlet a = 1\nlet b = 2\n"))
            #expect(view.firstCodeView === codeView && codeView.textView.isAnimating)
            codeView.setContent(codeView.content, highlightMap: [NSRange(location: 0, length: 3): .keyword])
            #expect(codeView.textView.isAnimating)
            view.isStreaming = false; view.setContentImmediately(content("Intro.\n\n```swift\nlet a = 1\nlet b = 2\n```"))
            #expect(codeView.textView.animator == nil); _ = window
        }

        @Test
        func `Streamed table cells and new rows fade in, offscreen and replaced tables do not, and ending/identity switches stop animations`() throws {
            let (view, window, table) = try makeStreamedTable()
            let cells = try animatableCells(of: table)
            #expect(cells.map(\.attributedText.string) == ["Name", "Value", "alpha", "123"] && cells.last?.isAnimating == true && cells.dropLast().allSatisfy { !$0.isAnimating })

            view.setContent(content(Self.table + "23\n| beta | 2"))
            let grown = try animatableCells(of: table)
            #expect(grown.count == 6 && grown[safe: 4]?.attributedText.string == "beta" && grown[safe: 4]?.isAnimating == true && grown[safe: 5]?.isAnimating == true)

            view.setContent(content("Intro.\n\n| Fruit | Count |\n| --- | --- |\n| pear | 40"))
            #expect(view.firstTableView === table)
            let swapped = try animatableCells(of: table)
            #expect(swapped.map(\.attributedText.string) == ["Fruit", "Count", "pear", "40"] && swapped.allSatisfy { !$0.isAnimating }); _ = window

            let offscreen = MarkdownStreamView(); offscreen.frame = CGRect(x: 0, y: 0, width: 400, height: 600)
            offscreen.setContentImmediately(content(Self.paragraphs[0])); offscreen.isStreaming = true; offscreen.rebuildIntervals = 0 ... 0
            offscreen.setContent(content(Self.table)); offscreen.setContent(content(Self.table + "23\n| beta | 2"))
            let offCells = try animatableCells(of: try #require(offscreen.firstTableView))
            #expect(offCells.count == 6 && offCells.allSatisfy { !$0.isAnimating })

            let (endView, endWin, endTable) = try makeStreamedTable(), endCell = try #require(try animatableCells(of: endTable).last)
            endView.isStreaming = false; #expect(endCell.isAnimating)
            endView.setContentImmediately(content(Self.table + "23")); #expect(endCell.animator == nil && !endCell.isAnimating); _ = endWin

            let (idView, idWin, idTable) = try makeStreamedTable()
            idView.setContent(content(Self.table + "23\n\n```swift\nlet a = 1\n"))
            idView.setContent(content(Self.table + "23\n\n```swift\nlet a = 1\nlet b = 2\n"))
            let idCode = try #require(idView.firstCodeView)
            #expect(try animatableCells(of: idTable).last?.isAnimating == true && idCode.textView.isAnimating)
            idView.streamIdentity = "another"
            #expect(try animatableCells(of: idTable).allSatisfy { !$0.isAnimating } && !idCode.textView.isAnimating)
            idView.setContent(content(Self.table + "234\n\n```swift\nlet a = 1\nlet b = 2\nlet c = 3\n"))
            #expect(try animatableCells(of: idTable).allSatisfy { !$0.isAnimating } && !idCode.textView.isAnimating); _ = idWin
        }

        @Test
        func `Blocks mirror body animator timelines, track replacements, honour nil animator, and allow subclass effects`() throws {
            let (view, window) = makeHostedView()
            let config = LTXFadeInAnimator.Configuration(duration: 0.5, curve: .linear, maxBatches: 32)
            view.animator = LTXFadeInAnimator(configuration: config); view.isStreaming = true; view.rebuildIntervals = 0 ... 0
            view.setContent(content(Self.table + "\n\n```swift\nlet a = 1\n"))
            let labels = try [try #require(view.firstCodeView).textView] + animatableCells(of: try #require(view.firstTableView))
            for label in labels { let anim = try #require(label.animator as? LTXFadeInAnimator); #expect(anim.configuration == config && anim !== view.animator) }
            #expect(Set(labels.compactMap { $0.animator.map { ObjectIdentifier($0) } }).count == labels.count); _ = window

            let (repView, repWin, repTable) = try makeStreamedTable(), cell = try #require(try animatableCells(of: repTable).last)
            let newConfig = LTXFadeInAnimator.Configuration(duration: 1)
            repView.animator = LTXFadeInAnimator(configuration: newConfig); #expect(!cell.isAnimating)
            repView.setContent(content(Self.table + "234"))
            #expect((cell.animator as? LTXFadeInAnimator)?.configuration == newConfig && cell.isAnimating); _ = repWin

            let (nilView, nilWin) = makeHostedView(); nilView.animator = nil; nilView.isStreaming = true; nilView.rebuildIntervals = 0 ... 0
            nilView.setContent(content(Self.table)); nilView.setContent(content(Self.table + "23"))
            #expect(try animatableCells(of: try #require(nilView.firstTableView)).allSatisfy { $0.animator == nil && !$0.isAnimating }); _ = nilWin

            let (subView, subWin) = makeHostedView(BlockEffectStreamView(), streaming: true, intervals: 0 ... 0)
            subView.setContent(content(Self.table + "\n\n```swift\nlet a = 1\n"))
            subView.setContent(content(Self.table + "23\n\n```swift\nlet a = 1\nlet b = 2\n"))
            let subCode = try #require(subView.firstCodeView), subCells = try animatableCells(of: try #require(subView.firstTableView))
            #expect(subCode.textView.animator is BlockEffect && subCode.textView.isAnimating && subCells.allSatisfy { $0.animator is BlockEffect } && subCells.last?.isAnimating == true && !(subView.animator is BlockEffect))
            _ = subWin
        }
    }

    @MainActor private final class BlockEffect: LTXFadeInAnimator {}

    @MainActor
    private final class BlockEffectStreamView: MarkdownStreamView {
        override func makeBlockAnimator() -> (any LTXTextAnimator)? { BlockEffect() }
    }
#endif
