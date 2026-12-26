import Foundation
import Observation
import SwiftUI
import UIKit
import os

private let logger = Logger(subsystem: "com.sotto.app", category: "ModelDownload")

/// Every model's download.
@Observable
final class ModelDownloads {
    @ObservationIgnored private let downloads = Dictionary(
        uniqueKeysWithValues: LocalModel.allCases.map { ($0, ModelDownload(model: $0)) }
    )
    /// Becomes the model in use once it's downloaded. Until then, the current one stays.
    /// Saved, because iOS can close the app halfway through a download.
    private var nextModel: LocalModel? {
        get { UserDefaults.standard.string(forKey: Self.nextModelKey).flatMap(LocalModel.init) }
        set { UserDefaults.standard.set(newValue?.rawValue, forKey: Self.nextModelKey) }
    }
    private static let nextModelKey = "nextSpeechModel"

    init() {
        for download in downloads.values {
            download.onReady = { [weak self] model in
                guard self?.nextModel == model else { return }
                self?.use(model)
            }
        }
    }

    /// The ones running, or stopped halfway.
    var unfinished: [ModelDownload] {
        LocalModel.allCases.map { self[$0] }.filter { $0.isDownloading || $0.state == .failed }
    }

    /// Continues the download that was running when iOS closed the app.
    func resume() {
        guard let nextModel, self[nextModel].state == .notDownloaded else { return }
        use(nextModel)
    }

    /// Picks the model for dictations, downloading it first if needed. `nil` picks Apple's speech recognition.
    func use(_ model: LocalModel?) {
        guard let model else {
            nextModel = nil
            SharedSettings.defaults.set(SharedSettings.appleModel, forKey: SharedSettings.Keys.speechModel)
            return
        }
        guard self[model].state == .ready else {
            nextModel = model
            self[model].start()
            return
        }
        nextModel = nil
        if SharedSettings.keyboardStatus(of: model) != .ready {
            // Picking it again gives it another try.
            self[model].clearKeyboardStatus()
        }
        SharedSettings.defaults.set(model.rawValue, forKey: SharedSettings.Keys.speechModel)
    }

    func cancel(_ model: LocalModel) {
        self[model].cancel()
        if nextModel == model {
            nextModel = nil
        }
    }

    func delete(_ model: LocalModel) {
        self[model].delete()
        if SharedSettings.speechModel == model {
            use(nil)
        }
    }

    subscript(model: LocalModel) -> ModelDownload {
        guard let download = downloads[model] else { preconditionFailure("Every model has a download") }
        return download
    }
}

/// One model's download, and whether it's on this device.
@Observable
final class ModelDownload: Identifiable {
    enum State: Equatable {
        case notDownloaded
        /// How much is done, from 0 to 1.
        case downloading(Double)
        case ready
        case notEnoughSpace
        case failed
    }

    let model: LocalModel
    fileprivate var onReady: (LocalModel) -> Void = { _ in }
    private(set) var state: State

    /// Whether the download continues after leaving the app.
    private(set) var continuesInBackground = false

    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var activity: BackgroundActivity?

    /// How many are running. The screen stays on meanwhile, in case iOS doesn't let them continue once it locks.
    private static var runningCount = 0 {
        didSet { UIApplication.shared.isIdleTimerDisabled = runningCount > 0 }
    }

    init(model: LocalModel) {
        self.model = model
        state = model.isDownloaded ? .ready : .notDownloaded
    }

    var isDownloading: Bool {
        if case .downloading = state { return true }
        return false
    }

    var downloadingMessage: LocalizedStringKey {
        continuesInBackground
            ? "Downloading \(model.name). You can leave Sotto meanwhile."
            : "Downloading \(model.name). Keep Sotto open."
    }

    fileprivate func start() {
        guard !isDownloading else { return }
        guard model.hasFreeSpace else {
            state = .notEnoughSpace
            return
        }
        clearKeyboardStatus()
        state = .downloading(0)
        beginActivity()
        task = Task { [cleanup = task] in
            await cleanup?.value
            await download()
        }
    }

    /// Stops the download and removes what's already here. One that fails keeps it, to continue from there.
    fileprivate func cancel() {
        guard isDownloading else { return }
        task?.cancel()
        endActivity(success: false)
        state = .notDownloaded
        task = Task { [model, download = task] in
            await download?.value
            try? model.delete()
        }
    }

    fileprivate func delete() {
        do {
            try model.delete()
            clearKeyboardStatus()
            state = .notDownloaded
        } catch {
            logger.error("Couldn't delete \(self.model.name): \(error.localizedDescription)")
        }
    }

    private func download() async {
        guard !Task.isCancelled else { return }
        Self.runningCount += 1
        defer { Self.runningCount -= 1 }
        do {
            try await model.download { [weak self] fraction in
                Task { @MainActor [weak self] in self?.update(fraction) }
            }
            guard !Task.isCancelled else { return }
            endActivity(success: true)
            state = .ready
            onReady(model)
            LocalModel.announceDownload()
        } catch {
            guard !Task.isCancelled else { return }
            logger.error("\(self.model.name) download failed: \(error.localizedDescription)")
            endActivity(success: false)
            state = .failed
        }
    }

    /// Updates can arrive late and out of order.
    private func update(_ fraction: Double) {
        guard case .downloading(let current) = state, fraction > current else { return }
        state = .downloading(fraction)
        activity?.update(fraction)
    }

    private func beginActivity() {
        activity = BackgroundActivity(title: String(localized: "Downloading \(model.name)")) { [weak self] in
            self?.continuesInBackground = true
        } onStop: { [weak self] in
            self?.interrupt()
        }
    }

    private func endActivity(success: Bool) {
        activity?.finish(success: success)
        activity = nil
        continuesInBackground = false
    }

    /// Stops the download but keeps what's already here, to continue from there.
    private func interrupt() {
        guard isDownloading else { return }
        task?.cancel()
        endActivity(success: false)
        state = .failed
    }

    fileprivate func clearKeyboardStatus() {
        SharedSettings.defaults.removeObject(forKey: SharedSettings.Keys.keyboardStatus(of: model))
    }
}
