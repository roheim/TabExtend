import Foundation

public enum PointerKind: Sendable { case finger, pen, mouse }
public enum PointerPhase: Sendable { case down, move, up, cancel, hover, hoverExit }

/// One finger, pencil or mouse event, with its position as a fraction of the
/// stream.
public struct PointerSample: Sendable {
    public var kind: PointerKind
    public var phase: PointerPhase
    /// Tells fingers apart while they are down.
    public var id: Int
    public var x: Float
    public var y: Float
    /// Mouse buttons held after this event.
    public var buttons: Set<MouseButton>
    /// Seconds on any steady clock.
    public var time: Double

    public init(
        kind: PointerKind, phase: PointerPhase, id: Int, x: Float, y: Float, buttons: Set<MouseButton> = [],
        time: Double
    ) {
        self.kind = kind
        self.phase = phase
        self.id = id
        self.x = x
        self.y = y
        self.buttons = buttons
        self.time = time
    }
}

/// Turns the iPad's touch, pencil, mouse and keyboard events into protocol
/// messages. Mirrors `InputTranslator.kt`.
///
/// - Fingers become multi-touch, so the desktop's own gestures work.
/// - The pencil is a precise pointer: hover moves it, contact clicks and
///   drags, squeeze or double tap right-clicks.
/// - Palm rejection: fingers are ignored while the pencil is touching or
///   hovering, and fingers already down are cancelled when it arrives.
/// - A mouse or trackpad becomes pointer, buttons and wheel.
public struct InputTranslator: Sendable {
    private static let maxSlots: UInt8 = 10
    /// How long after the pencil was last seen fingers stay ignored.
    private static let palmRejection = 0.4
    /// Points of scrolling that make one wheel step.
    private static let scrollStep = 20.0

    private var slots: [Int: UInt8] = [:]
    private var lastPen = -Double.infinity
    private var penDown = false
    private var mouseButtons: Set<MouseButton> = []
    private var keys: Set<UInt16> = []
    private var scrollX = 0.0
    private var scrollY = 0.0

    public init() {}

    public mutating func handle(_ sample: PointerSample) -> [Message] {
        var sample = sample
        // The host drops anything outside its screen, which would leave a
        // drag stuck if it ended in the bars around the picture.
        sample.x = min(max(sample.x, 0), 1)
        sample.y = min(max(sample.y, 0), 1)
        switch sample.kind {
        case .finger: return finger(sample)
        case .pen: return pen(sample)
        case .mouse: return mouse(sample)
        }
    }

    private mutating func finger(_ s: PointerSample) -> [Message] {
        switch s.phase {
        case .down:
            guard s.time - lastPen >= Self.palmRejection, !penDown,
                let slot = (0..<Self.maxSlots).first(where: { !slots.values.contains($0) })
            else { return [] }
            slots[s.id] = slot
            return [.touch(slot: slot, phase: .down, x: s.x, y: s.y)]
        case .move:
            return slots[s.id].map { [.touch(slot: $0, phase: .move, x: s.x, y: s.y)] } ?? []
        case .up, .cancel:
            let phase: TouchPhase = s.phase == .up ? .up : .cancel
            return slots.removeValue(forKey: s.id).map { [.touch(slot: $0, phase: phase, x: s.x, y: s.y)] } ?? []
        case .hover, .hoverExit:
            return []
        }
    }

    private mutating func cancelFingers() -> [Message] {
        defer { slots.removeAll() }
        return slots.values.sorted().map { .touch(slot: $0, phase: .cancel, x: 0, y: 0) }
    }

    private mutating func pen(_ s: PointerSample) -> [Message] {
        lastPen = s.time
        if s.phase == .hoverExit { return [] }
        var out = cancelFingers()
        out.append(.pointerMove(x: s.x, y: s.y))
        if s.phase == .down, !penDown {
            penDown = true
            out.append(.button(.left, pressed: true))
        } else if s.phase == .up || s.phase == .cancel, penDown {
            penDown = false
            out.append(.button(.left, pressed: false))
        }
        return out
    }

