import SwiftUI
import UIKit

struct AboutView: View {
    private enum Links {
        static let repository = URL(string: "https://github.com/evertjr/Sotto")
        static let privacy = URL(string: "https://github.com/evertjr/Sotto/blob/main/PRIVACY.md")
    }

    @AppStorage(OnboardingView.isCompletedKey) private var isOnboardingCompleted = true

    var body: some View {
        Form {
            Section {
                VStack(spacing: 6) {
                    AppIcon()
                        .padding(.bottom, 6)
                    Text(verbatim: "Sotto")
                        .font(.title.bold())
                        .accessibilityAddTraits(.isHeader)
                    Text("Version \(Self.version)")
                        .foregroundStyle(.secondary)
                    Text("Made by [Evert Junior](https://github.com/evertjr)")
                        .foregroundStyle(.secondary)
                }
                .font(.subheadline)
                .frame(maxWidth: .infinity)
            }
            .listRowBackground(Color.clear)

            Section {
                if let repository = Links.repository {
                    Link(destination: repository) {
                        Label("Get Sotto for Mac", systemImage: "macbook")
                    }
                }
                if let privacy = Links.privacy {
                    Link(destination: privacy) {
                        Label("Privacy Policy", systemImage: "hand.raised")
                    }
                }
                Button {
                    isOnboardingCompleted = false
                } label: {
                    Label("Show Setup Guide", systemImage: "list.number")
                }
            } footer: {
                Text("Your voice and your text never leave this device. Sotto only goes online to download speech models.")
            }

            Section("Acknowledgements") {
                ForEach(Acknowledgement.all) { acknowledgement in
                    NavigationLink {
                        AcknowledgementView(acknowledgement: acknowledgement)
                    } label: {
                        Text(verbatim: acknowledgement.name)
                    }
                }
            }
        }
        .navigationTitle("About")
        .navigationBarTitleDisplayMode(.inline)
    }

    private static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
}

/// The icon iOS shows on the Home Screen. It's only reachable by the name Xcode gives its image file.
private struct AppIcon: View {
    var body: some View {
        if let icon = UIImage(named: "AppIcon60x60") {
            Image(uiImage: icon)
                .resizable()
                .frame(width: 88, height: 88)
                .clipShape(.rect(cornerRadius: 20, style: .continuous))
                .accessibilityHidden(true)
        }
    }
}

// MARK: - Acknowledgements

/// One section of THIRD_PARTY_NOTICES.md, which ships inside the app.
nonisolated private struct Acknowledgement: Identifiable {
    let name: String
    let paragraphs: [String]

    var id: String { name }

    static let all: [Acknowledgement] = {
        guard let url = Bundle.main.url(forResource: "THIRD_PARTY_NOTICES", withExtension: "md"),
              let notices = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        return notices.components(separatedBy: "\n## ").dropFirst().map(Acknowledgement.init(section:))
    }()

    private init(section: String) {
        let blocks = section.components(separatedBy: "\n\n")
        name = blocks[0].trimmingCharacters(in: .whitespacesAndNewlines)
        // Licenses are wrapped at 80 columns, too wide for an iPhone.
        paragraphs = blocks.dropFirst().map { block in
            block.split(separator: "\n")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .joined(separator: " ")
        }
    }
}

private struct AcknowledgementView: View {
    let acknowledgement: Acknowledgement

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                ForEach(Array(acknowledgement.paragraphs.enumerated()), id: \.offset) { _, paragraph in
                    Text(Self.formatted(paragraph))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .font(.footnote)
            .textSelection(.enabled)
            .padding()
        }
        .navigationTitle(Text(verbatim: acknowledgement.name))
        .navigationBarTitleDisplayMode(.inline)
    }

    private static func formatted(_ paragraph: String) -> AttributedString {
        // Only links and code. Numbered clauses have to keep their numbers.
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: paragraph, options: options)) ?? AttributedString(paragraph)
    }
}

#Preview {
    NavigationStack { AboutView() }
}
