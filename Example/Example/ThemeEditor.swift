import MarkdownView
import SwiftUI

struct ThemeEditor: View {
    @Binding var theme: MarkdownTheme
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("Fonts") {
                    slider("Body (aligns all)", Binding(get: { theme.fonts.body.pointSize }, set: { theme.align(to: $0) }), 8 ... 32)
                    fontRows([("Code", \.fonts.code, 6 ... 32), ("Inline Code", \.fonts.codeInline, 6 ... 32), ("Title", \.fonts.title, 8 ... 48), ("Large Title", \.fonts.largeTitle, 8 ... 48), ("Footnote", \.fonts.footnote, 6 ... 32)])
                }
                Section("Colors") {
                    colorRows([
                        ("Body", \.colors.body), ("Highlight", \.colors.highlight), ("Emphasis", \.colors.emphasis), ("Inline Code", \.colors.code),
                        ("Inline Code Background", \.colors.codeBackground), ("Code Block Background", \.colors.codeBlockBackground), ("Code Block Bar", \.colors.codeBlockBarBackground),
                    ])
                    ColorPicker("Selection", selection: Binding(get: { platformColor(theme.colors.selectionBackground ?? .clear) }, set: { theme.colors.selectionBackground = PlatformColor($0) }))
                }
                Section("Spacings") {
                    sliderRows([
                        ("Paragraph", \.spacings.paragraph, 0 ... 48, 1), ("Before Heading", \.spacings.headingBefore, 0 ... 48, 1), ("General", \.spacings.general, 0 ... 48, 1),
                        ("List", \.spacings.list, 0 ... 48, 1), ("Cell", \.spacings.cell, 0 ... 64, 1), ("Final", \.spacings.final, 0 ... 48, 1), ("Bullet Size", \.sizes.bullet, 1 ... 12, 1),
                    ])
                }
                Section("Table") {
                    sliderRows([("Corner Radius", \.table.cornerRadius, 0 ... 24, 1), ("Border Width", \.table.borderWidth, 0 ... 4, 0.5)])
                    colorRows([("Border", \.table.borderColor), ("Header Background", \.table.headerBackgroundColor), ("Cell Background", \.table.cellBackgroundColor), ("Stripe Background", \.table.stripeCellBackgroundColor)])
                }
                Section("Syntax") {
                    colorRows([
                        ("Comment", \.syntax.comment), ("Keyword", \.syntax.keyword), ("String", \.syntax.string), ("Number", \.syntax.number),
                        ("Type", \.syntax.type), ("Attribute", \.syntax.attribute), ("Meta", \.syntax.meta), ("Variable", \.syntax.variable),
                    ])
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Theme")
            #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
            #endif
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Reset") { theme = .default }.disabled(theme == .default) }
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                }
        }
    }

    private func colorRows(_ rows: [(LocalizedStringKey, WritableKeyPath<MarkdownTheme, PlatformColor>)]) -> some View {
        ForEach(rows.indices, id: \.self) { i in
            ColorPicker(rows[i].0, selection: Binding(get: { platformColor(theme[keyPath: rows[i].1]) }, set: { theme[keyPath: rows[i].1] = PlatformColor($0) }))
        }
    }
    private func fontRows(_ rows: [(LocalizedStringKey, WritableKeyPath<MarkdownTheme, PlatformFont>, ClosedRange<CGFloat>)]) -> some View {
        ForEach(rows.indices, id: \.self) { i in
            slider(rows[i].0, Binding(get: { theme[keyPath: rows[i].1].pointSize }, set: { theme[keyPath: rows[i].1] = theme[keyPath: rows[i].1].withSize($0) }), rows[i].2)
        }
    }
    private func sliderRows(_ rows: [(LocalizedStringKey, WritableKeyPath<MarkdownTheme, CGFloat>, ClosedRange<CGFloat>, CGFloat)]) -> some View {
        ForEach(rows.indices, id: \.self) { i in
            slider(rows[i].0, Binding(get: { theme[keyPath: rows[i].1] }, set: { theme[keyPath: rows[i].1] = $0 }), rows[i].2, step: rows[i].3)
        }
    }
    private func slider(_ title: LocalizedStringKey, _ value: Binding<CGFloat>, _ range: ClosedRange<CGFloat>, step: CGFloat = 1) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                Spacer()
                Text(value.wrappedValue, format: .number.precision(.fractionLength(0 ... 1))).monospacedDigit().foregroundStyle(.secondary)
            }
            Slider(value: value, in: range, step: step)
        }
    }
    private func platformColor(_ color: PlatformColor) -> Color {
        #if canImport(UIKit)
            Color(uiColor: color)
        #else
            Color(nsColor: color)
        #endif
    }
}
