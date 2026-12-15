import CoreMedia
import CoreVideo
import Foundation
import SightlineProtocol
import VideoToolbox

public final class HEVCDecoder: @unchecked Sendable {
    public typealias FrameHandler = @Sendable (CVPixelBuffer, CMTime) -> Void

    public var onFrame: FrameHandler?

    private var session: VTDecompressionSession?
    private var formatDescription: CMVideoFormatDescription?
    private var codec: VideoCodec?
    private let lock = NSLock()

    public init() {}

    deinit {
        invalidate()
    }

    public func invalidate() {
        lock.lock()
        defer { lock.unlock() }
        if let session {
            VTDecompressionSessionWaitForAsynchronousFrames(session)
            VTDecompressionSessionInvalidate(session)
        }
        session = nil
        formatDescription = nil
        codec = nil
    }

    public func reset() {
        invalidate()
    }

    public func decode(_ frame: EncodedVideoFrame) {
        lock.lock()
        defer { lock.unlock() }

        if frame.isKeyframe || session == nil || codec != frame.codec {
            guard let parameterSets = frame.parameterSets,
                  let description = VideoSampleBufferFactory.makeFormatDescription(
                      codec: frame.codec,
                      parameterSets: parameterSets
                  ) else {
                return
            }
            formatDescription = description
            codec = frame.codec
            createSession(formatDescription: description)
        }

        guard let session,
              let formatDescription,
              let sampleBuffer = VideoSampleBufferFactory.makeSampleBuffer(
                  frame: frame,
                  formatDescription: formatDescription
              ) else {
            return
        }

        var infoFlags = VTDecodeInfoFlags(rawValue: 0)
        _ = VTDecompressionSessionDecodeFrame(
            session,
            sampleBuffer: sampleBuffer,
            flags: VTDecodeFrameFlags(rawValue: 0),
            infoFlagsOut: &infoFlags
        ) { [weak self] status, _, imageBuffer, _, presentationTime, _ in
            guard status == noErr, let imageBuffer else { return }
            self?.onFrame?(imageBuffer, presentationTime)
        }
    }

    private func createSession(formatDescription: CMVideoFormatDescription) {
        if let session {
            VTDecompressionSessionInvalidate(session)
        }

        let attributes: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            kCVPixelBufferIOSurfacePropertiesKey as String: [:],
        ]

        var newSession: VTDecompressionSession?
        let status = VTDecompressionSessionCreate(
            allocator: kCFAllocatorDefault,
            formatDescription: formatDescription,
            decoderSpecification: nil,
            imageBufferAttributes: attributes as CFDictionary,
            decompressionSessionOut: &newSession
        )
        if status == noErr {
            session = newSession
        }
    }
}
