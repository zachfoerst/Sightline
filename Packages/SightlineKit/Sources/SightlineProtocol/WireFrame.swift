import Foundation

public enum WireFrame {
    case control(ControlMessage)
    case video(EncodedVideoFrame)
    case audio(CapturedAudioFrame)
}

public enum WireFrameKind: UInt8 {
    case control = 1
    case video = 2
    case audio = 3
}

public enum WireFrameCodecError: Error, Equatable {
    case empty
    case invalidKind(UInt8)
    case truncated
    case headerTooLarge(Int)
    case frameTooLarge(Int)
}

public enum WireFrameCodec {
    private struct VideoHeader: Codable {
        let displayID: UInt32
        let presentationTime: Double
        let isKeyframe: Bool
        let codec: VideoCodec
        let pixelWidth: Int
        let pixelHeight: Int
        let parameterSets: [Data]?
    }

    private struct AudioHeader: Codable {
        let displayID: UInt32
        let presentationTime: Double
        let sampleRate: Double
        let channelCount: Int
        let format: AudioSampleFormat?
    }

    public static func encode(_ frame: WireFrame) throws -> Data {
        switch frame {
        case .control(let message):
            let payload = try JSONEncoder().encode(message)
            guard payload.count <= WireProtocol.maxControlMessageBytes else {
                throw WireFrameCodecError.frameTooLarge(payload.count)
            }
            var output = Data([WireFrameKind.control.rawValue])
            output.append(payload)
            return output

        case .video(let video):
            let header = VideoHeader(
                displayID: video.displayID,
                presentationTime: video.presentationTime,
                isKeyframe: video.isKeyframe,
                codec: video.codec,
                pixelWidth: video.pixelWidth,
                pixelHeight: video.pixelHeight,
                parameterSets: video.parameterSets
            )
            let headerData = try JSONEncoder().encode(header)
            guard headerData.count <= 1 << 20 else {
                throw WireFrameCodecError.headerTooLarge(headerData.count)
            }
            guard video.payload.count <= WireProtocol.maxVideoFrameBytes else {
                throw WireFrameCodecError.frameTooLarge(video.payload.count)
            }
            var output = Data([WireFrameKind.video.rawValue])
            appendUInt32(UInt32(headerData.count), to: &output)
            output.append(headerData)
            output.append(video.payload)
            return output

        case .audio(let audio):
            let header = AudioHeader(
                displayID: audio.displayID,
                presentationTime: audio.presentationTime,
                sampleRate: audio.sampleRate,
                channelCount: audio.channelCount,
                format: audio.format
            )
            let headerData = try JSONEncoder().encode(header)
            guard audio.payload.count <= WireProtocol.maxVideoFrameBytes else {
                throw WireFrameCodecError.frameTooLarge(audio.payload.count)
            }
            var output = Data([WireFrameKind.audio.rawValue])
            appendUInt32(UInt32(headerData.count), to: &output)
            output.append(headerData)
            output.append(audio.payload)
            return output
        }
    }

    public static func decode(_ data: Data) throws -> WireFrame {
        guard let kindByte = data.first else {
            throw WireFrameCodecError.empty
        }
        let body = Data(data.dropFirst())

        switch kindByte {
        case WireFrameKind.control.rawValue:
            let message = try JSONDecoder().decode(ControlMessage.self, from: body)
            return .control(message)

        case WireFrameKind.video.rawValue:
            guard body.count >= 4 else { throw WireFrameCodecError.truncated }
            let headerLength = Int(readUInt32(Data(body.prefix(4))))
            guard headerLength >= 0, headerLength <= 1 << 20, body.count >= 4 + headerLength else {
                throw WireFrameCodecError.truncated
            }
            let headerData = Data(body.dropFirst(4).prefix(headerLength))
            let header = try JSONDecoder().decode(VideoHeader.self, from: headerData)
            let payload = Data(body.dropFirst(4 + headerLength))
            guard payload.count <= WireProtocol.maxVideoFrameBytes else {
                throw WireFrameCodecError.frameTooLarge(payload.count)
            }
            let video = EncodedVideoFrame(
                displayID: header.displayID,
                presentationTime: header.presentationTime,
                isKeyframe: header.isKeyframe,
                codec: header.codec,
                parameterSets: header.parameterSets,
                payload: payload,
                pixelWidth: header.pixelWidth,
                pixelHeight: header.pixelHeight
            )
            return .video(video)

        case WireFrameKind.audio.rawValue:
            guard body.count >= 4 else { throw WireFrameCodecError.truncated }
            let headerLength = Int(readUInt32(Data(body.prefix(4))))
            guard headerLength >= 0, headerLength <= 1 << 20, body.count >= 4 + headerLength else {
                throw WireFrameCodecError.truncated
            }
            let headerData = Data(body.dropFirst(4).prefix(headerLength))
            let header = try JSONDecoder().decode(AudioHeader.self, from: headerData)
            let payload = Data(body.dropFirst(4 + headerLength))
            let audio = CapturedAudioFrame(
                displayID: header.displayID,
                presentationTime: header.presentationTime,
                sampleRate: header.sampleRate,
                channelCount: header.channelCount,
                format: header.format ?? .pcmInt16Interleaved,
                payload: payload
            )
            return .audio(audio)

        default:
            throw WireFrameCodecError.invalidKind(kindByte)
        }
    }

    private static func appendUInt32(_ value: UInt32, to data: inout Data) {
        var bigEndian = value.bigEndian
        withUnsafeBytes(of: &bigEndian) { data.append(contentsOf: $0) }
    }

    private static func readUInt32(_ data: Data) -> UInt32 {
        var value: UInt32 = 0
        for byte in data {
            value = (value << 8) | UInt32(byte)
        }
        return value
    }
}
