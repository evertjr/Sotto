import CoreML
import Darwin
import Foundation
import Observation
import os

nonisolated private let logger = Logger(subsystem: "com.sotto.app", category: "KeyboardModel")

/// Runs the picked model inside the keyboard. Their weights live on the Neural Engine, which iOS doesn't count
/// against the keyboard, but loading and transcribing still need memory the keyboard may not have.
/// Whenever it can't run, `transcribe` returns `nil` and Apple's speech recognition takes over. `status` says why,
/// and the dictation bar shows it, so nobody takes Apple's text for the model's.
///
/// The memory limits and the way loads are guarded come from Hex (see `THIRD_PARTY_NOTICES.md`).
@Observable
final class KeyboardModel {
    /// One per process. iOS reuses the process, so the model stays loaded between keyboards.
    static let shared = KeyboardModel()

    /// How the picked model is doing, or `nil` when that's Apple's speech recognition.
    private(set) var status: (model: LocalModel, value: LocalModel.KeyboardStatus)?

    /// What was missing, when `status` is `notEnoughMemory`.
    private(set) var shortage: MemoryShortage?

    /// Longer recordings go to Apple's speech recognition, which reads them bit by bit.
    static let maximumDuration: TimeInterval = 90

    private var loaded: (model: LocalModel, engine: LoadedModel)?
    private var loading: Task<Void, Never>?
    private var failedModel: LocalModel?
    private var isTranscribing = false
    private var releasesAfterTranscribing = false
    private let interruptions = InterruptionGuard()

    private init() {
        // The keyboard may already be open when the app finishes a download.
        LocalModel.onDownload { [weak self] in self?.warmUp() }
    }

    /// Loads the model in the background, if it's downloaded and there's room for it.
    func warmUp() {
        guard let model = LocalModel.inUse else {
            status = nil
            release()
            return
        }
        if loaded?.model == model, status?.value != .ready {
            // What went wrong with one recording says nothing about the next.
            report(.ready, for: model)
        }
        guard loading == nil else {
            interruptions.resume()
            return
        }
        if SharedSettings.keyboardStatus(of: model) == nil {
            // It was just downloaded, or picked again to give it another try.
            interruptions.forget(model)
            failedModel = nil
        }
        guard loaded?.model != model, failedModel != model, !isTranscribing else { return }
        // Another model was picked in the app.
        release()
        guard !interruptions.isSetAside(model) else {
            report(.closedByIOS, for: model)
            return
        }
        guard Self.hasNeuralEngine else {
            failedModel = model
            report(.failed, for: model)
            return
        }

        report(.preparing, for: model)
        loading = Task {
            await load(model)
            loading = nil
            // Another one may have been picked meanwhile.
            if LocalModel.inUse != model {
                warmUp()
            }
        }
    }

    /// Waits for a load that's already running.
    func finishLoading() async {
        await loading?.value
    }

    /// The text spoken in `recording`, empty if nobody spoke, or `nil` when Apple's speech recognition should do it instead.
    func transcribe(_ recording: URL, duration: TimeInterval) async -> String? {
        guard let loaded, loaded.model == LocalModel.inUse, !isTranscribing else { return nil }
        guard duration <= Self.maximumDuration else {
            report(.tooLong, for: loaded.model)
            return nil
        }
        shortage = KeyboardMemory.current.shortageTranscribing(duration, with: loaded.model)
        guard shortage == nil else {
            report(.notEnoughMemory, for: loaded.model)
            return nil
        }

        isTranscribing = true
        interruptions.begin(loaded.model)
        defer {
            interruptions.end()
            isTranscribing = false
            if releasesAfterTranscribing {
                release()
            }
        }
        do {
            return try await loaded.engine.transcribe(
                recording,
                vocabulary: SharedSettings.vocabulary,
                language: SharedSettings.spokenLanguage
            )
        } catch {
            logger.error("\(loaded.model.name) couldn't transcribe: \(error.localizedDescription)")
            report(.failed, for: loaded.model)
            return nil
        }
    }

    /// iOS can end the process once the keyboard is closed, which says nothing about memory.
    func keyboardWillClose() {
        interruptions.pause()
    }

    /// iOS also warns when the whole device is busy, so the model only goes when the keyboard itself is short of memory.
    /// Loading and transcribing carry on: they only start with enough memory for all of it.
    func handleMemoryWarning() {
        logger.info("iOS warned about memory, \(KeyboardMemory.current.description)")
        guard let model = loaded?.model, !isTranscribing else { return }
        shortage = KeyboardMemory.current.shortageTranscribing(0, with: model)
        guard shortage != nil else { return }
        release()
        report(.notEnoughMemory, for: model)
    }

    /// Frees the model's memory, once it's done with the current recording.
    func release() {
        releasesAfterTranscribing = isTranscribing
        guard !isTranscribing, let engine = loaded?.engine else { return }
        loaded = nil
        Task { await engine.unload() }
    }

    private func load(_ model: LocalModel) async {
        guard await hasRoom(for: model) else {
            report(.notEnoughMemory, for: model)
            return
        }
        interruptions.begin(model)
        defer {
            interruptions.end()
        }
        do {
            let engine = try await model.load()
            shortage = KeyboardMemory.current.shortageTranscribing(0, with: model)
            guard shortage == nil else {
                await engine.unload()
                report(.notEnoughMemory, for: model)
                return
            }
            loaded = (model, engine)
            report(.ready, for: model)
        } catch {
            logger.error("\(model.name) didn't load: \(error.localizedDescription)")
            failedModel = model
            report(.failed, for: model)
        }
    }

