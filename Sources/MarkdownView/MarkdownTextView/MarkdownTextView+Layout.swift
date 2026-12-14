import Foundation
import Litext
import QuartzCore

extension MarkdownTextView {
    struct VerticalLayoutBox {
        let label: String
        let frame: CGRect
    }

    func configureContextView(_ view: PlatformView) {
        if let codeView = view as? CodeView {
            codeView.textView.delegate = self
            codeView.previewAction = codePreviewHandler
            codeView.actionProvider = codeBlockActionProvider
        } else if let tableView = view as? TableView {
            tableView.linkHandler = linkHandler
            tableView.textSelectionDelegate = self
        }
    }

    func syncContextViewHandlers() {
        for view in contextViews { configureContextView(view) }
    }

    func syncContextViewLayout() {
        if !contextViews.isEmpty {
            var placed: Set<PlatformView> = []
            placed.reserveCapacity(contextViews.count)
            contextViewLocations.removeAll(keepingCapacity: true)

            for run in textLabelView.layoutRuns(matching: .contextView) {
                guard let view = run.attributes[.contextView] as? PlatformView else { continue }
                contextViewLocations[ObjectIdentifier(view)] = run.stringRange.location
                guard view is CodeView || view is TableView else { continue }
                configureContextView(view)
                placeContextView(view, at: contextViewFrame(for: run, height: view.intrinsicContentSize.height))
                placed.insert(view)
            }
            for view in contextViews { view.isHidden = !placed.contains(view) }
            syncContextViewSelection()
        } else if !contextViewLocations.isEmpty {
            contextViewLocations.removeAll(keepingCapacity: true)
        }
        syncBlockquoteBars()
    }

    private func syncBlockquoteBars() {
        guard documentHasBlockquotes else { removeAllBlockquoteBars(); return }
        let spans = blockquoteLineSpans()
        while blockquoteBars.count > spans.count { blockquoteBars.removeLast().removeFromSuperview() }
        for (index, span) in spans.enumerated() {
            if index < blockquoteBars.count {
                let bar = blockquoteBars[index]
                bar.setTheme(theme)
                bar.isHidden = false
                if bar.frame != span { bar.frame = span }
            } else {
                let bar = BlockquoteBarView()
                bar.setTheme(theme)
                bar.place(at: span, in: self)
                blockquoteBars.append(bar)
            }
        }
    }

    private func placeContextView(_ view: PlatformView, at frame: CGRect) {
        guard view.superview === self, !view.isHidden else { view.place(at: frame, in: self); return }
        if view.frame != frame { view.frame = frame }
    }

    private func contextViewFrame(for run: TextLabel.LayoutRun, height: CGFloat) -> CGRect {
        let leftIndent = (run.attributes[.paragraphStyle] as? NSParagraphStyle)?.headIndent ?? 0
        let origin = convertFromTextLayout(run.lineRect).origin
        return CGRect(x: origin.x + leftIndent, y: origin.y, width: max(0, textLabelView.bounds.width - leftIndent), height: height)
    }

    func convertFromTextLayout(_ rect: CGRect) -> CGRect {
        CGRect(x: textLabelView.frame.minX + rect.minX, y: textLabelView.frame.minY + textLabelView.bounds.height - rect.maxY, width: rect.width, height: rect.height)
    }

    func blockquoteLineSpans() -> [CGRect] {
        var spansByGroup: [BlockquoteGroup: CGRect] = [:]
        for run in textLabelView.layoutRuns(matching: .blockquoteGroup) {
            guard let group = run.attributes[.blockquoteGroup] as? BlockquoteGroup else { continue }
            let lineRect = convertFromTextLayout(run.lineRect)
            spansByGroup[group] = spansByGroup[group]?.union(lineRect) ?? lineRect
        }
        return spansByGroup.values
            .sorted { $0.minY < $1.minY }
            .map { CGRect(x: textLabelView.frame.minX, y: $0.minY, width: BlockquoteBarView.width, height: $0.height) }
    }

