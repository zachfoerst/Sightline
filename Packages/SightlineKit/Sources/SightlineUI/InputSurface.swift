#if canImport(UIKit)
import SightlineProtocol
import SwiftUI
import UIKit

public struct InputSurfaceView: UIViewRepresentable {
    public let displayID: UInt32
    public let contentAspectRatio: CGFloat?
    public let onEvent: (InputEvent) -> Void

    public init(
        displayID: UInt32,
        contentAspectRatio: CGFloat? = nil,
        onEvent: @escaping (InputEvent) -> Void
    ) {
        self.displayID = displayID
        self.contentAspectRatio = contentAspectRatio
        self.onEvent = onEvent
    }

    public func makeUIView(context: Context) -> InputSurfaceUIView {
        let view = InputSurfaceUIView()
        view.displayID = displayID
        view.contentAspectRatio = contentAspectRatio
        view.onEvent = onEvent
        return view
    }

    public func updateUIView(_ uiView: InputSurfaceUIView, context: Context) {
        uiView.displayID = displayID
        uiView.contentAspectRatio = contentAspectRatio
        uiView.onEvent = onEvent
    }
}

public final class InputSurfaceUIView: UIView {
    public var displayID: UInt32 = 0
    public var contentAspectRatio: CGFloat?
    public var onEvent: ((InputEvent) -> Void)?

    private var activeTouch: UITouch?
    private var lastPoint: NormalizedPoint = .center
    private var multiTouchActive = false

