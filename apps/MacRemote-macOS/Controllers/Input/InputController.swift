import AppKit
import Carbon.HIToolbox
import CoreGraphics
import MacRemoteProtocol

/// Posts synthetic keyboard and mouse events through Quartz Event Services.
/// Requires the user to allow the app under Privacy & Security → Accessibility.
final class InputController {
    private let source = CGEventSource(stateID: .hidSystemState)
    private var pressedButtons: Set<MouseButton> = []
    private var scrollRemainder = CGPoint.zero
    /// Where the last move put the pointer, and when.
    private var lastPointerTarget: CGPoint?
    private var lastPointerMove = ContinuousClock.now

    // MARK: Keyboard

    func press(_ key: Key, modifiers: [KeyModifier] = []) {
        press(keyCode: Self.keyCode(for: key), flags: Self.flags(for: modifiers))
    }

    func press(keyCode: CGKeyCode, flags: CGEventFlags = []) {
        let down = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true)
        let up = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false)
        down?.flags = flags
        up?.flags = flags
        down?.post(tap: .cghidEventTap)
        up?.post(tap: .cghidEventTap)
    }

    /// Types text as Unicode, independent of the active keyboard layout.
    func type(_ text: String) {
        var chunk = ""
        func flush() {
            guard !chunk.isEmpty else { return }
            var units = Array(chunk.utf16)
            let down = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: true)
            let up = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: false)
            down?.keyboardSetUnicodeString(stringLength: units.count, unicodeString: &units)
            up?.keyboardSetUnicodeString(stringLength: units.count, unicodeString: &units)
            down?.post(tap: .cghidEventTap)
            up?.post(tap: .cghidEventTap)
            chunk = ""
        }

        for character in text {
            if character == "\n" || character == "\r" {
                flush()
                press(.returnKey)
            } else if character == "\t" {
                flush()
                press(.tab)
            } else {
                // Keep each event short; some apps drop long Unicode strings.
                if chunk.utf16.count + character.utf16.count > 16 { flush() }
                chunk.append(character)
            }
        }
        flush()
    }

    // MARK: Pointer

    func movePointer(dx: Double, dy: Double) {
        let current = pointerLocation()
        let target = clampToDisplays(CGPoint(x: current.x + dx, y: current.y + dy), from: current)
        lastPointerTarget = target
        lastPointerMove = .now

        let type: CGEventType
        let button: CGMouseButton
        if pressedButtons.contains(.left) {
            type = .leftMouseDragged
            button = .left
        } else if pressedButtons.contains(.right) {
            type = .rightMouseDragged
            button = .right
        } else {
            type = .mouseMoved
            button = .left
        }

        let event = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: target, mouseButton: button)
        event?.setIntegerValueField(.mouseEventDeltaX, value: Int64(dx.rounded()))
        event?.setIntegerValueField(.mouseEventDeltaY, value: Int64(dy.rounded()))
        event?.post(tap: .cghidEventTap)
    }

    /// Posts one click. The phone sends `count` 2 or 3 for taps in quick succession,
    /// which macOS treats as double- and triple-clicks.
    func click(_ button: MouseButton, count: Int) {
        let location = pointerLocation()
        let (downType, upType, cgButton) = Self.eventTypes(for: button)
        let clickState = Int64(max(1, count))
        let down = CGEvent(mouseEventSource: source, mouseType: downType, mouseCursorPosition: location, mouseButton: cgButton)
        let up = CGEvent(mouseEventSource: source, mouseType: upType, mouseCursorPosition: location, mouseButton: cgButton)
        down?.setIntegerValueField(.mouseEventClickState, value: clickState)
        up?.setIntegerValueField(.mouseEventClickState, value: clickState)
        down?.post(tap: .cghidEventTap)
        up?.post(tap: .cghidEventTap)
    }

    func setButton(_ button: MouseButton, pressed: Bool) {
        guard pressedButtons.contains(button) != pressed else { return }
        let (downType, upType, cgButton) = Self.eventTypes(for: button)
        let event = CGEvent(
            mouseEventSource: source,
            mouseType: pressed ? downType : upType,
            mouseCursorPosition: pointerLocation(),
            mouseButton: cgButton
        )
        event?.setIntegerValueField(.mouseEventClickState, value: 1)
        event?.post(tap: .cghidEventTap)
        if pressed {
            pressedButtons.insert(button)
        } else {
            pressedButtons.remove(button)
        }
    }

    /// Releases any held buttons, for example when the phone disconnects mid-drag.
    func releaseAllButtons() {
        for button in pressedButtons {
            setButton(button, pressed: false)
        }
    }

    func scroll(dx: Double, dy: Double) {
        let x = dx + scrollRemainder.x
        let y = dy + scrollRemainder.y
        let wholeX = x.rounded(.towardZero)
        let wholeY = y.rounded(.towardZero)
        scrollRemainder = CGPoint(x: x - wholeX, y: y - wholeY)
        guard wholeX != 0 || wholeY != 0 else { return }

        let event = CGEvent(
            scrollWheelEvent2Source: source,
            units: .pixel,
            wheelCount: 2,
            wheel1: Int32(wholeY),
            wheel2: Int32(wholeX),
            wheel3: 0
        )
        event?.post(tap: .cghidEventTap)
    }

    // MARK: Media keys

    /// Media key codes from IOKit's `ev_keymap.h`.
    enum MediaKey: Int32 {
        case soundUp = 0
        case soundDown = 1
        case mute = 7
        case play = 16
        case next = 17
        case previous = 18
    }

    /// Posts a hardware-style media key, which macOS routes to the current Now Playing app.
    func press(_ key: MediaKey) {
        func post(down: Bool) {
            let flags = NSEvent.ModifierFlags(rawValue: down ? 0xA00 : 0xB00)
            let data1 = Int((key.rawValue << 16) | (down ? 0xA00 : 0xB00))
            let event = NSEvent.otherEvent(
                with: .systemDefined,
                location: .zero,
                modifierFlags: flags,
                timestamp: 0,
                windowNumber: 0,
                context: nil,
                subtype: 8,
                data1: data1,
                data2: -1
            )
            event?.cgEvent?.post(tap: .cghidEventTap)
        }
        post(down: true)
        post(down: false)
    }

    // MARK: Helpers

    /// The pointer's position for the next event. Moves arrive milliseconds apart, often
    /// before the cursor has caught up with the last one, so a recent move's target is
    /// used instead of the reported position, which would drop part of the movement.
    private func pointerLocation() -> CGPoint {
        if let lastPointerTarget, ContinuousClock.now - lastPointerMove < .milliseconds(100) {
            return lastPointerTarget
        }
        return CGEvent(source: nil)?.location ?? .zero
    }

    private func clampToDisplays(_ point: CGPoint, from current: CGPoint) -> CGPoint {
        var count: UInt32 = 0
        CGGetActiveDisplayList(0, nil, &count)
        var displays = [CGDirectDisplayID](repeating: 0, count: Int(count))
        CGGetActiveDisplayList(count, &displays, &count)
        let bounds = displays.map(CGDisplayBounds)

        if bounds.contains(where: { $0.contains(point) }) {
            return point
        }
        guard let screen = bounds.first(where: { $0.contains(current) }) ?? bounds.first else {
            return point
        }
        return CGPoint(
            x: min(max(point.x, screen.minX), screen.maxX - 1),
            y: min(max(point.y, screen.minY), screen.maxY - 1)
        )
    }

    private static func eventTypes(for button: MouseButton) -> (CGEventType, CGEventType, CGMouseButton) {
        switch button {
        case .left: (.leftMouseDown, .leftMouseUp, .left)
        case .right: (.rightMouseDown, .rightMouseUp, .right)
        }
    }

    static func flags(for modifiers: [KeyModifier]) -> CGEventFlags {
        var flags: CGEventFlags = []
        for modifier in modifiers {
            switch modifier {
            case .command: flags.insert(.maskCommand)
            case .option: flags.insert(.maskAlternate)
            case .control: flags.insert(.maskControl)
            case .shift: flags.insert(.maskShift)
            }
        }
        return flags
    }

    static func keyCode(for key: Key) -> CGKeyCode {
        let code: Int = switch key {
        case .returnKey: kVK_Return
        case .delete: kVK_Delete
        case .forwardDelete: kVK_ForwardDelete
        case .tab: kVK_Tab
        case .escape: kVK_Escape
        case .space: kVK_Space
        case .up: kVK_UpArrow
        case .down: kVK_DownArrow
        case .left: kVK_LeftArrow
        case .right: kVK_RightArrow
        case .pageUp: kVK_PageUp
        case .pageDown: kVK_PageDown
        case .home: kVK_Home
        case .end: kVK_End
        case .a: kVK_ANSI_A
        case .b: kVK_ANSI_B
        case .c: kVK_ANSI_C
        case .d: kVK_ANSI_D
        case .e: kVK_ANSI_E
        case .f: kVK_ANSI_F
        case .g: kVK_ANSI_G
        case .h: kVK_ANSI_H
        case .i: kVK_ANSI_I
        case .j: kVK_ANSI_J
        case .k: kVK_ANSI_K
        case .l: kVK_ANSI_L
        case .m: kVK_ANSI_M
        case .n: kVK_ANSI_N
        case .o: kVK_ANSI_O
        case .p: kVK_ANSI_P
        case .q: kVK_ANSI_Q
        case .r: kVK_ANSI_R
        case .s: kVK_ANSI_S
        case .t: kVK_ANSI_T
        case .u: kVK_ANSI_U
        case .v: kVK_ANSI_V
        case .w: kVK_ANSI_W
        case .x: kVK_ANSI_X
        case .y: kVK_ANSI_Y
        case .z: kVK_ANSI_Z
        case .digit0: kVK_ANSI_0
        case .digit1: kVK_ANSI_1
        case .digit2: kVK_ANSI_2
        case .digit3: kVK_ANSI_3
        case .digit4: kVK_ANSI_4
        case .digit5: kVK_ANSI_5
        case .digit6: kVK_ANSI_6
        case .digit7: kVK_ANSI_7
        case .digit8: kVK_ANSI_8
        case .digit9: kVK_ANSI_9
        case .leftBracket: kVK_ANSI_LeftBracket
        case .rightBracket: kVK_ANSI_RightBracket
        case .comma: kVK_ANSI_Comma
        case .period: kVK_ANSI_Period
        case .minus: kVK_ANSI_Minus
        case .equal: kVK_ANSI_Equal
        }
        return CGKeyCode(code)
    }
}
