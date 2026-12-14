#if os(macOS)
    import AppKit

    @MainActor
    enum CatalogAutomation {
        private static var visibleWindow: NSWindow? {
            NSApplication.shared.windows.first(where: \.isVisible)
        }

        static func run(select: (CatalogSample.ID) -> Void, fill: () -> Void) async {
            let env = ProcessInfo.processInfo.environment
            if let path = env["CATALOG_SNAPSHOT_DIR"] {
                await snapshot(to: URL(fileURLWithPath: path, isDirectory: true), select: select)
                NSApplication.shared.terminate(nil)
            } else if let sampleID = env["CATALOG_RESIZE_STRESS"] {
                if await resizeStress(sampleID: sampleID, select: select, fill: fill) {
                    NSApplication.shared.terminate(nil)
                }
            }
        }

        private static func snapshot(to directory: URL, select: (CatalogSample.ID) -> Void) async {
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            for sample in CatalogSample.all {
                select(sample.id)
                try? await Task.sleep(for: .milliseconds(1200))
                guard let content = visibleWindow?.contentView,
                      let view = content.superview ?? Optional(content),
                      let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)
                else { continue }
                view.cacheDisplay(in: view.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?
                    .write(to: directory.appendingPathComponent("\(sample.id).png"))
            }
        }

        private static func resizeStress(sampleID: CatalogSample.ID, select: (CatalogSample.ID) -> Void, fill: () -> Void) async -> Bool {
            select(sampleID)
            fill()
            try? await Task.sleep(for: .seconds(2))
            guard let window = visibleWindow else { return false }
            let origin = window.frame.origin
            let height = window.frame.height
            let clock = ContinuousClock()
            var durations: [Duration] = []
            for frame in 0 ..< 600 {
                let phase = CGFloat(frame % 120) / 60
                let width = 900 + 800 * (phase <= 1 ? phase : 2 - phase)
                durations.append(clock.measure {
                    window.setFrame(NSRect(x: origin.x, y: origin.y, width: width, height: height), display: true)
                })
                try? await Task.sleep(for: .milliseconds(16))
            }
            let ms = durations.map { Double($0.components.attoseconds) / 1e15 + Double($0.components.seconds) * 1000 }.sorted()
            let pct: (Double) -> Double = { ms[min(ms.count - 1, Int(Double(ms.count) * $0))] }
            let mean = ms.reduce(0, +) / Double(ms.count)
            print(String(
                format: "resize %@: %d frames, mean %.2f ms, p50 %.2f, p95 %.2f, max %.2f",
                sampleID, ms.count, mean, pct(0.5), pct(0.95), ms.last ?? 0,
            ))
            return true
        }
    }
#endif
