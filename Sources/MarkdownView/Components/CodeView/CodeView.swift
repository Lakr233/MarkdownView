import LitextAnimation

#if canImport(UIKit)
    typealias PlatformButton = UIButton
#elseif canImport(AppKit)
    typealias PlatformButton = NSButton
#endif

@MainActor
enum CodeViewConfiguration {
    nonisolated static let barPadding: CGFloat = 8, codePadding: CGFloat = 8
    nonisolated static let codeLineSpacing: CGFloat = 4, lineNumberPadding: CGFloat = 8

    static func lineCount(in content: String) -> Int {
        guard !content.isEmpty else { return 1 }
        var lines = 1, prevCR = false
        for scalar in content.unicodeScalars {
            let v = scalar.value
            if v == 0x0A { if !prevCR { lines += 1 }; prevCR = false }
            else if v == 0x0D { lines += 1; prevCR = true }
            else { if v == 0x0B || v == 0x0C || v == 0x85 || v == 0x2028 || v == 0x2029 { lines += 1 }; prevCR = false }
        }
        return lines
    }

    static func intrinsicHeight(lineCount: Int, theme: MarkdownTheme = .default) -> CGFloat {
        let lh = theme.fonts.code.lineHeight
        return ceil(lh + barPadding * 2 + lh * CGFloat(lineCount) + codePadding * 2 + codeLineSpacing * CGFloat(max(lineCount - 1, 0)))
    }
}

final class CodeView: FlippedView {
    nonisolated static let copyFeedbackDuration: TimeInterval = 1.5

    private var needsTextRebuild = false, cachedLineCount = 1, highlightedContent = ""
    var highlightKey: Int?
    private(set) var highlightedKey: Int?

    var theme: MarkdownTheme = .default {
        didSet {
            guard oldValue != theme else { return }
            languageLabel.font = theme.fonts.code
            applyBackgroundColors()
            textView.selectionBackgroundColor = theme.colors.selectionBackground
            if !content.isEmpty { updateLineNumberView() }
            if oldValue.fonts.code != theme.fonts.code || oldValue.colors.code != theme.colors.code || oldValue.syntax != theme.syntax {
                needsTextRebuild = true
            }
        }
    }

    var language = "" {
        didSet {
            let display = language.isEmpty ? "</>" : language
            if languageLabel.text != display { languageLabel.text = display }
            if oldValue != language { resetCopyFeedback(); reloadActions(); markNeedsLayout() }
        }
    }

    var highlightMap: CodeHighlighter.HighlightMap = [:] {
        didSet { if oldValue != highlightMap { needsTextRebuild = true } }
    }

    var content = "" {
        didSet {
            if oldValue != content { resetCopyFeedback() }
            guard oldValue != content || needsTextRebuild else { return }
            needsTextRebuild = false
            cachedLineCount = CodeViewConfiguration.lineCount(in: content)
            textView.attributedText = highlightMap.apply(to: content, with: theme)
            updateLineNumberView()
            markNeedsLayout()
        }
    }

    var previewAction: ((String?, NSAttributedString) -> Void)? {
        didSet { if (oldValue == nil) != (previewAction == nil) { markNeedsLayout() } }
    }

    weak var actionProvider: CodeBlockActionProvider? {
        didSet { if oldValue !== actionProvider { reloadActions() } }
    }

    var actions: [CodeBlockAction] = []
    var actionButtons: [PlatformButton] = []

    lazy var barView = PlatformView()
    lazy var scrollView = HorizontalScrollView()
    lazy var copyButton = PlatformButton.makeBarButton()
    lazy var expandButton = PlatformButton.makeBarButton()
    lazy var previewButton = PlatformButton.makeBarButton()
    lazy var languageLabel = BarTextLabel()
    lazy var textView = LTXAnimatableLabel()
    lazy var lineNumberView = LineNumberView()

    /// Trailing-to-leading order: Expand, Copy, Preview, then host actions.
    var barButtons: [PlatformButton] { [expandButton, copyButton, previewButton] + actionButtons.reversed() }

    override init(frame: CGRect) { super.init(frame: frame); configureSubviews() }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// Applies content and highlight map together, retaining a prefix highlight on streaming appends.
    func setContent(_ newContent: String, highlightMap map: CodeHighlighter.HighlightMap?, highlightKey key: Int? = nil) {
        if let map {
            highlightedContent = newContent; highlightedKey = key; highlightMap = map
        } else {
            highlightedKey = nil
            if !newContent.hasPrefix(highlightedContent) { highlightedContent = ""; highlightMap = [:] }
        }
        content = newContent
    }

