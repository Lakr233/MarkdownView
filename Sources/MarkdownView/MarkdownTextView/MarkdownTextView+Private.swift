//
//  MarkdownTextView+Private.swift
//  MarkdownView
//
//  Created by 秋星桥 on 7/9/25.
//

import Foundation
import Litext
import QuartzCore

extension MarkdownTextView {
    /// Whether this instance is guaranteed to use the default identity
    /// `decorate(inlineText:theme:)` implementation.
    var usesDefaultInlineDecoration: Bool {
        let runtimeType = type(of: self)
        return runtimeType == MarkdownTextView.self || runtimeType == MarkdownStreamView.self
    }

    /// Cache key for `MarkdownContent`'s rendered-document & pure-block cache,
    /// or `nil` for subclasses with unkeyed `decorate(inlineText:theme:)`.
    var effectiveInlineDecorationCacheKey: AnyHashable? {
        if let customKey = inlineDecorationCacheKey {
            return customKey
        }
        return usesDefaultInlineDecoration ? Self.defaultInlineDecorationCacheKey : nil
    }

    /// Registers the `CodeHighlighter` notification observer lazily once this
    /// view renders at least one code block, and keeps it alive for the view's
    /// lifetime instead of tearing down and re-registering on every update.
    func ensureHighlightObserverIfNeeded() {
        guard highlightObserver == nil else { return }
        let keysUserInfoKey = CodeHighlighter.highlightedKeysUserInfoKey
        highlightObserver = NotificationCenter.default.addObserver(
            forName: CodeHighlighter.highlightDidUpdateNotification,
            object: nil,
            queue: nil,
        ) { [weak self] notification in
            let keys = notification.userInfo?[keysUserInfoKey] as? Set<Int>
            if Thread.isMainThread {
                MainActor.assumeIsolated {
                    self?.handleHighlightDidUpdate(keys: keys)
                }
            } else {
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        self?.handleHighlightDidUpdate(keys: keys)
                    }
                }
            }
        }
    }

    private func handleHighlightDidUpdate(keys: Set<Int>?) {
        // One shared notification reaches every view on screen, so a
        // code block finishing in one message used to rebuild all of
        // them. A notification that does not name the blocks it
        // finished still means a rebuild — it could be any of them.
        guard let keys else {
            guard !renderedHighlightKeys.isEmpty else { return }
            // A highlight colours text it already laid out.
            use(content, resizes: false)
            return
        }
        guard !renderedHighlightKeys.isDisjoint(with: keys) else { return }
        applyFinishedHighlights(keys)
    }

    /// Colours the code blocks whose highlighting just finished, and nothing
    /// else.
    ///
    /// Colour never changes a block's size, so the document and its layout
    /// stay exactly as they are; only the code views showing `keys` take
    /// their maps. A map the highlighter no longer holds falls back to a
    /// rebuild, which asks for it again.
    func applyFinishedHighlights(_ keys: Set<Int>) {
        var needsRebuild = false
        for case let codeView as CodeView in contextViews {
            guard let key = codeView.highlightKey,
                  keys.contains(key),
                  codeView.highlightedKey != key
            else { continue }
            guard let map = CodeHighlighter.current.cachedHighlightMap(for: key) else {
                needsRebuild = true
                continue
            }
            codeView.setContent(codeView.content, highlightMap: map, highlightKey: key)
        }
        if needsRebuild {
            use(content, resizes: false)
        }
    }

    func enqueueStreamedContent(_ content: MarkdownContent) {
        guard let interval = throttleInterval, interval > 0 else {
            cancelPendingStreamedContent()
            deliverStreamedContent(content)
            return
        }
        let now = CACurrentMediaTime()
        if throttleWorkItem == nil, now >= throttleWindowEnd {
            throttleWindowEnd = now + interval
            deliverStreamedContent(content)
            return
        }
        pendingStreamedContent = content
        guard throttleWorkItem == nil else { return }
        let delay = max(0, throttleWindowEnd - now)
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                self?.flushPendingStreamedContent()
            }
        }
        throttleWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func flushPendingStreamedContent() {
        throttleWorkItem = nil
        guard let pending = pendingStreamedContent else { return }
        pendingStreamedContent = nil
        if let interval = throttleInterval, interval > 0 {
            throttleWindowEnd = CACurrentMediaTime() + interval
        }
        deliverStreamedContent(pending)
    }

    func cancelPendingStreamedContent() {
        if let work = throttleWorkItem {
            work.cancel()
            throttleWorkItem = nil
        }
        pendingStreamedContent = nil
        throttleWindowEnd = 0
    }

    /// Rebuilds the throttle for a new interval.
    ///
    /// The old throttle may be holding content it has not delivered yet, so
    /// that content is shown now rather than lost.
    func resubscribeKeepingPendingContent() {
        let pending = pendingStreamedContent
        cancelPendingStreamedContent()
        guard let pending, pending !== content else { return }
        use(pending)
    }

    /// Hands the current handlers to the code and table views already on
    /// screen; layout does the same for views placed later.
    func syncContextViewHandlers() {
        for view in contextViews {
            if let codeView = view as? CodeView {
                codeView.previewAction = codePreviewHandler
                codeView.actionProvider = codeBlockActionProvider
            } else if let tableView = view as? TableView {
                tableView.linkHandler = linkHandler
            }
        }
    }

    /// Rebuilds the document for `content`.
    ///
    /// `resizes` is false for a rebuild that only recolours what is on
    /// screen, which leaves the height alone and so need not send SwiftUI back
    /// through `sizeThatFits(_:)`. `streamed` is true for content that came
    /// through ``setContent(_:)``; see ``applyDocument(_:newContextViews:animated:)``.
    func use(_ content: MarkdownContent, resizes: Bool = true, streamed: Bool = false) {
        assert(Thread.isMainThread)
        rebuildIsStreamed = streamed
        defer { rebuildIsStreamed = false }
        self.content = content
        // due to a bug in model gemini-flash
        // there might be a large of unknown empty whitespace inside the table
        // thus we hereby call the autoreleasepool to avoid large memory consumption
        autoreleasepool { updateTextExecute() }
        // The height changes with the document. Auto Layout hosts and the
        // SwiftUI representable both learn of it only through this.
        if resizes {
            invalidateIntrinsicContentSize()
        }

        // Only force a synchronous layout pass when the view already has valid
        // geometry, the caller has not deferred layout, and interactive context
        // views (`CodeView` / `TableView`) need synchronous placement. Pure
        // prose, list, and blockquote updates rely on the already-scheduled
        // layout/display cycle, avoiding wasted CoreText typesetting at stale
        // bounds on recycled views.
        guard !defersLayoutDuringContentUpdate,
              bounds.width > 0,
              bounds.height > 0,
              !contextViews.isEmpty
        else { return }

        #if canImport(UIKit)
            layoutIfNeeded()
        #elseif canImport(AppKit)
            layoutSubtreeIfNeeded()
        #endif
    }
}
