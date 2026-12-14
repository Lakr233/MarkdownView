import Foundation
@testable import MarkdownView
import Testing

#if canImport(UIKit)
    import UIKit
#elseif canImport(AppKit)
    import AppKit
#endif

@MainActor
private final class CodeActionProviderStub: CodeBlockActionProvider {
    var asked: [String?] = [], tapped: [CodeBlock] = []
    func codeBlockActions(forLanguage language: String?) -> [CodeBlockAction] {
        asked.append(language)
        guard language == "html" else { return [] }
        return [CodeBlockAction(title: "Open", systemImage: "safari") { [weak self] in self?.tapped.append($0) }]
    }
}

@MainActor
struct CodeViewTests {
    private func makeCodeView(theme: MarkdownTheme = .default) -> CodeView {
        let view = CodeView(frame: CGRect(x: 0, y: 0, width: 260, height: 160)); view.theme = theme; return view
    }

    private func codeView(lines: Int) throws -> CodeView {
        let code = (1 ... lines).map { "let value\($0) = \($0)" }.joined(separator: "\n")
        return try #require(RenderProbe.view("```swift\n\(code)\n```", width: 480).firstCodeView)
    }

    private func foregroundColor(in codeView: CodeView, at location: Int) -> PlatformColor? {
        let text = codeView.textView.attributedText
        return location < text.length ? text.attribute(.foregroundColor, at: location, effectiveRange: nil) as? PlatformColor : nil
    }

    // MARK: - Highlight retention & theme

    @Test
    func `Streaming keeps stale highlight until fresh map arrives, drops on unrelated content, and applies theme syntax colors`() {
        let codeView = makeCodeView(), keywordColor = MarkdownTheme.default.syntax.keyword
        codeView.setContent("let value = 1", highlightMap: [NSRange(location: 0, length: 3): .keyword])
        #expect(foregroundColor(in: codeView, at: 0) == keywordColor)
        codeView.setContent("let value = 12", highlightMap: nil)
        #expect(foregroundColor(in: codeView, at: 0) == keywordColor)
        codeView.setContent("let value = 12", highlightMap: [NSRange(location: 0, length: 3): .type])
        #expect(foregroundColor(in: codeView, at: 0) == MarkdownTheme.default.syntax.type)

        codeView.setContent("print(value)", highlightMap: nil)
        #expect(foregroundColor(in: codeView, at: 0) != keywordColor)

        var theme = MarkdownTheme.default; theme.syntax.keyword = .systemGreen
        let themed = makeCodeView(theme: theme)
        themed.setContent("let value = 1", highlightMap: [NSRange(location: 0, length: 3): .keyword])
        #expect(foregroundColor(in: themed, at: 0) == PlatformColor.systemGreen)
    }

    // MARK: - Layout, labels, actions & bar

    @Test
    func `Longer line widens text, changed language relayouts label, and untagged fences default to code`() throws {
        let view = RenderProbe.view("```swift\nlet a = 1\nlet b = 2\n```", width: 320)
        let before = try #require(view.firstCodeView), frameBefore = before.frame
        RenderProbe.show("```swift\nlet a = 1\nlet b = \"\(String(repeating: "x", count: 200))\"\n```", in: view, width: 320)
        let widened = try #require(view.firstCodeView)
        #expect(widened === before && widened.frame == frameBefore && widened.textView.frame.width >= widened.textView.intrinsicContentSize.width - 0.5)

        let langView = RenderProbe.view("```swift\nlet a = 1\n```", width: 320), beforeLang = try #require(langView.firstCodeView)
        RenderProbe.show("```a-considerably-longer-language-name\nlet a = 1\n```", in: langView, width: 320)
        let afterLang = try #require(langView.firstCodeView)
        #expect(afterLang === beforeLang && afterLang.languageLabel.frame.width >= afterLang.languageLabel.intrinsicContentSize.width - 0.5)

        let plain = try #require(RenderProbe.view("```\nplain fenced text\n```", width: 320).firstCodeView)
        #expect(plain.languageLabel.text == "</>" && plain.textView.attributedText.string == "plain fenced text")
    }

