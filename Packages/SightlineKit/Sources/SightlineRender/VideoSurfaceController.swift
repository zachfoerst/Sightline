#if canImport(UIKit) || canImport(AppKit)
import AVFoundation
import Combine
import CoreMedia
import Foundation
import SightlineProtocol
import VideoToolbox

@MainActor
public final class VideoSurfaceController: ObservableObject {
    public let layer = AVSampleBufferDisplayLayer()

    @Published public private(set) var hasFormatDescription = false
    @Published public private(set) var framesEnqueued: UInt64 = 0

    private var formatDescription: CMVideoFormatDescription?

    public init() {
        layer.videoGravity = .resizeAspect
        layer.backgroundColor = CGColor(gray: 0, alpha: 1)
    }

    public func enqueue(_ frame: EncodedVideoFrame) {
        if frame.isKeyframe || formatDescription == nil {
            if let parameterSets = frame.parameterSets,
               let description = VideoSampleBufferFactory.makeFormatDescription(
                   codec: frame.codec,
                   parameterSets: parameterSets
               ) {
                formatDescription = description
                hasFormatDescription = true
            }
        }

        guard let formatDescription,
              let sampleBuffer = VideoSampleBufferFactory.makeSampleBuffer(
                  frame: frame,
                  formatDescription: formatDescription
              ) else {
            return
        }

        if layer.sampleBufferRenderer.requiresFlushToResumeDecoding {
            layer.sampleBufferRenderer.flush()
        }
        layer.sampleBufferRenderer.enqueue(sampleBuffer)
        framesEnqueued &+= 1
    }

    public func reset() {
        formatDescription = nil
        hasFormatDescription = false
        layer.sampleBufferRenderer.flush()
    }
}
#endif
