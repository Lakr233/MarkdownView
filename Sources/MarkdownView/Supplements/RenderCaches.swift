//
//  RenderCaches.swift
//  MarkdownView
//

import CoreText
import Foundation
import Litext
import LRUCache

#if canImport(UIKit)
    import UIKit
#elseif canImport(AppKit)
    import AppKit
#endif

/// Bounded main-actor caches for immutable styling primitives shared across
/// document builds (bold fallback fonts, paragraph styles, list markers, and
/// paragraph-styled trailing newlines).
@MainActor
enum RenderCaches {
    // MARK: - Bold Font Cache

    private struct FontKey: Hashable, @unchecked Sendable {
        let font: PlatformFont
    }

    /// Caches bold variants of resolved fallback fonts (such as PingFangSC for
    /// CJK text inside `**strong**` runs or table headers), avoiding repeated
    /// CoreText font-descriptor / `NSFontManager` lookups on every bold span.
    private static let boldFontCache = LRUCache<FontKey, PlatformFont>(countLimit: 128)

    static func boldFont(for font: PlatformFont) -> PlatformFont {
        let key = FontKey(font: font)
        if let cached = boldFontCache.value(forKey: key) {
            return cached
        }
        #if canImport(UIKit)
            let traits = font.fontDescriptor.symbolicTraits.union(.traitBold)
            let resolved = font.fontDescriptor.withSymbolicTraits(traits)
                .map { UIFont(descriptor: $0, size: 0) } ?? font
        #elseif canImport(AppKit)
            let resolved = font.bold
        #endif
        boldFontCache.setValue(resolved, forKey: key)
        return resolved
    }

    // MARK: - Paragraph Style Cache

    struct ParagraphStyleKey: Hashable, Sendable {
        let paragraphSpacing: CGFloat
        let paragraphSpacingBefore: CGFloat
        let lineSpacing: CGFloat
        let firstLineHeadIndent: CGFloat
        let headIndent: CGFloat
        let minimumLineHeight: CGFloat
        let alignment: Int
        let lineBreakMode: Int

        init(
            paragraphSpacing: CGFloat = 0,
            paragraphSpacingBefore: CGFloat = 0,
            lineSpacing: CGFloat = 0,
            firstLineHeadIndent: CGFloat = 0,
            headIndent: CGFloat = 0,
            minimumLineHeight: CGFloat = 0,
            alignment: NSTextAlignment = .natural,
            lineBreakMode: NSLineBreakMode = .byWordWrapping,
        ) {
            self.paragraphSpacing = paragraphSpacing
            self.paragraphSpacingBefore = paragraphSpacingBefore
            self.lineSpacing = lineSpacing
            self.firstLineHeadIndent = firstLineHeadIndent
            self.headIndent = headIndent
            self.minimumLineHeight = minimumLineHeight
            self.alignment = Int(alignment.rawValue)
            self.lineBreakMode = Int(lineBreakMode.rawValue)
        }
    }

    private static let paragraphStyleCache = LRUCache<ParagraphStyleKey, NSParagraphStyle>(countLimit: 256)

    static func paragraphStyle(
        paragraphSpacing: CGFloat = 0,
        paragraphSpacingBefore: CGFloat = 0,
        lineSpacing: CGFloat = 0,
        firstLineHeadIndent: CGFloat = 0,
        headIndent: CGFloat = 0,
        minimumLineHeight: CGFloat = 0,
        alignment: NSTextAlignment = .natural,
        lineBreakMode: NSLineBreakMode = .byWordWrapping,
    ) -> NSParagraphStyle {
        let key = ParagraphStyleKey(
            paragraphSpacing: paragraphSpacing,
            paragraphSpacingBefore: paragraphSpacingBefore,
            lineSpacing: lineSpacing,
            firstLineHeadIndent: firstLineHeadIndent,
            headIndent: headIndent,
            minimumLineHeight: minimumLineHeight,
            alignment: alignment,
            lineBreakMode: lineBreakMode,
        )
        if let cached = paragraphStyleCache.value(forKey: key) {
            return cached
        }
        let mutable = NSMutableParagraphStyle()
        mutable.paragraphSpacing = paragraphSpacing
        mutable.paragraphSpacingBefore = paragraphSpacingBefore
        mutable.lineSpacing = lineSpacing
        mutable.firstLineHeadIndent = firstLineHeadIndent
        mutable.headIndent = headIndent
        mutable.minimumLineHeight = minimumLineHeight
        mutable.alignment = alignment
        mutable.lineBreakMode = lineBreakMode
        let immutable = mutable.copy() as! NSParagraphStyle
        paragraphStyleCache.setValue(immutable, forKey: key)
        return immutable
    }

