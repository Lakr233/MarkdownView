//
//  Created by ktiays on 2025/1/20.
//  Copyright (c) 2025 ktiays. All rights reserved.
//

import CoreText
import Litext
import MarkdownParser
#if canImport(UIKit)
    import UIKit
#elseif canImport(AppKit)
    import AppKit
#endif

@MainActor
final class TextBuilder {
    private let nodes: [MarkdownBlockNode]
    private let viewProvider: ReusableViewProvider
    private var theme: MarkdownTheme = .default
    private let text: NSMutableAttributedString = .init()
    private let context: MarkdownContent

    private var bulletDrawing: BulletDrawingCallback?
    private var numberedDrawing: NumberedDrawingCallback?
    private var checkboxDrawing: CheckboxDrawingCallback?
    private var thematicBreakDrawing: DrawingCallback?
    private var inlineTextDecoration: InlineTextDecoration?
    private var decorationCacheKey: AnyHashable?

    init(
        nodes: [MarkdownBlockNode],
        context: MarkdownContent,
        viewProvider: ReusableViewProvider,
    ) {
        self.nodes = nodes
        self.context = context
        self.viewProvider = viewProvider
    }

    func withTheme(_ theme: MarkdownTheme) -> TextBuilder {
        self.theme = theme
        return self
    }

    func withBulletDrawing(_ drawing: @escaping BulletDrawingCallback) -> TextBuilder {
        bulletDrawing = drawing
        return self
    }

    func withNumberedDrawing(_ drawing: @escaping NumberedDrawingCallback) -> TextBuilder {
        numberedDrawing = drawing
        return self
    }

    func withCheckboxDrawing(_ drawing: @escaping CheckboxDrawingCallback) -> TextBuilder {
        checkboxDrawing = drawing
        return self
    }

    func withThematicBreakDrawing(_ drawing: @escaping DrawingCallback) -> TextBuilder {
        thematicBreakDrawing = drawing
        return self
    }

    func withInlineTextDecoration(_ decoration: InlineTextDecoration?) -> TextBuilder {
        inlineTextDecoration = decoration
        return self
    }

    func withDecorationCacheKey(_ key: AnyHashable?) -> TextBuilder {
        decorationCacheKey = key
        return self
    }

    func withFragmentCache(_ cache: BlockFragmentCache) -> TextBuilder {
        fragmentCache = cache
        return self
    }

    func withHighlightRequester(_ requester: ObjectIdentifier) -> TextBuilder {
        highlightRequester = requester
        return self
    }

    /// The code and table views the view showed until this build, the only
    /// ones a cached block may bring back.
    func withOwnedContextViews(_ views: [PlatformView]) -> TextBuilder {
        ownedContextViews = views.isEmpty ? [] : Set(views.map(ObjectIdentifier.init))
        return self
    }

    struct BuildResult {
        let document: NSAttributedString
        let subviews: [PlatformView]
        /// Highlight cache keys of every code block in this document, so a view
        /// can tell whether a finished highlight is one of its own.
        let highlightKeys: Set<Int>
        /// What this build produced, to hand back to the next one.
        let fragmentCache: BlockFragmentCache
        /// Whether the built document contains at least one blockquote block.
        let hasBlockquotes: Bool
    }

    private var pendingHighlightRequests: [CodeHighlightRequest] = []
    private var highlightRequester: ObjectIdentifier?
    private var highlightKeys: Set<Int> = []
    private var fragmentCache: BlockFragmentCache = .init()
    private var ownedContextViews: Set<ObjectIdentifier> = []

    private lazy var blockProcessor = BlockProcessor(
        theme: theme,
        viewProvider: viewProvider,
        context: context,
        thematicBreakDrawing: thematicBreakDrawing,
        drawingOwner: highlightRequester,
        inlineTextDecoration: inlineTextDecoration,
    )

    private lazy var listProcessor = ListProcessor(
        theme: theme,
        context: context,
        bulletDrawing: bulletDrawing,
        numberedDrawing: numberedDrawing,
        checkboxDrawing: checkboxDrawing,
        drawingOwner: highlightRequester,
        inlineTextDecoration: inlineTextDecoration,
    )

