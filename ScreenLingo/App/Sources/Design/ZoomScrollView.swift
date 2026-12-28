import SwiftUI

/// Scrolls down through its content and lets it be pinched closer, as in Photos.
struct ZoomScrollView<Content: View>: UIViewRepresentable {
    var largestZoom: CGFloat = 5
    /// Covers the whole screen, under the status bar and the home indicator too.
    var isEdgeToEdge = false
    @ViewBuilder let content: Content

    func makeUIView(context: Context) -> ScrollView {
        let view = ScrollView()
        view.delegate = context.coordinator
        view.maximumZoomScale = largestZoom
        view.showsHorizontalScrollIndicator = false
        view.contentInsetAdjustmentBehavior = isEdgeToEdge ? .never : .always
        let host = context.coordinator.host
        host.view.backgroundColor = .clear
        host.safeAreaRegions = []
        view.hosted = host.view
        view.addSubview(host.view)

        let doubleTap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.doubleTap))
        doubleTap.numberOfTapsRequired = 2
        view.addGestureRecognizer(doubleTap)
        return view
    }

    func updateUIView(_ view: ScrollView, context: Context) {
        context.coordinator.host.rootView = content
        view.setNeedsLayout()
    }

    func makeCoordinator() -> Coordinator { Coordinator(UIHostingController(rootView: content)) }

    final class ScrollView: UIScrollView {
        weak var hosted: UIView?

        override func layoutSubviews() {
            super.layoutSubviews()
            guard let hosted, zoomScale == 1, bounds.width > 0 else { return }
            let size = hosted.sizeThatFits(CGSize(width: bounds.width, height: .greatestFiniteMagnitude))
            let frame = CGRect(x: 0, y: 0, width: bounds.width, height: size.height)
            guard hosted.frame != frame else { return }
            hosted.frame = frame
            contentSize = frame.size
        }
    }

    final class Coordinator: NSObject, UIScrollViewDelegate {
        let host: UIHostingController<Content>
        init(_ host: UIHostingController<Content>) { self.host = host }

        func viewForZooming(in scrollView: UIScrollView) -> UIView? { host.view }

        @objc func doubleTap(_ gesture: UITapGestureRecognizer) {
            guard let view = gesture.view as? UIScrollView else { return }
            if view.zoomScale > 1 {
                view.setZoomScale(1, animated: true)
            } else {
                let point = gesture.location(in: host.view)
                let size = CGSize(width: view.bounds.width / 2.5, height: view.bounds.height / 2.5)
                view.zoom(to: CGRect(origin: CGPoint(x: point.x - size.width / 2, y: point.y - size.height / 2), size: size), animated: true)
            }
        }
    }
}
