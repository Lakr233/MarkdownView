//
//  MarkdownContent.swift
//  MarkdownView
//
//  Created by 秋星桥 on 7/5/25.
//

import Foundation
import LRUCache
import MarkdownParser

/// Parsed and pre-rendered markdown, ready for display in ``MarkdownTextView``.
///
/// Build one off the main thread for streaming scenarios, or use
/// ``init(markdown:theme:locale:isStreaming:)`` for one-shot rendering.
public final class MarkdownContent: @unchecked Sendable {
    /// What a rendered piece of body text depends on.
    ///
    /// The font and colour are held as themselves rather than as a formatted
    /// description of them. Describing them cost more than every other part of
    /// rendering the text put together, and it also made two colours that
    /// happen to resolve alike today share one entry — which hands a caller
    /// asking for a dynamic colour a copy frozen in the current appearance.
    /// Fonts and colours are immutable once handed to a theme, so a key holding
    /// them can cross the actor boundary the cache requires.
    private struct InlineRenderCacheKey: Hashable, @unchecked Sendable {
        let text: String
        let localeIdentifier: String
        let font: PlatformFont
        let color: PlatformColor
    }

    /// Rendered body text, shared by every content rather than owned by one.
    ///
    /// Streaming builds a fresh ``MarkdownContent`` for each token, so a cache
    /// living on the instance never saw a second lookup in the one situation it
    /// exists for. Shared, a stream re-renders only the paragraph that grew.
    /// Bounded by entry count, and cleared under memory pressure by `LRUCache`.
    @MainActor private static let inlineRenderCache =
        LRUCache<InlineRenderCacheKey, NSAttributedString>(countLimit: 4096)

    /// Per-content cache of rendered pure documents and pure block fragments,
    /// keyed by `(theme, decorationKey)`.
    ///
    /// Stored directly on `MarkdownContent` so its lifetime matches the content
    /// instance (avoiding global cache leaks or stale `ObjectIdentifier` reuse)
    /// and lookups take O(1) without hashing the block AST.
    @MainActor
    struct CachedDocumentRender {
        let theme: MarkdownTheme
        let decorationKey: AnyHashable
        let document: NSAttributedString
        let fragmentCache: BlockFragmentCache
        let hasBlockquotes: Bool
    }

    @MainActor
    private struct CachedPureBlockTable {
        let theme: MarkdownTheme
        let decorationKey: AnyHashable
        var fragments: [NSAttributedString?]
    }

    /// Main-actor-only box holding render caches so `MarkdownContent`'s
    /// nonisolated `init(blocks:rendered:highlightMaps:locale:)` pays zero
    /// allocation or actor-isolation cost off the main thread.
    private final class RenderCacheStorage {
        var documents: [CachedDocumentRender] = []
        var pureBlocks: [CachedPureBlockTable] = []
    }

    private static let perContentCacheLimit = 4
    private var renderCacheStorage: RenderCacheStorage?

    public let blocks: [MarkdownBlockNode]
    public let rendered: RenderedTextContent.Map
    public let highlightMaps: [Int: CodeHighlighter.HighlightMap]
    public let locale: Locale

    public init(
        blocks: [MarkdownBlockNode],
        rendered: RenderedTextContent.Map,
        highlightMaps: [Int: CodeHighlighter.HighlightMap],
        locale: Locale = .autoupdatingCurrent,
    ) {
        self.blocks = blocks
        self.rendered = rendered
        self.highlightMaps = highlightMaps
        self.locale = locale
    }

    @MainActor
    public init(
        parserResult: MarkdownParser.ParseResult,
        theme: MarkdownTheme,
        locale: Locale = .autoupdatingCurrent,
    ) {
        blocks = parserResult.document
        rendered = parserResult.renderedContent(theme: theme)
        highlightMaps = parserResult.highlightMaps(theme: theme)
        self.locale = locale
    }

    /// Parses markdown text and pre-renders it in one step.
    ///
    /// Pass `isStreaming` for a document still being written: its unfinished
    /// end is closed the way it is heading — `**bo` shows as bold, a lone
    /// `-` is held back — see ``MarkdownParser/StreamingTail``. Build the
    /// last update of a stream without it.
    @MainActor
    public convenience init(
        markdown: String,
        theme: MarkdownTheme = .default,
        locale: Locale = .autoupdatingCurrent,
        isStreaming: Bool = false,
    ) {
        self.init(
            parserResult: MarkdownParser().parse(markdown, isStreaming: isStreaming),
            theme: theme,
            locale: locale,
        )
    }

