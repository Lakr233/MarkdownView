//
//  MarkdownParser+Node.swift
//  FlowMarkdownView
//
//  Created by 秋星桥 on 2025/1/3.
//

import cmark_gfm
import cmark_gfm_extensions
import Foundation

extension MarkdownParser {
    func dumpBlocks(root: UnsafeNode?, mathContext: MathContext?) -> [MarkdownBlockNode] {
        guard let root else {
            assertionFailure()
            return []
        }
        assert(root.pointee.type == CMARK_NODE_DOCUMENT.rawValue)
        var nodeList = root.children.flatMap(MarkdownBlockNode.makeBlocks(unsafeNode:))
        // Restoring is a no-op until the math pass has placed something.
        if let mathContext, !mathContext.contents.isEmpty {
            nodeList = nodeList.rewrite { node -> [MarkdownBlockNode] in
                guard case let .codeBlock(language, content) = node else {
                    return [node]
                }
                return [.codeBlock(fenceInfo: language, content: mathContext.restore(content: content))]
            }
        }

        // Fast path: only blockquotes and lists ever flatten or lift children.
        let needsSpecialization = nodeList.contains { node in
            switch node {
            case .blockquote, .bulletedList, .numberedList, .taskList:
                true
            case .codeBlock, .paragraph, .heading, .table, .thematicBreak:
                false
            }
        }
        guard needsSpecialization else { return nodeList }

        let reorderContext = SpecializeContext()
        for node in nodeList {
            reorderContext.append(node)
        }
        return reorderContext.complete()
    }
}
