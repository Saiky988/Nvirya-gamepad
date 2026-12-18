import Foundation
import os

/// Low-overhead lock-protected controller & virtual mouse state shared between
/// the UIKit multi-touch thread and the UDP transmission queue.
final class GamepadState {
    private var lock = os_unfair_lock_s()

    // Gamepad state
    private var buttons: GamepadButtons = []
    private var lx: Int16 = 0
    private var ly: Int16 = 0
    private var rx: Int16 = 0
    private var ry: Int16 = 0
    private var lt: UInt8 = 0
    private var rt: UInt8 = 0

    // Virtual Mouse Mode state
    private var mouseMode: Bool = false
    private var mouseLeftHeld: Bool = false
    private var mouseRightHeld: Bool = false
    private var mouseEscHeld: Bool = false
    private var mouseEnterHeld: Bool = false
    private var mouseTapActive: Bool = false
    private var pendingDx: Int32 = 0
    private var pendingDy: Int32 = 0
    private var scrollStickNormY: Double = 0.0
    private var scrollAccumulator: Double = 0.0

    func setMouseMode(_ enabled: Bool) {
        os_unfair_lock_lock(&lock)
        mouseMode = enabled
        buttons = []
        lx = 0
        ly = 0
        rx = 0
        ry = 0
        lt = 0
        rt = 0
        mouseLeftHeld = false
        mouseRightHeld = false
        mouseEscHeld = false
        mouseEnterHeld = false
        mouseTapActive = false
        pendingDx = 0
        pendingDy = 0
        scrollStickNormY = 0.0
        scrollAccumulator = 0.0
        os_unfair_lock_unlock(&lock)
    }

    func setMouseLeft(pressed: Bool) -> Bool {
        os_unfair_lock_lock(&lock)
        let changed = (mouseLeftHeld != pressed)
        mouseLeftHeld = pressed
        os_unfair_lock_unlock(&lock)
        return changed
    }

    func setMouseRight(pressed: Bool) -> Bool {
        os_unfair_lock_lock(&lock)
        let changed = (mouseRightHeld != pressed)
        mouseRightHeld = pressed
        os_unfair_lock_unlock(&lock)
        return changed
    }

    func setMouseEsc(pressed: Bool) -> Bool {
        os_unfair_lock_lock(&lock)
        let changed = (mouseEscHeld != pressed)
        mouseEscHeld = pressed
        os_unfair_lock_unlock(&lock)
        return changed
    }

    func setMouseEnter(pressed: Bool) -> Bool {
        os_unfair_lock_lock(&lock)
        let changed = (mouseEnterHeld != pressed)
        mouseEnterHeld = pressed
        os_unfair_lock_unlock(&lock)
        return changed
    }

    func setMouseTapActive(_ active: Bool) {
        os_unfair_lock_lock(&lock)
        mouseTapActive = active
        os_unfair_lock_unlock(&lock)
    }

    func addMouseDelta(dx: Int32, dy: Int32) {
        os_unfair_lock_lock(&lock)
        pendingDx = min(max(pendingDx + dx, -1024), 1024)
        pendingDy = min(max(pendingDy + dy, -1024), 1024)
        os_unfair_lock_unlock(&lock)
    }

    /// Accepts normalized stick Y in [-1.0, 1.0] (negative = up, positive = down).
    func setMouseScrollStick(normY: Double) {
        os_unfair_lock_lock(&lock)
        scrollStickNormY = normY
        if abs(normY) < 0.2 {
            scrollAccumulator = 0.0
        }
        os_unfair_lock_unlock(&lock)
    }

    func setButton(_ button: GamepadButtons, pressed: Bool) -> Bool {
        os_unfair_lock_lock(&lock)
        let previous = buttons
        if pressed {
            buttons.insert(button)
        } else {
            buttons.remove(button)
        }
        let changed = (buttons != previous)
        os_unfair_lock_unlock(&lock)
        return changed
    }

    /// Atomically applies the combined digital button mask + analog trigger values
    /// (merging standard buttons, Hold combos, Toggle combos, and Turbo pulses).
    func setGamepadDigitalState(mask: UInt16, lt newLt: UInt8, rt newRt: UInt8) -> Bool {
        os_unfair_lock_lock(&lock)
        let nextButtons = GamepadButtons(rawValue: mask & 0x7FFF)
        let changed = (buttons != nextButtons) || (lt != newLt) || (rt != newRt)
        buttons = nextButtons
        lt = newLt
        rt = newRt
        os_unfair_lock_unlock(&lock)
        return changed
    }

    func setLeftTrigger(_ value: UInt8) -> Bool {
        os_unfair_lock_lock(&lock)
        let changed = (lt != value)
        lt = value
        os_unfair_lock_unlock(&lock)
        return changed
    }

    func setRightTrigger(_ value: UInt8) -> Bool {
        os_unfair_lock_lock(&lock)
        let changed = (rt != value)
        rt = value
        os_unfair_lock_unlock(&lock)
        return changed
    }

    func setLeftStick(x: Int16, y: Int16) {
        os_unfair_lock_lock(&lock)
        lx = x
        ly = y
        os_unfair_lock_unlock(&lock)
    }

    func setRightStick(x: Int16, y: Int16) {
        os_unfair_lock_lock(&lock)
        rx = x
        ry = y
        os_unfair_lock_unlock(&lock)
    }

    func resetAll() {
        os_unfair_lock_lock(&lock)
        buttons = []
        lx = 0
        ly = 0
        rx = 0
        ry = 0
        lt = 0
        rt = 0
        mouseLeftHeld = false
        mouseRightHeld = false
        mouseEscHeld = false
        mouseEnterHeld = false
        mouseTapActive = false
        pendingDx = 0
        pendingDy = 0
        scrollStickNormY = 0.0
        scrollAccumulator = 0.0
        os_unfair_lock_unlock(&lock)
    }

    func snapshot(seq: UInt16) -> GamepadPacket {
        os_unfair_lock_lock(&lock)
        defer { os_unfair_lock_unlock(&lock) }

        if mouseMode {
            let emitDx = min(max(pendingDx, -127), 127)
            let emitDy = min(max(pendingDy, -127), 127)
            pendingDx -= emitDx
            pendingDy -= emitDy

            var wheelDelta: Int16 = 0
            if abs(scrollStickNormY) >= 0.2 {
                scrollAccumulator += (-scrollStickNormY) * 0.20
                if scrollAccumulator >= 1.0 {
                    wheelDelta = 1
                    scrollAccumulator -= 1.0
                } else if scrollAccumulator <= -1.0 {
                    wheelDelta = -1
                    scrollAccumulator += 1.0
                }
            }

            var mouseButtons: GamepadButtons = [.mouseMode]
            if mouseLeftHeld || mouseTapActive {
                mouseButtons.insert(.mouseLeft)
            }
            if mouseRightHeld {
                mouseButtons.insert(.mouseRight)
            }
            if mouseEscHeld {
                mouseButtons.insert(.mouseEsc)
            }
            if mouseEnterHeld {
                mouseButtons.insert(.mouseEnter)
            }

            return GamepadPacket(
                buttons: mouseButtons.rawValue,
                lx: 0,
                ly: wheelDelta,
                rx: Int16(emitDx),
                ry: Int16(emitDy),
                lt: 0,
                rt: 0,
                seq: seq
            )
        }

        return GamepadPacket(
            buttons: buttons.rawValue,
            lx: lx,
            ly: ly,
            rx: rx,
            ry: ry,
            lt: lt,
            rt: rt,
            seq: seq
        )
    }
}
