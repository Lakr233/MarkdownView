import Foundation
import MarkdownView
import SwiftUI

struct ContentView: View {
    private nonisolated static let document: String = {
        guard let url = Bundle.main.url(forResource: "ExampleDocument", withExtension: "md"),
              let text = try? String(contentsOf: url, encoding: .utf8)
        else { return "" }
        return text
    }()

    @State private var markdownText = Self.document
    @State private var playing = false
    @State private var theme: MarkdownTheme = .default
    @State private var editingTheme = false

    var body: some View {
        NavigationStack {
            ScrollView {
                MarkdownView(markdownText, theme: theme)
                    .padding()
            }
            .background(.gray.opacity(0.1))
            .background(.background)
            .toolbar {
                Button { editingTheme = true } label: { Image(systemName: "paintpalette") }
                    .popover(isPresented: $editingTheme) {
                        ThemeEditor(theme: $theme)
                            .frame(idealWidth: 380, idealHeight: 640)
                            .presentationDetents([.medium, .large])
                            .interactiveBehindMediumDetent()
                    }
                Button { tik() } label: { Image(systemName: "play") }
                    .disabled(playing)
            }
            .navigationTitle("MarkdownView Demo")
            #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
            #endif
        }
    }

    private func tik() {
        markdownText = ""
        playing = true
        Task {
            for character in Self.document {
                try? await Task.sleep(for: .nanoseconds(500_000))
                markdownText.append(character)
            }
            playing = false
        }
    }
}

private extension View {
    @ViewBuilder
    func interactiveBehindMediumDetent() -> some View {
        if #available(iOS 16.4, macOS 13.3, *) {
            presentationBackgroundInteraction(.enabled(upThrough: .medium))
        } else {
            self
        }
    }
}

#Preview {
    ContentView()
}
