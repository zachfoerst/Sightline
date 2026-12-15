#if os(macOS)
import CoreMedia
import Foundation
import SightlineProtocol
import VideoToolbox

public enum EncoderError: Error, LocalizedError {
    case sessionCreationFailed(OSStatus)
    case propertyFailed(OSStatus)
    case encodeFailed(OSStatus)
    case invalidFrame

    public var errorDescription: String? {
        switch self {
        case .sessionCreationFailed(let status):
            return "VideoToolbox session creation failed (\(status))"
        case .propertyFailed(let status):
            return "VideoToolbox property failed (\(status))"
        case .encodeFailed(let status):
            return "VideoToolbox encode failed (\(status))"
        case .invalidFrame:
            return "Invalid frame supplied to encoder"
        }
    }
}

public final class HEVCEncoder {
    public struct Configuration: Sendable, Equatable {
        public var width: Int
        public var height: Int
        public var frameRate: Double
        public var averageBitRate: Int
        public var maxKeyFrameInterval: Int

        public init(
            width: Int,
            height: Int,
            frameRate: Double = 60,
            averageBitRate: Int = 20_000_000,
            maxKeyFrameInterval: Int = 60
        ) {
            self.width = width
            self.height = height
            self.frameRate = frameRate
            self.averageBitRate = averageBitRate
            self.maxKeyFrameInterval = maxKeyFrameInterval
        }
    }

    public private(set) var configuration: Configuration
    public var onFrame: (@Sendable (EncodedVideoFrame) -> Void)?

    private let displayID: UInt32
    private var session: VTCompressionSession?

    public init(configuration: Configuration, displayID: UInt32) throws {
        self.configuration = configuration
        self.displayID = displayID
        try createSession()
    }

    deinit {
        invalidate()
    }

    public func invalidate() {
        guard let session else { return }
        VTCompressionSessionCompleteFrames(session, untilPresentationTimeStamp: .invalid)
        VTCompressionSessionInvalidate(session)
        self.session = nil
    }

    public func updateBitrate(_ bitsPerSecond: Int) {
        guard let session else { return }
        let clamped = max(1_000_000, min(100_000_000, bitsPerSecond))
        do {
            try setProperty(
                session,
                key: kVTCompressionPropertyKey_AverageBitRate as CFString,
                value: NSNumber(value: clamped)
            )
            configuration.averageBitRate = clamped
        } catch {
            return
        }
    }

    public func updateFrameRate(_ framesPerSecond: Double) {
        guard let session else { return }
        let clamped = max(10, min(120, framesPerSecond))
        do {
            try setProperty(
                session,
                key: kVTCompressionPropertyKey_ExpectedFrameRate as CFString,
                value: NSNumber(value: clamped)
            )
            configuration.frameRate = clamped
        } catch {
            return
        }
    }

    public func encode(_ sampleBuffer: CMSampleBuffer) throws {
        guard let session else { throw EncoderError.invalidFrame }
        guard let imageBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else {
            throw EncoderError.invalidFrame
        }
        let status = VTCompressionSessionEncodeFrame(
            session,
            imageBuffer: imageBuffer,
            presentationTimeStamp: CMSampleBufferGetPresentationTimeStamp(sampleBuffer),
            duration: .invalid,
            frameProperties: nil,
            sourceFrameRefcon: nil,
            infoFlagsOut: nil
        )
        guard status == noErr else {
            throw EncoderError.encodeFailed(status)
        }
    }

