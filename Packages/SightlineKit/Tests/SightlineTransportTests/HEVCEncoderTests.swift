import CoreMedia
import CoreVideo
import XCTest
@testable import SightlineCapture
@testable import SightlineProtocol

final class HEVCEncoderTests: XCTestCase {
    func testHEVCEncoderEmitsKeyframeWithParameterSets() throws {
        let width = 640
        let height = 480
        let encoder = try HEVCEncoder(
            configuration: .init(
                width: width,
                height: height,
                frameRate: 30,
                averageBitRate: 2_000_000,
                maxKeyFrameInterval: 30
            ),
            displayID: 1
        )

        let keyframeExpectation = expectation(description: "encoded keyframe")
        let keyframeBox = LockedBox<EncodedVideoFrame?>(nil)
        encoder.onFrame = { frame in
            guard frame.isKeyframe else { return }
            var shouldFulfill = false
            keyframeBox.mutate { current in
                if current == nil {
                    current = frame
                    shouldFulfill = true
                }
            }
            if shouldFulfill {
                keyframeExpectation.fulfill()
            }
        }

        let pixelBuffer = try makePixelBuffer(width: width, height: height)
        for index in 0..<5 {
            let sampleBuffer = try makeSampleBuffer(from: pixelBuffer, index: index)
            try encoder.encode(sampleBuffer)
        }

        wait(for: [keyframeExpectation], timeout: 10)

        let captured = keyframeBox.get()

        XCTAssertNotNil(captured)
        XCTAssertEqual(captured?.codec, .hevc)
        XCTAssertFalse(captured?.payload.isEmpty ?? true)
        XCTAssertNotNil(captured?.parameterSets)
        XCTAssertGreaterThanOrEqual(captured?.parameterSets?.count ?? 0, 3)
        XCTAssertEqual(captured?.pixelWidth, width)
        XCTAssertEqual(captured?.pixelHeight, height)
    }

    func testUpdatesBitrateAndFrameRate() throws {
        let encoder = try HEVCEncoder(
            configuration: .init(width: 640, height: 480, frameRate: 60, averageBitRate: 2_000_000),
            displayID: 1
        )
        encoder.updateBitrate(5_000_000)
        XCTAssertEqual(encoder.configuration.averageBitRate, 5_000_000)
        encoder.updateFrameRate(24)
        XCTAssertEqual(encoder.configuration.frameRate, 24)
    }

    private func makePixelBuffer(width: Int, height: Int) throws -> CVPixelBuffer {
        var buffer: CVPixelBuffer?
        let attributes: [String: Any] = [
            kCVPixelBufferIOSurfacePropertiesKey as String: [:],
        ]
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault,
            width,
            height,
            kCVPixelFormatType_32BGRA,
            attributes as CFDictionary,
            &buffer
        )
        guard status == kCVReturnSuccess, let buffer else {
            throw NSError(domain: "HEVCEncoderTests", code: Int(status))
        }
        CVPixelBufferLockBaseAddress(buffer, [])
        if let base = CVPixelBufferGetBaseAddress(buffer) {
            memset(base, 0x80, CVPixelBufferGetDataSize(buffer))
        }
        CVPixelBufferUnlockBaseAddress(buffer, [])
        return buffer
    }

    private func makeSampleBuffer(from pixelBuffer: CVPixelBuffer, index: Int) throws -> CMSampleBuffer {
        var format: CMVideoFormatDescription?
        let formatStatus = CMVideoFormatDescriptionCreateForImageBuffer(
            allocator: kCFAllocatorDefault,
            imageBuffer: pixelBuffer,
            formatDescriptionOut: &format
        )
        guard formatStatus == noErr, let format else {
            throw NSError(domain: "HEVCEncoderTests", code: Int(formatStatus))
        }
        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: 30),
            presentationTimeStamp: CMTime(value: Int64(index), timescale: 30),
            decodeTimeStamp: .invalid
        )
        var sampleBuffer: CMSampleBuffer?
        let status = CMSampleBufferCreateReadyWithImageBuffer(
            allocator: kCFAllocatorDefault,
            imageBuffer: pixelBuffer,
            formatDescription: format,
            sampleTiming: &timing,
            sampleBufferOut: &sampleBuffer
        )
        guard status == noErr, let sampleBuffer else {
            throw NSError(domain: "HEVCEncoderTests", code: Int(status))
        }
        return sampleBuffer
    }
}
