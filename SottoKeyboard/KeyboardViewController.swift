import SottoKit
import SwiftUI
import UIKit

/// What iOS tells the keyboard about itself.
@Observable
final class KeyboardTraits {
    var hasFullAccess = false
    /// Whether the keyboard has to show its own globe key. Most iPhones show one below it.
    var needsGlobeKey = false
}

final class KeyboardViewController: UIInputViewController {
    private let session = DictationSession()
    private let traits = KeyboardTraits()

    /// Swaps in an input view that can click, with the same setup as the one iOS made.
    override func loadView() {
        super.loadView()
        guard let original = inputView else { return }
        let clicking = ClickingInputView(frame: original.frame, inputViewStyle: original.inputViewStyle)
        clicking.allowsSelfSizing = original.allowsSelfSizing
        clicking.autoresizingMask = original.autoresizingMask
        clicking.translatesAutoresizingMaskIntoConstraints = original.translatesAutoresizingMaskIntoConstraints
        inputView = clicking
        view = clicking
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        session.onText = { [weak self] text in
            self?.insert(text)
        }
        embedKeyboard()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        traits.hasFullAccess = hasFullAccess
        guard hasFullAccess else { return }
        SharedSettings.defaults.set(true, forKey: SharedSettings.Keys.keyboardHasFullAccess)
        WebMicrophone.shared.attach(to: view)
    }

    /// Loads the model once the keyboard is on screen, so it doesn't delay it.
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard traits.hasFullAccess else { return }
        KeyboardModel.shared.warmUp()
    }

    override func didReceiveMemoryWarning() {
        super.didReceiveMemoryWarning()
        KeyboardModel.shared.handleMemoryWarning()
    }

    override func viewWillLayoutSubviews() {
        super.viewWillLayoutSubviews()
        guard traits.needsGlobeKey != needsInputModeSwitchKey else { return }
        traits.needsGlobeKey = needsInputModeSwitchKey
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        guard traits.hasFullAccess else { return }
        session.cancel()
        KeyboardModel.shared.keyboardWillClose()
        WebMicrophone.shared.detach(from: view)
    }

    private func embedKeyboard() {
        let keyboard = KeyboardView(session: session, traits: traits) { [weak self] key in
            self?.press(key)
        }
        let host = UIHostingController(rootView: keyboard)
        host.view.backgroundColor = .clear
        host.view.translatesAutoresizingMaskIntoConstraints = false
        addChild(host)
        view.addSubview(host.view)
        host.didMove(toParent: self)

        // iOS adds its own height while the keyboard opens, so this one can't be required.
        let height = view.heightAnchor.constraint(equalToConstant: KeyboardView.height)
        height.priority = UILayoutPriority(999)
        NSLayoutConstraint.activate([
            height,
            host.view.topAnchor.constraint(equalTo: view.topAnchor),
            host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])
    }

    private func press(_ key: KeyboardKey) {
        UIDevice.current.playInputClick()
        switch key {
        case .punctuation(let mark): textDocumentProxy.insertText(mark.rawValue)
        case .space: textDocumentProxy.insertText(" ")
        case .return: textDocumentProxy.insertText("\n")
        case .delete: textDocumentProxy.deleteBackward()
        case .globe: advanceToNextInputMode()
        }
    }

    private func insert(_ text: String) {
        let context = textDocumentProxy.documentContextBeforeInput
        textDocumentProxy.insertText(DictationSpacing.joined(text, after: context))
        SharedSettings.defaults.set(Date().timeIntervalSinceReferenceDate, forKey: SharedSettings.Keys.lastDictation)
        UIAccessibility.post(notification: .announcement, argument: text)
    }
}

/// iOS only plays key clicks for an input view that asks for them.
private final class ClickingInputView: UIInputView, UIInputViewAudioFeedback {
    var enableInputClicksWhenVisible: Bool { true }
}
