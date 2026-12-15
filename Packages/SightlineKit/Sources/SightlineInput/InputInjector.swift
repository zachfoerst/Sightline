#if os(macOS)
import CoreGraphics
import Foundation
import SightlineProtocol

public enum InputInjectionError: Error, LocalizedError {
    case displayNotFound(UInt32)

    public var errorDescription: String? {
        switch self {
        case .displayNotFound(let displayID):
            return "No geometry for display \(displayID)"
        }
    }
}

public final class InputInjector {
    private let source: CGEventSource?

    public init() {
        self.source = CGEventSource(stateID: .hidSystemState)
    }

    public func inject(_ event: InputEvent) throws {
        switch event {
        case let .pointer(phase, pointer):
            try injectPointer(phase: phase, event: pointer)
        case let .scroll(scroll):
            try injectScroll(scroll)
        case let .key(key):
            injectKey(key)
        case let .text(text):
            injectText(text)
        case let .systemGesture(gesture):
            injectSystemGesture(gesture)
        case let .magnify(magnify):
            try injectMagnify(magnify)
        }
    }

    private func injectPointer(phase: PointerPhase, event: PointerEvent) throws {
        guard let geometry = DisplayGeometry.geometry(for: event.displayID) else {
            throw InputInjectionError.displayNotFound(event.displayID)
        }
        let point = geometry.globalPoint(from: event.point)

        let eventType: CGEventType
        switch phase {
        case .hover:
            eventType = .mouseMoved
        case .down:
            eventType = mouseDownType(for: event.button)
        case .move:
            eventType = mouseDraggedType(for: event.button)
        case .up, .cancel:
            eventType = mouseUpType(for: event.button)
        }

        guard let mouseEvent = CGEvent(
            mouseEventSource: source,
            mouseType: eventType,
            mouseCursorPosition: point,
            mouseButton: cgMouseButton(for: event.button)
        ) else {
            return
        }
        mouseEvent.flags = cgFlags(from: event.modifiers)
        if event.clickCount > 0 {
            mouseEvent.setIntegerValueField(.mouseEventClickState, value: Int64(event.clickCount))
        }
        mouseEvent.post(tap: .cghidEventTap)
    }

    private func injectScroll(_ event: ScrollEvent) throws {
        guard let geometry = DisplayGeometry.geometry(for: event.displayID) else {
            throw InputInjectionError.displayNotFound(event.displayID)
        }
        let point = geometry.globalPoint(from: event.center)
        if let move = CGEvent(
            mouseEventSource: source,
            mouseType: .mouseMoved,
            mouseCursorPosition: point,
            mouseButton: .left
        ) {
            move.post(tap: .cghidEventTap)
        }

        let units: CGScrollEventUnit = event.isPrecise ? .pixel : .line
        guard let scroll = CGEvent(
            scrollWheelEvent2Source: source,
            units: units,
            wheelCount: 2,
            wheel1: Int32(event.deltaY.rounded()),
            wheel2: Int32(event.deltaX.rounded()),
            wheel3: 0
        ) else {
            return
        }
        scroll.flags = cgFlags(from: event.modifiers)
        scroll.post(tap: .cghidEventTap)
    }

    private func injectKey(_ event: KeyEvent) {
        guard let keyEvent = CGEvent(
            keyboardEventSource: source,
            virtualKey: CGKeyCode(event.keyCode),
            keyDown: event.isDown
        ) else {
            return
        }
        keyEvent.flags = cgFlags(from: event.modifiers)
        if event.isRepeat {
            keyEvent.setIntegerValueField(.keyboardEventAutorepeat, value: 1)
        }
        keyEvent.post(tap: .cghidEventTap)
    }

