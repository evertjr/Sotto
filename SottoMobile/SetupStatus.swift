import AVFAudio
import Foundation
import Observation

/// What iOS lets Sotto do, as last seen. Everything here can change in Settings.
@Observable
final class SetupStatus {
    private(set) var microphone = AVAudioApplication.shared.recordPermission
    private(set) var isKeyboardAdded = SetupStatus.findKeyboard()

    /// Call when the app becomes active, in case something changed in Settings.
    func refresh() {
        microphone = AVAudioApplication.shared.recordPermission
        isKeyboardAdded = Self.findKeyboard()
    }

    func requestMicrophone() async {
        _ = await AVAudioApplication.requestRecordPermission()
        refresh()
    }

    /// iOS has no API for this, but it shares the list of keyboards with every app.
    private static func findKeyboard() -> Bool {
        guard let app = Bundle.main.bundleIdentifier,
              let keyboards = UserDefaults.standard.stringArray(forKey: "AppleKeyboards") else { return false }
        return keyboards.contains("\(app).Keyboard")
    }
}
