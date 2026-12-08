import Foundation
import Litext
@testable import MarkdownView
import Testing

/// Attribute values carried by a document must behave as `NSObject`s.
///
/// The Swift 6.0 runtime in iOS 18.0-18.3 bridges `-[_SwiftObject isEqual:]` to
/// a class's Swift `Equatable` conformance and dereferences the argument without
/// checking it for nil (fixed in swiftlang/swift#76797, in Swift 6.1). Foundation
/// passes nil when it compares a run's attribute value with a neighbouring run
/// that has none, which crashed `FlowDown` at launch (FlowDown #452). Equality
/// therefore goes through `-isEqual:`/`-hash` on `NSObject`, never Swift
/// `Equatable` bridging.
@MainActor
struct AttachmentEqualityTests {
    @Test
    func `a holder attachment is an NSObject that survives a nil comparand`() {
        let holder = TextLabel.Attachment.hold(attrString: NSAttributedString(string: "x"))
        #expect(holder is NSObject)
        #expect((holder as AnyObject).isEqual(nil) == false)
        #expect((holder as AnyObject).isEqual(holder) == true)
    }

    @Test
    func `a context view attachment is an NSObject that survives a nil comparand`() {
        let attachment = ContextViewAttachment(
            representation: NSAttributedString(string: "x"),
            appearance: .init(
                kind: .code(language: "swift", content: "let x = 1"),
                theme: .default,
                size: CGSize(width: 10, height: 10),
            ),
        )
        #expect(attachment is NSObject)
        #expect((attachment as AnyObject).isEqual(nil) == false)
        #expect((attachment as AnyObject).isEqual(attachment) == true)
    }

    @Test
    func `a blockquote group is an NSObject that compares by identity`() {
        let first = BlockquoteGroup()
        let second = BlockquoteGroup()
        #expect(first is NSObject)
        #expect((first as AnyObject).isEqual(nil) == false)
        #expect((first as AnyObject).isEqual(first) == true)
        #expect((first as AnyObject).isEqual(second) == false)
        #expect(Set([first, second]).count == 2)
    }
}
