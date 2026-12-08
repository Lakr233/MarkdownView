//
//  TextLabelAttachment+Extension.swift
//  MarkdownView
//
//  Created by 秋星桥 on 3/27/25.
//

import Foundation
import Litext

/// An attachment that stands for drawn content and copies as `attrString`.
///
/// Holders carry no view, so two that copy as the same text and take the same
/// room are interchangeable, and compare equal. Rebuilding a document makes new
/// ones; comparing them by value lets the label see the text before an edit as
/// unchanged and keep the lines it typeset for it.
private final class HolderAttachment: TextLabel.Attachment {
    /// What equality reads, fixed at creation so it never touches main-actor state.
    private struct Payload: Hashable, @unchecked Sendable {
        let representation: NSAttributedString
        let size: CGSize
        let descent: CGFloat?

        static func == (lhs: Payload, rhs: Payload) -> Bool {
            lhs.size == rhs.size
                && lhs.descent == rhs.descent
                && lhs.representation.isEqual(to: rhs.representation)
        }

        func hash(into hasher: inout Hasher) {
            hasher.combine(representation.string)
        }
    }

    private nonisolated let payload: Payload

    init(attrString: NSAttributedString, size: CGSize, descent: CGFloat?) {
        payload = .init(
            representation: attrString.copy() as! NSAttributedString,
            size: size,
            descent: descent,
        )
        super.init()
        self.size = size
        self.descent = descent
    }

    override func attributedStringRepresentation() -> NSAttributedString {
        payload.representation
    }

    // Equality goes through NSObject's `-isEqual:`/`-hash`, never a Swift
    // `Equatable` conformance: the Swift 6.0 runtime in iOS 18.0-18.3 bridges
    // `-[_SwiftObject isEqual:]` to `==` and dereferences a nil argument, which
    // `NSAttributedString` passes when it compares a run with an attribute-less
    // neighbour (FlowDown #452, swiftlang/swift#76797).
    nonisolated override func isEqual(_ object: Any?) -> Bool {
        guard let other = object as? HolderAttachment else { return false }
        return self === other || payload == other.payload
    }

    nonisolated override var hash: Int {
        payload.hashValue
    }
}

extension TextLabel.Attachment {
    /// An attachment that copies as `attrString` and reserves `size`. Holders
    /// compare by value, so pass the size and descent here rather than setting
    /// them afterwards.
    static func hold(
        attrString: NSAttributedString,
        size: CGSize = .zero,
        descent: CGFloat? = nil,
    ) -> TextLabel.Attachment {
        HolderAttachment(attrString: attrString, size: size, descent: descent)
    }
}
