#if canImport(UIKit)
    typealias PlatformEvent = UIEvent
#elseif canImport(AppKit)
    typealias PlatformEvent = Never
#endif

extension PlatformView {
    func hitTestChild(at point: CGPoint, in container: PlatformView, event: PlatformEvent?, fallbackToSelf: Bool = false) -> PlatformView? {
        let local = convert(point, from: container)
        guard bounds.contains(local) else { return nil }
        #if canImport(UIKit)
            return hitTest(local, with: event) ?? (fallbackToSelf ? self : nil)
        #elseif canImport(AppKit)
            return hitTest(local) ?? (fallbackToSelf ? self : nil)
        #endif
    }
}

/// Cross-platform horizontal scroller: 32pt-overflow `CALayer` mask on UIKit, `.overlay` + axis-locked vertical forwarding on AppKit.
final class HorizontalScrollView: PlatformScrollView {
    #if canImport(UIKit)
        static let overflow: CGFloat = 32
        var blankLeadingWidth: CGFloat = 0, blankTrailingWidth: CGFloat = 0
        private let clipMask = CALayer()
    #elseif canImport(AppKit)
        private var lockedToVertical: Bool?
        override var scrollerStyle: NSScroller.Style { get { .overlay } set { _ = newValue } }
    #endif

    override init(frame: CGRect) {
        super.init(frame: frame)
        #if canImport(UIKit)
            clipsToBounds = false; showsVerticalScrollIndicator = false; showsHorizontalScrollIndicator = false
            alwaysBounceVertical = false; alwaysBounceHorizontal = false; backgroundColor = .clear
            clipMask.backgroundColor = UIColor.black.cgColor; layer.mask = clipMask
        #elseif canImport(AppKit)
            hasVerticalScroller = false; hasHorizontalScroller = false; drawsBackground = false; automaticallyAdjustsContentInsets = false
        #endif
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError("init(coder:) has not been implemented") }

    var horizontalScrollOffset: CGFloat {
        #if canImport(UIKit)
            contentOffset.x
        #elseif canImport(AppKit)
            documentVisibleRect.minX
        #endif
    }

    var canScrollHorizontally: Bool {
        #if canImport(UIKit)
            contentSize.width > bounds.width + 1
        #elseif canImport(AppKit)
            (documentView?.bounds.width ?? 0) > bounds.width + 1
        #endif
    }

    func setHorizontalContentSize(_ size: CGSize) {
        #if canImport(UIKit)
            contentSize = size
        #elseif canImport(AppKit)
            documentView?.frame = CGRect(origin: .zero, size: size)
        #endif
    }

    private func dragDelta(pointX: CGFloat, visible: CGRect) -> CGFloat? {
        pointX < visible.minX ? pointX - visible.minX : (pointX > visible.maxX ? pointX - visible.maxX : nil)
    }

    func autoScrollHorizontally(toFollowDragAt location: CGPoint, in label: TextLabelView, edgeWidth: CGFloat = 16) {
        #if canImport(UIKit)
            guard contentSize.width > bounds.width,
                  let delta = dragDelta(pointX: label.convert(location, to: self).x, visible: bounds.insetBy(dx: edgeWidth, dy: 0))
            else { return }
            setContentOffset(CGPoint(x: min(max(0, contentOffset.x + delta), contentSize.width - bounds.width), y: contentOffset.y), animated: false)
        #elseif canImport(AppKit)
            guard let documentView, documentView.bounds.width > bounds.width,
                  let delta = dragDelta(pointX: label.convert(location, to: documentView).x, visible: documentVisibleRect.insetBy(dx: edgeWidth, dy: 0))
            else { return }
            let origin = CGPoint(x: documentVisibleRect.origin.x + delta, y: documentVisibleRect.origin.y)
            contentView.scroll(to: contentView.constrainBoundsRect(CGRect(origin: origin, size: contentView.bounds.size)).origin)
            reflectScrolledClipView(contentView)
        #endif
    }

    #if canImport(UIKit)
        override func layoutSubviews() {
            super.layoutSubviews()
            let minX = bounds.minX <= blankLeadingWidth ? bounds.minX - Self.overflow : bounds.minX
            let maxX = bounds.maxX >= contentSize.width - blankTrailingWidth ? bounds.maxX + Self.overflow : bounds.maxX
            CATransaction.begin(); CATransaction.setDisableActions(true)
            clipMask.frame = CGRect(x: minX, y: bounds.minY - Self.overflow, width: maxX - minX, height: bounds.height + Self.overflow * 2)
            CATransaction.commit()
        }
    #elseif canImport(AppKit)
        override func scrollWheel(with event: NSEvent) {
            if (event.phase.isEmpty && event.momentumPhase.isEmpty) || event.phase.contains(.began)
                || event.momentumPhase.contains(.ended) || event.momentumPhase.contains(.cancelled) { lockedToVertical = nil }
            let dx = abs(event.scrollingDeltaX), dy = abs(event.scrollingDeltaY)
            if lockedToVertical == nil, dx > 0 || dy > 0 { lockedToVertical = dy > dx }
            if lockedToVertical == true { nextResponder?.scrollWheel(with: event) } else { super.scrollWheel(with: event) }
        }
    #endif
}
