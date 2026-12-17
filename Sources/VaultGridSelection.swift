import SwiftUI
import UIKit

struct VaultGridFrames: PreferenceKey {
    static var defaultValue: [UUID: CGRect] { [:] }
    static func reduce(value: inout [UUID: CGRect], nextValue: () -> [UUID: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

struct VaultGridSelection {
    static func canExit(startX: CGFloat, translation: CGSize, selecting: Bool) -> Bool {
        !selecting && (0...24).contains(startX) && translation.width >= 100
            && abs(translation.height) < translation.width * 0.45
    }

    let order: [UUID]
    let original: Set<UUID>
    let anchor: Int

    func applying(through end: Int) -> Set<UUID> {
        guard order.indices.contains(anchor), order.indices.contains(end) else { return original }
        let range = order[min(anchor, end)...max(anchor, end)]
        return original.contains(order[anchor]) ? original.subtracting(range) : original.union(range)
    }
}

// The recognizer belongs to the scrolling grid only. A vertical start always
// goes to the scroll view. A horizontal start selects a range, even across rows.
struct VaultSelectionPan: UIViewRepresentable {
    let frames: [UUID: CGRect]
    let order: [UUID]
    @Binding var selected: Set<UUID>

    func makeUIView(context: Context) -> Tracker {
        let view = Tracker()
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: Tracker, context: Context) {
        view.frames = frames
        view.order = order
        view.selection = $selected
    }

    static func dismantleUIView(_ view: Tracker, coordinator: ()) {
        view.detach()
    }

    final class Tracker: UIView, UIGestureRecognizerDelegate {
        var frames: [UUID: CGRect] = [:]
        var order: [UUID] = []
        var selection: Binding<Set<UUID>>?
        private var stroke: VaultGridSelection?
        private var anchorID: UUID?
        private var lastID: UUID?
        private weak var scroll: UIScrollView?
        private var autoScroll: Timer?
        private lazy var pan: UIPanGestureRecognizer = {
            let gesture = UIPanGestureRecognizer(target: self, action: #selector(drag(_:)))
            gesture.maximumNumberOfTouches = 1
            gesture.delegate = self
            gesture.cancelsTouchesInView = true
            return gesture
        }()

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil else { detach(); return }
            var ancestor = superview
            while let node = ancestor {
                if let host = node as? UIScrollView {
                    guard host !== scroll else { return }
                    detach()
                    scroll = host
                    host.addGestureRecognizer(pan)
                    host.panGestureRecognizer.require(toFail: pan)
                    break
                }
                ancestor = node.superview
            }
        }

        func detach() {
            finish()
            scroll?.removeGestureRecognizer(pan)
            scroll = nil
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            let point = touch.location(in: self)
            anchorID = frames.first { $0.value.contains(point) }?.key
            return anchorID != nil
        }

        override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            let velocity = pan.velocity(in: self)
            return anchorID != nil && abs(velocity.x) > abs(velocity.y) * 1.2
        }

        @objc private func drag(_ gesture: UIPanGestureRecognizer) {
            switch gesture.state {
            case .began:
                guard let anchorID, let index = order.firstIndex(of: anchorID), let selection else { return }
                let initial = VaultGridSelection(order: order, original: selection.wrappedValue, anchor: index)
                stroke = initial
                selection.wrappedValue = initial.applying(through: index)
                lastID = anchorID
                updateRange()
                let timer = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
                    Task { @MainActor in self?.scrollIfNeeded() }
                }
                autoScroll = timer
                RunLoop.main.add(timer, forMode: .common)
            case .changed:
                updateRange()
            case .ended:
                updateRange()
                finish()
            case .failed, .cancelled:
                finish()
            default: break
            }
        }

        private func updateRange() {
            guard let stroke else { return }
            let point = pan.location(in: self)
            guard let id = frames.first(where: { $0.value.insetBy(dx: -1, dy: -1).contains(point) })?.key,
                  id != lastID, let index = stroke.order.firstIndex(of: id) else { return }
            selection?.wrappedValue = stroke.applying(through: index)
            lastID = id
        }

        private func scrollIfNeeded() {
            guard stroke != nil, let scroll, pan.state == .changed else { return }
            let top = scroll.adjustedContentInset.top
            let bottom = scroll.bounds.height - scroll.adjustedContentInset.bottom
            let y = pan.location(in: scroll).y - scroll.bounds.minY
            let delta = y < top + 36 ? CGFloat(-7) : (y > bottom - 36 ? CGFloat(7) : 0)
            guard delta != 0 else { return }
            let limit = max(-top, scroll.contentSize.height - bottom)
            let next = max(-top, min(limit, scroll.contentOffset.y + delta))
            guard next != scroll.contentOffset.y else { return }
            scroll.setContentOffset(CGPoint(x: scroll.contentOffset.x, y: next), animated: false)
            updateRange()
        }

        private func finish() {
            autoScroll?.invalidate()
            autoScroll = nil
            stroke = nil
            lastID = nil
            anchorID = nil
        }
    }
}
