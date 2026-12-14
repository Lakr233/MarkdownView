#if canImport(UIKit)
    typealias TableTapControlBase = UIControl
    typealias PlatformImageView = UIImageView
#elseif canImport(AppKit)
    typealias TableTapControlBase = NSView
    typealias PlatformImageView = NSImageView
#endif

/// Tappable/clickable table control whose hit area can exceed the glyph drawn in `glyphFrame`.
final class TableTapControl: TableTapControlBase {
    var handler: (() -> Void)?
    private let imageView = PlatformImageView()
    var glyphFrame: CGRect = .zero { didSet { if oldValue != glyphFrame { imageView.frame = glyphFrame } } }
    var symbolImage: PlatformImage? { imageView.image }

    override init(frame: CGRect) {
        super.init(frame: frame)
        addSubview(imageView)
        #if canImport(UIKit)
            backgroundColor = .clear; imageView.contentMode = .center; imageView.tintColor = .label
            imageView.isUserInteractionEnabled = false; isAccessibilityElement = true; accessibilityTraits = .button
            addTarget(self, action: #selector(fire), for: .touchUpInside)
        #elseif canImport(AppKit)
            imageView.imageScaling = .scaleProportionallyDown; imageView.contentTintColor = .labelColor
            setAccessibilityElement(true); setAccessibilityRole(.button)
        #endif
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func setSymbol(_ name: String?) {
        guard let name else { imageView.image = nil; return }
        let size = TableHeaderAccessory.glyphSize - 2
        #if canImport(UIKit)
            imageView.image = UIImage(systemName: name, withConfiguration: UIImage.SymbolConfiguration(pointSize: size, weight: .medium))
        #elseif canImport(AppKit)
            let img = NSImage(systemSymbolName: name, accessibilityDescription: nil)
            imageView.image = img?.withSymbolConfiguration(.init(pointSize: size, weight: .medium)) ?? img
        #endif
    }

    func setAccessibleTitle(_ title: String?) {
        #if canImport(UIKit)
            accessibilityLabel = title
        #elseif canImport(AppKit)
            setAccessibilityLabel(title)
        #endif
    }

    func performTap() { handler?() }

    #if canImport(UIKit)
        @objc private func fire() { handler?() }
        override func accessibilityActivate() -> Bool { handler?(); return handler != nil }
    #elseif canImport(AppKit)
        override nonisolated var isFlipped: Bool { true }
        override func acceptsFirstMouse(for _: NSEvent?) -> Bool { true }
        override func mouseDown(with _: NSEvent) {}
        override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
        override func accessibilityPerformPress() -> Bool { handler?(); return handler != nil }
        override func hitTest(_ point: NSPoint) -> NSView? {
            let local = superview.map { convert(point, from: $0) } ?? point
            return !isHidden && bounds.contains(local) ? self : nil
        }
        override func mouseUp(with event: NSEvent) {
            if bounds.contains(convert(event.locationInWindow, from: nil)) { handler?() }
        }
    #endif
}
