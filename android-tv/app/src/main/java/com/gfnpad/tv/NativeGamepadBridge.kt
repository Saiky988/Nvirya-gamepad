package com.gfnpad.tv

/**
 * JNI bridge to libuinput_gamepad.so.
 * Must only be accessed from [GamepadUserService] running inside the privileged
 * Shizuku shell process (UID 2000 / UID 0), never from the unprivileged app process.
 */
object NativeGamepadBridge {
    @Volatile
    private var loaded = false

    fun ensureLoaded() {
        if (!loaded) {
            synchronized(this) {
                if (!loaded) {
                    System.loadLibrary("uinput_gamepad")
                    loaded = true
                }
            }
        }
    }

    external fun nativeStart(port: Int): Int
    external fun nativeStop()
    external fun nativeIsRunning(): Boolean
    external fun nativeIsClientConnected(): Boolean
    external fun nativeGetPacketRateHz(): Int
    external fun nativeGetRxPacketCount(): Long
    external fun nativeGetDroppedPacketCount(): Long
    external fun nativeGetActivePlayersMask(): Int
    external fun nativeSetPairingPin(pin: String)
    external fun nativeSetRequirePin(require: Boolean)
    external fun nativeGetLastError(): String
    external fun nativeGetXboxFdStatus(): String
    external fun nativeGetMouseFdStatus(): String
    external fun nativeGetKbdFdStatus(): String
}
