@MainActor
enum FileExporter {
    static func export(_ data: Data, fileName: String, from view: PlatformView) {
        #if canImport(UIKit)
            guard let presenter = view.topPresentingViewController else { return }
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("MarkdownViewExport", isDirectory: true)
            do {
                try? FileManager.default.removeItem(at: dir)
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                let url = dir.appendingPathComponent(fileName); try data.write(to: url)
                presenter.present(UIDocumentPickerViewController(forExporting: [url], asCopy: true), animated: true)
            } catch { assertionFailure("Could not stage \(fileName) for export: \(error)") }
        #elseif canImport(AppKit)
            let panel = NSSavePanel(), window = view.window
            panel.nameFieldStringValue = fileName; panel.canCreateDirectories = true
            let save: (NSApplication.ModalResponse) -> Void = { response in
                guard response == .OK, let url = panel.url else { return }
                do { try data.write(to: url) } catch {
                    let alert = NSAlert(error: error)
                    if let window { alert.beginSheetModal(for: window) } else { alert.runModal() }
                }
            }
            if let window { panel.beginSheetModal(for: window, completionHandler: save) } else { save(panel.runModal()) }
        #endif
    }

    static func copy(_ text: String, notify: Bool = false) {
        #if canImport(UIKit)
            UIPasteboard.general.string = text
            #if !os(visionOS)
                if notify { UINotificationFeedbackGenerator().notificationOccurred(.success) }
            #endif
        #elseif canImport(AppKit)
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
        #endif
    }
}

struct SheetMenuActions {
    let copy: () -> Void; let download: () -> Void; let close: () -> Void

    @MainActor static func export(copyText: String, data: Data, fileName: String, from view: @escaping () -> PlatformView?, close: @escaping () -> Void) -> SheetMenuActions {
        SheetMenuActions(
            copy: { FileExporter.copy(copyText, notify: true) },
            download: { if let view = view() { FileExporter.export(data, fileName: fileName, from: view) } },
            close: close,
        )
    }

    fileprivate static var moreTitle: String { String(localized: "More", bundle: .module, comment: "Button that opens a sheet's menu of actions.") }
    fileprivate static var closeTitle: String { String(localized: "Close", bundle: .module, comment: "Menu item that closes a code or table sheet.") }
    fileprivate var menuSpecs: [(title: String, symbol: String, action: () -> Void)] {
        [(TableTitleText.copy, TableSymbol.copy, copy), (TableTitleText.download, TableSymbol.download, download), (Self.closeTitle, "chevron.down", close)]
    }
}

#if canImport(UIKit)
    extension UIView {
        var topPresentingViewController: UIViewController? {
            guard var presenter = sequence(first: self as UIResponder, next: \.next).first(where: { $0 is UIViewController }) as? UIViewController else { return nil }
            while let presented = presenter.presentedViewController, !presented.isBeingDismissed { presenter = presented }
            return presenter
        }
    }

    extension UIBarButtonItem {
        @MainActor static func sheetMenu(_ actions: SheetMenuActions) -> UIBarButtonItem {
            let menu = UIMenu(children: actions.menuSpecs.map { spec in
                UIAction(title: spec.title, image: UIImage(systemName: spec.symbol)) { _ in spec.action() }
            })
            let item = UIBarButtonItem(image: UIImage(systemName: "ellipsis"), menu: menu)
            item.accessibilityLabel = SheetMenuActions.moreTitle
            return item
        }
    }
#elseif canImport(AppKit)
    final class SheetTitleLabel: NSTextField {
        convenience init(_ title: String) {
            self.init(labelWithString: title)
            font = .systemFont(ofSize: NSFont.systemFontSize, weight: .semibold)
            textColor = .labelColor; lineBreakMode = .byTruncatingTail; sizeToFit()
        }

        func place(in bounds: CGRect, barHeight: CGFloat, margin: CGFloat, trailing: CGFloat) {
            let h = intrinsicContentSize.height
            frame = CGRect(x: margin, y: bounds.height - barHeight + (barHeight - h) / 2, width: max(0, trailing - margin * 2), height: h)
        }
    }

    final class SheetMenuButton: NSButton {
        private let actions: SheetMenuActions

        init(actions: SheetMenuActions) {
            self.actions = actions
            super.init(frame: .zero)
            let more = SheetMenuActions.moreTitle
            image = NSImage(systemSymbolName: "ellipsis", accessibilityDescription: more)
            imagePosition = .imageOnly; isBordered = false; contentTintColor = .labelColor
            toolTip = more; target = self; action = #selector(showMenu(_:)); sizeToFit()
        }

        @available(*, unavailable) required init?(coder _: NSCoder) { fatalError("init(coder:) has not been implemented") }
        @objc private func showMenu(_: Any?) {
            let menu = NSMenu()
            for (index, spec) in actions.menuSpecs.enumerated() {
                if index == 2 { menu.addItem(.separator()) }
                let item = NSMenuItem(title: spec.title, action: #selector(handleMenuItem(_:)), keyEquivalent: "")
                item.target = self; item.tag = index; item.image = NSImage(systemSymbolName: spec.symbol, accessibilityDescription: nil)
                menu.addItem(item)
            }
            menu.popUp(positioning: nil, at: CGPoint(x: 0, y: bounds.height + 4), in: self)
        }

        @objc private func handleMenuItem(_ sender: NSMenuItem) {
            let handlers = [actions.copy, actions.download, actions.close]
            if handlers.indices.contains(sender.tag) { handlers[sender.tag]() }
        }
    }
#endif
