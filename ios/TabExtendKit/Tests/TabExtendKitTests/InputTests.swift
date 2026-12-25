import Testing

@testable import TabExtendKit

private func finger(_ phase: PointerPhase, _ id: Int, _ x: Float = 0.5, _ y: Float = 0.5, at time: Double = 10) -> PointerSample {
    PointerSample(kind: .finger, phase: phase, id: id, x: x, y: y, time: time)
}
private func pen(_ phase: PointerPhase, _ x: Float = 0.5, _ y: Float = 0.5, at time: Double = 10) -> PointerSample {
    PointerSample(kind: .pen, phase: phase, id: 999, x: x, y: y, time: time)
}
private func mouse(_ phase: PointerPhase, _ buttons: Set<MouseButton> = [], _ x: Float = 0.5, _ y: Float = 0.5) -> PointerSample {
    PointerSample(kind: .mouse, phase: phase, id: 1, x: x, y: y, buttons: buttons, time: 10)
}

private func check<T: Equatable>(_ actual: T, _ expected: T, sourceLocation: SourceLocation = #_sourceLocation) {
    #expect(actual == expected, sourceLocation: sourceLocation)
}

@Suite struct InputTests {
    @Test func fingersBecomeMultiTouchInSmallReusedSlots() {
        var input = InputTranslator()
        check(input.handle(finger(.down, 5000, 0.1, 0.2)), [.touch(slot: 0, phase: .down, x: 0.1, y: 0.2)])
        check(input.handle(finger(.down, 7)), [.touch(slot: 1, phase: .down, x: 0.5, y: 0.5)])
        check(input.handle(finger(.move, 5000, 0.3, 0.4)), [.touch(slot: 0, phase: .move, x: 0.3, y: 0.4)])
        check(input.handle(finger(.up, 5000)), [.touch(slot: 0, phase: .up, x: 0.5, y: 0.5)])
        check(input.handle(finger(.down, 8)), [.touch(slot: 0, phase: .down, x: 0.5, y: 0.5)])
        check(input.handle(finger(.cancel, 7)), [.touch(slot: 1, phase: .cancel, x: 0.5, y: 0.5)])
        check(input.handle(finger(.move, 42)), [])  // never seen going down
    }

    @Test func atMostTenFingers() {
        var input = InputTranslator()
        for id in 0..<10 { check(input.handle(finger(.down, id)).count, 1) }
        check(input.handle(finger(.down, 10)), [])
    }

    @Test func positionsStayInsideTheScreen() {
        var input = InputTranslator()
        check(input.handle(finger(.down, 1, -0.2, 1.7)), [.touch(slot: 0, phase: .down, x: 0, y: 1)])
    }

    @Test func pencilIsAPrecisePointer() {
        var input = InputTranslator()
        check(input.handle(pen(.hover, 0.1, 0.1)), [.pointerMove(x: 0.1, y: 0.1)])
        check(input.handle(pen(.down, 0.2, 0.2)), [.pointerMove(x: 0.2, y: 0.2), .button(.left, pressed: true)])
        check(input.handle(pen(.move, 0.3, 0.3)), [.pointerMove(x: 0.3, y: 0.3)])
        check(input.handle(pen(.up, 0.3, 0.3)), [.pointerMove(x: 0.3, y: 0.3), .button(.left, pressed: false)])
        check(input.penSecondaryClick(time: 11), [.button(.right, pressed: true), .button(.right, pressed: false)])
    }

    @Test func pencilCancelsFingersAndRejectsThePalmForAWhile() {
        var input = InputTranslator()
        _ = input.handle(finger(.down, 1))
        check(input.handle(pen(.hover, at: 10)), [.touch(slot: 0, phase: .cancel, x: 0, y: 0), .pointerMove(x: 0.5, y: 0.5)])
        check(input.handle(finger(.down, 2, at: 10.3)), [])
        check(input.handle(finger(.move, 2, at: 10.5)), [])  // still ignored: it landed during the pen
        check(input.handle(finger(.down, 3, at: 10.5)), [.touch(slot: 0, phase: .down, x: 0.5, y: 0.5)])
    }

    @Test func leavingHoverRestartsThePalmWindow() {
        var input = InputTranslator()
        _ = input.handle(pen(.hover, at: 10))
        check(input.handle(pen(.hoverExit, at: 20)), [])
        check(input.handle(finger(.down, 1, at: 20.2)), [])
    }

    @Test func mouseAndTrackpadAreAPointerWithButtons() {
        var input = InputTranslator()
        check(input.handle(mouse(.hover)), [.pointerMove(x: 0.5, y: 0.5)])
        check(input.handle(mouse(.down, [.left])), [.pointerMove(x: 0.5, y: 0.5), .button(.left, pressed: true)])
        check(input.handle(mouse(.move, [.left, .right])), [.pointerMove(x: 0.5, y: 0.5), .button(.right, pressed: true)])
        check(input.handle(mouse(.up, [])), [
            .pointerMove(x: 0.5, y: 0.5), .button(.left, pressed: false), .button(.right, pressed: false),
        ])
    }

    @Test func scrollingTurnsPointsIntoWheelSteps() {
        var input = InputTranslator()
        // Fingers moving up (negative) scroll down (positive), like Android.
        check(input.scroll(dx: 0, dy: -10), [])
        check(input.scroll(dx: 0, dy: -35), [.scroll(horizontal: 0, vertical: 2)])  // 45 points so far
        check(input.scroll(dx: 40, dy: 25), [.scroll(horizontal: -2, vertical: -1)])
    }

    @Test func keysAreSentOnceAndNothingStaysPressed() {
        var input = InputTranslator()
        check(input.key(code: 30, pressed: true), [.key(code: 30, pressed: true)])
        check(input.key(code: 30, pressed: true), [])  // auto-repeat
        check(input.key(code: 30, pressed: false), [.key(code: 30, pressed: false)])
        check(input.key(code: 30, pressed: false), [])
        _ = input.key(code: 125, pressed: true)
        _ = input.handle(mouse(.down, [.left]))
        _ = input.handle(finger(.down, 1))
        check(input.releaseAll(), [
            .touch(slot: 0, phase: .cancel, x: 0, y: 0),
            .button(.left, pressed: false),
            .key(code: 125, pressed: false),
        ])
        check(input.releaseAll(), [])
    }

    @Test func hardwareKeysMapToLinuxKeyCodes() {
        // (USB HID usage, evdev code from linux/input-event-codes.h)
        let pairs: [(Int, UInt16)] = [
            (0x04, 30), (0x1d, 44), (0x1e, 2), (0x27, 11), (0x28, 28), (0x29, 1), (0x2a, 14), (0x2b, 15),
            (0x2c, 57), (0x35, 41), (0x39, 58), (0x3a, 59), (0x45, 88), (0x4a, 102), (0x4c, 111),
            (0x4f, 106), (0x50, 105), (0x51, 108), (0x52, 103), (0x59, 79), (0x64, 86), (0xe0, 29),
            (0xe1, 42), (0xe2, 56), (0xe3, 125), (0xe4, 97), (0xe5, 54), (0xe6, 100), (0xe7, 126),
        ]
        for (usage, code) in pairs {
            #expect(KeyMap.evdev(fromHID: usage) == code, "usage \(usage)")
        }
        #expect(KeyMap.evdev(fromHID: 0) == nil)
        #expect(KeyMap.evdev(fromHID: 0xffff) == nil)
    }
}
