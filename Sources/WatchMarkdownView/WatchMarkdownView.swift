// WatchMarkdownView.swift

import Foundation
import Litext
import LRUCache
import MarkdownParser
import SwiftUI

/// A read-only SwiftUI view that renders Markdown on watchOS.
public struct WatchMarkdownView: View {
    private enum Content { case markdown(String), blocks([MarkdownBlockNode]) }

    private let content: Content
    private let theme: WatchMarkdownTheme
    private let contentWidth: CGFloat

    @Environment(\.displayScale) private var displayScale
    @MainActor private static let parseCache = LRUCache<String, [MarkdownBlockNode]>(countLimit: 4)

    public init(markdown: String, theme: WatchMarkdownTheme = .default, contentWidth: CGFloat = 200) {
        content = .markdown(markdown)
        self.theme = theme
        self.contentWidth = contentWidth
    }

    public init(blocks: [MarkdownBlockNode], theme: WatchMarkdownTheme = .default, contentWidth: CGFloat = 200) {
        content = .blocks(blocks)
        self.theme = theme
        self.contentWidth = contentWidth
    }

    public var body: some View {
        TextLabel(attributedString: attributedString)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    @MainActor
    private var attributedString: NSAttributedString {
        let blocks = switch content {
        case let .blocks(blocks): blocks
        case let .markdown(markdown): Self.parsedBlocks(for: markdown)
        }
        return WatchTextBuilder(blocks: blocks, theme: theme, maxWidth: contentWidth, scale: displayScale).build()
    }

    @MainActor
    private static func parsedBlocks(for markdown: String) -> [MarkdownBlockNode] {
        if let cached = parseCache.value(forKey: markdown) { return cached }
        let blocks = MarkdownParser().parse(markdown).document
        parseCache.setValue(blocks, forKey: markdown)
        return blocks
    }
}
