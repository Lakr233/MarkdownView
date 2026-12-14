public extension PlatformFont {
    #if canImport(UIKit)
        var bold: PlatformFont { fontDescriptor.withSymbolicTraits(.traitBold).map { UIFont(descriptor: $0, size: 0) } ?? self }
        var italic: PlatformFont { fontDescriptor.withSymbolicTraits(.traitItalic).map { UIFont(descriptor: $0, size: 0) } ?? self }
        var monospaced: PlatformFont {
            let settings = [[UIFontDescriptor.FeatureKey.type: kNumberSpacingType, .selector: kMonospacedNumbersSelector]]
            return UIFont(descriptor: fontDescriptor.addingAttributes([.featureSettings: settings]), size: 0)
        }
    #elseif canImport(AppKit)
        var bold: PlatformFont { NSFontManager.shared.convert(self, toHaveTrait: .boldFontMask) }
        var italic: PlatformFont { NSFontManager.shared.convert(self, toHaveTrait: .italicFontMask) }
        var monospaced: PlatformFont {
            let settings = [[NSFontDescriptor.FeatureKey.typeIdentifier: kNumberSpacingType, .selectorIdentifier: kMonospacedNumbersSelector]]
            return NSFont(descriptor: fontDescriptor.addingAttributes([.featureSettings: settings]), size: 0) ?? self
        }
    #endif
}

extension PlatformFont {
    #if canImport(UIKit)
        static var defaultBody: PlatformFont { .preferredFont(forTextStyle: .body) }
        static var defaultFootnote: PlatformFont { .preferredFont(forTextStyle: .footnote) }
    #elseif canImport(AppKit)
        static var defaultBody: PlatformFont { .systemFont(ofSize: NSFont.systemFontSize) }
        static var defaultFootnote: PlatformFont { .systemFont(ofSize: NSFont.smallSystemFontSize) }
        var lineHeight: CGFloat { ascender + abs(descender) + leading }
    #endif
}

extension PlatformColor {
    convenience init(light: PlatformColor, dark: PlatformColor) {
        #if canImport(UIKit)
            self.init(dynamicProvider: { $0.userInterfaceStyle == .dark ? dark : light })
        #elseif canImport(AppKit)
            self.init(name: nil) { $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light }
        #endif
    }
    convenience init(hex: UInt32) {
        self.init(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
    convenience init(light: UInt32, dark: UInt32) { self.init(light: PlatformColor(hex: light), dark: PlatformColor(hex: dark)) }
    static var defaultAccent: PlatformColor { PlatformColor(named: "AccentColor") ?? PlatformColor(named: "accentColor") ?? .systemOrange }
    #if canImport(UIKit)
        static var defaultLabel: PlatformColor { .label }
        static var defaultSecondaryLabel: PlatformColor { .secondaryLabel }
        static var defaultSeparator: PlatformColor { .separator }
        static var defaultTableHeader: PlatformColor { .systemGray6 }
    #elseif canImport(AppKit)
        static var defaultLabel: PlatformColor { .labelColor }
        static var defaultSecondaryLabel: PlatformColor { .secondaryLabelColor }
        static var defaultSeparator: PlatformColor { .separatorColor }
        static var defaultTableHeader: PlatformColor { .windowBackgroundColor }
    #endif
}

extension PlatformImage {
    #if canImport(UIKit)
        var cgImageRepresentation: CGImage? { cgImage }
        func resized(to size: CGSize) -> PlatformImage {
            UIGraphicsImageRenderer(size: size).image { _ in draw(in: CGRect(origin: .zero, size: size)) }
        }
    #elseif canImport(AppKit)
        var cgImageRepresentation: CGImage? { cgImage(forProposedRect: nil, context: nil, hints: nil) }
        func resized(to size: CGSize) -> PlatformImage {
            let image = NSImage(size: size)
            image.lockFocus()
            draw(in: NSRect(origin: .zero, size: size), from: .zero, operation: .copy, fraction: 1.0)
            image.unlockFocus()
            return image
        }
    #endif
}
