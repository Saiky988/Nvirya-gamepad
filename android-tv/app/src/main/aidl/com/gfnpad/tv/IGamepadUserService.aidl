package com.gfnpad.tv;

interface IGamepadUserService {
    // Shizuku mandatory teardown transaction code
    void destroy() = 16777114;

    int startServer(int port) = 1;
    void stopServer() = 2;
    boolean isServerRunning() = 3;
    boolean isClientConnected() = 4;
    int getPacketRateHz() = 5;
    int getProcessUid() = 6;
    String getLastError() = 7;
    long getRxPacketCount() = 8;
    String getXboxFdStatus() = 9;
    String getMouseFdStatus() = 10;
    String getKbdFdStatus() = 11;
    long getDroppedPacketCount() = 12;
    int getActivePlayersMask() = 13;
    void setPairingPin(String pin) = 14;
    void setRequirePin(boolean require) = 15;
}
