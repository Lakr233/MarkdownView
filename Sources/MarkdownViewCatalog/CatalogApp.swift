#if os(macOS) || os(iOS)
    #if os(macOS)
        import AppKit
    #endif
    import SwiftUI
    @main
    struct CatalogApp: App {
        #if os(macOS)
            init() {
                NSApplication.shared.setActivationPolicy(.regular)
                NSApplication.shared.activate(ignoringOtherApps: true)
            }
        #endif
        var body: some Scene {
            WindowGroup("MarkdownView Catalog") {
                CatalogView()
                #if os(macOS)
                    .frame(minWidth: 820, minHeight: 520)
                #endif
            }
            #if os(macOS)
                .defaultSize(width: 1280, height: 860)
            #endif
        }
    }
#else
    @main
    enum CatalogApp {
        static func main() { print("MarkdownViewCatalog runs on macOS and iOS only.") }
    }
#endif
