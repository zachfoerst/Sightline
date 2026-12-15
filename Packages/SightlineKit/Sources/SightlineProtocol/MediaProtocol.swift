import Foundation

public enum VideoCodec: String, Codable, Sendable {
    case hevc
    case h264
    case av1
    case losslessTiles
}

public struct StreamRequest: Codable, Sendable, Equatable {
    public let displayID: UInt32
    public let preferredCodec: VideoCodec
    public let maxWidth: Int
    public let maxHeight: Int
    public let maxFrameRate: Double
    public let wantsAudio: Bool
    public let wantsHDR: Bool

    public init(
        displayID: UInt32,
        preferredCodec: VideoCodec = .hevc,
        maxWidth: Int = 3840,
        maxHeight: Int = 2160,
        maxFrameRate: Double = 60,
        wantsAudio: Bool = true,
        wantsHDR: Bool = false
    ) {
        self.displayID = displayID
        self.preferredCodec = preferredCodec
        self.maxWidth = maxWidth
        self.maxHeight = maxHeight
        self.maxFrameRate = maxFrameRate
        self.wantsAudio = wantsAudio
        self.wantsHDR = wantsHDR
    }
}

public struct EncodedVideoFrame: Codable, Sendable, Equatable {
    public let displayID: UInt32
    public let presentationTime: TimeInterval
    public let isKeyframe: Bool
    public let codec: VideoCodec
    public let parameterSets: [Data]?
    public let payload: Data
    public let pixelWidth: Int
    public let pixelHeight: Int

    public init(
        displayID: UInt32,
        presentationTime: TimeInterval,
        isKeyframe: Bool,
        codec: VideoCodec,
        parameterSets: [Data]? = nil,
        payload: Data,
        pixelWidth: Int,
        pixelHeight: Int
    ) {
        self.displayID = displayID
        self.presentationTime = presentationTime
        self.isKeyframe = isKeyframe
        self.codec = codec
        self.parameterSets = parameterSets
        self.payload = payload
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
    }
}

public enum AudioSampleFormat: String, Codable, Sendable {
    case pcmInt16Interleaved
}

public struct CapturedAudioFrame: Codable, Sendable, Equatable {
    public let displayID: UInt32
    public let presentationTime: TimeInterval
    public let sampleRate: Double
    public let channelCount: Int
    public let format: AudioSampleFormat
    public let payload: Data

    public init(
        displayID: UInt32,
        presentationTime: TimeInterval,
        sampleRate: Double = 48_000,
        channelCount: Int = 2,
        format: AudioSampleFormat = .pcmInt16Interleaved,
        payload: Data
    ) {
        self.displayID = displayID
        self.presentationTime = presentationTime
        self.sampleRate = sampleRate
        self.channelCount = channelCount
        self.format = format
        self.payload = payload
    }
}
