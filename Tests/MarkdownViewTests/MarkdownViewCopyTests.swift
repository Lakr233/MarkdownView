import Litext
@testable import MarkdownView
import Testing

@MainActor
struct MarkdownViewCopyTests {
    @Test
    func `Copying a whole document yields no placeholders and expands list markers`() throws {
        let copied = try #require(RenderProbe.view(RenderProbeDocument.everything).copiedText())

        #expect(!copied.contains(TextLabel.Attachment.replacementText))
        for scalar in copied.unicodeScalars {
            #expect(!scalar.properties.isDefaultIgnorableCodePoint, "invisible scalar U+\(String(scalar.value, radix: 16, uppercase: true))")
        }
        for expected in ["- 第一项 bullet item", "  - 嵌套 nested item", "1. 第一 numbered", "2. 第二 numbered", "- [ ] 未完成 task", "- [x] 已完成 task"] {
            #expect(copied.contains(expected))
        }
    }

    @Test
    func `A code block copies its source rather than its placeholder`() throws {
        let copied = try #require(RenderProbe.view("```swift\nlet answer = 42\n```").copiedText())
        #expect(copied.contains("let answer = 42") && !copied.contains(TextLabel.Attachment.replacementText))
    }
}
