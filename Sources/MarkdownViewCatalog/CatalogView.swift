#if os(macOS) || os(iOS)
    import MarkdownView
    import SwiftUI

    struct CatalogView: View {
        @State private var selection: CatalogSample.ID? = CatalogSample.all.first?.id
        @State private var theme: MarkdownTheme = .default
        @State private var appearance: CatalogAppearance = .initial
        @State private var width: CatalogWidth = .reading
        @State private var showsSource = false
        @State private var editingTheme = false

        var body: some View {
            NavigationSplitView {
                List(selection: $selection) {
                    ForEach(CatalogSample.groups, id: \.title) { group in
                        Section(group.title) {
                            ForEach(group.samples) { sample in
                                Label { Text(sample.title) } icon: {
                                    Image(systemName: sample.systemImage).resizable().scaledToFit().frame(width: 16, height: 16).frame(width: 20, height: 20)
                                }.tag(sample.id)
                            }
                        }
                    }
                }
                .scrollIndicators(.never).navigationSplitViewColumnWidth(min: 180, ideal: 210)
                #if os(iOS)
                    .navigationTitle("Catalog")
                #endif
            } detail: {
                if let sample = CatalogSample.all.first(where: { $0.id == selection }) {
                    CatalogPage(sample: sample, theme: theme, appearance: appearance, width: width, showsSource: showsSource).id(sample.id)
                    #if os(iOS)
                        .toolbar { ToolbarItem(placement: .primaryAction) { optionsMenu } }
                        .sheet(isPresented: $editingTheme) { ThemeEditor(theme: $theme) }
                    #endif
                } else {
                    Text("Select a component").foregroundStyle(.secondary)
                }
            }
            #if os(macOS)
            .toolbarBackground(.hidden, for: .windowToolbar)
            .toolbar { ToolbarItemGroup { macControls } }
            .task { await CatalogAutomation.run(select: { selection = $0 }, fill: { width = .fill }) }
            #else
            .preferredColorScheme(appearance.preferredColorScheme)
            #endif
        }

        private var appearanceOptions: some View { ForEach(CatalogAppearance.allCases) { Label($0.title, systemImage: $0.systemImage).tag($0) } }
        private var widthOptions: some View { ForEach(CatalogWidth.allCases) { Text($0.title).tag($0) } }
        private var sourceToggle: some View { Toggle(isOn: $showsSource) { Label("Source", systemImage: "doc.plaintext") } }
        private var themeButton: some View { Button { editingTheme = true } label: { Label("Theme", systemImage: "paintpalette") } }
        #if os(macOS)
            @ViewBuilder
            private var macControls: some View {
                Picker("Appearance", selection: Binding(get: { appearance }, set: { appearance = $0; NSApplication.shared.appearance = $0.applicationAppearance })) {
                    appearanceOptions
                }.pickerStyle(.segmented).help("Appearance")
                Menu {
                    Picker("Width", selection: $width) { widthOptions }.pickerStyle(.inline)
                } label: { Label(width.name, systemImage: "arrow.left.and.right").labelStyle(.titleAndIcon) }
                .fixedSize().help("Content width")
                sourceToggle.help("Show and edit the markdown source")
                themeButton.help("Edit the theme").popover(isPresented: $editingTheme) { ThemeEditor(theme: $theme).frame(width: 380, height: 640) }
            }
        #else
            private var optionsMenu: some View {
                Menu {
                    Picker(selection: $appearance) { appearanceOptions } label: { Label("Appearance", systemImage: appearance.systemImage) }.pickerStyle(.menu)
                    Picker(selection: $width) { widthOptions } label: { Label("Width", systemImage: "arrow.left.and.right") }.pickerStyle(.menu)
                    sourceToggle
                    themeButton
                } label: { Label("Options", systemImage: "slider.horizontal.3") }
            }
        #endif
    }
    private struct CatalogPage: View {
        let sample: CatalogSample
        let theme: MarkdownTheme
        let appearance: CatalogAppearance
        let width: CatalogWidth
        let showsSource: Bool
        @State private var source: String
        @State private var streaming: Task<Void, Never>?
        @Environment(\.colorScheme) private var systemScheme
        #if os(iOS)
            @Environment(\.horizontalSizeClass) private var horizontalSizeClass
        #endif

        init(sample: CatalogSample, theme: MarkdownTheme, appearance: CatalogAppearance, width: CatalogWidth, showsSource: Bool) {
            self.sample = sample; self.theme = theme; self.appearance = appearance; self.width = width; self.showsSource = showsSource
            _source = State(initialValue: sample.markdown)
        }

        var body: some View {
            GeometryReader { proxy in
                let layout = isCompact ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
                let shares = CGFloat(appearance.schemes.count + (showsSource ? 1 : 0))
                layout {
                    if showsSource {
                        TextEditor(text: $source)
                            .font(.system(.body, design: .monospaced)).scrollContentBackground(.hidden).sourceMargins().background(.background)
                            .frame(width: isCompact ? nil : proxy.size.width / shares, height: isCompact ? proxy.size.height / 2 : nil)
                        Divider()
                    }
                    ScrollView {
                        panes(hideDivider: true) {
                            MarkdownView(source, theme: theme).streaming(streaming != nil)
                                .padding(.horizontal, isCompact ? 16 : 32).padding(.vertical, isCompact ? 16 : 28)
                                .frame(maxWidth: width.points).frame(maxWidth: .infinity)
                        }
                    }.background { panes { canvasBackground } }
                }
            }
            .navigationTitle(sample.title)
            #if os(macOS)
                .navigationSubtitle(sample.summary)
            #else
                .navigationBarTitleDisplayMode(.inline)
            #endif
                .toolbar {
                    ToolbarItemGroup {
                        Button { stream() } label: { Label("Stream", systemImage: streaming == nil ? "play" : "stop") }
                            .help("Replay the source as a streamed answer, fading each token in")
                        Button { streaming?.cancel(); source = sample.markdown } label: { Label("Revert", systemImage: "arrow.uturn.backward") }
                            .help("Restore the original source").disabled(source == sample.markdown && streaming == nil)
                    }
                }
                .onDisappear { streaming?.cancel() }
        }

        private var isCompact: Bool {
            #if os(iOS)
                horizontalSizeClass == .compact
            #else
                false
            #endif
        }
        private var canvasBackground: Color {
            #if os(macOS)
                Color(nsColor: .textBackgroundColor)
            #else
                Color(uiColor: .systemBackground)
            #endif
        }
        @ViewBuilder
        private func panes<Content: View>(hideDivider: Bool = false, @ViewBuilder _ content: @escaping @MainActor () -> Content) -> some View {
            HStack(alignment: .top, spacing: 0) {
                ForEach(appearance.schemes, id: \.self) { scheme in
                    content().environment(\.colorScheme, scheme ?? systemScheme)
                    if scheme != appearance.schemes.last {
                        if hideDivider { Divider().hidden() } else { Divider() }
                    }
                }
            }
        }
        private func stream() {
            if let streaming { streaming.cancel(); return }
            let document = sample.markdown
            source = ""
            streaming = Task {
                var remaining = Substring(document)
                while !remaining.isEmpty, !Task.isCancelled {
                    let chunk = remaining.prefix(Int.random(in: 2 ... 6))
                    remaining = remaining.dropFirst(chunk.count)
                    source += chunk
                    try? await Task.sleep(for: .milliseconds(12))
                }
                streaming = nil
            }
        }
    }
    private extension View {
        @ViewBuilder
        func sourceMargins() -> some View {
            if #available(macOS 14, iOS 17, *) {
                contentMargins(.horizontal, 20, for: .scrollContent).contentMargins(.vertical, 24, for: .scrollContent)
            } else { padding(8) }
        }
    }
    enum CatalogAppearance: String, CaseIterable, Identifiable {
        case system, light, dark, sideBySide
        var id: Self { self }
        var title: String { self == .sideBySide ? "Light and Dark" : rawValue.capitalized }
        var systemImage: String { self == .system ? "circle.lefthalf.filled" : self == .light ? "sun.max" : self == .dark ? "moon" : "rectangle.split.2x1" }
        static var initial: Self {
            #if os(macOS)
                .sideBySide
            #else
                .system
            #endif
        }
        #if os(macOS)
            var applicationAppearance: NSAppearance? { self == .light ? NSAppearance(named: .aqua) : self == .dark ? NSAppearance(named: .darkAqua) : nil }
        #else
            var preferredColorScheme: ColorScheme? { self == .light ? .light : self == .dark ? .dark : nil }
        #endif
        var schemes: [ColorScheme?] { self == .sideBySide ? [.light, .dark] : [nil] }
    }
    enum CatalogWidth: String, CaseIterable, Identifiable {
        case phone, reading, wide, fill
        var id: Self { self }
        var name: String { rawValue.capitalized }
        var points: CGFloat { self == .phone ? 390 : self == .reading ? 720 : self == .wide ? 1000 : .infinity }
        var title: String { self == .fill ? name : "\(name) (\(Int(points)) pt)" }
    }
#endif
