import CoreText
import Foundation
import Litext
import MarkdownParser
@testable import MarkdownView
import SwiftUI
import Testing

#if canImport(UIKit)
    import UIKit
#elseif canImport(AppKit)
    import AppKit
#endif

private final class RenderProbeBundleToken {}

struct GlyphShape: Equatable {
    var glyphs: [CGGlyph] = [], fonts: [String] = [], advances: [CGFloat] = []
}

@MainActor
final class HostedSwiftUI<Content: View> {
    #if canImport(UIKit)
        let window: UIWindow
        let controller: UIHostingController<Content>

        init(_ rootView: Content, size: CGSize, makeKey: Bool = false) {
            controller = UIHostingController(rootView: rootView)
            let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
            window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow()
            window.frame = CGRect(origin: .zero, size: size)
            window.rootViewController = controller
            if makeKey { window.makeKeyAndVisible() } else { window.isHidden = false }
            layout()
        }

        var rootView: Content { get { controller.rootView } set { controller.rootView = newValue } }
        var rootPlatformView: PlatformView { controller.view }
        func resize(to size: CGSize) { window.frame = CGRect(origin: .zero, size: size); layout() }
        func layout() { window.layoutIfNeeded(); controller.view.layoutIfNeeded() }
        func close() { window.isHidden = true }
    #elseif canImport(AppKit)
        let window: NSWindow
        let host: NSHostingView<Content>

        init(_ rootView: Content, size: CGSize, makeKey _: Bool = false) {
            window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled, .resizable], backing: .buffered, defer: true)
            host = NSHostingView(rootView: rootView)
            window.contentView = host
            layout()
        }

        var rootView: Content { get { host.rootView } set { host.rootView = newValue } }
        var rootPlatformView: PlatformView { host }
        func resize(to size: CGSize) { window.setContentSize(size); layout() }
        func layout() { host.layoutSubtreeIfNeeded() }
        func close() {}
    #endif
}

enum RenderProbe {
    nonisolated static let valueAttributes: [NSAttributedString.Key] = [
        .font, .foregroundColor, .backgroundColor, .paragraphStyle,
        .link, .underlineStyle, .strikethroughStyle, .coreTextLanguage,
    ]
    nonisolated static let identityAttributes: [NSAttributedString.Key] = [
        .contextView, .litextAttachment, .litextLineDrawingAction, .blockquoteGroup,
    ]

    @MainActor
    static func content(_ markdown: String, theme: MarkdownTheme = .default, locale: Locale = .init(identifier: "en_US"), isStreaming: Bool = false) -> MarkdownContent {
        .init(parserResult: MarkdownParser().parse(markdown, isStreaming: isStreaming), theme: theme, locale: locale)
    }

    @MainActor
    static func view(_ markdown: String, width: CGFloat = 480, theme: MarkdownTheme = .default, locale: Locale = .init(identifier: "en_US")) -> MarkdownTextView {
        let view = MarkdownTextView()
        view.theme = theme
        show(markdown, in: view, width: width, theme: theme, locale: locale)
        return view
    }

    @MainActor
    @discardableResult
    static func show(_ markdown: String, in view: MarkdownTextView, width: CGFloat = 480, theme: MarkdownTheme = .default, locale: Locale = .init(identifier: "en_US")) -> NSAttributedString {
        view.setContentImmediately(content(markdown, theme: theme, locale: locale))
        view.frame = CGRect(x: 0, y: 0, width: width, height: view.boundingSize(for: width).height)
        layout(view)
        return view.textLabelView.attributedText
    }

    @MainActor
    static func layout(_ view: PlatformView) { view.markNeedsLayout(); view.layoutNow() }

    @MainActor
    static func hostInWindow<Content: View>(_ rootView: Content, size: CGSize = CGSize(width: 480, height: 600), makeKey: Bool = false) -> HostedSwiftUI<Content> {
        HostedSwiftUI(rootView, size: size, makeKey: makeKey)
    }

    static func fixture(_ name: String) throws -> String {
        #if SWIFT_PACKAGE
            let bundle = Bundle.module
        #else
            let bundle = Bundle(for: RenderProbeBundleToken.self)
        #endif
        let url = try #require(bundle.url(forResource: name, withExtension: "md") ?? bundle.url(forResource: name, withExtension: "md", subdirectory: "Fixtures"))
        return try String(contentsOf: url, encoding: .utf8)
    }

    static func prefixes(of document: String, step: Int) -> [String] {
        let chars = Array(document)
        return stride(from: step, to: chars.count, by: step).map { String(chars[0 ..< $0]) } + [document]
    }

