/// A code block snapshot passed to a host action handler.
public struct CodeBlock: Sendable, Equatable {
    public let language: String?
    public let content: String
    public init(language: String?, content: String) { self.language = language; self.content = content }
}

/// A host-provided button in a code block's bar.
public struct CodeBlockAction {
    public var title: String
    public var systemImage: String
    public var handler: @MainActor (CodeBlock) -> Void
    public init(title: String, systemImage: String, handler: @escaping @MainActor (CodeBlock) -> Void) {
        self.title = title; self.systemImage = systemImage; self.handler = handler
    }
}

/// Supplies host actions for code blocks when their language is known or changes.
@MainActor
public protocol CodeBlockActionProvider: AnyObject {
    func codeBlockActions(forLanguage language: String?) -> [CodeBlockAction]
}
