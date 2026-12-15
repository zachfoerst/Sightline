#if canImport(UIKit)
import AVFoundation
import SwiftUI
import UIKit

public struct VideoSurfaceView: UIViewRepresentable {
    public let controller: VideoSurfaceController

    public init(controller: VideoSurfaceController) {
        self.controller = controller
    }

    public func makeUIView(context: Context) -> VideoLayerContainerView {
        VideoLayerContainerView(videoLayer: controller.layer)
    }

    public func updateUIView(_ uiView: VideoLayerContainerView, context: Context) {}
}

public final class VideoLayerContainerView: UIView {
    private let videoLayer: AVSampleBufferDisplayLayer

    public init(videoLayer: AVSampleBufferDisplayLayer) {
        self.videoLayer = videoLayer
        super.init(frame: .zero)
        backgroundColor = .black
        layer.addSublayer(videoLayer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        videoLayer.frame = bounds
        CATransaction.commit()
    }
}
#elseif canImport(AppKit)
import AVFoundation
import AppKit
import SwiftUI

public struct VideoSurfaceView: NSViewRepresentable {
    public let controller: VideoSurfaceController

    public init(controller: VideoSurfaceController) {
        self.controller = controller
    }

    public func makeNSView(context: Context) -> VideoLayerNSView {
        VideoLayerNSView(videoLayer: controller.layer)
    }

    public func updateNSView(_ nsView: VideoLayerNSView, context: Context) {}
}

public final class VideoLayerNSView: NSView {
    private let videoLayer: AVSampleBufferDisplayLayer

    public init(videoLayer: AVSampleBufferDisplayLayer) {
        self.videoLayer = videoLayer
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = CGColor(gray: 0, alpha: 1)
        layer?.addSublayer(videoLayer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        videoLayer.frame = bounds
        CATransaction.commit()
    }
}
#endif