    private func createSession() throws {
        var session: VTCompressionSession?
        let specification: [String: Any] = [
            kVTVideoEncoderSpecification_EnableHardwareAcceleratedVideoEncoder as String: true,
            kVTVideoEncoderSpecification_RequireHardwareAcceleratedVideoEncoder as String: true,
        ]

        let status = VTCompressionSessionCreate(
            allocator: kCFAllocatorDefault,
            width: Int32(configuration.width),
            height: Int32(configuration.height),
            codecType: CMVideoCodecType(kCMVideoCodecType_HEVC),
            encoderSpecification: specification as CFDictionary,
            imageBufferAttributes: nil,
            compressedDataAllocator: nil,
            outputCallback: Self.outputCallback,
            refcon: Unmanaged.passUnretained(self).toOpaque(),
            compressionSessionOut: &session
        )
        guard status == noErr, let session else {
            throw EncoderError.sessionCreationFailed(status)
        }
        self.session = session

        try setProperty(session, key: kVTCompressionPropertyKey_RealTime as CFString, value: kCFBooleanTrue)
        try setProperty(session, key: kVTCompressionPropertyKey_AllowFrameReordering as CFString, value: kCFBooleanFalse)
        try setProperty(session, key: kVTCompressionPropertyKey_AverageBitRate as CFString, value: NSNumber(value: configuration.averageBitRate))
        try setProperty(session, key: kVTCompressionPropertyKey_ExpectedFrameRate as CFString, value: NSNumber(value: configuration.frameRate))
        try setProperty(session, key: kVTCompressionPropertyKey_MaxKeyFrameInterval as CFString, value: NSNumber(value: configuration.maxKeyFrameInterval))
        try setProperty(session, key: kVTCompressionPropertyKey_ProfileLevel as CFString, value: kVTProfileLevel_HEVC_Main_AutoLevel as CFString)

        let prepareStatus = VTCompressionSessionPrepareToEncodeFrames(session)
        guard prepareStatus == noErr else {
            throw EncoderError.sessionCreationFailed(prepareStatus)
        }
    }

    private func setProperty(_ session: VTCompressionSession, key: CFString, value: CFTypeRef) throws {
        let status = VTSessionSetProperty(session, key: key, value: value)
        guard status == noErr else {
            throw EncoderError.propertyFailed(status)
        }
    }

    private static let outputCallback: VTCompressionOutputCallback = { refcon, _, status, infoFlags, sampleBuffer in
        guard let refcon, let sampleBuffer else { return }
        let encoder = Unmanaged<HEVCEncoder>.fromOpaque(refcon).takeUnretainedValue()
        encoder.didEncode(status: status, infoFlags: infoFlags, sampleBuffer: sampleBuffer)
    }

    private func didEncode(status: OSStatus, infoFlags: VTEncodeInfoFlags, sampleBuffer: CMSampleBuffer) {
        _ = infoFlags
        guard status == noErr else { return }
        guard let dataBuffer = CMSampleBufferGetDataBuffer(sampleBuffer) else { return }

        var totalLength = 0
        var pointer: UnsafeMutablePointer<Int8>?
        let readStatus = CMBlockBufferGetDataPointer(
            dataBuffer,
            atOffset: 0,
            lengthAtOffsetOut: nil,
            totalLengthOut: &totalLength,
            dataPointerOut: &pointer
        )
        guard readStatus == kCMBlockBufferNoErr, let pointer else { return }

        let payload = Data(bytes: pointer, count: totalLength)
        let presentationTime = CMSampleBufferGetPresentationTimeStamp(sampleBuffer).seconds

        let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[String: Any]]
        let notSync = (attachments?.first?[kCMSampleAttachmentKey_NotSync as String] as? Bool) ?? false
        let isKeyframe = !notSync

        var parameterSets: [Data]?
        if isKeyframe, let formatDescription = CMSampleBufferGetFormatDescription(sampleBuffer) {
            parameterSets = Self.hevcParameterSets(from: formatDescription)
        }

        let frame = EncodedVideoFrame(
            displayID: displayID,
            presentationTime: presentationTime,
            isKeyframe: isKeyframe,
            codec: .hevc,
            parameterSets: parameterSets,
            payload: payload,
            pixelWidth: configuration.width,
            pixelHeight: configuration.height
        )
        onFrame?(frame)
    }

    private static func hevcParameterSets(from description: CMFormatDescription) -> [Data]? {
        var count = 0
        var nalUnitHeaderLength: Int32 = 0
        let status = CMVideoFormatDescriptionGetHEVCParameterSetAtIndex(
            description,
            parameterSetIndex: 0,
            parameterSetPointerOut: nil,
            parameterSetSizeOut: nil,
            parameterSetCountOut: &count,
            nalUnitHeaderLengthOut: &nalUnitHeaderLength
        )
        guard status == noErr, count > 0 else { return nil }

        var sets: [Data] = []
        for index in 0..<count {
            var pointer: UnsafePointer<UInt8>?
            var size = 0
            let setStatus = CMVideoFormatDescriptionGetHEVCParameterSetAtIndex(
                description,
                parameterSetIndex: index,
                parameterSetPointerOut: &pointer,
                parameterSetSizeOut: &size,
                parameterSetCountOut: nil,
                nalUnitHeaderLengthOut: nil
            )
            guard setStatus == noErr, let pointer else { continue }
            sets.append(Data(bytes: pointer, count: size))
        }
        return sets.isEmpty ? nil : sets
    }
}
#endif
