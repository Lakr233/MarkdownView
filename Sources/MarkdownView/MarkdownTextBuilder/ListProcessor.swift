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

// MARK: - ListProcessor

@MainActor
final class ListProcessor {
    private let theme: MarkdownTheme
    private let context: MarkdownContent
    private let bulletDrawing: TextBuilder.BulletDrawingCallback?
    private let numberedDrawing: TextBuilder.NumberedDrawingCallback?
    private let checkboxDrawing: TextBuilder.CheckboxDrawingCallback?
    /// The view the markers are drawn for; see `MarkLineDrawingAction`.
    private let drawingOwner: ObjectIdentifier?
    private let inlineTextDecoration: TextBuilder.InlineTextDecoration?

    init(
        theme: MarkdownTheme,
        context: MarkdownContent,
        bulletDrawing: TextBuilder.BulletDrawingCallback?,
        numberedDrawing: TextBuilder.NumberedDrawingCallback?,
        checkboxDrawing: TextBuilder.CheckboxDrawingCallback?,
        drawingOwner: ObjectIdentifier?,
        inlineTextDecoration: TextBuilder.InlineTextDecoration?,
    ) {
        self.theme = theme
        self.context = context
        self.bulletDrawing = bulletDrawing
        self.numberedDrawing = numberedDrawing
        self.checkboxDrawing = checkboxDrawing
        self.drawingOwner = drawingOwner
        self.inlineTextDecoration = inlineTextDecoration
    }

    func processBulletedList(
        items: [RawListItem],
        needsFixAttributes: inout Bool,
    ) -> NSAttributedString {
        let items = flatList(.bulleted(items), currentDepth: 0)
        return renderListItems(items, needsFixAttributes: &needsFixAttributes)
    }

    func processNumberedList(
        startAt index: Int,
        items: [RawListItem],
        needsFixAttributes: inout Bool,
    ) -> NSAttributedString {
        let items = flatList(.numbered(index, items), currentDepth: 0)
        return renderListItems(items, needsFixAttributes: &needsFixAttributes)
    }

    func processTaskList(
        items: [RawTaskListItem],
        needsFixAttributes: inout Bool,
    ) -> NSAttributedString {
        let items = flatList(.task(items), currentDepth: 0)
        return renderListItems(items, needsFixAttributes: &needsFixAttributes)
    }

    private func renderListItem(
        _ item: ListItem,
        reduceLineSpacing: Bool = false,
        into result: NSMutableAttributedString,
        needsFixAttributes: inout Bool,
    ) {
        let indent = CGFloat(item.depth + 1) * ListMarkerLayout.indent
        let paragraphStyle = RenderCaches.paragraphStyle(
            paragraphSpacing: reduceLineSpacing ? theme.spacings.list : theme.spacings.paragraph,
            lineSpacing: 4,
            firstLineHeadIndent: indent,
            headIndent: indent,
        )

        let itemStart = result.length
        if item.showsMarker {
            result.append(cachedMarker(for: item))
        }
        for node in item.paragraph {
            result.append(node.render(
                theme: theme,
                context: context,
                decoration: inlineTextDecoration,
                needsFixAttributes: &needsFixAttributes,
            ))
        }
        result.append(RenderCaches.newline(font: theme.fonts.body))
        result.addAttribute(
            .paragraphStyle,
            value: paragraphStyle,
            range: NSRange(location: itemStart, length: result.length - itemStart),
        )
    }

    private func cachedMarker(for item: ListItem) -> NSAttributedString {
        let bulletDrawing = bulletDrawing!
        let numberedDrawing = numberedDrawing!
        let checkboxDrawing = checkboxDrawing!
        let mark: MarkLineDrawingAction.Mark = if item.ordered {
            .numbered(item.index)
        } else if item.isTask {
            .checkbox(isDone: item.isDone)
        } else {
            .bullet(depth: item.depth)
        }
        return RenderCaches.listMarker(
            mark: mark,
            depth: item.depth,
            markerText: Self.markerText(for: item),
            theme: theme,
        ) { context, line, lineOrigin in
            switch mark {
            case let .numbered(index):
                numberedDrawing(context, line, lineOrigin, index)
            case let .checkbox(isDone):
                checkboxDrawing(context, line, lineOrigin, isDone)
            case let .bullet(depth):
                bulletDrawing(context, line, lineOrigin, depth)
            case .thematicBreak:
                assertionFailure()
            }
        }
    }

