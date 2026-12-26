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

    case punctuation(Punctuation)
    case space
    case delete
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

            KeyButton(label: "Delete", width: 48) {
                onPress(.delete)
            } content: {
                Image(systemName: "delete.backward")
            }
            .buttonRepeatBehavior(.enabled)
        }
    }
}

// MARK: - Keys

private struct KeyButton<Content: View>: View {
    let label: LocalizedStringKey
    /// Fills the space that's left when there's no width.
    var width: CGFloat?
    let action: () -> Void
    @ViewBuilder let content: Content

    var body: some View {
        Button(action: action) {
            content
                .font(.title3)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .frame(maxWidth: width ?? .infinity, maxHeight: .infinity)
        }
        .buttonStyle(KeyButtonStyle())
        .accessibilityLabel(label)
        .accessibilityAddTraits(.isKeyboardKey)
    }
}

private struct KeyButtonStyle: ButtonStyle {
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
    }

    private func fill(isPressed: Bool) -> Color {
        if colorScheme == .dark {
            return .white.opacity(isPressed ? 0.32 : 0.18)
        }
        return .white.opacity(isPressed ? 0.45 : 1)
    }
}