    // MARK: - List Marker Cache

    /// Cache key for view-independent list markers (bullets, numbers, checkboxes).
    ///
    /// `MarkLineDrawingAction.isEqual` compares `mark`, `owner`, and `theme`.
    /// List marker drawings do not capture a view (`owner == nil`) and only read
    /// from the line and `theme`, so the built attachment + drawing action
    /// attributed string can be shared across rebuilds and views.
    private struct ListMarkerKey: Hashable, @unchecked Sendable {
        let mark: MarkLineDrawingAction.Mark
        let depth: Int
        let bodyFont: PlatformFont
        let bodyColor: PlatformColor
        let footnoteFont: PlatformFont
    }

    private struct ListMarkerEntry {
        let theme: MarkdownTheme
        let attributedString: NSAttributedString
    }

    private static let listMarkerCache = LRUCache<ListMarkerKey, [ListMarkerEntry]>(countLimit: 256)

    static func listMarker(
        mark: MarkLineDrawingAction.Mark,
        depth: Int,
        markerText: String,
        theme: MarkdownTheme,
        drawing: @escaping (CGContext, CTLine, CGPoint) -> Void,
    ) -> NSAttributedString {
        let key = ListMarkerKey(
            mark: mark,
            depth: depth,
            bodyFont: theme.fonts.body,
            bodyColor: theme.colors.body,
            footnoteFont: theme.fonts.footnote,
        )
        if let entries = listMarkerCache.value(forKey: key),
           let match = entries.first(where: { $0.theme == theme })
        {
            return match.attributedString
        }

        let action = MarkLineDrawingAction(
            mark: mark,
            theme: theme,
            owner: nil,
            action: drawing,
        )
        let built = NSMutableAttributedString(string: TextLabel.Attachment.replacementText, attributes: [
            .font: theme.fonts.body,
            .litextAttachment: TextLabel.Attachment.hold(
                attrString: NSAttributedString(string: markerText),
            ),
            .litextLineDrawingAction: action,
        ])
        built.fixAttributes(in: NSRange(location: 0, length: built.length))
        let immutable = built.copy() as! NSAttributedString

        var entries = listMarkerCache.value(forKey: key) ?? []
        if entries.count >= 4 {
            entries.removeFirst()
        }
        entries.append(ListMarkerEntry(theme: theme, attributedString: immutable))
        listMarkerCache.setValue(entries, forKey: key)
        return immutable
    }

    // MARK: - Trailing Newline Cache

    private static let newlineCache = LRUCache<FontKey, NSAttributedString>(countLimit: 64)

    /// Reusable font-attributed newline for terminating paragraphs and list items.
    ///
    /// Carrying an explicit resolved `.font` ensures the trailing newline is
    /// already a fixed point of `NSMutableAttributedString.fixAttributes(in:)`,
    /// avoiding a redundant per-block `fixAttributes` sweep while keeping
    /// per-block output identical to a whole-document sweep.
    static func newline(font: PlatformFont) -> NSAttributedString {
        let key = FontKey(font: font)
        if let cached = newlineCache.value(forKey: key) {
            return cached
        }
        let built = NSMutableAttributedString(string: "\n", attributes: [.font: font])
        built.fixAttributes(in: NSRange(location: 0, length: built.length))
        let immutable = built.copy() as! NSAttributedString
        newlineCache.setValue(immutable, forKey: key)
        return immutable
    }
}
