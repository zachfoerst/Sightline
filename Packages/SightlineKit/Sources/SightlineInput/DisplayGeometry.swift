#if os(macOS)
import CoreGraphics
import Foundation
import SightlineProtocol

public struct DisplayGeometry: Sendable {
    public let displayID: UInt32
    public let bounds: CGRect
    public let pixelSize: CGSize
    public let isMain: Bool
    public let refreshRate: Double

    public var scale: CGFloat {
        bounds.width > 0 ? pixelSize.width / bounds.width : 1
    }

    public init(
        displayID: UInt32,
        bounds: CGRect,
        pixelSize: CGSize,
        isMain: Bool,
        refreshRate: Double
    ) {
        self.displayID = displayID
        self.bounds = bounds
        self.pixelSize = pixelSize
        self.isMain = isMain
        self.refreshRate = refreshRate
    }

    public static func geometry(for displayID: UInt32) -> DisplayGeometry? {
        let bounds = CGDisplayBounds(displayID)
        guard bounds.width > 0, bounds.height > 0 else { return nil }
        let mode = CGDisplayCopyDisplayMode(displayID)
        return DisplayGeometry(
            displayID: displayID,
            bounds: bounds,
            pixelSize: CGSize(
                width: CGDisplayPixelsWide(displayID),
                height: CGDisplayPixelsHigh(displayID)
            ),
            isMain: CGDisplayIsMain(displayID) != 0,
            refreshRate: mode?.refreshRate ?? 60
        )
    }

    public static func activeDisplays() -> [DisplayGeometry] {
        var count: UInt32 = 0
        CGGetActiveDisplayList(0, nil, &count)
        guard count > 0 else { return [] }
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        CGGetActiveDisplayList(count, &ids, &count)
        return ids.compactMap { geometry(for: UInt32($0)) }
    }

    public func globalPoint(from point: NormalizedPoint) -> CGPoint {
        let clamped = point.clamped
        return CGPoint(
            x: bounds.minX + CGFloat(clamped.x) * bounds.width,
            y: bounds.minY + CGFloat(clamped.y) * bounds.height
        )
    }

    public func normalizedPoint(fromGlobal point: CGPoint) -> NormalizedPoint {
        guard bounds.width > 0, bounds.height > 0 else { return .center }
        return NormalizedPoint(
            x: Double((point.x - bounds.minX) / bounds.width),
            y: Double((point.y - bounds.minY) / bounds.height)
        ).clamped
    }
}
#endif
