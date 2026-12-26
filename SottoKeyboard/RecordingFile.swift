import AVFAudio
import Foundation

/// A dictation's audio, written to a temporary file as it arrives so it doesn't fill the keyboard's memory.
final class RecordingFile {
    let url: URL
    private(set) var duration: TimeInterval = 0
    private let file: AVAudioFile

    /// - Parameter sampleRate: the rate of the 16-bit mono samples that `append` receives.
    init(sampleRate: Double) throws {
        url = FileManager.default.temporaryDirectory.appending(path: "dictation-\(UUID().uuidString).wav")
        file = try AVAudioFile(
            forWriting: url,
            settings: [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: sampleRate,
                AVNumberOfChannelsKey: 1,
                AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsFloatKey: false,
                AVLinearPCMIsBigEndianKey: false,
            ],
            commonFormat: .pcmFormatInt16,
            interleaved: true
        )
    }

    func append(_ samples: Data) throws {
        let frameCount = samples.count / MemoryLayout<Int16>.size
        guard frameCount > 0,
              let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(frameCount)),
              let channel = buffer.int16ChannelData?[0] else { return }

        _ = samples.copyBytes(to: UnsafeMutableBufferPointer(start: channel, count: frameCount))
        buffer.frameLength = AVAudioFrameCount(frameCount)
        try file.write(from: buffer)
        duration += Double(frameCount) / file.processingFormat.sampleRate
    }

    /// Finishes the file so it can be read.
    func close() {
        file.close()
    }

    func delete() {
        file.close()
        try? FileManager.default.removeItem(at: url)
    }
}