    private var previouslyBuilt = false
    func build() -> BuildResult {
        assert(!previouslyBuilt, "TextBuilder can only be built once.")
        previouslyBuilt = true
        var subviewCollector = [PlatformView]()
        var nextFragmentCache = BlockFragmentCache(
            theme: theme,
            content: context,
            decorationKey: decorationCacheKey,
        )
        let hits = reusableHits()
        var fragments = [NSAttributedString]()
        fragments.reserveCapacity(nodes.count)
        var contextViews = [PlatformView?]()
        contextViews.reserveCapacity(nodes.count)
        // Only ranges whose blocks may contain unresolved attributes (e.g.
        // attachments, math, decorated runs) are passed through `fixAttributes`.
        var rangesNeedingFix = [(slot: Int, range: NSRange)]()
        var hasBlockquotes = false
        var canCacheWholeDocument = decorationCacheKey != nil
        var cachedPureSlotsUpdated = false
        var pureSlots = [NSAttributedString?](repeating: nil, count: nodes.count)

        text.beginEditing()
        for (index, node) in nodes.enumerated() {
            if case .blockquote = node {
                hasBlockquotes = true
            }
            if !node.isShareablePureBlock {
                canCacheWholeDocument = false
            }

            if let hit = hits[index] {
                text.append(hit.fragment)
                fragments.append(hit.fragment)
                contextViews.append(hit.contextView)
                if node.isShareablePureBlock {
                    pureSlots[index] = hit.fragment
                }
                if let contextView = hit.contextView {
                    subviewCollector.append(contextView)
                    if case let .codeBlock(language, content) = node, let codeView = contextView as? CodeView {
                        refreshHighlight(of: codeView, language: language, content: content)
                    }
                }
                continue
            }

            if let decorationCacheKey,
               node.isShareablePureBlock,
               let cachedPure = context.cachedPureBlock(at: index, theme: theme, decorationKey: decorationCacheKey)
            {
                text.append(cachedPure)
                fragments.append(cachedPure)
                contextViews.append(nil)
                pureSlots[index] = cachedPure
                continue
            }

            let start = text.length
            let subviewCount = subviewCollector.count
            var needsFixAttributes = false
            let built = processBlock(
                node,
                context: context,
                subviews: &subviewCollector,
                needsFixAttributes: &needsFixAttributes,
            )
            text.append(built)
            if needsFixAttributes {
                rangesNeedingFix.append((fragments.count, NSRange(location: start, length: built.length)))
            }
            fragments.append(built)
            if node.isShareablePureBlock {
                pureSlots[index] = built
                cachedPureSlotsUpdated = true
            }
            contextViews.append(subviewCollector.count > subviewCount ? subviewCollector.last : nil)
        }

        if !rangesNeedingFix.isEmpty {
            for run in Self.coalesced(rangesNeedingFix.map(\.range)) {
                text.fixAttributes(in: run)
            }
            for (slot, range) in rangesNeedingFix {
                let resolved = text.attributedSubstring(from: range)
                fragments[slot] = resolved
                if nodes[slot].isShareablePureBlock {
                    pureSlots[slot] = resolved
                }
            }
        }
        text.endEditing()

        for (index, node) in nodes.enumerated() {
            nextFragmentCache.record(fragments[index], contextView: contextViews[index], for: node)
        }

        let finalDocument: NSAttributedString
        if let decorationCacheKey {
            if canCacheWholeDocument, subviewCollector.isEmpty, !nodes.isEmpty {
                let immutable = text.copy() as! NSAttributedString
                context.storeDocumentRender(.init(
                    theme: theme,
                    decorationKey: decorationCacheKey,
                    document: immutable,
                    fragmentCache: nextFragmentCache,
                    hasBlockquotes: hasBlockquotes,
                ))
                finalDocument = immutable
            } else {
                if cachedPureSlotsUpdated {
                    context.storePureBlocks(pureSlots, theme: theme, decorationKey: decorationCacheKey)
                }
                finalDocument = text
            }
        } else {
            finalDocument = text
        }

        if !pendingHighlightRequests.isEmpty {
            CodeHighlighter.current.scheduleHighlight(
                requests: pendingHighlightRequests,
                requester: highlightRequester,
            )
        }
        return .init(
            document: finalDocument,
            subviews: subviewCollector,
            highlightKeys: highlightKeys,
            fragmentCache: nextFragmentCache,
            hasBlockquotes: hasBlockquotes,
        )
    }

