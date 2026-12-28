import MarkdownParser
import QuartzCore
import SwiftUI

public struct MarkdownView: View {
    @available(*, deprecated, renamed: "MarkdownContent")
    public typealias PreprocessedContent = MarkdownContent

    enum ContentSource { case text(String), content(MarkdownContent) }

    let contentSource: ContentSource
    public var theme: MarkdownTheme
    var isStreaming: Bool?
    var linkHandler: ((LinkPayload, NSRange, CGPoint) -> Void)?

    public init(_ text: String, theme: MarkdownTheme = .default) {
        contentSource = .text(text)
        self.theme = theme
    }

    public init(_ content: MarkdownContent, theme: MarkdownTheme = .default) {
        contentSource = .content(content)
        self.theme = theme
    }

    public var body: some View {
        MarkdownViewRepresentable(
            contentSource: contentSource,
            theme: theme,
            isStreaming: isStreaming,
            linkHandler: linkHandler,
        )
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    public func streaming(_ isStreaming: Bool = true) -> MarkdownView {
        var view = self
        view.isStreaming = isStreaming
        return view
    }

    public func linkHandler(_ handler: ((LinkPayload, NSRange, CGPoint) -> Void)?) -> MarkdownView {
        var view = self
        view.linkHandler = handler
        return view
    }
}

@MainActor
private struct MarkdownViewRepresentable {
    let contentSource: MarkdownView.ContentSource
    let theme: MarkdownTheme
    let isStreaming: Bool?
    let linkHandler: ((LinkPayload, NSRange, CGPoint) -> Void)?

    func makeCoordinator() -> MarkdownViewCoordinator { MarkdownViewCoordinator() }

    func createMarkdownTextView(coordinator: MarkdownViewCoordinator) -> MarkdownTextView {
        let view = isStreaming == nil ? MarkdownTextView() : MarkdownStreamView()
        view.applyWithoutRebuilding(theme: theme)
        view.linkHandler = coordinator.linkDispatch.handle
        view.setContentHuggingPriority(.required, for: .vertical)
        view.setContentCompressionResistancePriority(.required, for: .vertical)
        view.setContentHuggingPriority(.defaultLow, for: .horizontal)
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return view
    }

    func updateMarkdownTextView(_ view: MarkdownTextView, openURL: OpenURLAction, coordinator: MarkdownViewCoordinator) {
        coordinator.linkDispatch.linkHandler = linkHandler
        coordinator.linkDispatch.openURL = openURL
        (view as? MarkdownStreamView)?.isStreaming = isStreaming ?? false
        switch contentSource {
        case let .text(text):
            let streaming = isStreaming ?? false
            if coordinator.lastContent != nil || coordinator.targetText != text || coordinator.targetTheme != theme || coordinator.targetIsStreaming != streaming {
                coordinator.setTextThrottled(text, theme: theme, isStreaming: streaming, on: view)
            }
        case let .content(markdownContent):
            if coordinator.lastContent !== markdownContent || coordinator.lastTheme != theme {
                coordinator.cancelScheduledApply()
                coordinator.lastText = ""
                coordinator.lastParsedText = ""
                coordinator.lastParseResult = nil
                coordinator.lastContent = markdownContent
                view.setContentImmediately(markdownContent, theme: theme)
                coordinator.lastTheme = theme
            }
        }
    }
}

#if canImport(UIKit)
    extension MarkdownViewRepresentable: UIViewRepresentable {
        func makeUIView(context: Context) -> MarkdownTextView { createMarkdownTextView(coordinator: context.coordinator) }
        func updateUIView(_ uiView: MarkdownTextView, context: Context) { updateMarkdownTextView(uiView, openURL: context.environment.openURL, coordinator: context.coordinator) }
        func sizeThatFits(_ proposal: ProposedViewSize, uiView: MarkdownTextView, context: Context) -> CGSize? { context.coordinator.sizeThatFits(proposal, for: uiView) }
    }
#elseif canImport(AppKit)
    extension MarkdownViewRepresentable: NSViewRepresentable {
        func makeNSView(context: Context) -> MarkdownTextView { createMarkdownTextView(coordinator: context.coordinator) }
        func updateNSView(_ nsView: MarkdownTextView, context: Context) { updateMarkdownTextView(nsView, openURL: context.environment.openURL, coordinator: context.coordinator) }
        func sizeThatFits(_ proposal: ProposedViewSize, nsView: MarkdownTextView, context: Context) -> CGSize? { context.coordinator.sizeThatFits(proposal, for: nsView) }
    }
#endif

@MainActor
final class MarkdownViewCoordinator {
    @MainActor
    final class LinkDispatch {
        var linkHandler: ((LinkPayload, NSRange, CGPoint) -> Void)?
        var openURL: OpenURLAction?

