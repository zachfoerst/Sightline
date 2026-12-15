#if canImport(AVFoundation)
import AVFoundation
import Foundation
import SightlineProtocol

@MainActor
public final class AudioPlaybackController: ObservableObject {
    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private let format = AVAudioFormat(
        commonFormat: .pcmFormatInt16,
        sampleRate: 48_000,
        channels: 2,
        interleaved: true
    )!
    private var isRunning = false

    public init() {}

    public func start() throws {
        guard !isRunning else { return }

        #if os(iOS)
        let audioSession = AVAudioSession.sharedInstance()
        try audioSession.setCategory(.playback, mode: .default, options: [.mixWithOthers])
        try audioSession.setActive(true)
        #endif

        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: format)
        try engine.start()
        player.play()
        isRunning = true
    }

    public func stop() {
        guard isRunning else { return }
        player.stop()
        engine.stop()
        isRunning = false
        #if os(iOS)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        #endif
    }

    public func enqueue(_ frame: CapturedAudioFrame) {
        guard isRunning,
              frame.format == .pcmInt16Interleaved,
              frame.sampleRate == format.sampleRate,
              frame.channelCount == Int(format.channelCount) else {
            return
        }

        let bytesPerFrame = MemoryLayout<Int16>.size * frame.channelCount
        let frameCount = frame.payload.count / bytesPerFrame
        guard frameCount > 0,
              let buffer = AVAudioPCMBuffer(
                  pcmFormat: format,
                  frameCapacity: AVAudioFrameCount(frameCount)
              ) else {
            return
        }
        buffer.frameLength = AVAudioFrameCount(frameCount)

        let buffers = UnsafeMutableAudioBufferListPointer(buffer.mutableAudioBufferList)
        guard let destination = buffers.first?.mData else { return }
        frame.payload.withUnsafeBytes { raw in
            if let base = raw.baseAddress {
                memcpy(destination, base, min(frame.payload.count, Int(buffers[0].mDataByteSize)))
            }
        }
        player.scheduleBuffer(buffer, completionHandler: nil)
    }
}
#endif
