//
//  MarkdownTextView+Update.swift
//  MarkdownView
//
//  Created by 秋星桥 on 7/9/25.
//

import CoreText
import Litext

extension MarkdownTextView {
    func updateTextExecute() {
        assert(Thread.isMainThread)

        // Fast path: empty content (e.g. `reset()` or `setContentImmediately(.init(), theme:)`
        // when recycling a cell or releasing pooled block views).
        if content.blocks.isEmpty {
            releaseAllContextViews()
            removeAllBlockquoteBars()
            documentHasBlockquotes = false
            renderedHighlightKeys.removeAll(keepingCapacity: true)
            blockFragmentCache = .init()
            applyDocument(Self.emptyAttributedString, newContextViews: [], animated: rebuildIsStreamed)
            markLayoutAndDisplayDirty()
            return
        }

        // Fast path: pure document already rendered for `(content, theme, decorationKey)`.
        if let decorationKey = effectiveInlineDecorationCacheKey,
           let cached = content.cachedDocumentRender(theme: theme, decorationKey: decorationKey)
        {
            releaseAllContextViews()
            if !cached.hasBlockquotes {
                removeAllBlockquoteBars()
            }
            documentHasBlockquotes = cached.hasBlockquotes
            renderedHighlightKeys.removeAll(keepingCapacity: true)
            blockFragmentCache = cached.fragmentCache
            applyDocument(cached.document, newContextViews: [], animated: rebuildIsStreamed)
            markLayoutAndDisplayDirty()
            return
        }

        var oldViews: Set<PlatformView> = []
        let ownedContextViews: [PlatformView]
        if !contextViews.isEmpty {
            oldViews.reserveCapacity(contextViews.count)
            for view in contextViews {
                oldViews.insert(view)
                if let view = view as? CodeView {
                    viewProvider.stashCodeView(view)
                    continue
                }
                if let view = view as? TableView {
                    viewProvider.stashTableView(view)
                    continue
                }
                assertionFailure()
            }
            viewProvider.reorderViews(matching: contextViews)
            ownedContextViews = contextViews
            contextViews.removeAll(keepingCapacity: true)
        } else {
            ownedContextViews = []
        }

        let artifacts = TextBuilder.build(
            view: self,
            viewProvider: viewProvider,
            ownedContextViews: ownedContextViews,
        )
        contextViews = artifacts.subviews
        let newContextViews: [PlatformView] = artifacts.subviews.isEmpty
            ? []
            : artifacts.subviews.filter { !oldViews.contains($0) }
        applyDocument(artifacts.document, newContextViews: newContextViews, animated: rebuildIsStreamed)
        renderedHighlightKeys = artifacts.highlightKeys
        if !renderedHighlightKeys.isEmpty {
            ensureHighlightObserverIfNeeded()
        }
        documentHasBlockquotes = artifacts.hasBlockquotes
        if !documentHasBlockquotes {
            removeAllBlockquoteBars()
        }
        blockFragmentCache = artifacts.fragmentCache

        for view in artifacts.subviews {
            if let view = view as? CodeView {
                view.textView.delegate = self
            }
            if let view = view as? TableView {
                view.textSelectionDelegate = self
            }
        }

        if artifacts.subviews.isEmpty, !contextViewLocations.isEmpty {
            contextViewLocations.removeAll(keepingCapacity: true)
        }

        if !oldViews.isEmpty {
            if artifacts.subviews.isEmpty {
                for goneView in oldViews {
                    goneView.removeFromSuperview()
                }
            } else {
                let keptViews = Set(artifacts.subviews.map(ObjectIdentifier.init))
                for goneView in oldViews where !keptViews.contains(ObjectIdentifier(goneView)) {
                    goneView.removeFromSuperview()
                }
            }
        }

        markLayoutAndDisplayDirty()
    }

    private func releaseAllContextViews() {
        guard !contextViews.isEmpty else { return }
        for view in contextViews {
            if let codeView = view as? CodeView {
                viewProvider.stashCodeView(codeView)
            } else if let tableView = view as? TableView {
                viewProvider.stashTableView(tableView)
            } else {
                assertionFailure()
            }
            view.removeFromSuperview()
        }
        contextViews.removeAll(keepingCapacity: true)
        contextViewLocations.removeAll(keepingCapacity: true)
    }

    private func removeAllBlockquoteBars() {
        guard !blockquoteBars.isEmpty else { return }
        for bar in blockquoteBars {
            bar.removeFromSuperview()
        }
        blockquoteBars.removeAll(keepingCapacity: true)
    }

    private func markLayoutAndDisplayDirty() {
        textLabelView.markNeedsLayout()
        markNeedsLayout()
        textLabelView.markNeedsDisplay()
        markNeedsDisplay()
    }
}