    public init() {
        blocks = .init()
        rendered = .init()
        highlightMaps = .init()
        locale = .autoupdatingCurrent
    }

    @MainActor
    func cachedBodyText(_ text: String, theme: MarkdownTheme) -> NSAttributedString {
        let key = InlineRenderCacheKey(
            text: text,
            localeIdentifier: locale.identifier,
            font: theme.fonts.body,
            color: theme.colors.body,
        )
        if let cached = Self.inlineRenderCache.value(forKey: key) {
            return cached
        }

        let rendered = NSMutableAttributedString(
            string: text,
            attributes: [
                .font: theme.fonts.body,
                .foregroundColor: theme.colors.body,
            ],
        )
        // Resolve the fallback font here, once per distinct piece of text,
        // rather than leaving it to the pass over the finished document.
        // The body font covers no CJK and no emoji, so that pass was asking
        // CoreText for a substitute for the same runs on every rebuild — a
        // third of the cost of a streaming update. With the font resolved, the
        // language attribute has done its job for most scripts — and carrying
        // it into the document triples the cost of building a framesetter,
        // which is paid again on every rebuild.
        MarkdownContentLocale.resolveFonts(in: rendered, fallbackLocale: locale)
        let cached = rendered.copy() as! NSAttributedString
        Self.inlineRenderCache.setValue(cached, forKey: key)
        return cached
    }

    @MainActor
    func cachedDocumentRender(
        theme: MarkdownTheme,
        decorationKey: AnyHashable,
    ) -> CachedDocumentRender? {
        guard let documents = renderCacheStorage?.documents else { return nil }
        return documents.first { $0.theme == theme && $0.decorationKey == decorationKey }
    }

    @MainActor
    func storeDocumentRender(_ entry: CachedDocumentRender) {
        let storage = renderCacheStorage ?? {
            let created = RenderCacheStorage()
            renderCacheStorage = created
            return created
        }()
        if let existing = storage.documents.firstIndex(where: {
            $0.theme == entry.theme && $0.decorationKey == entry.decorationKey
        }) {
            storage.documents[existing] = entry
            return
        }
        if storage.documents.count >= Self.perContentCacheLimit {
            storage.documents.removeFirst()
        }
        storage.documents.append(entry)
    }

    @MainActor
    func cachedPureBlock(
        at index: Int,
        theme: MarkdownTheme,
        decorationKey: AnyHashable,
    ) -> NSAttributedString? {
        guard let tables = renderCacheStorage?.pureBlocks,
              let table = tables.first(where: { $0.theme == theme && $0.decorationKey == decorationKey }),
              table.fragments.indices.contains(index)
        else { return nil }
        return table.fragments[index]
    }

    @MainActor
    func storePureBlocks(
        _ fragments: [NSAttributedString?],
        theme: MarkdownTheme,
        decorationKey: AnyHashable,
    ) {
        let storage = renderCacheStorage ?? {
            let created = RenderCacheStorage()
            renderCacheStorage = created
            return created
        }()
        if let existing = storage.pureBlocks.firstIndex(where: {
            $0.theme == theme && $0.decorationKey == decorationKey
        }) {
            storage.pureBlocks[existing].fragments = fragments
            return
        }
        if storage.pureBlocks.count >= Self.perContentCacheLimit {
            storage.pureBlocks.removeFirst()
        }
        storage.pureBlocks.append(.init(
            theme: theme,
            decorationKey: decorationKey,
            fragments: fragments,
        ))
    }

    @MainActor
    func hasCachedPureBlocks(
        theme: MarkdownTheme,
        decorationKey: AnyHashable,
    ) -> Bool {
        guard let tables = renderCacheStorage?.pureBlocks else { return false }
        return tables.contains { $0.theme == theme && $0.decorationKey == decorationKey }
    }

    @MainActor
    func invalidateRenderCache() {
        renderCacheStorage = nil
    }

