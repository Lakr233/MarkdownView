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

// MARK: - BlockProcessor

@MainActor
final class BlockProcessor {
    private let theme: MarkdownTheme
    private let viewProvider: ReusableViewProvider
    private let context: MarkdownContent
    private let thematicBreakDrawing: TextBuilder.DrawingCallback?
    /// The view breaks are drawn for; see `MarkLineDrawingAction`.
    private let drawingOwner: ObjectIdentifier?
    private let inlineTextDecoration: TextBuilder.InlineTextDecoration?

    init(
        theme: MarkdownTheme,
        viewProvider: ReusableViewProvider,
        context: MarkdownContent,
        thematicBreakDrawing: TextBuilder.DrawingCallback?,
        drawingOwner: ObjectIdentifier?,
        inlineTextDecoration: TextBuilder.InlineTextDecoration?,
    ) {
        self.theme = theme
        self.viewProvider = viewProvider
        self.context = context
        self.thematicBreakDrawing = thematicBreakDrawing
        self.drawingOwner = drawingOwner
        self.inlineTextDecoration = inlineTextDecoration
    }

    func processHeading(
        level _: Int,
        contents: [MarkdownInlineNode],
        needsFixAttributes: inout Bool,
    ) -> NSAttributedString {
        let font: PlatformFont = theme.fonts.title
        let paragraphStyle = RenderCaches.paragraphStyle(
            paragraphSpacing: theme.spacings.paragraph,
            paragraphSpacingBefore: theme.spacings.headingBefore,
            lineSpacing: 4,
        )

        return buildWithParagraphSync(paragraphStyle: paragraphStyle) {
            let string = contents.render(
                theme: theme,
                context: context,
                decoration: inlineTextDecoration,
                needsFixAttributes: &needsFixAttributes,
            )
            let fullRange = NSRange(location: 0, length: string.length)
            string.enumerateAttribute(.font, in: fullRange, options: []) { value, range, _ in
                // Inline code keeps its monospaced face inside a heading.
                guard (value as? PlatformFont) != theme.fonts.codeInline else { return }
                string.addAttribute(.font, value: font, range: range)
            }
            // Replacing the font discarded the fallback the body text resolved
            // for its language, so resolve it again for the title font.
            MarkdownContentLocale.resolveFonts(in: string, fallbackLocale: context.locale)
            return string
        }
    }

    func processParagraph(
        contents: [MarkdownInlineNode],
        needsFixAttributes: inout Bool,
    ) -> NSAttributedString {
        let paragraphStyle = RenderCaches.paragraphStyle(
            paragraphSpacing: theme.spacings.paragraph,
            lineSpacing: 4,
        )
        return buildWithParagraphSync(paragraphStyle: paragraphStyle) {
            let rendered = contents.render(
                theme: theme,
                context: context,
                decoration: inlineTextDecoration,
                needsFixAttributes: &needsFixAttributes,
            )
            if rendered.length == 0 {
                return NSMutableAttributedString(string: " ", attributes: [.font: theme.fonts.body])
            }
            return rendered
        }
    }

    func processThematicBreak(needsFixAttributes _: inout Bool) -> NSAttributedString {
        let paragraphStyle = RenderCaches.paragraphStyle(
            paragraphSpacing: theme.spacings.paragraph,
            lineSpacing: 4,
        )
        return buildWithParagraphSync(paragraphStyle: paragraphStyle) {
            let drawingCallback = self.thematicBreakDrawing
            return .init(string: TextLabel.Attachment.replacementText, attributes: [
                .font: theme.fonts.body,
                .litextAttachment: TextLabel.Attachment.hold(attrString: .init(string: "\n\n")),
                .litextLineDrawingAction: MarkLineDrawingAction(
                    mark: .thematicBreak,
                    theme: theme,
                    owner: drawingOwner,
                ) { context, line, lineOrigin in
                    drawingCallback?(context, line, lineOrigin)
                },
            ])
        }
    }

    func processCodeBlock(
        language: String?,
        content: String,
        highlightMap: CodeHighlighter.HighlightMap?,
        highlightKey: Int,
        needsFixAttributes _: inout Bool,
    ) -> (NSAttributedString, CodeView) {
        let content = content.deletingSuffix(of: .whitespacesAndNewlines)
        let codeView = viewProvider.acquireCodeView()
        codeView.theme = theme
        codeView.language = language ?? ""
        codeView.highlightKey = highlightKey
        codeView.setContent(content, highlightMap: highlightMap, highlightKey: highlightKey)
        let appearance = ContextViewAttachment.Appearance.of(codeView)
        // Reserve exactly what the view will occupy. Estimating the height from
        // the source text instead lets the two numbers drift apart, and the view
        // then paints over whatever follows it.
        let paragraphStyle = RenderCaches.paragraphStyle(
            paragraphSpacing: theme.spacings.paragraph,
            lineSpacing: 4,
            minimumLineHeight: appearance.size.height,
        )
        let text = buildWithParagraphSync(paragraphStyle: paragraphStyle) {
            .init(string: TextLabel.Attachment.replacementText, attributes: [
                .font: theme.fonts.body,
                .litextAttachment: ContextViewAttachment(
                    representation: .init(string: content + "\n"),
                    appearance: appearance,
                ),
                .contextView: codeView,
            ])
        }
        return (text, codeView)
    }

