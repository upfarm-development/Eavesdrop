import SwiftUI
import UIKit

/// Puts the swipe-from-the-left-edge back gesture back.
struct InteractivePopEnabler: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> UIViewController { Enabler() }
    func updateUIViewController(_ controller: UIViewController, context: Context) {}

    private final class Enabler: UIViewController, UIGestureRecognizerDelegate {
        override func didMove(toParent parent: UIViewController?) {
            super.didMove(toParent: parent)
            claim()
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            claim()
        }

        /// Re-applied on appear as well as on insertion: pushing a screen that
        /// hides the bar switches the recogniser off again on the way in, so
        /// setting it once at build time does not survive the first push.
        private func claim() {
            guard let gesture = navigationController?.interactivePopGestureRecognizer else { return }
            gesture.isEnabled = true
            gesture.delegate = self
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            // Only when there is a screen underneath. Without this the gesture
            // fires at the root of the stack and leaves the navigation
            // controller in a state it cannot draw its way out of.
            guard let nav = navigationController else { return false }
            return nav.viewControllers.count > 1 && nav.transitionCoordinator == nil
        }

        /// Alone, never alongside another recogniser. The app's own horizontal
        /// swipe — the one that reveals Remove on a row — starts anywhere, and
        /// the two running together would fight over the same finger.
        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
        ) -> Bool {
            false
        }
    }
}

extension View {
    /// Applied to the content of a `NavigationStack`, where a UIKit view can
    /// still see the navigation controller it is inside.
    func interactivePopEnabled() -> some View {
        background {
            InteractivePopEnabler()
                .frame(width: 0, height: 0)
                .accessibilityHidden(true)
        }
    }
}
