import SwiftUI
import UIKit

/// Opens Sotto's keyboard without a visible text field, whichever keyboard was used last.
struct SottoKeyboardOpener: View {
    let isOpen: Bool
    /// Another field took over, or someone closed the keyboard.
    var onClose: () -> Void = {}

    var body: some View {
        SottoKeyboardField(isActive: isOpen, onClose: onClose)
            .frame(width: 1, height: 1)
            .opacity(0.01)
            .accessibilityHidden(true)
    }
}

private struct SottoKeyboardField: UIViewRepresentable {
    let isActive: Bool
    let onClose: () -> Void

    func makeUIView(context: Context) -> Field { Field() }

    func updateUIView(_ field: Field, context: Context) {
        field.onClose = onClose
        guard isActive != field.isFirstResponder else { return }
        // UIKit ignores this while SwiftUI is still updating the view.
        Task {
            if isActive {
                field.becomeFirstResponder()
            } else {
                field.resignFirstResponder()
            }
        }
    }

    final class Field: UITextField {
        var onClose: () -> Void = {}

        override var textInputMode: UITextInputMode? {
            UITextInputMode.activeInputModes.first(where: \.isSotto) ?? super.textInputMode
        }

        /// Keeps this choice of keyboard from changing the one iOS remembers for other fields.
        override var textInputContextIdentifier: String? { "sotto.keyboardOpener" }

        override func resignFirstResponder() -> Bool {
            let hasResigned = super.resignFirstResponder()
            if hasResigned {
                onClose()
            }
            return hasResigned
        }
    }
}
