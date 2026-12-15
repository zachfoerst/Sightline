import Foundation

public struct NormalizedPoint: Codable, Sendable, Hashable {
    public var x: Double
    public var y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }

    public static let center = NormalizedPoint(x: 0.5, y: 0.5)

    public var clamped: NormalizedPoint {
        NormalizedPoint(
            x: min(max(x, 0), 1),
            y: min(max(y, 0), 1)
        )
    }
}

public struct KeyModifiers: OptionSet, Codable, Sendable, Hashable {
    public let rawValue: UInt32

    public init(rawValue: UInt32) {
        self.rawValue = rawValue
    }

    public static let shift = KeyModifiers(rawValue: 1 << 0)
    public static let control = KeyModifiers(rawValue: 1 << 1)
    public static let option = KeyModifiers(rawValue: 1 << 2)
    public static let command = KeyModifiers(rawValue: 1 << 3)
    public static let capsLock = KeyModifiers(rawValue: 1 << 4)
    public static let function = KeyModifiers(rawValue: 1 << 5)

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        self.init(rawValue: try container.decode(UInt32.self))
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}

public enum PointerButton: String, Codable, Sendable {
    case left
    case right
    case middle
}

public enum PointerPhase: String, Codable, Sendable {
    case hover
    case down
    case move
    case up
    case cancel
}

public struct PointerEvent: Codable, Sendable, Equatable {
    public var displayID: UInt32
    public var point: NormalizedPoint
    public var button: PointerButton
    public var clickCount: Int
    public var modifiers: KeyModifiers
    public var pressure: Double?
    public var timestampMicros: UInt64

    public init(
        displayID: UInt32,
        point: NormalizedPoint,
        button: PointerButton = .left,
        clickCount: Int = 1,
        modifiers: KeyModifiers = [],
        pressure: Double? = nil,
        timestampMicros: UInt64 = 0
    ) {
        self.displayID = displayID
        self.point = point
        self.button = button
        self.clickCount = clickCount
        self.modifiers = modifiers
        self.pressure = pressure
        self.timestampMicros = timestampMicros
    }
}

public enum ScrollPhase: String, Codable, Sendable {
    case began
    case changed
    case ended
}

public struct ScrollEvent: Codable, Sendable, Equatable {
    public var displayID: UInt32
    public var center: NormalizedPoint
    public var deltaX: Double
    public var deltaY: Double
    public var isPrecise: Bool
    public var phase: ScrollPhase
    public var modifiers: KeyModifiers
    public var timestampMicros: UInt64

    public init(
        displayID: UInt32,
        center: NormalizedPoint = .center,
        deltaX: Double,
        deltaY: Double,
        isPrecise: Bool = true,
        phase: ScrollPhase = .changed,
        modifiers: KeyModifiers = [],
        timestampMicros: UInt64 = 0
    ) {
        self.displayID = displayID
        self.center = center
        self.deltaX = deltaX
        self.deltaY = deltaY
        self.isPrecise = isPrecise
        self.phase = phase
        self.modifiers = modifiers
        self.timestampMicros = timestampMicros
    }
}

public struct KeyEvent: Codable, Sendable, Equatable {
    public var keyCode: UInt16
    public var isDown: Bool
    public var isRepeat: Bool
    public var modifiers: KeyModifiers
    public var timestampMicros: UInt64

    public init(
        keyCode: UInt16,
        isDown: Bool,
        isRepeat: Bool = false,
        modifiers: KeyModifiers = [],
        timestampMicros: UInt64 = 0
    ) {
        self.keyCode = keyCode
        self.isDown = isDown
        self.isRepeat = isRepeat
        self.modifiers = modifiers
        self.timestampMicros = timestampMicros
    }
}

public enum SystemGestureKind: String, Codable, Sendable {
    case missionControl
    case applicationWindows
    case spacePrevious
    case spaceNext
    case showDesktop
    case launchpad
    case appSwitcher
}

public enum GesturePhase: String, Codable, Sendable {
    case began
    case changed
    case ended
}

public struct SystemGestureEvent: Codable, Sendable, Equatable {
    public var kind: SystemGestureKind
    public var phase: GesturePhase
    public var timestampMicros: UInt64

    public init(kind: SystemGestureKind, phase: GesturePhase = .ended, timestampMicros: UInt64 = 0) {
        self.kind = kind
        self.phase = phase
        self.timestampMicros = timestampMicros
    }
}

public struct MagnifyEvent: Codable, Sendable, Equatable {
    public var displayID: UInt32
    public var center: NormalizedPoint
    public var scale: Double
    public var phase: GesturePhase
    public var modifiers: KeyModifiers
    public var timestampMicros: UInt64

    public init(
        displayID: UInt32,
        center: NormalizedPoint = .center,
        scale: Double,
        phase: GesturePhase = .changed,
        modifiers: KeyModifiers = [],
        timestampMicros: UInt64 = 0
    ) {
        self.displayID = displayID
        self.center = center
        self.scale = scale
        self.phase = phase
        self.modifiers = modifiers
        self.timestampMicros = timestampMicros
    }
}

public enum InputEvent: Codable, Sendable, Equatable {
    case pointer(PointerPhase, PointerEvent)
    case scroll(ScrollEvent)
    case key(KeyEvent)
    case text(String)
    case systemGesture(SystemGestureEvent)
    case magnify(MagnifyEvent)
}
