// RootView — Web keyboard avoidance via obscured insets.
import UIKit

@MainActor
extension BrowserRootViewController {
    func observeKeyboardChanges() {
        guard keyboardObserverTokens.isEmpty else { return }
        let center = NotificationCenter.default
        let willShow = center.addObserver(
            forName: UIResponder.keyboardWillShowNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            let name = note.name
            let frame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect
            let duration = note.userInfo?[UIResponder.keyboardAnimationDurationUserInfoKey] as? Double ?? 0
            let curve = note.userInfo?[UIResponder.keyboardAnimationCurveUserInfoKey] as? UInt ?? 0
            Task { @MainActor [weak self, name, frame, duration, curve] in
                self?.handleKeyboardNotification(name: name, frame: frame, duration: duration, curve: curve)
            }
        }
        let willHide = center.addObserver(
            forName: UIResponder.keyboardWillHideNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            let name = note.name
            let frame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect
            let duration = note.userInfo?[UIResponder.keyboardAnimationDurationUserInfoKey] as? Double ?? 0
            let curve = note.userInfo?[UIResponder.keyboardAnimationCurveUserInfoKey] as? UInt ?? 0
            Task { @MainActor [weak self, name, frame, duration, curve] in
                self?.handleKeyboardNotification(name: name, frame: frame, duration: duration, curve: curve)
            }
        }
        let willChange = center.addObserver(
            forName: UIResponder.keyboardWillChangeFrameNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            let name = note.name
            let frame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect
            let duration = note.userInfo?[UIResponder.keyboardAnimationDurationUserInfoKey] as? Double ?? 0
            let curve = note.userInfo?[UIResponder.keyboardAnimationCurveUserInfoKey] as? UInt ?? 0
            Task { @MainActor [weak self, name, frame, duration, curve] in
                self?.handleKeyboardNotification(name: name, frame: frame, duration: duration, curve: curve)
            }
        }
        keyboardObserverTokens = [willShow, willHide, willChange]
    }

    func handleKeyboardNotification(_ note: Notification) {
        handleKeyboardNotification(
            name: note.name,
            frame: note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect,
            duration: note.userInfo?[UIResponder.keyboardAnimationDurationUserInfoKey] as? Double ?? 0,
            curve: note.userInfo?[UIResponder.keyboardAnimationCurveUserInfoKey] as? UInt ?? 0
        )
    }

    func handleKeyboardNotification(name: Notification.Name, frame: CGRect?, duration: Double, curve: UInt) {
        guard isViewLoaded else { return }
        var overlap: CGFloat = 0
        if name != UIResponder.keyboardWillHideNotification,
           let frame
        {
            let inView = view.convert(frame, from: nil)
            overlap = Self.keyboardOverlapHeight(keyboardFrameInView: inView, bounds: view.bounds)
        }
        keyboardOverlap = overlap
        let options = UIView.AnimationOptions(rawValue: curve << 16)
        if duration > 0 {
            UIView.animate(withDuration: duration, delay: 0, options: options) { [weak self] in
                self?.applyContentInsets()
            }
        } else {
            applyContentInsets()
        }
    }
}
