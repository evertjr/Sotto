import SwiftUI

enum KeyboardKey: Equatable {
    enum Punctuation: String, CaseIterable {
        case comma = ","
        case period = "."
        case questionMark = "?"
        case exclamationMark = "!"

        var accessibilityLabel: LocalizedStringKey {
            switch self {
            case .comma: "Comma"
            case .period: "Period"
            case .questionMark: "Question mark"
            case .exclamationMark: "Exclamation mark"
            }
        }
    }

    enum DeletionUnit {
        case letter
        case word
    }

    case punctuation(Punctuation)
    case space
    case delete
    /// Sent over and over while the delete key is held.
    case deleteMore(DeletionUnit)
    case `return`
    case globe
}

struct KeyboardView: View {
    /// The corners iOS gives the keyboard, measured on iOS 27.2. There's no API for them.
    static let cornerRadius: CGFloat = 26
    /// The space around and between the rows. It's the same on every side, so the bar's corners can
    /// follow the keyboard's.
    static let margin: CGFloat = 8
    private static let barHeight: CGFloat = 56
    private static let keyHeight: CGFloat = 44
    static let height = barHeight + keyHeight + margin * 3

    let session: DictationSession
    let traits: KeyboardTraits
    let onPress: (KeyboardKey) -> Void

    var body: some View {
        VStack(spacing: Self.margin) {
            DictationBar(session: session, hasFullAccess: traits.hasFullAccess)
                .frame(height: Self.barHeight)
            keys
                .frame(height: Self.keyHeight)
        }
        .padding(Self.margin)
        .frame(maxWidth: 600, maxHeight: .infinity)
        .frame(maxWidth: .infinity)
        // The keyboard's height is fixed, so text can only grow so far.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    private var keys: some View {
        HStack(spacing: 6) {
            if traits.needsGlobeKey {
                KeyButton(label: "Next keyboard", width: 40) {
                    onPress(.globe)
                } content: {
                    Image(systemName: "globe")
                }
            }

            ForEach(KeyboardKey.Punctuation.allCases, id: \.self) { mark in
                KeyButton(label: mark.accessibilityLabel, width: 34) {
                    onPress(.punctuation(mark))
                } content: {
                    Text(verbatim: mark.rawValue)
                }
            }

            KeyButton(label: "Space") {
                onPress(.space)
            } content: {
                Image(systemName: "space")
                    .foregroundStyle(.secondary)
            }

            KeyButton(label: "Return", width: 48) {
                onPress(.return)
            } content: {
                Image(systemName: "return")
            }

            DeleteKey(onPress: onPress)
        }
    }
}

// MARK: - Keys

private struct KeyButton<Content: View>: View {
    let label: LocalizedStringKey
    /// Fills the space that's left when there's no width.
    var width: CGFloat?
    let action: () -> Void
    var onPressingChanged: (Bool) -> Void = { _ in }
    @ViewBuilder let content: Content

    var body: some View {
        Button(action: action) {
            content
                .font(.title3)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .frame(maxWidth: width ?? .infinity, maxHeight: .infinity)
        }
        .buttonStyle(KeyButtonStyle(onPressingChanged: onPressingChanged))
        .accessibilityLabel(label)
        .accessibilityAddTraits(.isKeyboardKey)
    }
}

/// Deletes a letter as soon as it's touched. Holding it keeps deleting, like Apple's: letters first, then whole words.
private struct DeleteKey: View {
    private static let holdDelay = Duration.milliseconds(400)
    private static let letterInterval = Duration.milliseconds(70)
    private static let wordInterval = Duration.milliseconds(180)
    /// How many letters go one by one before it switches to words.
    private static let letterCount = 16

    let onPress: (KeyboardKey) -> Void
    @State private var isPressed = false
    /// Whether the touch already deleted something, so letting go doesn't do it again.
    @State private var hasDeleted = false

    var body: some View {
        KeyButton(label: "Delete", width: 48) {
            // VoiceOver can get here without a touch.
            guard !hasDeleted else { return }
            onPress(.delete)
        } onPressingChanged: { isPressed in
            self.isPressed = isPressed
            guard isPressed else { return }
            hasDeleted = true
            onPress(.delete)
        } content: {
            Image(systemName: "delete.backward")
        }
        .task(id: isPressed) {
            guard isPressed else {
                hasDeleted = false
                return
            }
            await deleteWhilePressed()
        }
    }

    private func deleteWhilePressed() async {
        do {
            try await Task.sleep(for: Self.holdDelay)
            for _ in 0..<Self.letterCount {
                onPress(.deleteMore(.letter))
                try await Task.sleep(for: Self.letterInterval)
            }
            while true {
                onPress(.deleteMore(.word))
                try await Task.sleep(for: Self.wordInterval)
            }
        } catch {
            // The key was let go.
        }
    }
}

private struct KeyButtonStyle: ButtonStyle {
    let onPressingChanged: (Bool) -> Void
    @Environment(\.colorScheme) private var colorScheme

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        configuration.label
            .background {
                shape
                    .fill(fill(isPressed: configuration.isPressed))
                    .shadow(color: .black.opacity(colorScheme == .dark ? 0 : 0.2), radius: 0, y: 1)
            }
            .contentShape(shape)
            .onChange(of: configuration.isPressed) { onPressingChanged(configuration.isPressed) }
    }

    private func fill(isPressed: Bool) -> Color {
        if colorScheme == .dark {
            return .white.opacity(isPressed ? 0.32 : 0.18)
        }
        return .white.opacity(isPressed ? 0.45 : 1)
    }
}
