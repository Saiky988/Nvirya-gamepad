package com.nvirya.gamepad

import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min

/**
 * 16-byte Little-Endian UDP Fast Path (magic 0x4746) + Protocol v2 Control Plane (magic 0x4750).
 */
object GamepadButtons {
    const val A = 1 shl 0
    const val B = 1 shl 1
    const val X = 1 shl 2
    const val Y = 1 shl 3
    const val LB = 1 shl 4
    const val RB = 1 shl 5
    const val SELECT = 1 shl 6
    const val START = 1 shl 7
    const val MODE = 1 shl 8
    const val L3 = 1 shl 9
    const val R3 = 1 shl 10
    const val DPAD_UP = 1 shl 11
    const val DPAD_DOWN = 1 shl 12
    const val DPAD_LEFT = 1 shl 13
    const val DPAD_RIGHT = 1 shl 14

    // Bit 15: Mouse/Keyboard Mode flag
    const val MOUSE_MODE = 1 shl 15
    const val MOUSE_LEFT = 1 shl 0
    const val MOUSE_RIGHT = 1 shl 1
    const val MOUSE_ESC = 1 shl 2
    const val MOUSE_ENTER = 1 shl 3
}

enum class MediaKeyCode(val code: Byte) {
    VOLUME_UP(1),
    VOLUME_DOWN(2),
    MUTE(3),
    PLAY_PAUSE(4),
    BACK(5),
    HOME(6),
    ESC(7),
    ENTER(8),
    BACKSPACE(9),
    SCREENSHOT(10)
}

object ProtocolV2 {
    const val MAGIC_FAST: Short = 0x4746
    const val MAGIC_CTRL: Short = 0x4750

    const val TYPE_PING: Byte = 0x01
    const val TYPE_PONG: Byte = 0x02
    const val TYPE_PAIR_REQ: Byte = 0x03
    const val TYPE_PAIR_ACK: Byte = 0x04
    const val TYPE_TEXT_INPUT: Byte = 0x05
    const val TYPE_MEDIA_KEY: Byte = 0x06
    const val TYPE_PLAYER_INPUT: Byte = 0x07
    const val TYPE_RUMBLE_FEEDBACK: Byte = 0x08
    const val TYPE_DISCONNECT: Byte = 0x09

    fun encodePing(slot: Int, timestampMs: Int): ByteArray {
        val buf = ByteBuffer.allocate(8).order(ByteOrder.LITTLE_ENDIAN)
        buf.putShort(MAGIC_CTRL)
        buf.put(TYPE_PING)
        buf.put((slot and 0x03).toByte())
        buf.putInt(timestampMs)
        return buf.array()
    }

    fun encodePairReq(pin6: String): ByteArray {
        val digits = pin6.filter { it.isDigit() }.take(6).padEnd(6, '0')
        val buf = ByteBuffer.allocate(9).order(ByteOrder.LITTLE_ENDIAN)
        buf.putShort(MAGIC_CTRL)
        buf.put(TYPE_PAIR_REQ)
        buf.put(digits.toByteArray(Charsets.US_ASCII))
        return buf.array()
    }

    fun encodeTextInput(text: String): ByteArray {
        val ascii = text.toByteArray(Charsets.US_ASCII).take(200).toByteArray()
        val buf = ByteBuffer.allocate(4 + ascii.size).order(ByteOrder.LITTLE_ENDIAN)
        buf.putShort(MAGIC_CTRL)
        buf.put(TYPE_TEXT_INPUT)
        buf.put(ascii.size.toByte())
        buf.put(ascii)
        return buf.array()
    }

    fun encodeMediaKey(key: MediaKeyCode): ByteArray {
        val buf = ByteBuffer.allocate(4).order(ByteOrder.LITTLE_ENDIAN)
        buf.putShort(MAGIC_CTRL)
        buf.put(TYPE_MEDIA_KEY)
        buf.put(key.code)
        return buf.array()
    }

    fun encodeTestRumble(slot: Int, lowFreq: Int, highFreq: Int, durationMs: Int): ByteArray {
        val buf = ByteBuffer.allocate(8).order(ByteOrder.LITTLE_ENDIAN)
        buf.putShort(MAGIC_CTRL)
        buf.put(TYPE_RUMBLE_FEEDBACK)
        buf.put((slot and 0x03).toByte())
        buf.put((lowFreq and 0xFF).toByte())
        buf.put((highFreq and 0xFF).toByte())
        buf.putShort(durationMs.toShort())
        return buf.array()
    }

    fun encodeDisconnect(slot: Int): ByteArray {
        val buf = ByteBuffer.allocate(4).order(ByteOrder.LITTLE_ENDIAN)
        buf.putShort(MAGIC_CTRL)
        buf.put(TYPE_DISCONNECT)
        buf.put((slot and 0x03).toByte())
        return buf.array()
    }
}

data class GamepadPacket(
    val buttons: Int,
    val lx: Short,
    val ly: Short,
    val rx: Short,
    val ry: Short,
    val lt: Int,
    val rt: Int,
    val seq: Int
) {
    fun encode(playerSlot: Int = 0): ByteArray {
        if (playerSlot == 0) {
            val buf = ByteBuffer.allocate(16).order(ByteOrder.LITTLE_ENDIAN)
            buf.putShort(ProtocolV2.MAGIC_FAST)
            buf.putShort((buttons and 0xFFFF).toShort())
            buf.putShort(lx)
            buf.putShort(ly)
            buf.putShort(rx)
            buf.putShort(ry)
            buf.put((lt and 0xFF).toByte())
            buf.put((rt and 0xFF).toByte())
            buf.putShort((seq and 0xFFFF).toShort())
            return buf.array()
        } else {
            val buf = ByteBuffer.allocate(18).order(ByteOrder.LITTLE_ENDIAN)
            buf.putShort(ProtocolV2.MAGIC_CTRL)
            buf.put(ProtocolV2.TYPE_PLAYER_INPUT)
            buf.put((playerSlot and 0x03).toByte())
            buf.putShort((buttons and 0xFFFF).toShort())
            buf.putShort(lx)
            buf.putShort(ly)
            buf.putShort(rx)
            buf.putShort(ry)
            buf.put((lt and 0xFF).toByte())
            buf.put((rt and 0xFF).toByte())
            buf.putShort((seq and 0xFFFF).toShort())
            return buf.array()
        }
    }
}