    /// Pre-renders pure blocks (and whole pure documents) directly into
    /// `context`'s render cache without creating or touching any `CodeView` or
    /// `TableView`.
    func prewarmPureBlocks() {
        assert(!previouslyBuilt, "TextBuilder can only be built once.")
        previouslyBuilt = true
        guard let decorationCacheKey else { return }

        var allPure = true
        var hasBlockquotes = false
        for node in nodes {
            if case .blockquote = node {
                hasBlockquotes = true
            }
            if !node.isShareablePureBlock {
                allPure = false
            }
        }

        if allPure {
            var nextFragmentCache = BlockFragmentCache(
            theme: theme,
            content: context,
            decorationKey: decorationCacheKey,
        )
            var fragments = [NSAttributedString]()
            fragments.reserveCapacity(nodes.count)
            var rangesNeedingFix = [(slot: Int, range: NSRange)]()
            var dummySubviews = [PlatformView]()

            text.beginEditing()
            for (index, node) in nodes.enumerated() {
                let start = text.length
                var needsFixAttributes = false
                let built = processBlock(
                    node,
                    context: context,
                    subviews: &dummySubviews,
                    needsFixAttributes: &needsFixAttributes,
                )
                text.append(built)
                if needsFixAttributes {
                    rangesNeedingFix.append((index, NSRange(location: start, length: built.length)))
                }
                fragments.append(built)
            }
            if !rangesNeedingFix.isEmpty {
                for run in Self.coalesced(rangesNeedingFix.map(\.range)) {
                    text.fixAttributes(in: run)
                }
                for (slot, range) in rangesNeedingFix {
                    fragments[slot] = text.attributedSubstring(from: range)
                }
            }
            text.endEditing()

            for (index, node) in nodes.enumerated() {
                nextFragmentCache.record(fragments[index], contextView: nil, for: node)
            }
            let immutable = text.copy() as! NSAttributedString
            context.storeDocumentRender(.init(
                theme: theme,
                decorationKey: decorationCacheKey,
                document: immutable,
                fragmentCache: nextFragmentCache,
                hasBlockquotes: hasBlockquotes,
            ))
            return
        }

        // Mixed document: pre-render and cache only the pure blocks so no
        // CodeView or TableView is instantiated during prewarm.
        var pureSlots = [NSAttributedString?](repeating: nil, count: nodes.count)
        var dummySubviews = [PlatformView]()
        for (index, node) in nodes.enumerated() where node.isShareablePureBlock {
            var needsFixAttributes = false
            let built = processBlock(
                node,
                context: context,
                subviews: &dummySubviews,
                needsFixAttributes: &needsFixAttributes,
            )
            if needsFixAttributes, let mutable = built as? NSMutableAttributedString {
                mutable.fixAttributes(in: NSRange(location: 0, length: mutable.length))
                pureSlots[index] = mutable.copy() as? NSAttributedString ?? mutable
            } else {
                pureSlots[index] = built.copy() as? NSAttributedString ?? built
            }
        }
        context.storePureBlocks(pureSlots, theme: theme, decorationKey: decorationCacheKey)
    }
}

// MARK: - Block Reuse

extension TextBuilder {
    /// The blocks this build takes from the cache, by position.
    ///
    /// Decided before anything is built: a code block or a table brings its
    /// view back, and that view has to leave the pool before a block built
    /// earlier in the document can acquire it. A view comes back only when
    /// the view showed it until now, nobody else holds it, and it still looks
    /// exactly as the fragment reserved room for. On any doubt the block is
    /// built again, which is what every code block and table did before they
    /// were cached.
    private func reusableHits() -> [BlockFragmentCache.Hit?] {
        var hits = [BlockFragmentCache.Hit?](repeating: nil, count: nodes.count)
        guard fragmentCache.isUsable(
            with: theme,
            for: context,
            decorationKey: decorationCacheKey,
        ) else { return hits }
        for (index, node) in nodes.enumerated() {
            guard let hit = fragmentCache.hit(at: index, matching: node) else { continue }
            if let contextView = hit.contextView {
                guard ownedContextViews.contains(ObjectIdentifier(contextView)),
                      Self.stillMatches(contextView, fragment: hit.fragment),
                      viewProvider.withdraw(contextView)
                else { continue }
            }
            hits[index] = hit
        }
        return hits
    }

    /// Whether `view` still shows what `fragment` was built around, at the
    /// size the fragment reserved for it.
    private static func stillMatches(_ view: PlatformView, fragment: NSAttributedString) -> Bool {
        var attachment: ContextViewAttachment?
        var placed: PlatformView?
        fragment.enumerateAttributes(
            in: NSRange(location: 0, length: fragment.length),
            options: [],
        ) { attributes, _, stop in
            guard let found = attributes[.litextAttachment] as? ContextViewAttachment else { return }
            attachment = found
            placed = attributes[.contextView] as? PlatformView
            stop.pointee = true
        }
        guard let attachment, placed === view else { return false }
        if let codeView = view as? CodeView {
            return attachment.appearance == .of(codeView)
        }
        if let tableView = view as? TableView {
            return attachment.appearance == .of(tableView)
        }
        return false
    }

