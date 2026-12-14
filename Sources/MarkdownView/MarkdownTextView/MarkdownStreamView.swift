import Foundation
import Litext
import LitextAnimation
import QuartzCore

/// A ``MarkdownTextView`` for documents still being written: paces rebuilds by cost and fades in streamed text.
open class MarkdownStreamView: MarkdownTextView {
    public var streamLabel: LTXAnimatableLabel { textLabelView as! LTXAnimatableLabel }

    open var isStreaming = false {
        didSet {
            guard isStreaming != oldValue else { return }
            if isStreaming {
                idleThrottleInterval = throttleInterval
                throttleInterval = nil
                prepareBlocksForStreaming()
            } else {
                streamScheduler.flush { [weak self] in self?.rebuildStreamedContent($0) ?? 0 }
                throttleInterval = idleThrottleInterval
            }
        }
    }

    open var streamIdentity: AnyHashable? {
        get { streamLabel.animationIdentity }
        set {
            guard newValue != streamLabel.animationIdentity else { return }
            streamLabel.animationIdentity = newValue
            for label in blockLabels { label.finishAnimations() }
        }
    }

    open var animator: (any LTXTextAnimator)? {
        get { streamLabel.animator }
        set {
            guard newValue !== streamLabel.animator else { return }
            streamLabel.animator = newValue
            for label in blockLabels {
                label.animator = nil
                prepareForStreaming(label)
            }
        }
    }

    open var rebuildLoad: Double = 0.15
    open var rebuildIntervals: ClosedRange<TimeInterval> = (1.0 / 30) ... (1.0 / 8)
    open var contextViewFadeDuration: TimeInterval = 0.25

    private var idleThrottleInterval: TimeInterval? = 1 / 20
    private var shownIdentity: AnyHashable?
    private let streamScheduler = CoalescingScheduler<MarkdownContent>()

    public init(viewProvider: ReusableViewProvider = .init()) {
        super.init(textLabelView: LTXAnimatableLabel(), viewProvider: viewProvider)
        streamLabel.animator = LTXFadeInAnimator()
        streamLabel.animationPolicy = LTXClosureAnimationPolicy { [weak self] context in
            guard let self else { return false }
            return (isAnimatingRebuild && LTXDefaultAnimationPolicy().shouldAnimate(context))
                || (!context.change.hasInsertion && context.wasAnimating)
        }
    }

    private var isAnimatingRebuild: Bool { isStreaming && rebuildIsStreamed }
    private var animatesBlockText: Bool { isAnimatingRebuild && streamIdentity == shownIdentity }

    override open func setContentImmediately(_ content: MarkdownContent) {
        streamScheduler.cancel()
        super.setContentImmediately(content)
    }

    override open func reset() {
        streamScheduler.cancel()
        super.reset()
    }

    override func deliverStreamedContent(_ content: MarkdownContent) {
        guard isStreaming else { super.deliverStreamedContent(content); return }
        streamScheduler.schedule(content) { [weak self] in self?.rebuildStreamedContent($0) ?? 0 }
    }

    private func rebuildStreamedContent(_ content: MarkdownContent) -> CFTimeInterval {
        let start = CACurrentMediaTime()
        use(content, streamed: true)
        let end = CACurrentMediaTime()
        return end + Self.rebuildInterval(forCost: end - start, load: rebuildLoad, within: rebuildIntervals)
    }

    static func rebuildInterval(forCost cost: CFTimeInterval, load: Double, within range: ClosedRange<TimeInterval>) -> TimeInterval {
        let wait = load > 0 ? cost / load : range.upperBound
        return min(max(wait, range.lowerBound), range.upperBound)
    }

    override open func applyDocument(_ document: NSAttributedString, newContextViews: [PlatformView], animated: Bool) {
        super.applyDocument(document, newContextViews: newContextViews, animated: animated)
        shownIdentity = streamIdentity
        prepareBlocksForStreaming()
        guard isAnimatingRebuild, window != nil, contextViewFadeDuration > 0 else { return }
        for view in newContextViews { fadeIn(view) }
    }

    open func makeBlockAnimator() -> (any LTXTextAnimator)? {
        guard let body = animator as? LTXFadeInAnimator else { return LTXFadeInAnimator() }
        let blockAnimator = LTXFadeInAnimator(configuration: body.configuration)
        blockAnimator.speed = body.speed
        return blockAnimator
    }

    private var blockLabels: [LTXAnimatableLabel] {
        contextViews.flatMap { view -> [LTXAnimatableLabel] in
            if let codeView = view as? CodeView { return [codeView.textView] }
            if let tableView = view as? TableView { return tableView.cellViews.compactMap { $0 as? LTXAnimatableLabel } }
            return []
        }
    }

    private lazy var blockAnimationPolicy = LTXClosureAnimationPolicy { [weak self] context in
        guard let self else { return false }
        return (animatesBlockText && context.change.isAppend && LTXDefaultAnimationPolicy().shouldAnimate(context))
            || (!context.change.hasInsertion && context.wasAnimating)
    }

    private func prepareBlocksForStreaming() {
        for case let tableView as TableView in contextViews {
            tableView.prepareCell = { [weak self] in self?.prepareForStreaming($0) }
        }
        for label in blockLabels { prepareForStreaming(label) }
    }

    private func prepareForStreaming(_ label: LTXAnimatableLabel) {
        guard isStreaming, animator != nil else { label.animator = nil; return }
        guard label.animator == nil else { return }
        label.animator = makeBlockAnimator()
        label.animationPolicy = blockAnimationPolicy
    }

    private func fadeIn(_ view: PlatformView) {
        #if canImport(UIKit)
            view.alpha = 0
            UIView.animate(withDuration: contextViewFadeDuration, delay: 0, options: [.allowUserInteraction, .beginFromCurrentState]) { view.alpha = 1 }
        #elseif canImport(AppKit)
            view.alphaValue = 0
            NSAnimationContext.runAnimationGroup { context in
                context.duration = contextViewFadeDuration
                view.animator().alphaValue = 1
            }
        #endif
    }
}