    /// The markdown a drawn list marker stands for, used when the item is copied.
    ///
    /// Depth is expressed with two spaces per level so a copied bullet list nests
    /// the way it looks. An ordered marker is wider than that indent, so a numbered
    /// list nested inside another numbered list pastes back as a flat one.
    private static func markerText(for item: ListItem) -> String {
        let indent = item.depth == 0 ? "" : String(repeating: "  ", count: item.depth)
        if item.isTask {
            return indent + (item.isDone ? "- [x] " : "- [ ] ")
        }
        if item.ordered {
            return indent + "\(item.index). "
        }
        return indent + "- "
    }

    private func renderListItems(
        _ items: [ListItem],
        needsFixAttributes: inout Bool,
    ) -> NSAttributedString {
        let result = NSMutableAttributedString()
        result.beginEditing()
        for (index, item) in items.enumerated() {
            renderListItem(
                item,
                reduceLineSpacing: index != items.count - 1,
                into: result,
                needsFixAttributes: &needsFixAttributes,
            )
        }
        result.endEditing()
        return result
    }
}

// MARK: - List Processing Types and Logic

extension ListProcessor {

    private enum List {
        case bulleted([RawListItem])
        case numbered(Int, [RawListItem])
        case task([RawTaskListItem])
    }

    private struct ListItem {
        let depth: Int
        let ordered: Bool
        let index: Int
        let isTask: Bool
        let isDone: Bool
        let showsMarker: Bool
        let paragraph: [MarkdownInlineNode]

        init(depth: Int, ordered: Bool, index: Int = 0, isTask: Bool = false, isDone: Bool = false, showsMarker: Bool = true, paragraph: [MarkdownInlineNode]) {
            self.depth = depth
            self.ordered = ordered
            self.index = index
            self.isTask = isTask
            self.isDone = isDone
            self.showsMarker = showsMarker
            self.paragraph = paragraph
        }
    }

    private func flatList(_ list: List, currentDepth: Int) -> [ListItem] {
        var result: [ListItem] = []
        var index = 0
        var isOrdered = false

        struct MappedItem {
            let isDone: Bool?
            let nodes: [MarkdownBlockNode]
        }

        func handle(_ items: [MappedItem]) {
            for item in items {
                var isFirstParagraph = true
                for child in item.nodes {
                    switch child {
                    case let .paragraph(contents):
                        let isTask = item.isDone != nil
                        let isDone = item.isDone ?? false
                        result.append(.init(depth: currentDepth, ordered: isOrdered, index: index, isTask: isTask, isDone: isDone, showsMarker: isFirstParagraph, paragraph: contents))
                        isFirstParagraph = false
                    case let .bulletedList(_, sublist):
                        result.append(contentsOf: flatList(.bulleted(sublist), currentDepth: currentDepth + 1))
                    case let .numberedList(_, start, sublist):
                        result.append(contentsOf: flatList(.numbered(start, sublist), currentDepth: currentDepth + 1))
                    case let .taskList(_, sublist):
                        result.append(contentsOf: flatList(.task(sublist), currentDepth: currentDepth + 1))
                    default:
                        // The parser lifts every other block out of a list
                        // item, so only blocks handed in directly reach here.
                        break
                    }
                }
                // Every item takes a number, including one that opens with a
                // nested list or is empty, so the items after it keep theirs.
                index += 1
            }
        }

        switch list {
        case let .bulleted(items):
            let mapped: [MappedItem] = items.map {
                .init(isDone: nil, nodes: $0.children)
            }
            isOrdered = false
            handle(mapped)
        case let .numbered(startAt, items):
            let mapped: [MappedItem] = items.map {
                .init(isDone: nil, nodes: $0.children)
            }
            isOrdered = true
            index = startAt
            handle(mapped)
        case let .task(items):
            let mapped: [MappedItem] = items.map {
                .init(isDone: $0.isCompleted, nodes: $0.children)
            }
            isOrdered = false
            handle(mapped)
        }

        return result
    }
}
