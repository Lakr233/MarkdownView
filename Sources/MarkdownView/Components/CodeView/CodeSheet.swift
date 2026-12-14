enum CodeFileName {
    private static let selfMapped = Set("sh fish c h cpp hpp swift kt java scala go rs zig py rb php lua r dart js jsx ts tsx html xml css scss vue json yaml toml ini sql graphql md dockerfile diff patch cs ps1 tex txt".split(separator: " ").map(String.init))
    private static let aliases = [
        "bash": "sh", "shell": "sh", "zsh": "sh", "c++": "cpp", "cc": "cpp", "objc": "m", "objective-c": "m", "objectivec": "m",
        "kotlin": "kt", "golang": "go", "rust": "rs", "python": "py", "ruby": "rb", "perl": "pl", "elixir": "ex", "haskell": "hs",
        "javascript": "js", "typescript": "ts", "yml": "yaml", "markdown": "md", "makefile": "mk", "csharp": "cs", "c#": "cs",
        "fsharp": "fs", "powershell": "ps1", "latex": "tex", "text": "txt", "plaintext": "txt",
    ]

    static func fileName(forLanguage language: String) -> String {
        let key = language.trimmingCharacters(in: .whitespaces).lowercased()
        return "code." + (aliases[key] ?? (selfMapped.contains(key) ? key : "txt"))
    }
}

struct CodeSheetContent {
    let title: String, code: NSAttributedString, text: String, fileName: String

    @MainActor
    init(_ codeView: CodeView) {
        let lang = codeView.language
        title = lang.isEmpty ? CodeSheetText.code : lang.prefix(1).uppercased() + lang.dropFirst()
        code = codeView.textView.attributedText; text = codeView.content; fileName = CodeFileName.fileName(forLanguage: lang)
    }

    @MainActor
    func menuActions(from view: @escaping () -> PlatformView?, close: @escaping () -> Void) -> SheetMenuActions {
        SheetMenuActions.export(copyText: text, data: Data(text.utf8), fileName: fileName, from: view, close: close)
    }
}

enum CodeSheetText {
    static var code: String { String(localized: "Code", bundle: .module, comment: "Title of a code block's sheet when it names no language.") }
}

#if canImport(UIKit)
    @MainActor
    enum SheetPresenter {
        static func present(_ controller: UIViewController, from source: UIView, style: UIModalPresentationStyle, mediumDetent: Bool = false) {
            guard let presenter = source.topPresentingViewController else { return }
            let nav = UINavigationController(rootViewController: controller)
            nav.modalPresentationStyle = style
            #if !os(visionOS)
                if mediumDetent, let sheet = nav.sheetPresentationController {
                    sheet.detents = [.medium(), .large()]; sheet.prefersGrabberVisible = true
                }
            #endif
            presenter.present(nav, animated: true)
        }
    }

    @MainActor
    enum CodeSheetPresenter {
        static func present(_ codeView: CodeView) {
            SheetPresenter.present(CodeSheetViewController(content: CodeSheetContent(codeView)), from: codeView, style: .formSheet, mediumDetent: true)
        }
    }

    final class CodeSheetViewController: UIViewController {
        let textView = UITextView()
        private let content: CodeSheetContent

        init(content: CodeSheetContent) { self.content = content; super.init(nibName: nil, bundle: nil); title = content.title }

        @available(*, unavailable)
        required init?(coder _: NSCoder) { fatalError("init(coder:) has not been implemented") }

        override func viewDidLoad() {
            super.viewDidLoad()
            view.backgroundColor = .systemBackground
            textView.isEditable = false; textView.isSelectable = true; textView.backgroundColor = .clear
            textView.textContainerInset = UIEdgeInsets(top: 16, left: 12, bottom: 16, right: 12)
            textView.attributedText = content.code; textView.frame = view.bounds; textView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            view.addSubview(textView)
            navigationItem.rightBarButtonItem = .sheetMenu(content.menuActions(from: { [weak self] in self?.view }, close: { [weak self] in self?.dismiss(animated: true) }))
        }
    }

