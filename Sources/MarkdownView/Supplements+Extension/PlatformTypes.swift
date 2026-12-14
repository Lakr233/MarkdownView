@_exported import CoreGraphics
@_exported import CoreText
@_exported import Foundation
@_exported import Litext

#if canImport(UIKit)
    @_exported import UIKit
    public typealias PlatformView = UIView
    public typealias PlatformImage = UIImage
    public typealias PlatformScrollView = UIScrollView
#elseif canImport(AppKit)
    @_exported import AppKit
    public typealias PlatformView = NSView
    public typealias PlatformImage = NSImage
    public typealias PlatformScrollView = NSScrollView
#endif

public enum LinkPayload: Sendable { case url(URL), string(String) }

public struct RenderedTextContent: @unchecked Sendable {
    public typealias Map = [String: RenderedTextContent]
    public let image: PlatformImage?
    public let text: String
    public init(image: PlatformImage?, text: String) { self.image = image; self.text = text }
}

class FlippedView: PlatformView {
    #if canImport(UIKit)
    #elseif canImport(AppKit)
        override nonisolated var isFlipped: Bool { true }
    #endif
}