    /// Keeps a reused code block's colours and its highlight request current.
    ///
    /// The highlighter replaces what a view asked for with what it asks for
    /// next, so a block reused from the cache still has to ask, or its pending
    /// request would be dropped by the next build that asks for something
    /// else. Colour never changes the block's size, so a map that has arrived
    /// is applied to the view alone.
    private func refreshHighlight(of codeView: CodeView, language: String?, content: String) {
        let highlightKey = CodeHighlighter.current.key(for: content, language: language)
        highlightKeys.insert(highlightKey)
        codeView.highlightKey = highlightKey
        guard codeView.highlightedKey != highlightKey else { return }
        if let map = context.highlightMaps[highlightKey]
            ?? CodeHighlighter.current.cachedHighlightMap(for: highlightKey)
        {
            codeView.setContent(codeView.content, highlightMap: map, highlightKey: highlightKey)
        } else {
            pendingHighlightRequests.append(.init(key: highlightKey, content: content, language: language))
        }
    }
}

// MARK: - Block Processing

extension TextBuilder {
    /// Neighbouring ranges merged into one, so a stretch of freshly built
    /// blocks is resolved in a single pass rather than one pass per block.
    ///
    /// A first render builds every block, and merging turns that back into the
    /// one sweep it has always been; a streamed update builds only the tail,
    /// and pays for the tail alone.
    private static func coalesced(_ ranges: [NSRange]) -> [NSRange] {
        var merged = [NSRange]()
        for range in ranges where range.length > 0 {
            if let last = merged.last, last.upperBound == range.location {
                merged[merged.count - 1] = NSRange(
                    location: last.location,
                    length: last.length + range.length,
                )
            } else {
                merged.append(range)
            }
        }
        return merged
    }

    private func processBlock(
        _ node: MarkdownBlockNode,
        context: MarkdownContent,
        subviews: inout [PlatformView],
        needsFixAttributes: inout Bool,
    ) -> NSAttributedString {
        switch node {
        case let .heading(level, contents):
            return blockProcessor.processHeading(
                level: level,
                contents: contents,
                needsFixAttributes: &needsFixAttributes,
            )
        case let .paragraph(contents):
            return blockProcessor.processParagraph(
                contents: contents,
                needsFixAttributes: &needsFixAttributes,
            )
        case let .bulletedList(_, items):
            return listProcessor.processBulletedList(
                items: items,
                needsFixAttributes: &needsFixAttributes,
            )
        case let .numberedList(_, index, items):
            return listProcessor.processNumberedList(
                startAt: index,
                items: items,
                needsFixAttributes: &needsFixAttributes,
            )
        case let .taskList(_, items):
            return listProcessor.processTaskList(
                items: items,
                needsFixAttributes: &needsFixAttributes,
            )
        case .thematicBreak:
            return blockProcessor.processThematicBreak(
                needsFixAttributes: &needsFixAttributes,
            )
        case let .codeBlock(language, content):
            let highlightKey = CodeHighlighter.current.key(for: content, language: language)
            highlightKeys.insert(highlightKey)
            var highlightMap = context.highlightMaps[highlightKey]
            if highlightMap == nil {
                highlightMap = CodeHighlighter.current.cachedHighlightMap(for: highlightKey)
                if highlightMap == nil {
                    pendingHighlightRequests.append(.init(key: highlightKey, content: content, language: language))
                }
            }
            let result = blockProcessor.processCodeBlock(
                language: language,
                content: content,
                highlightMap: highlightMap,
                highlightKey: highlightKey,
                needsFixAttributes: &needsFixAttributes,
            )
            subviews.append(result.1)
            return result.0
        case let .blockquote(children):
            return blockProcessor.processBlockquote(
                children,
                needsFixAttributes: &needsFixAttributes,
            )
        case let .table(columnAlignments, rows):
            let result = blockProcessor.processTable(
                columnAlignments: columnAlignments,
                rows: rows,
                needsFixAttributes: &needsFixAttributes,
            )
            subviews.append(result.1)
            return result.0
        }
    }
}

private extension MarkdownBlockNode {
    /// Whether this block's rendered fragment holds no view-owned references
    /// (`CodeView`, `TableView`, or `view.bounds.width`-reading thematic break)
    /// and can be safely cached on its owning `MarkdownContent` slot.
    var isShareablePureBlock: Bool {
        switch self {
        case .paragraph, .heading, .bulletedList, .numberedList, .taskList, .blockquote:
            true
        case .codeBlock, .table, .thematicBreak:
            false
        }
    }
}
