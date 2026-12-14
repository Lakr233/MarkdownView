import Foundation
import Litext
import QuartzCore

extension MarkdownTextView {
    var usesDefaultInlineDecoration: Bool {
        let runtimeType = type(of: self)
        return runtimeType == MarkdownTextView.self || runtimeType == MarkdownStreamView.self
    }

    var effectiveInlineDecorationCacheKey: AnyHashable? {
        inlineDecorationCacheKey ?? (usesDefaultInlineDecoration ? Self.defaultInlineDecorationCacheKey : nil)
    }

    func enqueueStreamedContent(_ content: MarkdownContent) {
        guard let interval = throttleInterval, interval > 0 else {
            contentScheduler.cancel()
            deliverStreamedContent(content)
            return
        }
        contentScheduler.schedule(content) { [weak self] value in
            guard let self else { return 0 }
            let start = CACurrentMediaTime()
            deliverStreamedContent(value)
            guard let interval = throttleInterval, interval > 0 else { return 0 }
            return start + interval
        }
    }

    func cancelPendingStreamedContent() { contentScheduler.cancel() }

    func resubscribeKeepingPendingContent() {
        guard let pending = contentScheduler.cancel(), pending !== content else { return }
        use(pending)
    }

    func use(_ content: MarkdownContent, resizes: Bool = true, streamed: Bool = false) {
        assert(Thread.isMainThread)
        rebuildIsStreamed = streamed
        defer { rebuildIsStreamed = false }
        self.content = content
        autoreleasepool { updateTextExecute() }
        if resizes { invalidateIntrinsicContentSize() }
        guard !defersLayoutDuringContentUpdate, bounds.width > 0, bounds.height > 0, !contextViews.isEmpty else { return }
        layoutNow()
    }

    func updateTextExecute() {
        assert(Thread.isMainThread)
        if content.blocks.isEmpty {
            applyPureDocument(Self.emptyAttributedString, fragmentCache: .init(), hasBlockquotes: false)
            return
        }
        if let decorationKey = effectiveInlineDecorationCacheKey,
           let cached = content.cachedDocumentRender(theme: theme, decorationKey: decorationKey)
        {
            applyPureDocument(cached.document, fragmentCache: cached.fragmentCache, hasBlockquotes: cached.hasBlockquotes)
            return
        }

        let oldViews = Set(contextViews)
        let ownedContextViews: [PlatformView]
        if !contextViews.isEmpty {
            for view in contextViews { viewProvider.stash(view) }
            viewProvider.reorderViews(matching: contextViews)
            ownedContextViews = contextViews
            contextViews.removeAll(keepingCapacity: true)
        } else {
            ownedContextViews = []
        }

        let artifacts = TextBuilder.build(view: self, viewProvider: viewProvider, ownedContextViews: ownedContextViews)
        contextViews = artifacts.subviews
        let newContextViews = artifacts.subviews.isEmpty ? [] : artifacts.subviews.filter { !oldViews.contains($0) }
        applyDocument(artifacts.document, newContextViews: newContextViews, animated: rebuildIsStreamed)
        renderedHighlightKeys = artifacts.highlightKeys
        if !renderedHighlightKeys.isEmpty { ensureHighlightObserverIfNeeded() }
        documentHasBlockquotes = artifacts.hasBlockquotes
        if !documentHasBlockquotes { removeAllBlockquoteBars() }
        blockFragmentCache = artifacts.fragmentCache

        for view in artifacts.subviews { configureContextView(view) }
        if artifacts.subviews.isEmpty, !contextViewLocations.isEmpty { contextViewLocations.removeAll(keepingCapacity: true) }
        if !oldViews.isEmpty {
            for goneView in oldViews.subtracting(artifacts.subviews) { goneView.removeFromSuperview() }
        }
        markLayoutAndDisplayDirty()
    }

    func removeAllBlockquoteBars() {
        guard !blockquoteBars.isEmpty else { return }
        for bar in blockquoteBars { bar.removeFromSuperview() }
        blockquoteBars.removeAll(keepingCapacity: true)
    }

    private func applyPureDocument(_ document: NSAttributedString, fragmentCache: BlockFragmentCache, hasBlockquotes: Bool) {
        releaseAllContextViews()
        if !hasBlockquotes { removeAllBlockquoteBars() }
        documentHasBlockquotes = hasBlockquotes
        renderedHighlightKeys.removeAll(keepingCapacity: true)
        blockFragmentCache = fragmentCache
        applyDocument(document, newContextViews: [], animated: rebuildIsStreamed)
        markLayoutAndDisplayDirty()
    }

    private func releaseAllContextViews() {
        guard !contextViews.isEmpty else { return }
        for view in contextViews {
            viewProvider.stash(view)
            view.removeFromSuperview()
        }
        contextViews.removeAll(keepingCapacity: true)
        contextViewLocations.removeAll(keepingCapacity: true)
    }

    private func markLayoutAndDisplayDirty() {
        textLabelView.markNeedsLayout()
        markNeedsLayout()
        textLabelView.markNeedsDisplay()
        markNeedsDisplay()
    }

    private func ensureHighlightObserverIfNeeded() {
        guard highlightObserver == nil else { return }
        let keysUserInfoKey = CodeHighlighter.highlightedKeysUserInfoKey
        highlightObserver = NotificationCenter.default.addObserver(
            forName: CodeHighlighter.highlightDidUpdateNotification,
            object: nil,
            queue: nil,
        ) { [weak self] notification in
            let keys = notification.userInfo?[keysUserInfoKey] as? Set<Int>
            if Thread.isMainThread {
                MainActor.assumeIsolated { self?.handleHighlightDidUpdate(keys: keys) }
            } else {
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.handleHighlightDidUpdate(keys: keys) } }
            }
        }
    }

    private func handleHighlightDidUpdate(keys: Set<Int>?) {
        guard let keys else {
            if !renderedHighlightKeys.isEmpty { use(content, resizes: false) }
            return
        }
        guard !renderedHighlightKeys.isDisjoint(with: keys) else { return }
        var needsRebuild = false
        for case let codeView as CodeView in contextViews {
            guard let key = codeView.highlightKey, keys.contains(key), codeView.highlightedKey != key else { continue }
            guard let map = CodeHighlighter.current.cachedHighlightMap(for: key) else { needsRebuild = true; continue }
            codeView.setContent(codeView.content, highlightMap: map, highlightKey: key)
        }
        if needsRebuild { use(content, resizes: false) }
    }
}
