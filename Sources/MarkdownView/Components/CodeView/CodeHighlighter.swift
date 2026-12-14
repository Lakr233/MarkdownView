import LRUCache
import OrderedCollections

#if canImport(UIKit)
    public typealias PlatformColor = UIColor
#elseif canImport(AppKit)
    public typealias PlatformColor = NSColor
#endif

struct CodeHighlightRequest {
    let key: Int, content: String, language: String?
    var requester: ObjectIdentifier? = nil
}

@MainActor
public final class CodeHighlighter {
    public typealias HighlightMap = [NSRange: SyntaxToken]

    public private(set) var renderCache = LRUCache<Int, HighlightMap>(countLimit: 256)
    public static let current = CodeHighlighter()

    static let highlightDidUpdateNotification = Notification.Name("wiki.qaq.MarkdownView.CodeHighlighter.highlightDidUpdate")
    static let highlightedKeysUserInfoKey = "wiki.qaq.MarkdownView.CodeHighlighter.highlightedKeys"

    private nonisolated let queue = DispatchQueue(label: "wiki.qaq.MarkdownView.CodeHighlighter", qos: .userInitiated)
    private var pendingRequests: OrderedDictionary<Int, CodeHighlightRequest> = [:]
    private var inflightKey: Int?

    init() {}

    public func key(for content: String, language: String?) -> Int {
        var hasher = Hasher()
        hasher.combine(content); hasher.combine(language?.lowercased() ?? "")
        return hasher.finalize()
    }

    public func highlight(key: Int?, content: String, language: String?, theme _: MarkdownTheme = .default) -> HighlightMap {
        renderCache.getOrSet(key ?? self.key(for: content, language: language)) {
            SyntaxHighlighter.highlight(content, language: language)
        }
    }

    func cachedHighlightMap(for key: Int) -> HighlightMap? { renderCache.value(forKey: key) }

    /// Replaces only prior pending requests from `requester` (or nil-requester prewarm requests).
    func scheduleHighlight(requests: [CodeHighlightRequest], requester: ObjectIdentifier? = nil) {
        var pending: OrderedDictionary<Int, CodeHighlightRequest> = [:]
        for var req in requests where req.key != inflightKey && renderCache.value(forKey: req.key) == nil {
            req.requester = requester; pending[req.key] = req
        }
        for (key, waiting) in pendingRequests where pending[key] == nil {
            if let owner = waiting.requester, owner != requester { pending[key] = waiting }
        }
        pendingRequests = pending
        processNextRequestIfNeeded()
    }

    private func processNextRequestIfNeeded() {
        guard inflightKey == nil, let next = pendingRequests.elements.first else { return }
        pendingRequests.removeValue(forKey: next.key)
        let req = next.value
        inflightKey = req.key
        dispatchHighlight(key: req.key, content: req.content, language: req.language)
    }

    private nonisolated func dispatchHighlight(key: Int, content: String, language: String?) {
        queue.async { [weak self] in
            let map = SyntaxHighlighter.highlight(content, language: language)
            Task { @MainActor in self?.finishHighlight(key: key, map: map) }
        }
    }

    private func finishHighlight(key: Int, map: HighlightMap) {
        inflightKey = nil
        defer { processNextRequestIfNeeded() }
        guard renderCache.value(forKey: key) == nil else { return }
        renderCache.setValue(map, forKey: key)
        NotificationCenter.default.post(name: Self.highlightDidUpdateNotification, object: nil, userInfo: [Self.highlightedKeysUserInfoKey: Set([key])])
    }
}

private nonisolated(unsafe) let sharedCodeParagraphStyle: NSParagraphStyle = {
    let style = NSMutableParagraphStyle()
    style.lineSpacing = CodeViewConfiguration.codeLineSpacing
    return style.copy() as! NSParagraphStyle
}()

public extension CodeHighlighter.HighlightMap {
    func apply(to content: String, with theme: MarkdownTheme) -> NSMutableAttributedString {
        let plain = theme.colors.code
        let attributed = NSMutableAttributedString(string: content, attributes: [
            .font: theme.fonts.code, .paragraphStyle: sharedCodeParagraphStyle, .foregroundColor: plain,
        ])
        guard !isEmpty else { return attributed }
        let length = attributed.length
        attributed.beginEditing()
        for (range, token) in self where range.location >= 0 && range.upperBound <= length {
            let color = theme.syntax.color(for: token)
            if color != plain { attributed.addAttribute(.foregroundColor, value: color, range: range) }
        }
        attributed.endEditing()
        return attributed
    }
}