    static func tableMarkdown(rows: Int, columns: Int = 2, alignment: String? = nil) -> String {
        var out = "| " + (1 ... columns).map { "H\($0)" }.joined(separator: " | ") + " |\n"
        out += (alignment ?? ("|" + String(repeating: " - |", count: columns))) + "\n"
        for row in 0 ..< rows { out += "| " + (1 ... columns).map { "r\(row + 1)c\($0)" }.joined(separator: " | ") + " |\n" }
        return out
    }

    @MainActor
    static func digest(_ text: NSAttributedString) -> [String] {
        var lines = ["string: \(text.string)"]
        let whole = NSRange(location: 0, length: text.length)
        for key in valueAttributes {
            text.enumerateAttribute(key, in: whole, options: []) { value, range, _ in
                if let value { lines.append("\(key.rawValue)@\(range.location)+\(range.length) = \(describe(value))") }
            }
        }
        for key in identityAttributes {
            text.enumerateAttribute(key, in: whole, options: []) { value, range, _ in
                if value != nil { lines.append("\(key.rawValue)@\(range.location)+\(range.length) present") }
            }
        }
        return lines
    }

    static func firstDifference(_ lhs: [String], _ rhs: [String]) -> String {
        for (index, line) in lhs.enumerated() {
            guard index < rhs.count else { return "missing: \(line)" }
            if line != rhs[index] { return "\(line)\n  vs\n\(rhs[index])" }
        }
        return rhs.count > lhs.count ? "extra: \(rhs[lhs.count])" : "identical"
    }

    @MainActor
    static func expectEqualDigest(_ lhs: NSAttributedString, _ rhs: NSAttributedString, sourceLocation: SourceLocation = #_sourceLocation) {
        let left = digest(lhs), right = digest(rhs)
        #expect(left == right, "\(firstDifference(left, right))", sourceLocation: sourceLocation)
    }

    @MainActor
    static func expectFixedAttributes(_ text: NSAttributedString, sourceLocation: SourceLocation = #_sourceLocation) throws {
        let swept = try #require(text.mutableCopy() as? NSMutableAttributedString, sourceLocation: sourceLocation)
        swept.fixAttributes(in: NSRange(location: 0, length: swept.length))
        expectEqualDigest(text, swept, sourceLocation: sourceLocation)
    }

    @MainActor
    static func expectOrderedBlocks(in view: MarkdownTextView, context: String, sourceLocation: SourceLocation = #_sourceLocation) {
        let boxes = view.verticalLayoutBoxes()
        for (previous, current) in zip(boxes, boxes.dropFirst()) {
            #expect(current.frame.minY >= previous.frame.maxY - 0.5, "\(current.label) at \(current.frame) overlaps \(previous.label) at \(previous.frame) — \(context)", sourceLocation: sourceLocation)
        }
    }

    @MainActor
    static func attachmentTexts(in text: NSAttributedString) -> [String] {
        text.attributeRuns(for: .litextAttachment, as: TextLabel.Attachment.self).map { $0.value.attributedStringRepresentation().string }
    }

    @MainActor
    static func attribute<T>(_ key: NSAttributedString.Key, at needle: String, in text: NSAttributedString) -> T? {
        let range = (text.string as NSString).range(of: needle)
        return range.location == NSNotFound ? nil : text.attribute(key, at: range.location, effectiveRange: nil) as? T
    }

    @MainActor static func paragraphStyle(at needle: String, in text: NSAttributedString) -> NSParagraphStyle? { attribute(.paragraphStyle, at: needle, in: text) }
    @MainActor static func font(at needle: String, in text: NSAttributedString) -> PlatformFont? { attribute(.font, at: needle, in: text) }
    @MainActor static func color(at needle: String, in text: NSAttributedString) -> PlatformColor? { attribute(.foregroundColor, at: needle, in: text) }
    @MainActor static func language(at needle: String, in text: NSAttributedString) -> String? { attribute(.coreTextLanguage, at: needle, in: text) }
    @MainActor static func languages(in text: NSAttributedString) -> Set<String> { Set(text.attributeRuns(for: .coreTextLanguage, as: String.self).map(\.value)) }

    @MainActor
    static func distinctColors(in codeView: CodeView) -> Set<String> {
        Set(codeView.textView.attributedText.attributeRuns(for: .foregroundColor, as: PlatformColor.self).map { String(describing: $0.value) })
    }

