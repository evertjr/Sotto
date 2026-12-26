import SwiftUI

@main
struct SottoMobileApp: App {
    @AppStorage(OnboardingView.isCompletedKey) private var isOnboardingCompleted = false
    @Environment(\.scenePhase) private var scenePhase
    @State private var status = SetupStatus()
    @State private var appleModel = SpeechModel()
    @State private var downloads = ModelDownloads()

    init() {
        // Automatic used to pick Parakeet by itself, before there was a list of models. No released version did.
        guard SharedSettings.defaults.object(forKey: SharedSettings.Keys.speechModel) == nil,
              SharedSettings.detectsLanguage,
              LocalModel.parakeetUltra.isDownloaded else { return }
        SharedSettings.defaults.set(LocalModel.parakeetUltra.rawValue, forKey: SharedSettings.Keys.speechModel)
    }

    var body: some Scene {
        WindowGroup {
            Group {
                if isOnboardingCompleted {
                    SetupView()
                } else {
                    OnboardingView()
                }
            }
            .animation(.default, value: isOnboardingCompleted)
            .environment(status)
            .environment(appleModel)
            .environment(downloads)
            .onChange(of: scenePhase) {
                guard scenePhase == .active else { return }
                status.refresh()
                downloads.resume()
            }
        }
    }
}
