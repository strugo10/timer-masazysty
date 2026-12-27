import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass

/// Zsuwanie i rozsuwanie dwóch palców w całej aplikacji, gdy VoiceOver jest wyłączony.
/// Rozpoznawanie jest w oknie, więc działa też nad ustawieniami i pomocą.
struct WindowPinch: UIViewRepresentable {
    func makeUIView(context: Context) -> Anchor {
        let view = Anchor()
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: Anchor, context: Context) {}

    final class Anchor: UIView {
        private let recognizer = PinchRecognizer()

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard let window, recognizer.view !== window else { return }
            recognizer.view?.removeGestureRecognizer(recognizer)
            window.addGestureRecognizer(recognizer)
        }
    }
}

/// Tylko patrzy na dotyk. Dopiero rozpoznany gest z przypisaną czynnością zabiera go przyciskom i listom.
final class PinchRecognizer: UIGestureRecognizer {
    private var tracker = PinchTracker()
    private var fingers: Set<UITouch> = []

    init() {
        super.init(target: nil, action: nil)
        cancelsTouchesInView = true
        delaysTouchesBegan = false
        delaysTouchesEnded = false
    }

    /// Przewijanie i stuknięcia nie przerywają obserwacji.
    override func canBePrevented(by preventingGestureRecognizer: UIGestureRecognizer) -> Bool { false }

    override func reset() {
        super.reset()
        tracker = PinchTracker()
        fingers = []
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        guard GestureControl.shared.allowsWindowPinch else {
            state = .failed
            return
        }
        fingers.formUnion(touches)
        update(event)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) { update(event) }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        fingers.subtract(touches)
        update(event)
        if fingers.isEmpty, state == .possible { state = .failed }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        if state == .possible { state = .failed }
    }

    private func update(_ event: UIEvent) {
        guard state == .possible, let pinch = tracker.update(fingers.map { $0.location(in: nil) }, time: event.timestamp) else { return }
        // Więcej palców niż dwa działa tylko na panelu.
        state = pinch.fingers == 2 && GestureControl.shared.pinchedInWindow(pinch) ? .recognized : .failed
    }
}
