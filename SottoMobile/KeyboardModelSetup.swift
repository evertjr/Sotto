import SwiftUI
import UIKit

/// Opens Sotto's keyboard for a moment after a download, so the first dictation doesn't have to wait.
///
/// The first time a model loads, iOS compiles it for the device, which takes several seconds. It keeps
/// the result for each process separately, so the app can't do this for the keyboard.
struct KeyboardModelSetup: View {
    @AppStorage(SharedSettings.Keys.speechModel, store: SharedSettings.defaults) private var pickedModel: LocalModel?
    @Environment(ModelDownloads.self) private var downloads

    var body: some View {
        if let pickedModel, downloads[pickedModel].state == .ready {
            ModelSetup(model: pickedModel)
                .id(pickedModel)
        }
    }
}

private struct ModelSetup: View {
    /// Large models can take this long. The keyboard continues the next time it opens.
    private static let patience: TimeInterval = 3 * 60

    @Environment(SetupStatus.self) private var status
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(SharedSettings.Keys.keyboardHasFullAccess, store: SharedSettings.defaults) private var hasFullAccess = false
    /// Written by the keyboard once it has seen the model, and removed by every new download and by picking the model again.
    @AppStorage private var keyboardStatus: LocalModel.KeyboardStatus?
    @State private var isOpen = false
    @State private var isTyping = false

    init(model: LocalModel) {
        _keyboardStatus = AppStorage(SharedSettings.Keys.keyboardStatus(of: model), store: SharedSettings.defaults)
    }

    var body: some View {
        SottoKeyboardOpener(isOpen: isOpen) { isOpen = false }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
                isTyping = !isOpen
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidHideNotification)) { _ in
                isTyping = false
            }
            .task(id: isNeeded) {
                guard isNeeded else { return }
                isOpen = true
            }
            .task(id: isOpen) {
                guard isOpen else { return }
                try? await Task.sleep(for: .seconds(Self.patience))
                isOpen = false
            }
            .onChange(of: keyboardStatus) {
                guard let keyboardStatus, keyboardStatus != .preparing else { return }
                isOpen = false
            }
            .onChange(of: scenePhase) {
                guard scenePhase == .background else { return }
                isOpen = false
            }
    }

    /// Never while someone is typing. The keyboard then does this the next time it opens.
    private var isNeeded: Bool {
        scenePhase == .active && status.isKeyboardAdded && hasFullAccess && keyboardStatus == nil && !isTyping
    }
}