    @MainActor
    static func reservedHeight(for contextView: PlatformView, in text: NSAttributedString) -> CGFloat? {
        guard let hit = text.attributeRuns(for: .contextView, as: PlatformView.self).first(where: { $0.value === contextView }) else { return nil }
        return (text.attribute(.paragraphStyle, at: hit.range.location, effectiveRange: nil) as? NSParagraphStyle)?.minimumLineHeight
    }

    @MainActor
    static func shape(of text: NSAttributedString) -> GlyphShape {
        var result = GlyphShape()
        for run in CTLineCreateWithAttributedString(text).glyphRuns() {
            let count = CTRunGetGlyphCount(run), range = CFRange(location: 0, length: count)
            var glyphs = [CGGlyph](repeating: 0, count: count), advances = [CGSize](repeating: .zero, count: count)
            CTRunGetGlyphs(run, range, &glyphs)
            CTRunGetAdvances(run, range, &advances)
            let font = (CTRunGetAttributes(run) as NSDictionary)[kCTFontAttributeName] as! CTFont
            result.glyphs += glyphs
            result.fonts += Array(repeating: CTFontCopyPostScriptName(font) as String, count: count)
            result.advances += advances.map(\.width)
        }
        return result
    }

    private static func describe(_ value: Any) -> String {
        if let font = value as? PlatformFont { return "\(font.fontName) \(String(format: "%.2f", font.pointSize))" }
        if let style = value as? NSParagraphStyle {
            let m = [style.firstLineHeadIndent, style.headIndent, style.tailIndent, style.paragraphSpacing, style.paragraphSpacingBefore, style.lineSpacing, style.minimumLineHeight]
            return "\(m.map { String(format: "%.2f", $0) }.joined(separator: ",")) align=\(style.alignment.rawValue)"
        }
        return String(describing: value)
    }
}

enum RenderProbeDocument {
    nonisolated static let everything = """
    # 标题 Heading One

    一段中文 paragraph with **bold**, *emphasis*, `inline code`, \
    [a link](https://example.com) and ~~strikethrough~~ in it.

    ## 二级标题

    - 第一项 bullet item
    - 第二项 bullet item
      - 嵌套 nested item

    1. 第一 numbered
    2. 第二 numbered

    - [ ] 未完成 task
    - [x] 已完成 task

    > 引用第一行 quoted line
    > 引用第二行 quoted line

    ---

    ```swift
    let answer = 42
    print(answer)
    ```

    | 列 A | 列 B |
    | :-- | --: |
    | 1 | 中文单元格 |
    | 2 | another cell |

    最后一段 trailing paragraph.
    """

    nonisolated static let mixed = """
    Intro paragraph before anything else.

    ```swift
    let first = 1
    print(first)
    ```

    | Name | Value |
    | :-- | --: |
    | alpha | 1 |
    | beta | 2 |

    Middle.

    A paragraph between the blocks, with `inline code`.

    ```python
    second = 2
    ```

    | A | B | C |
    | - | - | - |
    | x | y | z |

    Closing words.
    """
}

extension PlatformView {
    @MainActor func firstDescendant<T: PlatformView>(of _: T.Type = T.self) -> T? { descendants(of: T.self).first }

    @MainActor
    func descendants<T: PlatformView>(of _: T.Type = T.self) -> [T] {
        var found: [T] = [], queue: [PlatformView] = [self], head = 0
        while head < queue.count {
            let current = queue[head]; head += 1
            if let match = current as? T { found.append(match) }
            queue.append(contentsOf: current.subviews)
        }
        return found
    }

    @MainActor func flushLayout() { layoutNow() }
}

extension MarkdownTextView {
    @MainActor var codeViews: [CodeView] { contextViews.compactMap { $0 as? CodeView } }
    @MainActor var tableViews: [TableView] { contextViews.compactMap { $0 as? TableView } }
    @MainActor var firstCodeView: CodeView? { codeViews.first }
    @MainActor var firstTableView: TableView? { tableViews.first }

    @MainActor
    func copiedText() -> String? {
        textLabelView.selectAll()
        defer { textLabelView.clearSelection() }
        return textLabelView.selectedPlainText()
    }
}

extension NSAttributedString {
    @MainActor
    func attributeRuns<T>(for key: NSAttributedString.Key, as _: T.Type = T.self) -> [(range: NSRange, value: T)] {
        var result: [(range: NSRange, value: T)] = []
        enumerateAttribute(key, in: NSRange(location: 0, length: length), options: []) { value, range, _ in
            if let typed = value as? T { result.append((range, typed)) }
        }
        return result
    }
}