#elseif canImport(AppKit)
    @MainActor
    enum SheetPresenter {
        static func present(_ sheet: NSWindow, from source: NSView) { source.window?.beginSheet(sheet) }
    }

    class SheetWindow: NSWindow {
        nonisolated static let barHeight: CGFloat = 48, margin: CGFloat = 16

        init(size: CGSize, minSize: CGSize = CGSize(width: 320, height: 200)) {
            super.init(contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled, .resizable], backing: .buffered, defer: false)
            isReleasedWhenClosed = false; self.minSize = minSize
        }

        override func cancelOperation(_: Any?) { dismissSheet() }
        @objc func dismissSheet() { if let parent = sheetParent { parent.endSheet(self) } else { orderOut(nil) } }

        static func makeVerticalScrollView(frame: CGRect = .zero) -> NSScrollView {
            let sv = NSScrollView(frame: frame)
            sv.hasVerticalScroller = true; sv.autohidesScrollers = true; sv.drawsBackground = false
            return sv
        }

        static func layoutTopBar(titleLabel: SheetTitleLabel, menuButton: SheetMenuButton?, in bounds: CGRect, barHeight: CGFloat = barHeight, margin: CGFloat = margin) {
            if let menuButton {
                menuButton.frame.origin = CGPoint(x: bounds.width - margin - menuButton.frame.width, y: bounds.height - barHeight + (barHeight - menuButton.frame.height) / 2)
            }
            titleLabel.place(in: bounds, barHeight: barHeight, margin: margin, trailing: menuButton?.frame.minX ?? bounds.width)
        }
    }

    @MainActor
    enum CodeSheetPresenter {
        static func present(_ codeView: CodeView) {
            guard let window = codeView.window else { return }
            let content = CodeSheetContent(codeView)
            SheetPresenter.present(CodeSheetWindow(content: content, size: CodeSheetGeometry.size(for: content.code, maxHeight: window.frame.height * 0.8)), from: codeView)
        }
    }

    enum CodeSheetGeometry {
        static let maxTextWidth: CGFloat = 600, minSize = CGSize(width: 320, height: 200)
        static let barHeight: CGFloat = SheetWindow.barHeight, textInset = NSSize(width: 12, height: 12), lineFragmentPadding: CGFloat = 5

        static func textWidth(for code: NSAttributedString) -> CGFloat {
            min(maxTextWidth, ceil(code.boundingRect(with: CGSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading]).width))
        }

        static func size(for code: NSAttributedString, maxHeight: CGFloat) -> CGSize {
            let w = textWidth(for: code)
            let h = code.boundingRect(with: CGSize(width: w, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading]).height
            return CGSize(
                width: max(minSize.width, w + 2 * (textInset.width + lineFragmentPadding)),
                height: min(max(minSize.height, barHeight + ceil(h) + 2 * textInset.height), max(minSize.height, maxHeight)),
            )
        }
    }

    final class CodeSheetWindow: SheetWindow {
        let textView = NSTextView()
        let titleLabel: SheetTitleLabel

        init(content: CodeSheetContent, size: CGSize) {
            titleLabel = SheetTitleLabel(content.title)
            super.init(size: size, minSize: CodeSheetGeometry.minSize)
            title = content.title

            let barHeight = CodeSheetGeometry.barHeight
            let container = NSView(frame: CGRect(origin: .zero, size: size))
            let scrollView = Self.makeVerticalScrollView(frame: CGRect(x: 0, y: 0, width: size.width, height: size.height - barHeight))
            scrollView.autoresizingMask = [.width, .height]

            textView.frame = scrollView.bounds; textView.isEditable = false; textView.isSelectable = true; textView.drawsBackground = false
            textView.textContainerInset = CodeSheetGeometry.textInset; textView.textContainer?.lineFragmentPadding = CodeSheetGeometry.lineFragmentPadding
            textView.autoresizingMask = [.width, .height]; textView.isHorizontallyResizable = false; textView.isVerticallyResizable = true
            textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
            textView.textContainer?.widthTracksTextView = true; textView.textStorage?.setAttributedString(content.code)
            scrollView.documentView = textView; container.addSubview(scrollView)

            let menuButton = SheetMenuButton(actions: content.menuActions(from: { [weak container] in container }, close: { [weak self] in self?.dismissSheet() }))
            menuButton.autoresizingMask = [.minXMargin, .minYMargin]; titleLabel.autoresizingMask = [.width, .minYMargin]
            Self.layoutTopBar(titleLabel: titleLabel, menuButton: menuButton, in: container.bounds, barHeight: barHeight)
            container.addSubview(menuButton); container.addSubview(titleLabel)
            contentView = container
        }
    }
#endif
