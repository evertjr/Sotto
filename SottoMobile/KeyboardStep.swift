import SwiftUI
import UIKit

/// Turning on the keyboard and Full Access. It moves on by itself once both are on.
struct KeyboardStep: View {
    private enum Check {
        case idle
        case running
        case missingFullAccess
    }

    /// Someone came back to look at a step that was already done.
    let isRevisit: Bool
    let onNext: () -> Void
    @Environment(SetupStatus.self) private var status
    @Environment(\.scenePhase) private var scenePhase
    /// Written by the keyboard, the only one who can tell.
    @AppStorage(SharedSettings.Keys.keyboardHasFullAccess, store: SharedSettings.defaults) private var hasFullAccess = false
    @State private var check = Check.idle
    @State private var isSottoShowing = false

    var body: some View {
        OnboardingPage(title: title, message: message) {
            VStack(spacing: 14) {
                SettingsPicture(isKeyboardOn: check == .missingFullAccess)
                    .id(check == .missingFullAccess)
                // Settings sometimes opens on the page it was last on.
                Text("If Settings opens on another page, go to Apps, then Sotto.")
                Text("When both are on, come back to Sotto.")
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 24)
        } actions: {
            actions
        }
        .background {
            SottoKeyboardOpener(isOpen: check == .running)
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidShowNotification)) { _ in
            isSottoShowing = UITextInputMode.current?.isSotto == true
        }
        .task(id: needsCheck) {
            guard needsCheck else { return }
            await checkFullAccess()
        }
    }

    @ViewBuilder
    private var actions: some View {
        if check == .running {
            ProgressView("Checking…")
                .tint(.white)
                .frame(minHeight: 50)
        } else if isDone {
            OnboardingButton("Continue", action: onNext)
            SettingsButton()
                .buttonStyle(OnboardingLinkStyle(isProminent: false))
                .padding(.top, 6)
        } else {
            SettingsButton()
                .buttonStyle(OnboardingLinkStyle())
            OnboardingSecondaryButton("Not Now", action: onNext)
        }
    }

    private var title: LocalizedStringKey {
        check == .missingFullAccess ? "Allow Full Access" : "Turn on the keyboard"
    }

    private var message: LocalizedStringResource {
        guard check == .missingFullAccess else {
            return "In Settings, tap Keyboards, then turn on Sotto and Allow Full Access. Full Access lets the keyboard use the microphone."
        }
        return "Sotto's keyboard is on, but it can't use the microphone yet. In Settings, tap Keyboards, then turn on Allow Full Access."
    }

    private var isDone: Bool { status.isKeyboardAdded && hasFullAccess }

    /// Every time someone comes back from Settings.
    private var needsCheck: Bool {
        scenePhase == .active && status.isKeyboardAdded && !(isRevisit && hasFullAccess)
    }

    /// iOS doesn't tell the app about Full Access. So this brings up Sotto's keyboard for a moment,
    /// and the keyboard answers through `SharedSettings`, which it can only reach with Full Access.
    private func checkFullAccess() async {
        SharedSettings.defaults.set(false, forKey: SharedSettings.Keys.keyboardHasFullAccess)
        isSottoShowing = false
        check = .running

        // The keyboard takes a moment to start the first time.
        var checksLeft = 80
        while checksLeft > 0 {
            if SharedSettings.defaults.bool(forKey: SharedSettings.Keys.keyboardHasFullAccess) {
                check = .idle
                onNext()
                return
            }
            checksLeft = isSottoShowing ? min(checksLeft - 1, 40) : checksLeft - 1
            do {
                try await Task.sleep(for: .milliseconds(100))
            } catch {
                check = .idle
                return
            }
        }
        // With a hardware keyboard, Sotto's may not come up, and then there's no way to tell.
        check = isSottoShowing ? .missingFullAccess : .idle
    }
}

/// What to tap in Settings. The switches turn on one after the other.
private struct SettingsPicture: View {
    /// Sotto's own switch is already on, and only Full Access is missing.
    let isKeyboardOn: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 12) {
            row {
                Label("Keyboards", systemImage: "keyboard.fill")
                Spacer()
                Image(systemName: "chevron.forward")
                    .font(.footnote.bold())
                    .foregroundStyle(.secondary)
            }
            .background(.white.opacity(0.1), in: .rect(cornerRadius: 22, style: .continuous))

            if reduceMotion {
                switches(on: 2)
            } else {
                PhaseAnimator(isKeyboardOn ? [1, 2] : [0, 1, 2]) { count in
                    switches(on: count)
                } animation: { count in
                    // The last phase stays the longest.
                    .snappy.delay(count == (isKeyboardOn ? 1 : 0) ? 2.5 : 0.8)
                }
            }
        }
        .accessibilityHidden(true)
    }

    private func switches(on count: Int) -> some View {
        VStack(spacing: 0) {
            row {
                Text(verbatim: "Sotto")
                Spacer()
                SwitchPicture(isOn: count > 0)
            }
            Divider()
                .padding(.leading, 18)
            row {
                Text("Allow Full Access")
                Spacer()
                SwitchPicture(isOn: count > 1)
            }
        }
        .background(.white.opacity(0.1), in: .rect(cornerRadius: 22, style: .continuous))
    }

    private func row(@ViewBuilder content: () -> some View) -> some View {
        HStack { content() }
            .foregroundStyle(.white)
            .padding(.horizontal, 18)
            .frame(minHeight: 54)
    }
}

private struct SwitchPicture: View {
    let isOn: Bool

    var body: some View {
        Capsule()
            .fill(isOn ? AnyShapeStyle(.green) : AnyShapeStyle(.white.opacity(0.2)))
            .frame(width: 60, height: 28)
            .overlay(alignment: isOn ? .trailing : .leading) {
                Capsule()
                    .fill(.white)
                    .frame(width: 36, height: 24)
                    .padding(2)
            }
    }
}
