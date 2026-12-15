#if os(macOS)
import AVFoundation
import CoreMedia
import Foundation

public enum AudioConversionError: Error, LocalizedError {
    case missingFormat
    case bufferAllocationFailed
    case conversionFailed(String)
    case noOutput

    public var errorDescription: String? {
        switch self {
        case .missingFormat:
            return "Audio sample buffer has no format"
        case .bufferAllocationFailed:
            return "Unable to allocate audio buffer"
        case .conversionFailed(let message):
            return "Audio conversion failed: \(message)"
        case .noOutput:
            return "Audio converter produced no output"
        }
    }
}

public final class AudioPCM16Encoder {
    private let targetFormat: AVAudioFormat
    private var converter: AVAudioConverter?
    private var sourceFormat: AVAudioFormat?

    public init() {
        self.targetFormat = AVAudioFormat(
            commonFormat: .pcmFormatInt16,
            sampleRate: 48_000,
            channels: 2,
            interleaved: true
        )!
    }

    public func encode(_ sampleBuffer: CMSampleBuffer) throws -> Data {
        guard let formatDescription = CMSampleBufferGetFormatDescription(sampleBuffer),
              let streamDescription = CMAudioFormatDescriptionGetStreamBasicDescription(formatDescription),
              let source = AVAudioFormat(streamDescription: streamDescription) else {
            throw AudioConversionError.missingFormat
        }

        if converter == nil || sourceFormat?.isEqual(source) != true {
            guard let newConverter = AVAudioConverter(from: source, to: targetFormat) else {
                throw AudioConversionError.conversionFailed("Unsupported source format")
            }
            converter = newConverter
            sourceFormat = source
        }

        let frameCount = CMSampleBufferGetNumSamples(sampleBuffer)
        guard frameCount > 0 else { return Data() }

        guard let inputBuffer = AVAudioPCMBuffer(
            pcmFormat: source,
            frameCapacity: AVAudioFrameCount(frameCount)
        ) else {
            throw AudioConversionError.bufferAllocationFailed
        }
        inputBuffer.frameLength = AVAudioFrameCount(frameCount)

        let copyStatus = CMSampleBufferCopyPCMDataIntoAudioBufferList(
            sampleBuffer,
            at: 0,
            frameCount: Int32(frameCount),
            into: inputBuffer.mutableAudioBufferList
        )
        guard copyStatus == noErr else {
            throw AudioConversionError.conversionFailed("PCM copy failed (\(copyStatus))")
        }

        let ratio = targetFormat.sampleRate / source.sampleRate
        let capacity = AVAudioFrameCount(Double(frameCount) * ratio) + 4
        guard let outputBuffer = AVAudioPCMBuffer(
            pcmFormat: targetFormat,
            frameCapacity: capacity
        ) else {
            throw AudioConversionError.bufferAllocationFailed
        }

        var providedInput = false
        var conversionError: NSError?
        let status = converter?.convert(to: outputBuffer, error: &conversionError) { _, outStatus in
            if providedInput {
                outStatus.pointee = .noDataNow
                return nil
            }
            providedInput = true
            outStatus.pointee = .haveData
            return inputBuffer
        }

        if let conversionError {
            throw AudioConversionError.conversionFailed(conversionError.localizedDescription)
        }
        guard status != .error else {
            throw AudioConversionError.conversionFailed("Converter returned error")
        }
        guard outputBuffer.frameLength > 0 else {
            throw AudioConversionError.noOutput
        }

        let buffers = UnsafeMutableAudioBufferListPointer(outputBuffer.mutableAudioBufferList)
        var data = Data()
        for buffer in buffers {
            if let pointer = buffer.mData {
                data.append(Data(bytes: pointer, count: Int(buffer.mDataByteSize)))
            }
        }
        return data
    }
}
#endif
