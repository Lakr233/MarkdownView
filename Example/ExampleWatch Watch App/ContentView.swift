// ContentView.swift

import SwiftUI
import WatchMarkdownView

struct ContentView: View {
    @State private var markdownText = ""
    @State private var playing = false

    var body: some View {
        let markdown = markdownText.completedForStreamingPreview()
        ScrollView {
            VStack(alignment: .center, spacing: 12) {
                WatchMarkdownView(markdown: markdown)
                    .id(markdown)
                if playing {
                    ProgressView().tint(.white)
                } else {
                    Button(action: startStreaming) {
                        Image(systemName: "play.fill")
                            .font(.system(size: 18, weight: .semibold))
                    }
                }
            }
            .padding()
        }
        .navigationTitle("MarkdownView")
    }

    @MainActor
    private func startStreaming() {
        guard !playing else { return }
        markdownText = ""
        playing = true
        Task {
            var remaining = Self.demoMarkdown[...]
            while !remaining.isEmpty {
                try? await Task.sleep(for: .milliseconds(35))
                markdownText.append(contentsOf: remaining.prefix(4))
                remaining = remaining.dropFirst(4)
            }
            playing = false
        }
    }

    private static let demoMarkdown = """
    A **demo** of `WatchMarkdownView` with *italic* text and [links](https://example.com).

    ## Features
    - **Bold**, *italic*, and `code`
    - Bulleted, numbered, and task lists

    ```swift
    struct HelloWorld { func greet() { print("Hello!") } }
    ```

    | Feature | Status |
    |---------|--------|
    | Bold    | ✅     |
    | Code    | ✅     |

    > Blockquotes can span
    > multiple lines.

    ---
    1. First item
    2. Second item

    - [ ] Task one
    - [x] Task two done
    """
}

#Preview { ContentView() }

private extension String {
    func completedForStreamingPreview() -> String {
        let fences = split(separator: "\n", omittingEmptySubsequences: false)
            .count(where: { $0.trimmingCharacters(in: .whitespaces).hasPrefix("```") })
        return fences.isMultiple(of: 2) ? self : self + "\n```"
    }
}
