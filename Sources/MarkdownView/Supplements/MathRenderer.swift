import LRUCache
import SwiftMath

@MainActor
public enum MathRenderer {
    static let renderCache = LRUCache<String, PlatformImage>(countLimit: 256)

    private static let literalReplacements = [
        ("\\implies", "\\Rightarrow"),
        ("\\begin{align}", "\\begin{aligned}"), ("\\end{align}", "\\end{aligned}"),
        ("\\begin{align*}", "\\begin{aligned}"), ("\\end{align*}", "\\end{aligned}"),
        ("\\begin{cases}", "\\left\\{\\begin{matrix}"), ("\\end{cases}", "\\end{matrix}\\right."),
        ("\\dfrac", "\\frac"),
    ]

    private static func preprocessLatex(_ latex: String) -> String {
        var result = latex
            .replacingOccurrences(of: #"\\dots[bim](?![A-Za-z])"#, with: #"\\cdots"#, options: .regularExpression)
            .replacingOccurrences(of: #"\\dots[co]?(?![A-Za-z])"#, with: #"\\ldots"#, options: .regularExpression)
        for (target, replacement) in literalReplacements { result = result.replacingOccurrences(of: target, with: replacement) }
        return result.replacingBoxedCommand()
    }

    public static func renderToImage(latex: String, fontSize: CGFloat = 16, textColor: PlatformColor = .black) -> PlatformImage? {
        let (resolvedTextColor, colorKey) = resolveColor(textColor)
        let cacheKey = "\(latex)#\(fontSize)#\(colorKey)"
        if let cached = renderCache.value(forKey: cacheKey) { return cached }

        let (error, image) = MTMathImage(latex: preprocessLatex(latex), fontSize: fontSize, textColor: resolvedTextColor, labelMode: .text).asImage()
        guard error == nil, let image else {
            print("[!] MathRenderer failed to render image for content: \(latex) \(error?.localizedDescription ?? "?")")
            return nil
        }
        #if canImport(UIKit)
            let result = image.withRenderingMode(.alwaysTemplate).withTintColor(textColor)
        #elseif canImport(AppKit)
            image.isTemplate = true
            let result = image
        #endif
        renderCache.setValue(result, forKey: cacheKey)
        return result
    }

    private static func resolveColor(_ textColor: PlatformColor) -> (PlatformColor, String) {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        #if canImport(UIKit)
            textColor.resolvedColor(with: UITraitCollection.current).getRed(&r, green: &g, blue: &b, alpha: &a)
            return (textColor, "\(r),\(g),\(b),\(a)")
        #elseif canImport(AppKit)
            let app: NSApplication? = NSApp // nil in CLI tools and `swift test`.
            let appearance = app?.effectiveAppearance ?? NSAppearance.currentDrawing()
            var resolved = textColor
            appearance.performAsCurrentDrawingAppearance {
                resolved = textColor.usingColorSpace(.sRGB) ?? textColor
                resolved.getRed(&r, green: &g, blue: &b, alpha: &a)
            }
            return (resolved, "\(r),\(g),\(b),\(a)")
        #endif
    }
}

private extension String {
    func replacingBoxedCommand() -> String {
        var result = self
        while let range = result.range(of: "\\boxed{") {
            var depth = 1, index = range.upperBound
            while index < result.endIndex, depth > 0 {
                if result[index] == "{" { depth += 1 } else if result[index] == "}" { depth -= 1 }
                if depth > 0 { result.formIndex(after: &index) }
            }
            if depth == 0 {
                result.replaceSubrange(range.lowerBound ... index, with: result[range.upperBound ..< index])
            } else {
                result.replaceSubrange(range, with: "")
                break
            }
        }
        return result
    }
}