    public override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isMultipleTouchEnabled = true
        installGestureRecognizers()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func installGestureRecognizers() {
        let longPress = UILongPressGestureRecognizer(target: self, action: #selector(handleLongPress(_:)))
        longPress.minimumPressDuration = 0.4
        longPress.cancelsTouchesInView = false
        addGestureRecognizer(longPress)

        let twoFingerPan = UIPanGestureRecognizer(target: self, action: #selector(handleTwoFingerPan(_:)))
        twoFingerPan.minimumNumberOfTouches = 2
        twoFingerPan.maximumNumberOfTouches = 2
        twoFingerPan.cancelsTouchesInView = false
        addGestureRecognizer(twoFingerPan)

        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(handlePinch(_:)))
        pinch.cancelsTouchesInView = false
        addGestureRecognizer(pinch)

        let swipeUp = UISwipeGestureRecognizer(target: self, action: #selector(handleSwipeUp(_:)))
        swipeUp.numberOfTouchesRequired = 3
        swipeUp.direction = .up
        addGestureRecognizer(swipeUp)

        let swipeDown = UISwipeGestureRecognizer(target: self, action: #selector(handleSwipeDown(_:)))
        swipeDown.numberOfTouchesRequired = 3
        swipeDown.direction = .down
        addGestureRecognizer(swipeDown)

        let swipeLeft = UISwipeGestureRecognizer(target: self, action: #selector(handleSwipeLeft(_:)))
        swipeLeft.numberOfTouchesRequired = 3
        swipeLeft.direction = .left
        addGestureRecognizer(swipeLeft)

        let swipeRight = UISwipeGestureRecognizer(target: self, action: #selector(handleSwipeRight(_:)))
        swipeRight.numberOfTouchesRequired = 3
        swipeRight.direction = .right
        addGestureRecognizer(swipeRight)
    }

    public override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        if activeTouch != nil {
            onEvent?(
                .pointer(
                    .cancel,
                    PointerEvent(
                        displayID: displayID,
                        point: lastPoint,
                        button: .left,
                        clickCount: 1,
                        timestampMicros: Self.nowMicros()
                    )
                )
            )
            activeTouch = nil
            multiTouchActive = true
            return
        }

        guard !multiTouchActive, let touch = touches.first else { return }
        activeTouch = touch
        let point = normalized(touch.location(in: self))
        lastPoint = point
        onEvent?(
            .pointer(
                .down,
                PointerEvent(
                    displayID: displayID,
                    point: point,
                    button: .left,
                    clickCount: 1,
                    timestampMicros: Self.nowMicros()
                )
            )
        )
    }

    public override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard !multiTouchActive,
              let touch = touches.first,
              touch === activeTouch else {
            return
        }

        let samples = event?.coalescedTouches(for: touch) ?? [touch]
        for sample in samples {
            let point = normalized(sample.location(in: self))
            onEvent?(
                .pointer(
                    .move,
                    PointerEvent(
                        displayID: displayID,
                        point: point,
                        button: .left,
                        clickCount: 1,
                        timestampMicros: Self.nowMicros()
                    )
                )
            )
            lastPoint = point
        }
    }

    public override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        if multiTouchActive {
            if (event?.allTouches?.count ?? 0) <= 1 {
                multiTouchActive = false
            }
            return
        }

        guard let touch = touches.first, touch === activeTouch else { return }
        let point = normalized(touch.location(in: self))
        onEvent?(
            .pointer(
                .up,
                PointerEvent(
                    displayID: displayID,
                    point: point,
                    button: .left,
                    clickCount: 1,
                    timestampMicros: Self.nowMicros()
                )
            )
        )
        activeTouch = nil
        lastPoint = point
    }

    public override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        if let touch = activeTouch, touches.contains(touch) {
            let point = normalized(touch.location(in: self))
            onEvent?(
                .pointer(
                    .cancel,
                    PointerEvent(
                        displayID: displayID,
                        point: point,
                        button: .left,
                        clickCount: 1,
                        timestampMicros: Self.nowMicros()
                    )
                )
            )
        }
        activeTouch = nil
        multiTouchActive = false
    }

    @objc private func handleLongPress(_ gesture: UILongPressGestureRecognizer) {
        guard gesture.state == .began else { return }
        let point = normalized(gesture.location(in: self))
        let timestamp = Self.nowMicros()
        onEvent?(
            .pointer(
                .down,
                PointerEvent(
                    displayID: displayID,
                    point: point,
                    button: .right,
                    clickCount: 1,
                    timestampMicros: timestamp
                )
            )
        )
        onEvent?(
            .pointer(
                .up,
                PointerEvent(
                    displayID: displayID,
                    point: point,
                    button: .right,
                    clickCount: 1,
                    timestampMicros: timestamp
                )
            )
        )
    }

    @objc private func handleTwoFingerPan(_ gesture: UIPanGestureRecognizer) {
        let translation = gesture.translation(in: self)
        gesture.setTranslation(.zero, in: self)

        let phase: SightlineProtocol.ScrollPhase
        switch gesture.state {
        case .began:
            phase = .began
        case .changed:
            phase = .changed
        default:
            phase = .ended
        }

        onEvent?(
            .scroll(
                ScrollEvent(
                    displayID: displayID,
                    center: normalized(gesture.location(in: self)),
                    deltaX: Double(translation.x),
                    deltaY: Double(translation.y),
                    isPrecise: true,
                    phase: phase,
                    timestampMicros: Self.nowMicros()
                )
            )
        )
    }

    @objc private func handlePinch(_ gesture: UIPinchGestureRecognizer) {
        let phase: GesturePhase
        switch gesture.state {
        case .began:
            phase = .began
        case .ended, .cancelled, .failed:
            phase = .ended
        default:
            phase = .changed
        }

        onEvent?(
            .magnify(
                MagnifyEvent(
                    displayID: displayID,
                    center: normalized(gesture.location(in: self)),
                    scale: Double(gesture.scale),
                    phase: phase,
                    timestampMicros: Self.nowMicros()
                )
            )
        )
        gesture.scale = 1
    }

    @objc private func handleSwipeUp(_ gesture: UISwipeGestureRecognizer) {
        emitGesture(.missionControl)
    }

    @objc private func handleSwipeDown(_ gesture: UISwipeGestureRecognizer) {
        emitGesture(.applicationWindows)
    }

    @objc private func handleSwipeLeft(_ gesture: UISwipeGestureRecognizer) {
        emitGesture(.spaceNext)
    }

    @objc private func handleSwipeRight(_ gesture: UISwipeGestureRecognizer) {
        emitGesture(.spacePrevious)
    }

    private func emitGesture(_ kind: SystemGestureKind) {
        onEvent?(
            .systemGesture(
                SystemGestureEvent(
                    kind: kind,
                    phase: .ended,
                    timestampMicros: Self.nowMicros()
                )
            )
        )
    }

    private func normalized(_ point: CGPoint) -> NormalizedPoint {
        let rect = contentRect
        guard rect.width > 0, rect.height > 0 else { return .center }
        return NormalizedPoint(
            x: Double((point.x - rect.minX) / rect.width),
            y: Double((point.y - rect.minY) / rect.height)
        ).clamped
    }

    private var contentRect: CGRect {
        guard let contentAspectRatio, contentAspectRatio > 0, bounds.width > 0, bounds.height > 0 else {
            return bounds
        }
        let viewAspect = bounds.width / bounds.height
        if viewAspect > contentAspectRatio {
            let width = bounds.height * contentAspectRatio
            return CGRect(
                x: bounds.midX - width / 2,
                y: 0,
                width: width,
                height: bounds.height
            )
        } else {
            let height = bounds.width / contentAspectRatio
            return CGRect(
                x: 0,
                y: bounds.midY - height / 2,
                width: bounds.width,
                height: height
            )
        }
    }

    private static func nowMicros() -> UInt64 {
        UInt64(Date().timeIntervalSince1970 * 1_000_000)
    }
}
#endif