        func handle(_ payload: LinkPayload, range: NSRange, at point: CGPoint) {
            if let linkHandler {
                linkHandler(payload, range, point)
                return
            }
            guard let url = Self.url(from: payload) else { return }
            openURL?(url)
        }

        private static func url(from payload: LinkPayload) -> URL? {
            switch payload {
            case let .url(url): url
            case let .string(string): URL(string: string)
            }
        }
    }

    private struct PendingUpdate {
        let text: String
        let theme: MarkdownTheme
        let isStreaming: Bool
        weak var view: MarkdownTextView?
    }

    nonisolated static let throttleInterval: TimeInterval = 1 / 20

    var lastText: String = ""
    var lastIsStreaming = false
    var lastContent: MarkdownContent?
    var lastTheme: MarkdownTheme = .default
    var lastParsedText: String = ""
    var lastParseResult: MarkdownParser.ParseResult?
    var width: CGFloat = 0
    let linkDispatch = LinkDispatch()

    private let scheduler = CoalescingScheduler<PendingUpdate>()
    private var hasApplied = false

    var targetText: String { scheduler.pending?.text ?? lastText }
    var targetTheme: MarkdownTheme { scheduler.pending?.theme ?? lastTheme }
    var targetIsStreaming: Bool { scheduler.pending?.isStreaming ?? lastIsStreaming }

    func setTextThrottled(_ text: String, theme: MarkdownTheme, isStreaming: Bool = false, on view: MarkdownTextView) {
        scheduler.schedule(PendingUpdate(text: text, theme: theme, isStreaming: isStreaming, view: view)) { [weak self] update in
            guard let self, let view = update.view else { return 0 }
            return apply(text: update.text, theme: update.theme, isStreaming: update.isStreaming, to: view)
        }
    }

    func cancelScheduledApply() { scheduler.cancel(resetCooldown: false) }

    func sizeThatFits(_ proposal: ProposedViewSize, for view: MarkdownTextView) -> CGSize? {
        if proposal.width == 0 { return .zero }
        let fittingWidth: CGFloat
        if let proposed = proposal.width, proposed.isFinite, proposed > 0 {
            fittingWidth = proposed
            width = proposed
        } else if width > 0 {
            fittingWidth = width
        } else if view.bounds.width > 0 {
            fittingWidth = view.bounds.width
        } else {
            return nil
        }
        return CGSize(width: fittingWidth, height: ceil(view.boundingSize(for: fittingWidth).height))
    }

    private func apply(text: String, theme: MarkdownTheme, isStreaming: Bool, to view: MarkdownTextView) -> CFTimeInterval {
        let parsedText = isStreaming ? MarkdownParser.StreamingTail(closing: text).applied(to: text) : text
        let cached = lastParsedText == parsedText ? lastParseResult : nil
        lastText = text
        lastIsStreaming = isStreaming
        if cached != nil, lastContent == nil, theme == lastTheme, hasApplied { return 0 }
        let result = cached ?? MarkdownParser().parse(parsedText)
        let content = MarkdownContent(parserResult: result, theme: theme)
        lastParsedText = parsedText
        lastParseResult = result
        lastContent = nil
        if let streamView = view as? MarkdownStreamView, streamView.isStreaming, hasApplied, theme == lastTheme {
            streamView.setContent(content)
        } else {
            view.setContentImmediately(content, theme: theme)
        }
        lastTheme = theme
        hasApplied = true
        return CACurrentMediaTime() + Self.throttleInterval
    }
}
