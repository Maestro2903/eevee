import SwiftUI
import UIKit

struct SidebarPan: UIGestureRecognizerRepresentable {
    let open: Bool
    let began: () -> Void
    let moved: (CGFloat) -> Void
    let ended: (CGFloat) -> Void

    static let edge: CGFloat = 90

    static func takes(open: Bool, from x: CGFloat, going v: CGPoint) -> Bool {
        abs(v.x) > abs(v.y) * 1.4 && (open ? v.x < 0 : v.x > 0 && x < edge)
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator(open: open) }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        return pan
    }

    func updateUIGestureRecognizer(_ pan: UIPanGestureRecognizer, context: Context) { context.coordinator.open = open }

    func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
        let x = pan.translation(in: pan.view?.window).x
        switch pan.state {
        case .began: began(); moved(x)
        case .changed: moved(x)
        case .ended: ended(x + pan.velocity(in: pan.view?.window).x * 0.2)
        case .cancelled, .failed: ended(0)
        default: break
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var open: Bool
        init(open: Bool) { self.open = open }

        func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
            guard let pan = g as? UIPanGestureRecognizer else { return false }
            return SidebarPan.takes(open: open, from: pan.location(in: pan.view?.window).x - pan.translation(in: pan.view?.window).x, going: pan.velocity(in: pan.view?.window))
        }

        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { false }
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool { other is UIPanGestureRecognizer }
    }
}
