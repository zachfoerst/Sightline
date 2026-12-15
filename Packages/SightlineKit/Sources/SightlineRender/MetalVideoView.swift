#if canImport(MetalKit) && canImport(UIKit)
import MetalKit
import SwiftUI

public struct MetalVideoView: UIViewRepresentable {
    public let controller: MetalVideoController

    public init(controller: MetalVideoController) {
        self.controller = controller
    }

    public func makeUIView(context: Context) -> MTKView {
        controller.view
    }

    public func updateUIView(_ uiView: MTKView, context: Context) {}
}
#elseif canImport(MetalKit) && canImport(AppKit)
import AppKit
import MetalKit
import SwiftUI

public struct MetalVideoView: NSViewRepresentable {
    public let controller: MetalVideoController

    public init(controller: MetalVideoController) {
        self.controller = controller
    }

    public func makeNSView(context: Context) -> MTKView {
        controller.view
    }

    public func updateNSView(_ nsView: MTKView, context: Context) {}
}
#endif