    /// The pencil's squeeze or double tap, in place of a barrel button.
    public mutating func penSecondaryClick(time: Double) -> [Message] {
        lastPen = time
        return [.button(.right, pressed: true), .button(.right, pressed: false)]
    }

    private mutating func mouse(_ s: PointerSample) -> [Message] {
        if s.phase == .hoverExit { return [] }
        let now: Set<MouseButton> = s.phase == .cancel ? [] : s.buttons
        var out: [Message] = [.pointerMove(x: s.x, y: s.y)]
        for button in MouseButton.allCases where mouseButtons.contains(button) != now.contains(button) {
            out.append(.button(button, pressed: now.contains(button)))
        }
        mouseButtons = now
        return out
    }

    /// Scrolling by `dx`, `dy` points since the last call, as UIKit reports
    /// it: negative when fingers move up or left.
    public mutating func scroll(dx: Double, dy: Double) -> [Message] {
        scrollX -= dx
        scrollY -= dy
        let horizontal = (scrollX / Self.scrollStep).rounded(.towardZero)
        let vertical = (scrollY / Self.scrollStep).rounded(.towardZero)
        guard horizontal != 0 || vertical != 0 else { return [] }
        scrollX -= horizontal * Self.scrollStep
        scrollY -= vertical * Self.scrollStep
        return [.scroll(horizontal: Int16(clamping: Int(horizontal)), vertical: Int16(clamping: Int(vertical)))]
    }

    /// A physical key, as a Linux evdev code.
    public mutating func key(code: UInt16, pressed: Bool) -> [Message] {
        let changed = pressed ? keys.insert(code).inserted : keys.remove(code) != nil
        return changed ? [.key(code: code, pressed: pressed)] : []
    }

    /// Lift everything, e.g. when the app leaves the foreground.
    public mutating func releaseAll() -> [Message] {
        var out = cancelFingers()
        if penDown { out.append(.button(.left, pressed: false)) }
        out += MouseButton.allCases.filter(mouseButtons.contains).map { .button($0, pressed: false) }
        out += keys.sorted().map { .key(code: $0, pressed: false) }
        penDown = false
        mouseButtons = []
        keys = []
        scrollX = 0
        scrollY = 0
        return out
    }
}

/// USB HID keyboard usages (what `UIKey.keyCode` reports) to the Linux evdev
/// codes the protocol sends. Same table as the kernel's `hid-input.c`.
public enum KeyMap {
    private static let codes: [UInt16] = [
        // 0x00
        0, 0, 0, 0, 30, 48, 46, 32, 18, 33, 34, 35, 23, 36, 37, 38,
        // 0x10
        50, 49, 24, 25, 16, 19, 31, 20, 22, 47, 17, 45, 21, 44, 2, 3,
        // 0x20
        4, 5, 6, 7, 8, 9, 10, 11, 28, 1, 14, 15, 57, 12, 13, 26,
        // 0x30
        27, 43, 43, 39, 40, 41, 51, 52, 53, 58, 59, 60, 61, 62, 63, 64,
        // 0x40
        65, 66, 67, 68, 87, 88, 99, 70, 119, 110, 102, 104, 111, 107, 109, 106,
        // 0x50
        105, 108, 103, 69, 98, 55, 74, 78, 96, 79, 80, 81, 75, 76, 77, 71,
        // 0x60
        72, 73, 82, 83, 86, 127, 116, 117, 183, 184, 185, 186, 187, 188, 189, 190,
        // 0x70
        191, 192, 193, 194, 134, 138, 130, 132, 128, 129, 131, 137, 133, 135, 136, 113,
        // 0x80
        115, 114, 0, 0, 0, 121, 0, 89, 93, 124, 92, 94, 95, 0, 0, 0,
        // 0x90
        122, 123, 90, 91, 85,
    ]
    /// Usages 0xE0–0xE7: the modifiers.
    private static let modifiers: [UInt16] = [29, 42, 56, 125, 97, 54, 100, 126]

    public static func evdev(fromHID usage: Int) -> UInt16? {
        if (0xe0...0xe7).contains(usage) { return modifiers[usage - 0xe0] }
        guard codes.indices.contains(usage), codes[usage] != 0 else { return nil }
        return codes[usage]
    }
}