class GamepadState {
    private val lock = Any()

    private var buttons: Int = 0
    private var lx: Short = 0
    private var ly: Short = 0
    private var rx: Short = 0
    private var ry: Short = 0
    private var lt: Int = 0
    private var rt: Int = 0

    private var mouseMode: Boolean = false
    private var mouseLeftHeld: Boolean = false
    private var mouseRightHeld: Boolean = false
    private var mouseEscHeld: Boolean = false
    private var mouseEnterHeld: Boolean = false
    private var mouseTapActive: Boolean = false
    private var pendingDx: Int = 0
    private var pendingDy: Int = 0
    private var scrollStickNormY: Double = 0.0
    private var scrollAccumulator: Double = 0.0

    fun setMouseMode(enabled: Boolean) = synchronized(lock) {
        mouseMode = enabled
        buttons = 0
        lx = 0; ly = 0; rx = 0; ry = 0
        lt = 0; rt = 0
        mouseLeftHeld = false; mouseRightHeld = false
        mouseEscHeld = false; mouseEnterHeld = false
        mouseTapActive = false
        pendingDx = 0; pendingDy = 0
        scrollStickNormY = 0.0; scrollAccumulator = 0.0
    }

    fun setGamepadDigitalState(mask: Int, newLt: Int, newRt: Int): Boolean = synchronized(lock) {
        val masked = mask and 0x7FFF
        val changed = (buttons != masked) || (lt != newLt) || (rt != newRt)
        buttons = masked
        lt = newLt.coerceIn(0, 255)
        rt = newRt.coerceIn(0, 255)
        changed
    }

    fun setLeftStick(x: Short, y: Short) = synchronized(lock) {
        lx = x; ly = y
    }

    fun setRightStick(x: Short, y: Short) = synchronized(lock) {
        rx = x; ry = y
    }

    fun setMouseLeft(pressed: Boolean): Boolean = synchronized(lock) {
        val changed = (mouseLeftHeld != pressed)
        mouseLeftHeld = pressed
        changed
    }

    fun setMouseRight(pressed: Boolean): Boolean = synchronized(lock) {
        val changed = (mouseRightHeld != pressed)
        mouseRightHeld = pressed
        changed
    }

    fun setMouseEsc(pressed: Boolean): Boolean = synchronized(lock) {
        val changed = (mouseEscHeld != pressed)
        mouseEscHeld = pressed
        changed
    }

    fun setMouseEnter(pressed: Boolean): Boolean = synchronized(lock) {
        val changed = (mouseEnterHeld != pressed)
        mouseEnterHeld = pressed
        changed
    }

    fun setMouseTapActive(active: Boolean) = synchronized(lock) {
        mouseTapActive = active
    }

    fun addMouseDelta(dx: Int, dy: Int) = synchronized(lock) {
        pendingDx = (pendingDx + dx).coerceIn(-1024, 1024)
        pendingDy = (pendingDy + dy).coerceIn(-1024, 1024)
    }

    fun setMouseScrollStick(normY: Double) = synchronized(lock) {
        scrollStickNormY = normY
        if (abs(normY) < 0.2) scrollAccumulator = 0.0
    }

    fun resetAll() = synchronized(lock) {
        buttons = 0
        lx = 0; ly = 0; rx = 0; ry = 0
        lt = 0; rt = 0
        mouseLeftHeld = false; mouseRightHeld = false
        mouseEscHeld = false; mouseEnterHeld = false
        mouseTapActive = false
        pendingDx = 0; pendingDy = 0
        scrollStickNormY = 0.0; scrollAccumulator = 0.0
    }

    fun snapshot(seq: Int): GamepadPacket = synchronized(lock) {
        if (mouseMode) {
            val emitDx = min(max(pendingDx, -127), 127)
            val emitDy = min(max(pendingDy, -127), 127)
            pendingDx -= emitDx
            pendingDy -= emitDy

            var wheel = 0
            if (abs(scrollStickNormY) >= 0.2) {
                scrollAccumulator += (-scrollStickNormY) * 0.20
                if (scrollAccumulator >= 1.0) {
                    wheel = 1; scrollAccumulator -= 1.0
                } else if (scrollAccumulator <= -1.0) {
                    wheel = -1; scrollAccumulator += 1.0
                }
            }

            var mMask = GamepadButtons.MOUSE_MODE
            if (mouseLeftHeld || mouseTapActive) mMask = mMask or GamepadButtons.MOUSE_LEFT
            if (mouseRightHeld) mMask = mMask or GamepadButtons.MOUSE_RIGHT
            if (mouseEscHeld) mMask = mMask or GamepadButtons.MOUSE_ESC
            if (mouseEnterHeld) mMask = mMask or GamepadButtons.MOUSE_ENTER

            return GamepadPacket(mMask, 0, wheel.toShort(), emitDx.toShort(), emitDy.toShort(), 0, 0, seq)
        }
        return GamepadPacket(buttons, lx, ly, rx, ry, lt, rt, seq)
    }
}
