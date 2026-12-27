import SwiftUI
import UIKit

/// A list that follows your finger from the left edge of the screen. Put it behind what you can swipe on: that decides where a swipe may start. Once the list is out, it may start anywhere.
/// It's UIKit's own recognizer, because the terminal scrolls with one too: that one waits until this one knows the swipe isn't sideways.
struct SidePull: UIViewRepresentable {
    let open: Bool
    let enabled: () -> Bool
    let moved: (CGFloat) -> Void   // 0 is away, 1 is all the way out
    let done: (Bool) -> Void

    func makeUIView(context _: Context) -> Place { Place() }
    func updateUIView(_ place: Place, context _: Context) { place.now = self }
    static func dismantleUIView(_ place: Place, coordinator _: ()) { place.leave() }

    final class Place: UIView, UIGestureRecognizerDelegate {
        var now: SidePull?
        private lazy var pan = UIPanGestureRecognizer(target: self, action: #selector(panned))
        private var wasOpen = false

        override func willMove(toWindow new: UIWindow?) {
            super.willMove(toWindow: new)
            leave()
            guard let new else { return }
            pan.delegate = self
            pan.maximumNumberOfTouches = 1
            new.addGestureRecognizer(pan)
        }

        func leave() { pan.view?.removeGestureRecognizer(pan) }

        private var wide: CGFloat { min(320, (window?.bounds.width ?? 390) * 0.84) }

        @objc private func panned() {
            guard let now else { return }
            let at = min(1, max(0, (wasOpen ? 1 : 0) + pan.translation(in: window).x / wide)), speed = pan.velocity(in: window).x
            switch pan.state {
            case .began, .changed: now.moved(at)
            case .ended: now.done(abs(speed) > 350 ? speed > 0 : at > 0.5)
            case .cancelled, .failed: now.done(wasOpen)
            default: break
            }
        }

        override func gestureRecognizerShouldBegin(_ asked: UIGestureRecognizer) -> Bool {
            guard asked === pan else { return super.gestureRecognizerShouldBegin(asked) }
            guard let now, now.enabled(), let window, window.rootViewController?.presentedViewController == nil else { return false }
            let way = pan.velocity(in: window), start = pan.location(in: self)
            guard abs(way.x) > abs(way.y) * 1.4, now.open || bounds.contains(start), (way.x > 0) != now.open else { return false }
            var under = window.hitTest(pan.location(in: window), with: nil)
            while let view = under {   // a row of tabs that can still scroll that way does that instead
                if let row = view as? UIScrollView, row.contentSize.width > row.bounds.width + 2, way.x > 0 ? row.contentOffset.x > 1 : row.contentOffset.x < row.contentSize.width - row.bounds.width - 1 { return false }
                under = view.superview
            }
            wasOpen = now.open
            return true
        }

        func gestureRecognizer(_ mine: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool { mine === pan && other is UIPanGestureRecognizer && other.view is UIScrollView }
    }
}

/// Pulls what's in front down with your finger, from its top row. Put it behind that. Like SidePull it's UIKit's own recognizer, so a page under your finger can't take the swipe first, and its buttons still work.
struct DownPull: UIViewRepresentable {
    let enabled: () -> Bool
    let moved: (CGFloat) -> Void
    let done: (Bool) -> Void   // true: away with it

    func makeUIView(context _: Context) -> Place { Place() }
    func updateUIView(_ place: Place, context _: Context) { place.now = self }
    static func dismantleUIView(_ place: Place, coordinator _: ()) { place.leave() }

    final class Place: UIView, UIGestureRecognizerDelegate {
        var now: DownPull?
        private lazy var pan = UIPanGestureRecognizer(target: self, action: #selector(panned))

        override func willMove(toWindow new: UIWindow?) {
            super.willMove(toWindow: new)
            leave()
            guard let new else { return }
            pan.delegate = self
            pan.maximumNumberOfTouches = 1
            new.addGestureRecognizer(pan)
        }

        func leave() { pan.view?.removeGestureRecognizer(pan) }

        @objc private func panned() {
            guard let now else { return }
            let down = max(0, pan.translation(in: window).y), speed = pan.velocity(in: window).y
            switch pan.state {
            case .began, .changed: now.moved(down)
            case .ended: now.done(abs(speed) > 500 ? speed > 0 : down > 140)
            case .cancelled, .failed: now.done(false)
            default: break
            }
        }

        override func gestureRecognizerShouldBegin(_ asked: UIGestureRecognizer) -> Bool {
            guard asked === pan else { return super.gestureRecognizerShouldBegin(asked) }
            guard let now, now.enabled(), let window, window.rootViewController?.presentedViewController == nil else { return false }
            let way = pan.velocity(in: window)
            return way.y > abs(way.x) * 1.4 && pan.location(in: window).y < window.safeAreaInsets.top + 60
        }

        func gestureRecognizer(_ mine: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool { mine === pan && other is UIPanGestureRecognizer && other.view is UIScrollView }
    }
}