    private func configureSubviews() {
        setCornerRadius(8)
        #if canImport(UIKit)
            clipsToBounds = false
            barView.setCornerRadius(8, maskedCorners: [.layerMinXMinYCorner, .layerMaxXMinYCorner])
        #elseif canImport(AppKit)
            barView.wantsLayer = true
        #endif
        addSubview(barView); barView.addSubview(languageLabel)

        configureBarButton(previewButton, symbol: "eye", title: nil, action: #selector(handlePreview(_:)))
        configureBarButton(copyButton, symbol: TableSymbol.copy, title: TableTitleText.copy, action: #selector(handleCopy(_:)))
        configureBarButton(expandButton, symbol: TableSymbol.expand, title: TableTitleText.expand, action: #selector(handleExpand(_:)))

        textView.setClearBackground(); textView.preferredMaxLayoutWidth = .greatestFiniteMagnitude
        textView.isSelectable = true; textView.selectionBackgroundColor = theme.colors.selectionBackground

        let pad = CodeViewConfiguration.codePadding
        #if canImport(UIKit)
            scrollView.blankLeadingWidth = pad; scrollView.blankTrailingWidth = pad
            addSubview(scrollView); scrollView.addSubview(textView)
        #elseif canImport(AppKit)
            scrollView.contentInsets = NSEdgeInsets(top: pad, left: pad, bottom: pad, right: pad)
            addSubview(scrollView); scrollView.documentView = textView
        #endif

        lineNumberView.setClearBackground()
        insertPlatformSubview(lineNumberView, below: scrollView)
        updateLineNumberView(); applyBackgroundColors()
    }

    private func configureBarButton(_ button: PlatformButton, symbol: String, title: String?, action: Selector, tag: Int = 0) {
        button.configureBarButton(symbol: symbol, title: title, target: self, action: action, tag: tag)
        barView.addSubview(button)
    }

    private func applyBackgroundColors() {
        setBackgroundColor(theme.colors.codeBlockBackground)
        barView.setBackgroundColor(theme.colors.codeBlockBarBackground)
    }

    #if canImport(UIKit)
        override func layoutSubviews() { super.layoutSubviews(); performLayout(); updateLineNumberView() }
        override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
            isUserInteractionEnabled && !isHidden && alpha > 0.01 && bounds.contains(point) ? interactionTarget(at: point, event: event) : nil
        }
    #elseif canImport(AppKit)
        override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); applyBackgroundColors() }
        override func layout() { super.layout(); performLayout(); updateLineNumberView() }
        override func hitTest(_ point: NSPoint) -> NSView? {
            let local = superview.map { convert(point, from: $0) } ?? point
            return !isHidden && bounds.contains(local) ? interactionTarget(at: local) : nil
        }
    #endif

    func interactionTarget(at point: CGPoint, event: PlatformEvent? = nil) -> PlatformView? {
        for button in barButtons where !button.isHidden {
            if let target = button.hitTestChild(at: point, in: self, event: event, fallbackToSelf: true) { return target }
        }
        if let target = textView.hitTestChild(at: point, in: self, event: event) { return target }
        let scrollPoint = scrollView.convert(point, from: self)
        return scrollView.bounds.contains(scrollPoint) && scrollView.canScrollHorizontally ? scrollView : nil
    }

    override var intrinsicContentSize: CGSize {
        let labelSize = languageLabel.intrinsicContentSize, textSize = textView.intrinsicContentSize
        let barHeight = labelSize.height + CodeViewConfiguration.barPadding * 2
        return CGSize(
            width: max(labelSize.width + CodeViewConfiguration.barPadding * 2, lineNumberView.intrinsicContentSize.width + textSize.width + CodeViewConfiguration.codePadding * 2),
            height: max(barHeight + textSize.height + CodeViewConfiguration.codePadding * 2, CodeViewConfiguration.intrinsicHeight(lineCount: cachedLineCount, theme: theme)),
        )
    }