    func syncContextViewSelection() {
        guard !contextViews.isEmpty else { return }
        let selection = textLabelView.selectionRange.flatMap { $0.length > 0 ? $0 : nil }
        let color = theme.colors.selectionBackground ?? Self.fallbackSelectionTint
        for view in contextViews {
            let isSelected = selection.map { selection in
                !view.isHidden && contextViewLocations[ObjectIdentifier(view)].map { NSLocationInRange($0, selection) } == true
            } ?? false
            view.setSelectionTint(isSelected ? color : nil)
        }
    }

    func autoScroll(_ scrollView: PlatformScrollView, toFollowDragAt location: CGPoint, in label: TextLabelView) {
        #if canImport(UIKit)
            guard scrollView.contentSize.height > scrollView.bounds.height else { return }
            let visible = CGRect(origin: scrollView.contentOffset, size: scrollView.bounds.size)
            let target = label.convert(location, to: scrollView)
        #elseif canImport(AppKit)
            guard let documentView = scrollView.documentView, documentView.bounds.height > scrollView.bounds.height else { return }
            let visible = scrollView.documentVisibleRect
            let target = label.convert(location, to: documentView)
        #endif
        let inset = visible.insetBy(dx: -10000, dy: 16)
        guard !inset.contains(target) else { return }
        let deltaY = target.y < inset.minY ? -abs(inset.minY - target.y) : abs(target.y - inset.maxY)
        #if canImport(UIKit)
            let minY = -scrollView.adjustedContentInset.top
            let maxY = max(minY, scrollView.contentSize.height + scrollView.adjustedContentInset.bottom - scrollView.bounds.height)
            scrollView.setContentOffset(CGPoint(x: visible.origin.x, y: min(max(visible.origin.y + deltaY, minY), maxY)), animated: false)
        #elseif canImport(AppKit)
            let clip = scrollView.contentView
            let proposed = CGRect(x: visible.origin.x, y: visible.origin.y + deltaY, width: clip.bounds.width, height: clip.bounds.height)
            clip.scroll(to: clip.constrainBoundsRect(proposed).origin)
            scrollView.reflectScrolledClipView(clip)
        #endif
    }

    func verticalLayoutBoxes() -> [VerticalLayoutBox] {
        let contextLines = Set(textLabelView.layoutRuns(matching: .contextView).map(\.lineIndex))
        var seenLines: Set<Int> = []
        var boxes: [VerticalLayoutBox] = []
        for run in textLabelView.layoutRuns(matching: .font) where !contextLines.contains(run.lineIndex) && seenLines.insert(run.lineIndex).inserted {
            boxes.append(VerticalLayoutBox(label: "line \(run.lineIndex)", frame: convertFromTextLayout(run.lineRect)))
        }
        for view in contextViews where view.superview === self && !view.isHidden {
            boxes.append(VerticalLayoutBox(label: "\(type(of: view))", frame: view.frame))
        }
        return boxes.sorted { $0.frame.minY == $1.frame.minY ? $0.frame.maxY < $1.frame.maxY : $0.frame.minY < $1.frame.minY }
    }

    #if canImport(UIKit)
        private static let fallbackSelectionTint = UIColor.systemBlue.withAlphaComponent(0.1)
    #elseif canImport(AppKit)
        private static let fallbackSelectionTint = NSColor.linkColor.withAlphaComponent(0.1)
    #endif
}

private let selectionTintLayerName = "MarkdownView.selectionTint"

private extension PlatformView {
    func setSelectionTint(_ color: PlatformColor?) {
        #if canImport(UIKit)
            let host = layer
        #elseif canImport(AppKit)
            wantsLayer = true
            guard let host = layer else { return }
        #endif
        let existing = host.sublayers?.first { $0.name == selectionTintLayerName }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        guard let color else { existing?.removeFromSuperlayer(); return }
        let tint = existing ?? {
            let layer = CALayer()
            layer.name = selectionTintLayerName
            layer.zPosition = 1000
            layer.cornerRadius = 8
            layer.cornerCurve = .continuous
            host.addSublayer(layer)
            return layer
        }()
        tint.frame = bounds
        tint.backgroundColor = color.cgColor
    }
}