    @Test
    func `Provider buttons follow language, receive content on tap, and inherit from MarkdownTextView`() throws {
        let provider = CodeActionProviderStub()
        let view = CodeView(); view.language = "html"; view.actionProvider = provider
        #expect(view.actionButtons.count == 1)
        view.setContent("<p>hi</p>", highlightMap: nil)
        let button = try #require(view.actionButtons.first)
        view.handleAction(button)
        #expect(provider.tapped == [CodeBlock(language: "html", content: "<p>hi</p>")])

        view.language = "swift"
        #expect(view.actionButtons.isEmpty && button.superview == nil)
        let askedBefore = provider.asked.count
        view.setContent("let a = 1", highlightMap: nil)
        #expect(provider.asked.count == askedBefore)

        let host = RenderProbe.view("```html\n<b>x</b>\n```")
        host.codeBlockActionProvider = provider
        #expect(try #require(host.firstCodeView).actionButtons.count == 1)
    }

    @Test
    func `The bar holds Copy then Expand, sheets show capitalized language, and filenames match extensions`() throws {
        let view = RenderProbe.view("```swift\nlet a = 1\n```")
        let code = try #require(view.firstCodeView)
        RenderProbe.layout(view); code.flushLayout()
        let buttons = [code.copyButton, code.expandButton]
        #expect(buttons.allSatisfy { !$0.isHidden && $0.superview === code.barView })
        #expect(code.expandButton.frame.maxX <= code.barView.bounds.width && code.copyButton.frame.maxX <= code.expandButton.frame.minX + 0.5)
        for button in buttons {
            #expect(code.interactionTarget(at: button.convert(CGPoint(x: button.bounds.midX, y: button.bounds.midY), to: code)) === button)
        }

        let codes = RenderProbe.view("```swift\nlet a = 1\n```\n\n```\nplain\n```").codeViews
        #expect(codes.count == 2)
        let swift = CodeSheetContent(codes[0]), plain = CodeSheetContent(codes[1])
        #expect(swift.title == "Swift" && swift.code.string == "let a = 1" && swift.code.isEqual(to: codes[0].textView.attributedText) && swift.text == "let a = 1" && swift.fileName == "code.swift")
        #expect(plain.title == CodeSheetText.code && plain.fileName == "code.txt")

        for (lang, file) in [("swift", "code.swift"), ("Python", "code.py"), ("bash", "code.sh"), ("typescript", "code.ts"), ("", "code.txt"), ("made-up", "code.txt")] {
            #expect(CodeFileName.fileName(forLanguage: lang) == file)
        }
    }

    // MARK: - Line numbers

    @Test
    func `Line numbers center on each code line and draw transparently over what is beneath`() throws {
        let lineHeight = try codeView(lines: 1).textView.intrinsicContentSize.height
        let block = try codeView(lines: 11), numbers = block.lineNumberView, top = CodeViewConfiguration.codePadding
        #expect(abs(numbers.lineMidY(1) - (top + lineHeight / 2)) < 0.5)
        #expect(abs(numbers.lineMidY(11) - (top + block.textView.intrinsicContentSize.height - lineHeight / 2)) < 0.5)

        let gutter = try codeView(lines: 3).lineNumberView
        let width = Int(gutter.bounds.width), height = Int(gutter.bounds.height)
        let context = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(red: 0.2, green: 0.2, blue: 0.2, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))

        #if canImport(UIKit)
            UIGraphicsPushContext(context); gutter.draw(gutter.bounds); UIGraphicsPopContext()
        #elseif canImport(AppKit)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
            gutter.draw(gutter.bounds)
            NSGraphicsContext.restoreGraphicsState()
        #endif

