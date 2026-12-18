package com.gfnpad.tv

import android.content.Context
import android.os.Process
import androidx.annotation.Keep
import kotlin.system.exitProcess

/**
 * Privileged Shizuku UserService executing under shell (UID 2000) or root (UID 0).
 * Owns /dev/uinput creation (Xbox 360 + Virtual Mouse + Virtual Keyboard)
 * and the dual-stack UDP socket on port 55888.
 */
@Keep
class GamepadUserService : IGamepadUserService.Stub {

    @Keep
    constructor() : super()

    @Keep
    constructor(@Suppress("UNUSED_PARAMETER") context: Context) : super()

    override fun destroy() {
        try {
            NativeGamepadBridge.ensureLoaded()
            NativeGamepadBridge.nativeStop()
        } catch (_: Throwable) {
        }
        exitProcess(0)
    }

    override fun startServer(port: Int): Int {
        return try {
            NativeGamepadBridge.ensureLoaded()
            NativeGamepadBridge.nativeStart(port)
        } catch (_: Throwable) {
            -100
        }
    }

    override fun stopServer() {
        try {
            NativeGamepadBridge.ensureLoaded()
            NativeGamepadBridge.nativeStop()
        } catch (_: Throwable) {
        }
    }

    override fun isServerRunning(): Boolean {
        return try {
            NativeGamepadBridge.ensureLoaded()
            NativeGamepadBridge.nativeIsRunning()
        } catch (_: Throwable) {
            false
        }
    }

    override fun isClientConnected(): Boolean {
        return try {
            NativeGamepadBridge.ensureLoaded()
            NativeGamepadBridge.nativeIsClientConnected()
        } catch (_: Throwable) {
            false
        }
    }

    override fun getPacketRateHz(): Int {
        return try {
            NativeGamepadBridge.ensureLoaded()
            NativeGamepadBridge.nativeGetPacketRateHz()
        } catch (_: Throwable) {
            0
        }
    }

    override fun getProcessUid(): Int = Process.myUid()

    override fun getLastError(): String {
        return try {
            NativeGamepadBridge.ensureLoaded()
            NativeGamepadBridge.nativeGetLastError()
        } catch (t: Throwable) {
            t.message ?: "Native library load failure"
        }
    }

    override fun getRxPacketCount(): Long {
        return try {
            NativeGamepadBridge.ensureLoaded()
            NativeGamepadBridge.nativeGetRxPacketCount()
        } catch (_: Throwable) {
            0L
        }
    }

    override fun getDroppedPacketCount(): Long {
        return try {
            NativeGamepadBridge.ensureLoaded()
            NativeGamepadBridge.nativeGetDroppedPacketCount()
        } catch (_: Throwable) {
            0L
        }
    }

    override fun getActivePlayersMask(): Int {
        return try {
            NativeGamepadBridge.ensureLoaded()
            NativeGamepadBridge.nativeGetActivePlayersMask()
        } catch (_: Throwable) {
            0
        }
    }

    override fun setPairingPin(pin: String?) {
        try {
            NativeGamepadBridge.ensureLoaded()
            NativeGamepadBridge.nativeSetPairingPin(pin ?: "000000")
        } catch (_: Throwable) {
        }
    }

    override fun setRequirePin(require: Boolean) {
        try {
            NativeGamepadBridge.ensureLoaded()
            NativeGamepadBridge.nativeSetRequirePin(require)
        } catch (_: Throwable) {
        }
    }

    override fun getXboxFdStatus(): String {
        return try {
            NativeGamepadBridge.ensureLoaded()
            NativeGamepadBridge.nativeGetXboxFdStatus()
        } catch (t: Throwable) {
            "ERR (${t.message ?: "JNI error"})"
        }
    }

    override fun getMouseFdStatus(): String {
        return try {
            NativeGamepadBridge.ensureLoaded()
            NativeGamepadBridge.nativeGetMouseFdStatus()
        } catch (t: Throwable) {
            "ERR (${t.message ?: "JNI error"})"
        }
    }

    override fun getKbdFdStatus(): String {
        return try {
            NativeGamepadBridge.ensureLoaded()
            NativeGamepadBridge.nativeGetKbdFdStatus()
        } catch (t: Throwable) {
            "ERR (${t.message ?: "JNI error"})"
        }
    }
}