    private func performLayout() {
        let labelSize = languageLabel.intrinsicContentSize
        let barHeight = max(languageLabel.lineHeight, labelSize.height) + CodeViewConfiguration.barPadding * 2
        barView.frame = CGRect(x: 0, y: 0, width: bounds.width, height: barHeight)
        languageLabel.frame = CGRect(origin: CGPoint(x: CodeViewConfiguration.barPadding, y: CodeViewConfiguration.barPadding), size: labelSize)

        let buttonSize = CGSize(width: TableTitleBar.buttonWidth, height: 44)
        previewButton.isHidden = previewAction == nil
        var trailing = barView.bounds.width - 4
        for button in barButtons where !button.isHidden {
            trailing -= buttonSize.width
            button.applyFrame(CGRect(x: trailing, y: (barView.bounds.height - buttonSize.height) / 2, width: buttonSize.width, height: buttonSize.height))
        }

        let gutterWidth = lineNumberView.intrinsicContentSize.width
        lineNumberView.frame = CGRect(x: 0, y: barHeight, width: gutterWidth, height: bounds.height - barHeight)
        scrollView.frame = CGRect(x: gutterWidth, y: barHeight, width: bounds.width - gutterWidth, height: bounds.height - barHeight)

        let textSize = textView.intrinsicContentSize, pad = CodeViewConfiguration.codePadding
        #if canImport(UIKit)
            let origin = CGPoint(x: pad, y: pad)
        #elseif canImport(AppKit)
            let origin = CGPoint.zero
        #endif
        textView.frame = CGRect(origin: origin, size: CGSize(width: max(scrollView.bounds.width - pad * 2, textSize.width), height: textSize.height))
        #if canImport(UIKit)
            scrollView.contentSize = CGSize(width: textView.frame.width + pad * 2, height: 0)
        #endif
    }

    func updateLineNumberView() {
        lineNumberView.configure(
            lineCount: cachedLineCount, contentHeight: textView.intrinsicContentSize.height,
            lineSpacing: CodeViewConfiguration.codeLineSpacing, font: theme.fonts.code, textColor: theme.colors.body.withAlphaComponent(0.5),
        )
    }

    func showCopyFeedback() {
        copyButton.setBarSymbol(TableSymbol.copied)
        schedule(#selector(resetCopyFeedback), after: Self.copyFeedbackDuration)
    }

    @objc func resetCopyFeedback() {
        cancelScheduled(#selector(resetCopyFeedback))
        copyButton.setBarSymbol(TableSymbol.copy)
    }

    func reloadActions() {
        actions = actionProvider?.codeBlockActions(forLanguage: language.isEmpty ? nil : language) ?? []
        actionButtons.forEach { $0.removeFromSuperview() }
        actionButtons = actions.indices.map { idx in
            let button = PlatformButton.makeBarButton()
            configureBarButton(button, symbol: actions[idx].systemImage, title: actions[idx].title, action: #selector(handleAction(_:)), tag: idx)
            return button
        }
        markNeedsLayout()
    }

    @objc func handleCopy(_: Any?) { FileExporter.copy(content, notify: true); showCopyFeedback() }
    @objc func handleExpand(_: Any?) { CodeSheetPresenter.present(self) }

    @objc func handlePreview(_: Any?) {
        #if canImport(UIKit) && !os(visionOS)
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        #endif
        previewAction?(language, textView.attributedText)
    }

    @objc func handleAction(_ sender: Any?) {
        guard let tag = (sender as? PlatformView)?.tag, actions.indices.contains(tag) else { return }
        actions[tag].handler(CodeBlock(language: language.isEmpty ? nil : language, content: content))
    }
}

extension CodeView: TextLabel.AttachmentRepresentable {
    func attributedStringRepresentation() -> NSAttributedString { textView.attributedText }
}

private extension PlatformButton {
    static func makeBarButton() -> PlatformButton {
        #if canImport(UIKit)
            UIButton()
        #elseif canImport(AppKit)
            NSButton(title: "", target: nil, action: nil)
        #endif
    }

    func configureBarButton(symbol: String, title: String?, target: AnyObject, action: Selector, tag: Int) {
        setBarSymbol(symbol, accessibility: title); self.tag = tag
        #if canImport(UIKit)
            tintColor = .label; accessibilityLabel = title; addTarget(target, action: action, for: .touchUpInside)
        #elseif canImport(AppKit)
            self.target = target; self.action = action; bezelStyle = .inline; isBordered = false; contentTintColor = .labelColor; toolTip = title
        #endif
    }

    func setBarSymbol(_ name: String, accessibility: String? = nil) {
        #if canImport(UIKit)
            setImage(UIImage(systemName: name, withConfiguration: UIImage.SymbolConfiguration(scale: .small)), for: .normal)
        #elseif canImport(AppKit)
            image = NSImage(systemSymbolName: name, accessibilityDescription: accessibility)
        #endif
    }
}