    /// Pre-renders and caches the attributed document (or pure block fragments
    /// for documents containing code blocks or tables) for `theme`, so the
    /// subsequent `MarkdownTextView.setContentImmediately(_:theme:)` call
    /// avoids rebuilding text blocks on the scroll-hot frame.
    @MainActor
    public func prewarm(theme: MarkdownTheme = .default) {
        guard !blocks.isEmpty else { return }
        let key = MarkdownTextView.defaultInlineDecorationCacheKey
        if cachedDocumentRender(theme: theme, decorationKey: key) != nil
            || hasCachedPureBlocks(theme: theme, decorationKey: key)
        {
            return
        }
        TextBuilder.prewarm(content: self, theme: theme, decorationKey: key)
    }
}

public extension MarkdownTextView {
    @available(*, deprecated, renamed: "MarkdownContent")
    typealias PreprocessedContent = MarkdownContent
}

public extension MarkdownParser.ParseResult {
    @MainActor
    fileprivate func renderMathContent(_ theme: MarkdownTheme, _ renderedContexts: inout [String: RenderedTextContent]) {
        for (key, value) in mathContext {
            var image = MathRenderer.renderToImage(
                latex: value,
                fontSize: theme.fonts.body.pointSize,
                textColor: theme.colors.body,
            )
            #if canImport(UIKit)
                image = image?.withRenderingMode(.alwaysTemplate)
            #endif
            let renderedContext = RenderedTextContent(
                image: image,
                text: value,
            )
            let replacementText = MarkdownParser.replacementText(for: .math, identifier: .init(key))
            renderedContexts[replacementText] = renderedContext
        }
    }

    /// Renders math expressions into images keyed by their replacement text.
    @MainActor
    func renderedContent(theme: MarkdownTheme) -> RenderedTextContent.Map {
        guard !mathContext.isEmpty else { return [:] }
        var renderedContexts: [String: RenderedTextContent] = [:]
        renderedContexts.reserveCapacity(mathContext.count)
        renderMathContent(theme, &renderedContexts)
        return renderedContexts
    }

    @available(*, deprecated, renamed: "renderedContent(theme:)")
    @MainActor
    func render(theme: MarkdownTheme) -> RenderedTextContent.Map {
        renderedContent(theme: theme)
    }
}

public extension MarkdownParser.ParseResult {
    @MainActor
    fileprivate func renderHighlightMap(_: MarkdownTheme, highlightMaps: inout [Int: CodeHighlighter.HighlightMap]) {
        var pendingRequests: [CodeHighlightRequest] = []
        let highlighter = CodeHighlighter.current

        func collect(from nodes: [MarkdownBlockNode]) {
            for node in nodes {
                switch node {
                case let .codeBlock(fenceInfo, content):
                    let key = highlighter.key(for: content, language: fenceInfo)
                    if let map = highlighter.cachedHighlightMap(for: key) {
                        highlightMaps[key] = map
                    } else {
                        pendingRequests.append(.init(key: key, content: content, language: fenceInfo))
                    }
                case let .blockquote(children):
                    collect(from: children)
                case let .bulletedList(_, items), let .numberedList(_, _, items):
                    for item in items {
                        collect(from: item.children)
                    }
                case let .taskList(_, items):
                    for item in items {
                        collect(from: item.children)
                    }
                case .paragraph, .heading, .table, .thematicBreak:
                    break
                }
            }
        }

        collect(from: document)
        if !pendingRequests.isEmpty {
            highlighter.scheduleHighlight(requests: pendingRequests)
        }
    }

    /// Collects cached highlight maps for code blocks and schedules
    /// asynchronous highlighting for the rest.
    @MainActor
    func highlightMaps(theme: MarkdownTheme) -> [Int: CodeHighlighter.HighlightMap] {
        var highlightMap = [Int: CodeHighlighter.HighlightMap]()
        renderHighlightMap(theme, highlightMaps: &highlightMap)
        return highlightMap
    }

    @available(*, deprecated, renamed: "highlightMaps(theme:)")
    @MainActor
    func render(theme: MarkdownTheme) -> [Int: CodeHighlighter.HighlightMap] {
        highlightMaps(theme: theme)
    }
}
