import BackgroundTasks
import Foundation
import os

private let logger = Logger(subsystem: "com.sotto.app", category: "BackgroundActivity")

/// Keeps the app running for a download after someone leaves it, while iOS shows the progress.
/// iOS may refuse, for example in the simulator. The download then only runs while the app is open.
final class BackgroundActivity {
    private let onStart: () -> Void
    private let onStop: () -> Void
    private var task: BGContinuedProcessingTask?
    private var fraction = 0.0
    private var isFinished = false

    private static let progressUnits: Int64 = 1_000

    /// Has to start while the app is open, in response to a tap.
    /// - Parameters:
    ///   - onStart: iOS agreed, so the app can be left.
    ///   - onStop: iOS ended it early, or someone did from the progress iOS shows.
    init(title: String, onStart: @escaping () -> Void, onStop: @escaping () -> Void) {
        self.onStart = onStart
        self.onStop = onStop

        // iOS closes an app that registers the same identifier twice.
        let identifier = "\(Bundle.main.bundleIdentifier ?? "").download.\(UUID().uuidString)"
        let isRegistered = BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: .main) { [weak self] task in
            MainActor.assumeIsolated {
                guard let self, let task = task as? BGContinuedProcessingTask else {
                    task.setTaskCompleted(success: false)
                    return
                }
                self.run(task)
            }
        }
        guard isRegistered else {
            logger.error("iOS didn't accept the background activity's identifier")
            return
        }
        do {
            let request = BGContinuedProcessingTaskRequest(identifier: identifier, title: title, subtitle: "")
            try BGTaskScheduler.shared.submit(request)
        } catch {
            logger.warning("No background activity: \(error.localizedDescription)")
        }
    }

    /// - Parameter fraction: how much is done, from 0 to 1.
    func update(_ fraction: Double) {
        self.fraction = fraction
        task?.progress.completedUnitCount = Int64(fraction * Double(Self.progressUnits))
    }

    func follow(_ progress: Progress) {
        Task { [weak self] in
            while let self, !self.isFinished {
                self.update(progress.fractionCompleted)
                try? await Task.sleep(for: .milliseconds(500))
            }
        }
    }

    func finish(success: Bool) {
        guard !isFinished else { return }
        isFinished = true
        task?.setTaskCompleted(success: success)
        task = nil
    }

    private func run(_ task: BGContinuedProcessingTask) {
        guard !isFinished else {
            task.setTaskCompleted(success: true)
            return
        }
        self.task = task
        task.progress.totalUnitCount = Self.progressUnits
        update(fraction)
        task.expirationHandler = { [weak self] in
            Task { @MainActor [weak self] in self?.stop() }
        }
        onStart()
    }

    private func stop() {
        guard !isFinished else { return }
        onStop()
        finish(success: false)
    }
}