        let pixels = try #require(context.data).assumingMemoryBound(to: UInt8.self)
        #expect(pixels[3] == 255 && pixels[0] == 51)
    }

    // MARK: - AppKit copy feedback & sheets

    #if canImport(AppKit) && !canImport(UIKit)
        @Test
        func `Copy shows a checkmark, resets on reuse, and goes back by itself`() {
            let view = CodeView(); view.setContent("let a = 1", highlightMap: nil)
            let idle = view.copyButton.image, idleData = idle?.tiffRepresentation
            view.showCopyFeedback() // not handleCopy, which would overwrite the host clipboard
            #expect(view.copyButton.image != idle)
            view.setContent("let b = 2", highlightMap: nil)
            #expect(view.copyButton.image?.tiffRepresentation == idleData)
            view.showCopyFeedback()
            RunLoop.main.run(until: Date().addingTimeInterval(CodeView.copyFeedbackDuration + 0.3))
            #expect(view.copyButton.image?.tiffRepresentation == idleData)
        }

        private func lineCount(in sheet: CodeSheetWindow) throws -> (lines: Int, usedWidth: CGFloat) {
            let layout = try #require(sheet.textView.layoutManager), container = try #require(sheet.textView.textContainer)
            layout.ensureLayout(for: container)
            var lines = 0
            layout.enumerateLineFragments(forGlyphRange: layout.glyphRange(for: container)) { _, _, _, _, _ in lines += 1 }
            return (lines, layout.usedRect(for: container).width)
        }

        @Test
        func `AppKit sheets fit short code, wrap long code, keep mid-width unwrapped, and title bars cleanly`() throws {
            let long = String(repeating: "let value = compute(value) + 1; ", count: 12)
            let mid = "print(\"a line well under the reading width, but over the minimum\")"
            let codes = RenderProbe.view("```swift\nlet a = 1\nlet b = 2\n```\n\n```swift\n\(long)\n```\n\n```swift\n\(mid)\n```\n\n```\nplain\n```").codeViews
            #expect(codes.count == 4)

            #expect(CodeSheetGeometry.size(for: CodeSheetContent(codes[0]).code, maxHeight: 800) == CodeSheetGeometry.minSize)
            let wide = CodeSheetContent(codes[1]), wideSize = CodeSheetGeometry.size(for: wide.code, maxHeight: 800)
            #expect(CodeSheetGeometry.textWidth(for: wide.code) == CodeSheetGeometry.maxTextWidth && wideSize.width < 700)
            let wideMetrics = try lineCount(in: CodeSheetWindow(content: wide, size: wideSize))
            #expect(wideMetrics.usedWidth <= CodeSheetGeometry.maxTextWidth + 2 * CodeSheetGeometry.lineFragmentPadding + 0.5 && wideMetrics.lines > 1)

            let midContent = CodeSheetContent(codes[2]), midSize = CodeSheetGeometry.size(for: midContent.code, maxHeight: 800)
            let midLines = try lineCount(in: CodeSheetWindow(content: midContent, size: midSize)).lines
            #expect(midSize.width > CodeSheetGeometry.minSize.width && midLines == 1)

            let titles = [codes[0], codes[3]].map { code -> String in
                let content = CodeSheetContent(code)
                let sheet = CodeSheetWindow(content: content, size: CodeSheetGeometry.size(for: content.code, maxHeight: 800))
                #expect(sheet.titleLabel.superview === sheet.contentView && !sheet.titleLabel.frame.isEmpty)
                return sheet.titleLabel.stringValue
            }
            #expect(titles == ["Swift", CodeSheetText.code])

            let table = try #require(RenderProbe.view("| a | b |\n|---|---|\n| 1 | 2 |").firstTableView)
            let content = try #require(TableSheetWindow(content: TableSheetContent(table)).contentView as? TableSheetContentView)
            content.layoutSubtreeIfNeeded()
            let menu = try #require(content.subviews.first { $0 is SheetMenuButton })
            #expect(content.titleLabel.stringValue == TableTitleText.table && !content.titleLabel.frame.isEmpty)
            #expect(content.titleLabel.frame.maxX <= menu.frame.minX && abs(content.titleLabel.frame.midY - menu.frame.midY) < 1)
        }
    #endif
}
