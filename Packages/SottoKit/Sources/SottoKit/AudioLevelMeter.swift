import Foundation

/// Turns raw loudness into the 0 to 1 level the waveform draws.
public enum AudioLevelMeter {
    private static let minimumDecibels: Float = -55
    private static let maximumDecibels: Float = -18

    public static func normalizedLevel(rms: Float) -> Float {
        guard rms > 0 else { return 0 }
        let decibels = 20 * log10(rms)
        guard decibels > minimumDecibels else { return 0 }
        let normalized = (decibels - minimumDecibels) / (maximumDecibels - minimumDecibels)
        return min(1, max(0, normalized))
    }
}