    /// The memory of a model that was just unloaded takes a moment to come back.
    private func hasRoom(for model: LocalModel) async -> Bool {
        for _ in 0..<20 {
            shortage = KeyboardMemory.current.shortageLoading(model)
            if shortage == nil { return true }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return false
    }

    private func report(_ value: LocalModel.KeyboardStatus, for model: LocalModel) {
        status = (model, value)
        SharedSettings.defaults.set(value.rawValue, forKey: SharedSettings.Keys.keyboardStatus(of: model))
        logger.info("\(model.name) \(value.rawValue), \(KeyboardMemory.current.description)")
    }

    private static var hasNeuralEngine: Bool {
        #if targetEnvironment(simulator)
        // The simulator runs the model on the CPU instead, and has no memory limit.
        return true
        #else
        return MLModel.availableComputeDevices.contains { device in
            if case .neuralEngine = device { return true }
            return false
        }
        #endif
    }
}

// MARK: - Memory

/// In megabytes.
struct MemoryShortage {
    let needed: Int
    let available: Int
}

/// What the keyboard uses, and what iOS still lets it use.
nonisolated private struct KeyboardMemory: CustomStringConvertible {
    private static let megabyte = 1_048_576
    /// The least iOS has to allow in total: 91 MB while recording with the model loaded, plus
    /// what a transcription adds and a margin. Hex measured these with Parakeet on an iPhone 17 Pro.
    private static let requiredLimit = 131 * megabyte

    let used: Int
    let available: Int

    static var current: KeyboardMemory {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return KeyboardMemory(
            used: result == KERN_SUCCESS ? Int(info.phys_footprint) : 0,
            available: os_proc_available_memory()
        )
    }

    /// The simulator has no limit and reports 0.
    private var isUnlimited: Bool { available == 0 }

    func shortageLoading(_ model: LocalModel) -> MemoryShortage? {
        // A keyboard with a lower limit loads the model but can't record with it.
        shortage(needed: max(Self.needs(of: model).loading, Self.requiredLimit - used))
    }

    func shortageTranscribing(_ duration: TimeInterval, with model: LocalModel) -> MemoryShortage? {
        let needs = Self.needs(of: model)
        return shortage(needed: needs.transcribing + Int(duration * needs.secondOfAudio))
    }

    private func shortage(needed: Int) -> MemoryShortage? {
        guard !isUnlimited, available < needed else { return nil }
        return MemoryShortage(needed: needed / Self.megabyte, available: available / Self.megabyte)
    }

    /// Whisper's were measured on a Mac with Large Turbo: at most 65 MB to load it, then 25 MB for a short
    /// recording and 46 MB for 80 seconds. The others are Hex's, for Parakeet.
    private static func needs(of model: LocalModel) -> (loading: Int, transcribing: Int, secondOfAudio: Double) {
        switch model.family {
        case .whisper: (68 * megabyte, 28 * megabyte, 0.25 * Double(megabyte))
        case .parakeet, .cohere: (58 * megabyte, 24 * megabyte, 0.125 * Double(megabyte))
        }
    }

    var description: String {
        "using \(used / Self.megabyte) MB, \(available / Self.megabyte) MB available"
    }
}

// MARK: - Interruptions

/// Notices when iOS closed the keyboard while a model was working, most likely for using too much
/// memory. After twice in a row that model is left out for a day, so the keyboard doesn't keep closing.
private final class InterruptionGuard {
    private static let workingModelKey = "workingModel"
    private static let maximumCount = 2
    private static let setAsideDuration: TimeInterval = 24 * 60 * 60

    private let defaults = UserDefaults.standard
    private var current: LocalModel?

    /// Created once per process, so work still marked as running belongs to one that was closed.
    init() {
        guard let model = defaults.string(forKey: Self.workingModelKey).flatMap(LocalModel.init) else { return }
        defaults.removeObject(forKey: Self.workingModelKey)
        let count = defaults.integer(forKey: Self.countKey(model)) + 1
        guard count >= Self.maximumCount else {
            defaults.set(count, forKey: Self.countKey(model))
            return
        }
        defaults.set(0, forKey: Self.countKey(model))
        defaults.set(Date().addingTimeInterval(Self.setAsideDuration), forKey: Self.setAsideKey(model))
    }

    func isSetAside(_ model: LocalModel) -> Bool {
        guard let until = defaults.object(forKey: Self.setAsideKey(model)) as? Date else { return false }
        return until > Date()
    }

    func forget(_ model: LocalModel) {
        defaults.removeObject(forKey: Self.countKey(model))
        defaults.removeObject(forKey: Self.setAsideKey(model))
    }

    func begin(_ model: LocalModel) {
        current = model
        resume()
    }

    /// Stops counting what's running as interrupted if the process ends.
    func pause() {
        defaults.removeObject(forKey: Self.workingModelKey)
    }

    /// Undoes `pause`, if something is still running.
    func resume() {
        guard let current else { return }
        defaults.set(current.rawValue, forKey: Self.workingModelKey)
    }

    func end() {
        defaults.removeObject(forKey: Self.workingModelKey)
        if let current {
            defaults.set(0, forKey: Self.countKey(current))
        }
        current = nil
    }

    private static func countKey(_ model: LocalModel) -> String { "\(model.rawValue)Interruptions" }
    private static func setAsideKey(_ model: LocalModel) -> String { "\(model.rawValue)SetAsideUntil" }
}
