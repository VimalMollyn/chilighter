import ImageIO
import SwiftUI
import UIKit

/// A floor's plan full screen, the whole page at full size, to pinch, pan and
/// double-tap (the website opens the picture in a tab of its own, where it can
/// be pinched). The pin, if any, stays the same size at any zoom.
struct FloorPlanViewer: View {
    let floor: Floor
    /// Where the room is on the plan as the card shows it (without the title strip).
    let pin: [Double]?

    @Environment(Program.self) private var program
    @Environment(\.dismiss) private var dismiss
    @State private var image: UIImage?
    @State private var failed = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let image {
                ZoomingImage(image: image, pin: pagePin).ignoresSafeArea()
            } else if failed {
                Text("Could not load the floor plan.")
                    .font(.system(size: 14))
                    .foregroundStyle(.white.opacity(0.7))
            } else {
                ProgressView().tint(.white)
            }
        }
        .overlay(alignment: .topTrailing) {
            Button { dismiss() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 36, height: 36)
                    .background(.black.opacity(0.55), in: Circle())
                    .contentShape(Circle())
            }
            .padding(.trailing, 16)
            .padding(.top, 8)
            .accessibilityLabel("Close")
        }
        .overlay(alignment: .top) {
            Text(floor.name)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .frame(height: 36)
                .background(.black.opacity(0.55), in: Capsule())
                .padding(.top, 8)
                .allowsHitTesting(false)
        }
        .statusBarHidden()
        .task { await load() }
    }

    /// The pin on the whole page: the card's picture is the page below its title strip.
    private var pagePin: CGPoint? {
        guard let pin, pin.count == 2, !floor.plan.isEmpty else { return nil }
        return CGPoint(x: pin[0], y: Program.planStrip + pin[1] * (1 - Program.planStrip))
    }

    /// Full size, decoded off the main thread, and not kept once the viewer closes.
    private func load() async {
        if let url = program.floorPlanURL(floor.plan) {
            image = await Task.detached(priority: .userInitiated) { () -> UIImage? in
                guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                      let cg = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
                else { return nil }
                return UIImage(cgImage: cg)
            }.value
        } else if let url = URL(string: floor.img), let (data, _) = try? await URLSession.shared.data(from: url) {
            image = await Task.detached(priority: .userInitiated) { UIImage(data: data)?.preparingForDisplay() }.value
        }
        failed = image == nil
    }
}

/// A picture in a scroll view that zooms: pinch, pan, double-tap to zoom in
/// at that place or back out.
private struct ZoomingImage: UIViewRepresentable {
    let image: UIImage
    /// Where the pin goes: fractions of the picture's width and height.
    let pin: CGPoint?

    func makeUIView(context: Context) -> ZoomView { ZoomView(image: image, pin: pin) }
    func updateUIView(_ view: ZoomView, context: Context) {}
}

private final class ZoomView: UIScrollView, UIScrollViewDelegate {
    private let imageView: UIImageView
    private let pin: CGPoint?
    private let pinView: UIView?
    private var fittedTo: CGSize = .zero

    init(image: UIImage, pin: CGPoint?) {
        imageView = UIImageView(image: image)
        self.pin = pin
        if pin != nil {
            let host = UIHostingController(rootView: PinDot().frame(width: 64, height: 64))
            host.view.backgroundColor = .clear
            host.view.frame = CGRect(x: 0, y: 0, width: 64, height: 64)
            host.view.isUserInteractionEnabled = false
            pinView = host.view
        } else {
            pinView = nil
        }
        super.init(frame: .zero)
        delegate = self
        backgroundColor = .black
        showsHorizontalScrollIndicator = false
        showsVerticalScrollIndicator = false
        contentInsetAdjustmentBehavior = .never
        decelerationRate = .fast
        imageView.frame = CGRect(origin: .zero, size: image.size)
        addSubview(imageView)
        if let pinView { addSubview(pinView) }
        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(doubleTapped(_:)))
        doubleTap.numberOfTapsRequired = 2
        addGestureRecognizer(doubleTap)
        isAccessibilityElement = true
        accessibilityTraits = .image
        accessibilityLabel = "Floor plan"
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func layoutSubviews() {
        super.layoutSubviews()
        let size = imageView.image?.size ?? .zero
        guard bounds.width > 0, size.width > 0 else { return }
        if fittedTo != bounds.size {
            // (fits the screen at first; zooms in to three times the picture's own size)
            fittedTo = bounds.size
            let fit = min(bounds.width / size.width, bounds.height / size.height)
            minimumZoomScale = fit
            maximumZoomScale = max(fit * 4, 3)
            zoomScale = fit
        }
        centre()
    }

    /// Keeps the picture in the middle while it is smaller than the screen, and the pin on its room.
    private func centre() {
        let w = imageView.frame.width, h = imageView.frame.height
        contentInset = UIEdgeInsets(top: max(0, (bounds.height - h) / 2), left: max(0, (bounds.width - w) / 2),
                                    bottom: 0, right: 0)
        if let pin, let pinView {
            pinView.center = CGPoint(x: imageView.frame.minX + pin.x * w, y: imageView.frame.minY + pin.y * h)
        }
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { imageView }
    func scrollViewDidZoom(_ scrollView: UIScrollView) { centre() }

    @objc private func doubleTapped(_ tap: UITapGestureRecognizer) {
        if zoomScale > minimumZoomScale * 1.01 {
            setZoomScale(minimumZoomScale, animated: true)
        } else {
            let at = tap.location(in: imageView)
            let scale = min(maximumZoomScale, minimumZoomScale * 3)
            let size = CGSize(width: bounds.width / scale, height: bounds.height / scale)
            zoom(to: CGRect(x: at.x - size.width / 2, y: at.y - size.height / 2, width: size.width, height: size.height),
                 animated: true)
        }
    }
}
