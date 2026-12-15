#if os(macOS)
import CoreGraphics
import CoreMedia
import Foundation
import ScreenCaptureKit
import SightlineProtocol

public struct CapturedVideoFrame: @unchecked Sendable {
    public let displayID: UInt32
    public let presentationTime: TimeInterval
    public let sampleBuffer: CMSampleBuffer

    public init(displayID: UInt32, presentationTime: TimeInterval, sampleBuffer: CMSampleBuffer) {
        self.displayID = displayID
        self.presentationTime = presentationTime
        self.sampleBuffer = sampleBuffer
    }
}

public struct CapturedAudioSample: @unchecked Sendable {
    public let displayID: UInt32
    public let presentationTime: TimeInterval
    public let sampleBuffer: CMSampleBuffer

    public init(displayID: UInt32, presentationTime: TimeInterval, sampleBuffer: CMSampleBuffer) {
        self.displayID = displayID
        self.presentationTime = presentationTime
        self.sampleBuffer = sampleBuffer
    }
}

public enum CaptureEvent: @unchecked Sendable {
    case started(DisplayDescriptor)
    case video(CapturedVideoFrame)
    case audio(CapturedAudioSample)
    case stopped
    case failed(String)
}

public enum CaptureError: Error, LocalizedError {
    case displayNotFound(UInt32)

    public var errorDescription: String? {
        switch self {
        case .displayNotFound(let displayID):
            return "Display \(displayID) is not available"
        }
    }
}

public struct CaptureConfiguration: Sendable, Equatable {
    public var displayID: UInt32
    public var frameRate: Double
    public var showsCursor: Bool
    public var capturesAudio: Bool
    public var scalesToFit: Bool

    public init(
        displayID: UInt32,
        frameRate: Double = 60,
        showsCursor: Bool = true,
        capturesAudio: Bool = true,
        scalesToFit: Bool = true
    ) {
        self.displayID = displayID
        self.frameRate = frameRate
        self.showsCursor = showsCursor
        self.capturesAudio = capturesAudio
        self.scalesToFit = scalesToFit
    }
}

public final class ScreenCaptureEngine: NSObject, @unchecked Sendable {
    public let configuration: CaptureConfiguration
    public let events: AsyncStream<CaptureEvent>

    private let continuation: AsyncStream<CaptureEvent>.Continuation
    private let sampleQueue = DispatchQueue(label: "ai.sightline.capture.samples", qos: .userInteractive)
    private var stream: SCStream?

    public init(configuration: CaptureConfiguration) {
        self.configuration = configuration
        var streamContinuation: AsyncStream<CaptureEvent>.Continuation!
        self.events = AsyncStream { streamContinuation = $0 }
        self.continuation = streamContinuation
        super.init()
    }

    deinit {
        continuation.finish()
    }

    public static func displays() async throws -> [DisplayDescriptor] {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        return content.displays.map { display in
            let bounds = CGDisplayBounds(display.displayID)
            let mode = CGDisplayCopyDisplayMode(display.displayID)
            let isBuiltin = CGDisplayIsBuiltin(display.displayID) != 0
            let isMain = CGDisplayIsMain(display.displayID) != 0
            let name: String
            if isBuiltin {
                name = "Built-in Display"
            } else if isMain {
                name = "Main Display"
            } else {
                name = "Display \(display.displayID)"
            }
            return DisplayDescriptor(
                displayID: display.displayID,
                name: name,
                pixelWidth: display.width,
                pixelHeight: display.height,
                pointWidth: Double(bounds.width),
                pointHeight: Double(bounds.height),
                refreshRate: mode?.refreshRate ?? 60,
                isMain: isMain
            )
        }
    }

    public func start() async throws {
        guard stream == nil else { return }

        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let display = content.displays.first(where: { $0.displayID == configuration.displayID }) else {
            throw CaptureError.displayNotFound(configuration.displayID)
        }

        let filter = SCContentFilter(display: display, excludingWindows: [])
        let streamConfiguration = SCStreamConfiguration()
        streamConfiguration.width = display.width
        streamConfiguration.height = display.height
        streamConfiguration.minimumFrameInterval = CMTime(
            value: 1,
            timescale: CMTimeScale(max(1, Int(configuration.frameRate)))
        )
        streamConfiguration.queueDepth = 6
        streamConfiguration.showsCursor = configuration.showsCursor
        streamConfiguration.scalesToFit = configuration.scalesToFit
        streamConfiguration.pixelFormat = kCVPixelFormatType_32BGRA
        streamConfiguration.colorSpaceName = CGColorSpace.sRGB
        streamConfiguration.capturesAudio = configuration.capturesAudio
        if configuration.capturesAudio {
            streamConfiguration.sampleRate = 48_000
            streamConfiguration.channelCount = 2
            streamConfiguration.excludesCurrentProcessAudio = true
        }

        let stream = SCStream(filter: filter, configuration: streamConfiguration, delegate: self)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: sampleQueue)
        if configuration.capturesAudio {
            try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: sampleQueue)
        }
        try await stream.startCapture()
        self.stream = stream

        let bounds = CGDisplayBounds(display.displayID)
        let descriptor = DisplayDescriptor(
            displayID: display.displayID,
            name: CGDisplayIsBuiltin(display.displayID) != 0 ? "Built-in Display" : "Display \(display.displayID)",
            pixelWidth: display.width,
            pixelHeight: display.height,
            pointWidth: Double(bounds.width),
            pointHeight: Double(bounds.height),
            refreshRate: configuration.frameRate,
            isMain: CGDisplayIsMain(display.displayID) != 0
        )
        continuation.yield(.started(descriptor))
    }

    public func stop() async {
        guard let stream else { return }
        self.stream = nil
        do {
            try await stream.stopCapture()
        } catch {
            continuation.yield(.failed(error.localizedDescription))
        }
        continuation.yield(.stopped)
    }
}

extension ScreenCaptureEngine: SCStreamOutput {
    public func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard sampleBuffer.isValid else { return }

        switch type {
        case .screen:
            guard let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
                  let statusRawValue = attachments.first?[.status] as? Int,
                  let status = SCFrameStatus(rawValue: statusRawValue),
                  status == .complete else {
                return
            }
            let frame = CapturedVideoFrame(
                displayID: configuration.displayID,
                presentationTime: CMSampleBufferGetPresentationTimeStamp(sampleBuffer).seconds,
                sampleBuffer: sampleBuffer
            )
            continuation.yield(.video(frame))
        case .audio:
            let sample = CapturedAudioSample(
                displayID: configuration.displayID,
                presentationTime: CMSampleBufferGetPresentationTimeStamp(sampleBuffer).seconds,
                sampleBuffer: sampleBuffer
            )
            continuation.yield(.audio(sample))
        default:
            break
        }
    }
}

extension ScreenCaptureEngine: SCStreamDelegate {
    public func stream(_ stream: SCStream, didStopWithError error: Error) {
        continuation.yield(.failed(error.localizedDescription))
    }
}
#endif
