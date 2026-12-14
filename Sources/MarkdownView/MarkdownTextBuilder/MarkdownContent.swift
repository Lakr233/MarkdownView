import Foundation
import LRUCache
import MarkdownParser

/// Parsed and pre-rendered markdown ready for display in ``MarkdownTextView``.
public final class MarkdownContent: @unchecked Sendable {
    private struct InlineRenderCacheKey: Hashable, @unchecked Sendable {
        let text: String
        let localeIdentifier: String
        let font: PlatformFont
        let color: PlatformColor
    }

    @MainActor private static let inlineRenderCache = LRUCache<InlineRenderCacheKey, NSAttributedString>(countLimit: 4096)
    private static let perContentCacheLimit = 4

    @MainActor
    struct CachedDocumentRender {
        let document: NSAttributedString
        let fragmentCache: BlockFragmentCache
        let hasBlockquotes: Bool
    }

    @MainActor
    enum CachedRender {
        case document(CachedDocumentRender)
        case pureBlocks([NSAttributedString?])
    }

    /// Main-actor-only box so nonisolated `init(blocks:rendered:highlightMaps:locale:)` pays zero allocation cost.
    private final class RenderCacheStorage {
        var entries: [(theme: MarkdownTheme, decorationKey: AnyHashable, entry: CachedRender)] = []
    }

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
    public init(parserResult: MarkdownParser.ParseResult, theme: MarkdownTheme, locale: Locale = .autoupdatingCurrent) {
        blocks = parserResult.document
        rendered = parserResult.renderedContent(theme: theme)
        highlightMaps = parserResult.highlightMaps(theme: theme)
        self.locale = locale
    }

    @MainActor
    public convenience init(markdown: String, theme: MarkdownTheme = .default, locale: Locale = .autoupdatingCurrent, isStreaming: Bool = false) {
        self.init(parserResult: MarkdownParser().parse(markdown, isStreaming: isStreaming), theme: theme, locale: locale)
    }

    public init() {
        blocks = []
        rendered = [:]
        highlightMaps = [:]
        locale = .autoupdatingCurrent
    }

    @MainActor
    func cachedBodyText(_ text: String, theme: MarkdownTheme) -> NSAttributedString {
        let key = InlineRenderCacheKey(text: text, localeIdentifier: locale.identifier, font: theme.fonts.body, color: theme.colors.body)
        return Self.inlineRenderCache.getOrSet(key) {
            let rendered = NSMutableAttributedString(string: text, attributes: [.font: theme.fonts.body, .foregroundColor: theme.colors.body])
            MarkdownContentLocale.resolveFonts(in: rendered, fallbackLocale: locale)
            return rendered.copy() as! NSAttributedString
        }
    }

    @MainActor
    func cachedRender(theme: MarkdownTheme, decorationKey: AnyHashable) -> CachedRender? {
        renderCacheStorage?.entries.first { $0.theme == theme && $0.decorationKey == decorationKey }?.entry
    }

    @MainActor
    func cachedDocumentRender(theme: MarkdownTheme, decorationKey: AnyHashable) -> CachedDocumentRender? {
        guard case let .document(render) = cachedRender(theme: theme, decorationKey: decorationKey) else { return nil }
        return render
    }

    @MainActor
    func cachedPureBlock(at index: Int, theme: MarkdownTheme, decorationKey: AnyHashable) -> NSAttributedString? {
        guard case let .pureBlocks(fragments) = cachedRender(theme: theme, decorationKey: decorationKey), fragments.indices.contains(index) else { return nil }
        return fragments[index]
    }

    @MainActor
    func storeRender(_ entry: CachedRender, theme: MarkdownTheme, decorationKey: AnyHashable) {
        let storage = renderCacheStorage ?? {
            let created = RenderCacheStorage()
            renderCacheStorage = created
            return created
        }()
        if let index = storage.entries.firstIndex(where: { $0.theme == theme && $0.decorationKey == decorationKey }) {
            storage.entries[index].entry = entry
            return
        }
        if storage.entries.count >= Self.perContentCacheLimit { storage.entries.removeFirst() }
        storage.entries.append((theme, decorationKey, entry))
    }

    @MainActor
    func invalidateRenderCache() { renderCacheStorage = nil }

    @MainActor
    public func prewarm(theme: MarkdownTheme = .default) {
        guard !blocks.isEmpty else { return }
        let key = MarkdownTextView.defaultInlineDecorationCacheKey
        guard cachedRender(theme: theme, decorationKey: key) == nil else { return }
        TextBuilder.prewarm(content: self, theme: theme, decorationKey: key)
    }
}

public extension MarkdownTextView {
    @available(*, deprecated, renamed: "MarkdownContent")
    typealias PreprocessedContent = MarkdownContent
}

public extension MarkdownParser.ParseResult {
    @MainActor
    func renderedContent(theme: MarkdownTheme) -> RenderedTextContent.Map {
        guard !mathContext.isEmpty else { return [:] }
        var result = RenderedTextContent.Map(minimumCapacity: mathContext.count)
        for (key, value) in mathContext {
            var image = MathRenderer.renderToImage(latex: value, fontSize: theme.fonts.body.pointSize, textColor: theme.colors.body)
            #if canImport(UIKit)
                image = image?.withRenderingMode(.alwaysTemplate)
            #endif
            result[MarkdownParser.replacementText(for: .math, identifier: .init(key))] = RenderedTextContent(image: image, text: value)
        }
        return result
    }

    @available(*, deprecated, renamed: "renderedContent(theme:)")
    @MainActor
    func render(theme: MarkdownTheme) -> RenderedTextContent.Map { renderedContent(theme: theme) }

    @MainActor
    func highlightMaps(theme _: MarkdownTheme) -> [Int: CodeHighlighter.HighlightMap] {
        var highlightMaps: [Int: CodeHighlighter.HighlightMap] = [:]
        var pending: [CodeHighlightRequest] = []
        let highlighter = CodeHighlighter.current

        func collect(from nodes: [MarkdownBlockNode]) {
            for node in nodes {
                switch node {
                case let .codeBlock(fenceInfo, content):
                    let key = highlighter.key(for: content, language: fenceInfo)
                    if let map = highlighter.cachedHighlightMap(for: key) { highlightMaps[key] = map }
                    else { pending.append(.init(key: key, content: content, language: fenceInfo)) }
                case let .blockquote(children): collect(from: children)
                case let .bulletedList(_, items), let .numberedList(_, _, items): items.forEach { collect(from: $0.children) }
                case let .taskList(_, items): items.forEach { collect(from: $0.children) }
                case .paragraph, .heading, .table, .thematicBreak: break
                }
            }
        }

        collect(from: document)
        if !pending.isEmpty { highlighter.scheduleHighlight(requests: pending) }
        return highlightMaps
    }

    @available(*, deprecated, renamed: "highlightMaps(theme:)")
    @MainActor
    func render(theme: MarkdownTheme) -> [Int: CodeHighlighter.HighlightMap] { highlightMaps(theme: theme) }
}
