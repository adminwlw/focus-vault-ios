import SwiftUI
import UIKit

struct VaultPhotoLayout {
    let size: CGSize
    let offset: CGPoint

    init(image: CGSize, viewport: CGSize, focus: CGPoint?) {
        let sx = viewport.width / max(image.width, 1)
        let sy = viewport.height / max(image.height, 1)
        let fit = min(sx, sy)
        let scale = focus == nil ? fit : max(sx, sy, fit * 1.5)
        let width = image.width * scale
        let height = image.height * scale
        size = CGSize(width: width, height: height)
        // Keep taps near an edge inside the photo, even on tall screenshots.
        offset = CGPoint(
            x: max(0, min(width - viewport.width, (focus?.x ?? 0.5) * width - viewport.width / 2)),
            y: max(0, min(height - viewport.height, (focus?.y ?? 0.5) * height - viewport.height / 2))
        )
    }

    static func returnsToList(_ delta: CGSize, height: CGFloat) -> Bool {
        delta.height >= min(100, max(54, height * 0.13)) && delta.height > 1.6 * abs(delta.width)
    }
}

struct ZoomableImage: UIViewRepresentable {
    let image: UIImage
    @Binding var focus: CGPoint?
    let browse: (Int) -> Void
    let close: () -> Void

    func makeUIView(context: Context) -> PhotoScrollView {
        let scroll = PhotoScrollView(frame: .zero)
        scroll.photo.image = image
        return scroll
    }

    func updateUIView(_ scroll: PhotoScrollView, context: Context) {
        scroll.browse = browse
        scroll.close = close
        scroll.changeFocus = { focus = $0 }
        if scroll.photo.image !== image {
            scroll.photo.image = image
            scroll.invalidatePhotoLayout()
        }
        if scroll.focus != focus {
            scroll.focus = focus
            scroll.invalidatePhotoLayout()
        }
    }

    final class PhotoScrollView: UIScrollView, UIScrollViewDelegate, UIGestureRecognizerDelegate {
        let photo = UIImageView()
        var focus: CGPoint?
        var changeFocus: ((CGPoint?) -> Void)?
        var browse: ((Int) -> Void)?
        var close: (() -> Void)?
        private var lastSize = CGSize.zero
        private var swipingDown = false

        override init(frame: CGRect) {
            super.init(frame: frame)
            delegate = self
            contentInsetAdjustmentBehavior = .never
            showsHorizontalScrollIndicator = false
            showsVerticalScrollIndicator = false
            bounces = false
            bouncesZoom = false
            maximumZoomScale = 5
            photo.contentMode = .scaleAspectFit
            photo.isAccessibilityElement = true
            photo.accessibilityLabel = L("私人照片")
            photo.accessibilityIdentifier = "preview-photo-content"
            addSubview(photo)

            let tap = UITapGestureRecognizer(target: self, action: #selector(doubleTap(_:)))
            tap.numberOfTapsRequired = 2
            addGestureRecognizer(tap)

            let swipe = UIPanGestureRecognizer(target: self, action: #selector(drag(_:)))
            swipe.maximumNumberOfTouches = 1
            swipe.delegate = self
            addGestureRecognizer(swipe)
            panGestureRecognizer.require(toFail: swipe)
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

        func invalidatePhotoLayout() {
            lastSize = .zero
            setNeedsLayout()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            let viewport = bounds.size
            guard viewport.width > 0, viewport.height > 0, viewport != lastSize,
                  let image = photo.image else { return }
            lastSize = viewport
            setZoomScale(minimumZoomScale, animated: false)
            let layout = VaultPhotoLayout(image: image.size, viewport: viewport, focus: focus)
            photo.frame = CGRect(origin: .zero, size: layout.size)
            contentSize = layout.size
            centerPhoto()
            setContentOffset(layout.offset, animated: false)
        }

        private func centerPhoto() {
            photo.center = CGPoint(x: max(bounds.width, photo.frame.width) / 2,
                                   y: max(bounds.height, photo.frame.height) / 2)
        }

        func viewForZooming(in scrollView: UIScrollView) -> UIView? { photo }

        func scrollViewDidZoom(_ scrollView: UIScrollView) {
            centerPhoto()
        }

        @objc private func doubleTap(_ tap: UITapGestureRecognizer) {
            if focus != nil {
                changeFocus?(nil)
            } else if zoomScale > minimumZoomScale + 0.01 {
                setZoomScale(minimumZoomScale, animated: !UIAccessibility.isReduceMotionEnabled)
            } else {
                let point = tap.location(in: photo)
                guard photo.bounds.width > 0, photo.bounds.height > 0 else { return }
                changeFocus?(CGPoint(x: min(1, max(0, point.x / photo.bounds.width)),
                                     y: min(1, max(0, point.y / photo.bounds.height))))
            }
        }

        override func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
            guard let swipe = gesture as? UIPanGestureRecognizer, swipe !== panGestureRecognizer,
                  swipe.delegate === self else { return super.gestureRecognizerShouldBegin(gesture) }
            guard !isZooming, zoomScale <= minimumZoomScale + 0.01 else { return false }
            let velocity = swipe.velocity(in: self)
            let x = swipe.location(in: self).x - bounds.minX - swipe.translation(in: self).x
            guard x > 28 else { return false }
            swipingDown = velocity.y > abs(velocity.x) * 1.6
            if swipingDown {
                // In full screen a slow drag pans a tall image. A decisive flick
                // or a pull from the top returns to the list.
                return focus == nil || contentOffset.y <= 1 || velocity.y >= 800
            }
            return focus == nil && abs(velocity.x) > abs(velocity.y) * 1.6
        }

        @objc private func drag(_ gesture: UIPanGestureRecognizer) {
            guard gesture.state == .ended, !isZooming, zoomScale <= minimumZoomScale + 0.01 else { return }
            let delta = gesture.translation(in: self)
            if swipingDown {
                if VaultPhotoLayout.returnsToList(CGSize(width: delta.x, height: delta.y), height: bounds.height) {
                    close?()
                }
            } else if focus == nil, abs(delta.x) >= 54, abs(delta.x) > abs(delta.y) * 1.6 {
                browse?(delta.x < 0 ? 1 : -1)
            }
        }
    }
}
