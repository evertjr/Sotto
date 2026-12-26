import SwiftUI

/// Every speech model this device can run, to download, pick or delete.
struct ModelsView: View {
    @AppStorage(SharedSettings.Keys.speechModel, store: SharedSettings.defaults) private var pickedModel: LocalModel?
    @Environment(ModelDownloads.self) private var downloads

    var body: some View {
        Form {
            Section {
                ModelChoice(isPicked: pickedModel == nil) {
                    downloads.use(nil)
                } label: {
                    ModelLabel(name: "Apple", detail: "Built into your device. One language at a time.")
                }
            }
            ForEach(LocalModel.Family.allCases) { family in
                if !family.models.isEmpty {
                    Section {
                        ForEach(family.models) { model in
                            ModelRow(download: downloads[model], isPicked: pickedModel == model)
                        }
                    } header: {
                        Text(verbatim: family.rawValue)
                    }
                }
            }
        }
        .navigationTitle("Model")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct ModelRow: View {
    let download: ModelDownload
    let isPicked: Bool
    @Environment(ModelDownloads.self) private var downloads
    @State private var isConfirmingDelete = false

    private var model: LocalModel { download.model }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                if download.state == .ready {
                    ModelChoice(isPicked: isPicked) {
                        downloads.use(model)
                    } label: {
                        label
                    }
                } else {
                    label
                        .accessibilityElement(children: .combine)
                }
                accessory
            }
            DownloadControls(download: download)
        }
        .confirmationDialog("Delete \(model.name)?", isPresented: $isConfirmingDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { downloads.delete(model) }
        } message: {
            Text("To use it again, you'll have to download it again.")
        }
    }

    private var label: some View {
        ModelLabel(name: model.name, detail: detail, size: model.formattedSize)
    }

    private var detail: LocalizedStringKey {
        switch download.state {
        case .notEnoughSpace: "There isn't enough free space on this device."
        case .failed: "The download stopped. Tap Download to continue it."
        case .downloading: download.downloadingMessage
        case .notDownloaded, .ready: summary
        }
    }

    private var summary: LocalizedStringKey {
        switch model {
        case .parakeetUltra: "25 European languages, detected as you speak."
        case .parakeetV2: "English only."
        case .cohereNano: "14 languages, detected as you speak."
        case .whisperLargeTurbo: "99 languages. Uses your Vocabulary. The most accurate Whisper here."
        case .whisperSmall: "99 languages. Uses your Vocabulary. Smaller and less accurate."
        case .whisperBase, .whisperTiny: "99 languages. Uses your Vocabulary. Best for quick notes."
        }
    }

    @ViewBuilder
    private var accessory: some View {
        switch download.state {
        case .notDownloaded, .notEnoughSpace, .failed:
            Button("Download") { downloads.use(model) }
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
                .accessibilityLabel("Download \(model.name)")
        case .downloading:
            EmptyView()
        case .ready:
            Button("Delete \(model.name)", systemImage: "trash") { isConfirmingDelete = true }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .tint(.secondary)
                .frame(minWidth: 44, minHeight: 44)
        }
    }
}

private struct ModelChoice<Label: View>: View {
    let isPicked: Bool
    let action: () -> Void
    @ViewBuilder let label: Label

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                label
                Image(systemName: "checkmark")
                    .fontWeight(.semibold)
                    .foregroundStyle(.tint)
                    .opacity(isPicked ? 1 : 0)
                    .accessibilityHidden(true)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isPicked ? .isSelected : [])
        .sensoryFeedback(.selection, trigger: isPicked) { _, isPicked in isPicked }
    }
}

private struct ModelLabel: View {
    let name: String
    let detail: LocalizedStringKey
    var size: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: name)
            Group {
                Text(detail)
                if let size {
                    Text(verbatim: size)
                }
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
        }
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 4)
    }
}
