import QuartzCore

@MainActor
func withoutAnimation(_ changes: () -> Void) {
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    #if canImport(UIKit)
        UIView.performWithoutAnimation(changes)
    #elseif canImport(AppKit)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0
            context.allowsImplicitAnimation = false
            changes()
        }
    #endif
    CATransaction.commit()
}

extension PlatformView {
    #if canImport(UIKit)
        func markNeedsLayout() { setNeedsLayout() }
        func markNeedsDisplay() { setNeedsDisplay() }
        func layoutNow() { layoutIfNeeded() }
        func setBackgroundColor(_ color: PlatformColor) { backgroundColor = color }
        func insertPlatformSubview(_ view: PlatformView, below sibling: PlatformView) { insertSubview(view, belowSubview: sibling) }
        private func resolvedLayer() -> CALayer? { layer }
    #elseif canImport(AppKit)
        func markNeedsLayout() { needsLayout = true }
        func markNeedsDisplay() { needsDisplay = true }
        func layoutNow() { layoutSubtreeIfNeeded() }
        func setBackgroundColor(_ color: PlatformColor) {
            wantsLayer = true
            effectiveAppearance.performAsCurrentDrawingAppearance { layer?.backgroundColor = color.cgColor }
        }
        func insertPlatformSubview(_ view: PlatformView, below sibling: PlatformView) { addSubview(view, positioned: .below, relativeTo: sibling) }
        private func resolvedLayer() -> CALayer? { wantsLayer = true; return layer }
    #endif

    func setClearBackground() { setBackgroundColor(.clear) }
    func setCornerRadius(_ radius: CGFloat, maskedCorners: CACornerMask? = nil) {
        guard let target = resolvedLayer() else { return }
        target.cornerRadius = radius; target.cornerCurve = .continuous
        if let maskedCorners { target.maskedCorners = maskedCorners }
    }
    func place(at frame: CGRect, in parent: PlatformView) {
        withoutAnimation {
            self.frame = frame
            if superview !== parent { parent.addSubview(self) }
            layoutNow()
        }
    }
    func applyFrame(_ frame: CGRect) {
        guard self.frame != frame else { return }
        guard self.frame == .zero else { self.frame = frame; return }
        withoutAnimation { self.frame = frame; layoutNow() }
    }
}

extension NSObject {
    func schedule(_ selector: Selector, after delay: TimeInterval) { cancelScheduled(selector); perform(selector, with: nil, afterDelay: delay) }
    func cancelScheduled(_ selector: Selector) { NSObject.cancelPreviousPerformRequests(withTarget: self, selector: selector, object: nil) }
}
