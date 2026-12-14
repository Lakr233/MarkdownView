#if canImport(UIKit)
    import UIKit

    extension MarkdownTextView {
        func presentMathPreview(for latexContent: String, theme: MarkdownTheme) {
            guard let image = MathRenderer.renderToImage(latex: latexContent, fontSize: theme.fonts.body.pointSize * 2, textColor: theme.colors.body) else {
                print("[MarkdownView] Failed to render LaTeX for preview: \(latexContent)")
                return
            }
            let navigation = UINavigationController(rootViewController: MathPreviewController(image: image))
            navigation.modalPresentationStyle = .pageSheet
            #if !os(visionOS)
                if let sheet = navigation.sheetPresentationController {
                    sheet.detents = [.medium(), .large()]
                    sheet.prefersGrabberVisible = true
                }
            #endif
            var presenter = window?.rootViewController
            while let presented = presenter?.presentedViewController { presenter = presented }
            presenter?.present(navigation, animated: true)
        }
    }

    private final class MathPreviewController: UIViewController, UIScrollViewDelegate {
        private let scrollView = UIScrollView()
        private let imageView: UIImageView

        init(image: UIImage) {
            imageView = UIImageView(image: image)
            imageView.tintColor = .label
            super.init(nibName: nil, bundle: nil)
            title = "Math Equation"
        }

        @available(*, unavailable)
        required init?(coder _: NSCoder) { fatalError("init(coder:) has not been implemented") }

        override func viewDidLoad() {
            super.viewDidLoad()
            view.backgroundColor = .systemBackground
            navigationItem.rightBarButtonItem = UIBarButtonItem(systemItem: .close, primaryAction: UIAction { [weak self] _ in self?.dismiss(animated: true) })
            scrollView.delegate = self
            scrollView.showsVerticalScrollIndicator = false
            scrollView.showsHorizontalScrollIndicator = false
            scrollView.contentInsetAdjustmentBehavior = .never
            scrollView.addSubview(imageView)
            view.addSubview(scrollView)
        }

        override func viewDidLayoutSubviews() {
            super.viewDidLayoutSubviews()
            let frame = view.bounds.inset(by: view.safeAreaInsets)
            guard scrollView.frame != frame else { return }
            let imageSize = imageView.image?.size ?? .zero
            scrollView.frame = frame
            imageView.frame = CGRect(origin: .zero, size: imageSize)
            scrollView.contentSize = imageSize
            let fit = min(1, max(1, frame.width - 40) / max(1, imageSize.width), max(1, frame.height - 40) / max(1, imageSize.height))
            scrollView.minimumZoomScale = fit
            scrollView.maximumZoomScale = max(fit * 4, 2)
            scrollView.zoomScale = fit
            centerImage()
        }

        func viewForZooming(in _: UIScrollView) -> UIView? { imageView }
        func scrollViewDidZoom(_: UIScrollView) { centerImage() }

        private func centerImage() {
            let size = scrollView.bounds.size
            let content = imageView.frame.size
            scrollView.contentInset = UIEdgeInsets(top: max(0, (size.height - content.height) / 2), left: max(0, (size.width - content.width) / 2), bottom: 0, right: 0)
        }
    }
#endif
