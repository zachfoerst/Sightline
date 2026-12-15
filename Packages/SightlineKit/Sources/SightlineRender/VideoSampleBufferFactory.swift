import CoreMedia
import Foundation
import SightlineProtocol
import VideoToolbox

enum VideoSampleBufferFactory {
    static func makeFormatDescription(
        codec: VideoCodec,
        parameterSets: [Data]
    ) -> CMVideoFormatDescription? {
        guard !parameterSets.isEmpty else { return nil }
        switch codec {
        case .hevc:
            return makeHEVCFormatDescription(parameterSets)
        case .h264:
            return makeH264FormatDescription(parameterSets)
        case .av1, .losslessTiles:
            return nil
        }
    }

    static func makeSampleBuffer(
        frame: EncodedVideoFrame,
        formatDescription: CMVideoFormatDescription
    ) -> CMSampleBuffer? {
        let payload = frame.payload
        guard !payload.isEmpty else { return nil }

        var blockBuffer: CMBlockBuffer?
        let createStatus = CMBlockBufferCreateWithMemoryBlock(
            allocator: kCFAllocatorDefault,
            memoryBlock: nil,
            blockLength: payload.count,
            blockAllocator: kCFAllocatorDefault,
            customBlockSource: nil,
            offsetToData: 0,
            dataLength: payload.count,
            flags: 0,
            blockBufferOut: &blockBuffer
        )
        guard createStatus == kCMBlockBufferNoErr, let blockBuffer else { return nil }

        let replaceStatus = payload.withUnsafeBytes { raw -> OSStatus in
            guard let base = raw.baseAddress else { return -1 }
            return CMBlockBufferReplaceDataBytes(
                with: base,
                blockBuffer: blockBuffer,
                offsetIntoDestination: 0,
                dataLength: payload.count
            )
        }
        guard replaceStatus == kCMBlockBufferNoErr else { return nil }

        var timing = CMSampleTimingInfo(
            duration: .invalid,
            presentationTimeStamp: CMTime(
                seconds: frame.presentationTime,
                preferredTimescale: 1_000_000_000
            ),
            decodeTimeStamp: .invalid
        )
        var sampleSize = payload.count
        var sampleBuffer: CMSampleBuffer?
        let sampleStatus = CMSampleBufferCreateReady(
            allocator: kCFAllocatorDefault,
            dataBuffer: blockBuffer,
            formatDescription: formatDescription,
            sampleCount: 1,
            sampleTimingEntryCount: 1,
            sampleTimingArray: &timing,
            sampleSizeEntryCount: 1,
            sampleSizeArray: &sampleSize,
            sampleBufferOut: &sampleBuffer
        )
        guard sampleStatus == noErr, let sampleBuffer else { return nil }

        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: true) {
            let attachmentsArray = unsafeBitCast(attachments, to: NSMutableArray.self)
            if let dictionary = attachmentsArray.firstObject as? NSMutableDictionary {
                dictionary[kCMSampleAttachmentKey_DisplayImmediately as String] = true
            }
        }
        return sampleBuffer
    }

    private static func makeHEVCFormatDescription(_ parameterSets: [Data]) -> CMVideoFormatDescription? {
        withParameterSetPointers(parameterSets) { pointers, sizes in
            guard !pointers.isEmpty else { return nil }
            var description: CMVideoFormatDescription?
            let status = CMVideoFormatDescriptionCreateFromHEVCParameterSets(
                allocator: kCFAllocatorDefault,
                parameterSetCount: pointers.count,
                parameterSetPointers: pointers,
                parameterSetSizes: sizes,
                nalUnitHeaderLength: 4,
                extensions: nil,
                formatDescriptionOut: &description
            )
            return status == noErr ? description : nil
        }
    }

    private static func makeH264FormatDescription(_ parameterSets: [Data]) -> CMVideoFormatDescription? {
        withParameterSetPointers(parameterSets) { pointers, sizes in
            guard !pointers.isEmpty else { return nil }
            var description: CMVideoFormatDescription?
            let status = CMVideoFormatDescriptionCreateFromH264ParameterSets(
                allocator: kCFAllocatorDefault,
                parameterSetCount: pointers.count,
                parameterSetPointers: pointers,
                parameterSetSizes: sizes,
                nalUnitHeaderLength: 4,
                formatDescriptionOut: &description
            )
            return status == noErr ? description : nil
        }
    }

    private static func withParameterSetPointers<T>(
        _ parameterSets: [Data],
        _ body: ([UnsafePointer<UInt8>], [Int]) -> T
    ) -> T {
        var pointers: [UnsafePointer<UInt8>] = []
        var sizes: [Int] = []

        func visit(_ index: Int) -> T {
            guard index < parameterSets.count else {
                return body(pointers, sizes)
            }
            return parameterSets[index].withUnsafeBytes { raw in
                guard let base = raw.bindMemory(to: UInt8.self).baseAddress else {
                    return visit(index + 1)
                }
                pointers.append(base)
                sizes.append(parameterSets[index].count)
                defer {
                    pointers.removeLast()
                    sizes.removeLast()
                }
                return visit(index + 1)
            }
        }

        return visit(0)
    }
}
