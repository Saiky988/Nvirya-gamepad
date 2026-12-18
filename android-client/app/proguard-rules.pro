# Keep Shizuku UserService and AIDL interfaces intact
-keep class com.gfnpad.tv.GamepadUserService { *; }
-keep class com.gfnpad.tv.IGamepadUserService { *; }
-keep class com.gfnpad.tv.IGamepadUserService$** { *; }

# Keep JNI native bridge methods
-keep class com.gfnpad.tv.NativeGamepadBridge {
    native <methods>;
}