    func processBlockquote(
        _ children: [MarkdownBlockNode],
        needsFixAttributes: inout Bool,
    ) -> NSAttributedString {
        guard !children.isEmpty else { return NSAttributedString() }

        let result = NSMutableAttributedString()

        // No tail indent: a negative one hides from line origins and widths, so
        // the text layout gives up measuring from the laid-out frame and
        // typesets every document holding a quote twice per update.
        let baseParagraphStyle = RenderCaches.paragraphStyle(
            paragraphSpacing: 8,
            lineSpacing: 4,
            firstLineHeadIndent: 16,
            headIndent: 16,
        )

        for child in children {
            guard case let .paragraph(content) = child else {
                assertionFailure("Blockquote should only contain paragraphs after flattening")
                continue
            }
            let paragraphContent = content.render(
                theme: theme,
                context: context,
                decoration: inlineTextDecoration,
                needsFixAttributes: &needsFixAttributes,
            )
            result.append(paragraphContent)
            if !result.string.hasSuffix("\n") {
                result.append(RenderCaches.newline(font: theme.fonts.body))
            }
        }

        while result.string.hasSuffix("\n") {
            result.deleteCharacters(in: NSRange(location: result.length - 1, length: 1))
        }
        guard result.length > 0 else { return result }

        // The quoting bar is positioned from these runs after layout rather than
        // stroked while drawing: a line drawing action only runs for the lines a
        // redraw happens to touch, so a bar painted from one line's action comes
        // out clipped to whatever band was dirty.
        result.addAttributes(
            [
                .paragraphStyle: baseParagraphStyle,
                .blockquoteGroup: BlockquoteGroup(),
            ],
            range: NSRange(location: 0, length: result.length),
        )
        result.append(.init(string: "\n", attributes: [
            .font: theme.fonts.body,
            .paragraphStyle: baseParagraphStyle,
        ]))

        return result
    }

    func processTable(
        columnAlignments: [RawTableColumnAlignment],
        rows: [RawTableRow],
        needsFixAttributes _: inout Bool,
    ) -> (NSAttributedString, TableView) {
        let tableView = viewProvider.acquireTableView()
        let representedText: NSAttributedString
        if let reused = tableView.representedText(
            reusingRows: rows,
            columnAlignments: columnAlignments,
            theme: theme,
            content: context,
        ) {
            representedText = reused
        } else {
            let contents = rows.map {
                $0.cells.map { rawCell in
                    rawCell.content.render(theme: theme, context: context, decoration: inlineTextDecoration)
                }
            }
            let allContent = contents
                .map { $0.map(\.string).joined(separator: "\t") }
                .joined(separator: "\n")
            representedText = NSAttributedString(string: allContent + "\n")
            tableView.setTheme(theme)
            tableView.setContents(contents, columnAlignments: columnAlignments)
            tableView.rememberRenderedSource(
                rows: rows,
                columnAlignments: columnAlignments,
                theme: theme,
                content: context,
                representedText: representedText,
            )
        }

        let appearance = ContextViewAttachment.Appearance.of(tableView)
        let paragraphStyle = RenderCaches.paragraphStyle(
            paragraphSpacing: theme.spacings.paragraph,
            lineSpacing: 4,
            minimumLineHeight: appearance.size.height,
        )
        let text = buildWithParagraphSync(paragraphStyle: paragraphStyle) {
            .init(string: TextLabel.Attachment.replacementText, attributes: [
                .font: theme.fonts.body,
                .litextAttachment: ContextViewAttachment(
                    representation: representedText,
                    appearance: appearance,
                ),
                .contextView: tableView,
            ])
        }
        return (text, tableView)
    }
}

// MARK: - Paragraph Helper

extension BlockProcessor {
    private func buildWithParagraphSync(
        paragraphStyle: NSParagraphStyle,
        withNewLine: Bool = true,
        content: () -> NSMutableAttributedString,
    ) -> NSMutableAttributedString {
        let string = content()
        if withNewLine, !string.string.hasSuffix("\n") {
            string.append(RenderCaches.newline(font: theme.fonts.body))
        }
        string.addAttribute(
            .paragraphStyle,
            value: paragraphStyle,
            range: NSRange(location: 0, length: string.length),
        )
        return string
    }
}