    private func injectText(_ text: String) {
        let utf16 = Array(text.utf16)
        guard !utf16.isEmpty else { return }
        utf16.withUnsafeBufferPointer { buffer in
            guard let base = buffer.baseAddress else { return }
            if let down = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: true) {
                down.keyboardSetUnicodeString(stringLength: utf16.count, unicodeString: base)
                down.post(tap: .cghidEventTap)
            }
            if let up = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: false) {
                up.keyboardSetUnicodeString(stringLength: utf16.count, unicodeString: base)
                up.post(tap: .cghidEventTap)
            }
        }
    }

    private func injectSystemGesture(_ event: SystemGestureEvent) {
        switch event.kind {
        case .missionControl:
            postKeyPair(keyCode: 126, flags: .maskControl)
        case .applicationWindows:
            postKeyPair(keyCode: 125, flags: .maskControl)
        case .spacePrevious:
            postKeyPair(keyCode: 123, flags: .maskControl)
        case .spaceNext:
            postKeyPair(keyCode: 124, flags: .maskControl)
        case .showDesktop:
            postKeyPair(keyCode: 103, flags: [])
        case .launchpad:
            postKeyPair(keyCode: 118, flags: [])
        case .appSwitcher:
            postKeyPair(keyCode: 48, flags: .maskCommand)
        }
    }

    private func injectMagnify(_ event: MagnifyEvent) throws {
        guard let geometry = DisplayGeometry.geometry(for: event.displayID) else {
            throw InputInjectionError.displayNotFound(event.displayID)
        }
        let point = geometry.globalPoint(from: event.center)
        if let move = CGEvent(
            mouseEventSource: source,
            mouseType: .mouseMoved,
            mouseCursorPosition: point,
            mouseButton: .left
        ) {
            move.post(tap: .cghidEventTap)
        }

        let delta = (event.scale - 1.0) * 200.0
        guard let scroll = CGEvent(
            scrollWheelEvent2Source: source,
            units: .pixel,
            wheelCount: 1,
            wheel1: Int32(delta.rounded()),
            wheel2: 0,
            wheel3: 0
        ) else {
            return
        }
        scroll.flags = cgFlags(from: event.modifiers).union(.maskCommand)
        scroll.post(tap: .cghidEventTap)
    }

    private func postKeyPair(keyCode: CGKeyCode, flags: CGEventFlags) {
        if let down = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true) {
            down.flags = flags
            down.post(tap: .cghidEventTap)
        }
        if let up = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false) {
            up.flags = flags
            up.post(tap: .cghidEventTap)
        }
    }

    private func cgMouseButton(for button: PointerButton) -> CGMouseButton {
        switch button {
        case .left:
            return .left
        case .right:
            return .right
        case .middle:
            return .center
        }
    }

    private func mouseDownType(for button: PointerButton) -> CGEventType {
        switch button {
        case .left:
            return .leftMouseDown
        case .right:
            return .rightMouseDown
        case .middle:
            return .otherMouseDown
        }
    }

    private func mouseDraggedType(for button: PointerButton) -> CGEventType {
        switch button {
        case .left:
            return .leftMouseDragged
        case .right:
            return .rightMouseDragged
        case .middle:
            return .otherMouseDragged
        }
    }

    private func mouseUpType(for button: PointerButton) -> CGEventType {
        switch button {
        case .left:
            return .leftMouseUp
        case .right:
            return .rightMouseUp
        case .middle:
            return .otherMouseUp
        }
    }

    private func cgFlags(from modifiers: KeyModifiers) -> CGEventFlags {
        var flags: CGEventFlags = []
        if modifiers.contains(.shift) { flags.insert(.maskShift) }
        if modifiers.contains(.control) { flags.insert(.maskControl) }
        if modifiers.contains(.option) { flags.insert(.maskAlternate) }
        if modifiers.contains(.command) { flags.insert(.maskCommand) }
        if modifiers.contains(.capsLock) { flags.insert(.maskAlphaShift) }
        if modifiers.contains(.function) { flags.insert(.maskSecondaryFn) }
        return flags
    }
}
#endif
