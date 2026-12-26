import AVFAudio
import SwiftUI

/// The first launch, one step at a time. About can show it again.
struct OnboardingView: View {
    enum Step: Int, CaseIterable {
        case welcome
        case microphone
        case keyboard
        case language
        case practice
    }

    static let isCompletedKey = "onboardingCompleted"
    private static let stepKey = "onboardingStep"

    @AppStorage(Self.isCompletedKey) private var isCompleted = false
    /// Saved because iOS closes the app when its permissions change in Settings.
    @AppStorage(Self.stepKey) private var step = Step.welcome
    @State private var isGoingBack = false
    @Environment(SetupStatus.self) private var status
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            OnboardingHeader(step: step, onBack: goBack)
            Group {
                switch step {
                case .welcome: WelcomeStep(onNext: goForward)
                case .microphone: MicrophoneStep(onNext: goForward)
                case .keyboard: KeyboardStep(isRevisit: isGoingBack, onNext: goForward)
                case .language: LanguageStep(onNext: goForward)
                case .practice: PracticeStep(onNext: goForward)
                }
            }
            .transition(reduceMotion ? .opacity : .push(from: .trailing))
        }
        .background(.black)
        // The wave draws with light, so it needs the dark.
        .environment(\.colorScheme, .dark)
        .preferredColorScheme(.dark)
        .onAppear(perform: skipFinishedStep)
    }

    /// Coming back after iOS closed the app in the middle of a step that's now done.
    /// The keyboard step checks for itself.
    private func skipFinishedStep() {
        guard step == .microphone, status.microphone == .granted else { return }
        goForward()
    }

    private func goForward() {
        isGoingBack = false
        // There's nothing to practice with until the keyboard is on.
        let isLast = step == .practice || (step == .language && !status.isKeyboardAdded)
        guard !isLast, let next = Step(rawValue: step.rawValue + 1) else {
            step = .welcome
            isCompleted = true
            return
        }
        withAnimation { step = next }
    }

    private func goBack() {
        guard let previous = Step(rawValue: step.rawValue - 1) else { return }
        isGoingBack = true
        withAnimation { step = previous }
    }
}

private struct OnboardingHeader: View {
    let step: OnboardingView.Step
    let onBack: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            ForEach(OnboardingView.Step.allCases, id: \.self) { other in
                Capsule()
                    .fill(.white.opacity(other == step ? 1 : 0.25))
                    .frame(width: other == step ? 20 : 6, height: 6)
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Step \(step.rawValue + 1) of \(OnboardingView.Step.allCases.count)")
        .frame(maxWidth: .infinity, minHeight: 44)
        .overlay(alignment: .leading) {
            if step != .welcome {
                Button("Back", systemImage: "chevron.backward", action: onBack)
                    .labelStyle(.iconOnly)
                    .font(.headline)
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .contentShape(.rect)
            }
        }
        .padding(.horizontal, 8)
    }
}

// MARK: - Page

/// One step: a picture, what it's about, and its buttons at the bottom.
struct OnboardingPage<Hero: View, Actions: View>: View {
    let title: LocalizedStringKey
    let message: LocalizedStringResource
    /// Puts a picture that only sets the mood above the title. Controls and instructions go below it.
    var isHeroFirst = false
    @ViewBuilder let hero: Hero
    @ViewBuilder let actions: Actions

    @AccessibilityFocusState private var isTitleFocused: Bool

    /// Keeps lines and buttons a comfortable size on iPad and an open iPhone Duo.
    private static var maxWidth: CGFloat { 480 }

    var body: some View {
        ScrollView {
            VStack(spacing: 28) {
                if isHeroFirst {
                    hero
                }
                VStack(spacing: 10) {
                    Text(title)
                        .font(.largeTitle.bold())
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityFocused($isTitleFocused)
                    Text(message)
                        .foregroundStyle(.secondary)
                }
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)
                if !isHeroFirst {
                    hero
                }
            }
            .padding(.vertical, 24)
            .frame(maxWidth: Self.maxWidth)
            .frame(maxWidth: .infinity)
        }
        .defaultScrollAnchor(.center, for: .alignment)
        .scrollBounceBehavior(.basedOnSize)
        .scrollDismissesKeyboard(.never)
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 4) { actions }
                .padding(.horizontal, 24)
                .padding(.top, 28)
                .padding(.bottom, 12)
                .frame(maxWidth: Self.maxWidth)
                .frame(maxWidth: .infinity)
                // Large text scrolls behind the buttons.
                .background {
                    LinearGradient(
                        stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.2)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .ignoresSafeArea()
                }
        }
        .onAppear { isTitleFocused = true }
    }
}

/// The button that moves a step forward.
struct OnboardingButton: View {
    let title: LocalizedStringKey
    let action: () -> Void

    init(_ title: LocalizedStringKey, action: @escaping () -> Void) {
        self.title = title
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.headline)
                .foregroundStyle(.black)
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .buttonBorderShape(.capsule)
        .controlSize(.large)
        .tint(.white)
    }
}

/// A quieter choice under an `OnboardingButton`.
struct OnboardingSecondaryButton: View {
    let title: LocalizedStringKey
    let action: () -> Void

    init(_ title: LocalizedStringKey, action: @escaping () -> Void) {
        self.title = title
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Text(title)
                .foregroundStyle(.white.opacity(0.7))
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}
