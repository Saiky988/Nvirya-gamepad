#include "uinput_protocol.h"

#include <algorithm>
#include <arpa/inet.h>
#include <atomic>
#include <cerrno>
#include <chrono>
#include <cstring>
#include <fcntl.h>
#include <linux/input.h>
#include <linux/uinput.h>
#include <mutex>
#include <netinet/in.h>
#include <poll.h>
#include <string>
#include <sys/ioctl.h>
#include <sys/socket.h>
#include <thread>
#include <unistd.h>

#ifdef __ANDROID__
#include <android/log.h>
#include <jni.h>
#define LOGI(...) __android_log_print(ANDROID_LOG_INFO, "GFNGamepad", __VA_ARGS__)
#define LOGE(...) __android_log_print(ANDROID_LOG_ERROR, "GFNGamepad", __VA_ARGS__)
#else
#include <cstdio>
#define LOGI(...) std::printf("[I] " __VA_ARGS__); std::printf("\n")
#define LOGE(...) std::fprintf(stderr, "[E] " __VA_ARGS__); std::fprintf(stderr, "\n")
#endif

namespace gfnpad {

namespace {

int64_t monotonicMillis() {
    using namespace std::chrono;
    return duration_cast<milliseconds>(steady_clock::now().time_since_epoch()).count();
}

std::string formatErrno(const char* stage, int err) {
    return std::string(stage) + " errno=" + std::to_string(err) + " (" + std::strerror(err) + ")";
}

struct ButtonMapping {
    uint16_t mask;
    uint16_t code;
};

constexpr ButtonMapping kButtonMap[] = {
    {kBtnA,      BTN_A},     // 0x130 (BTN_SOUTH)
    {kBtnB,      BTN_B},     // 0x131 (BTN_EAST)
    {kBtnX,      BTN_X},     // 0x133 (BTN_NORTH -> Android KEYCODE_BUTTON_X)
    {kBtnY,      BTN_Y},     // 0x134 (BTN_WEST  -> Android KEYCODE_BUTTON_Y)
    {kBtnLB,     BTN_TL},
    {kBtnRB,     BTN_TR},
    {kBtnSelect, BTN_SELECT},
    {kBtnStart,  BTN_START},
    {kBtnMode,   BTN_MODE},
    {kBtnL3,     BTN_THUMBL},
    {kBtnR3,     BTN_THUMBR},
};

// Extra navigation/function keys beyond KEY_ESC (1) .. KEY_F10 (68)
// so Android EventHub classifies kbdFd_ as a full physical USB keyboard
// (INPUT_DEVICE_CLASS_KEYBOARD | INPUT_DEVICE_CLASS_ALPHAKEY, SOURCE_KEYBOARD).
constexpr uint16_t kExtraKeyboardKeys[] = {
    KEY_F11,
    KEY_F12,
    KEY_RIGHTCTRL,
    KEY_RIGHTALT,
    KEY_HOME,
    KEY_UP,
    KEY_PAGEUP,
    KEY_LEFT,
    KEY_RIGHT,
    KEY_END,
    KEY_DOWN,
    KEY_PAGEDOWN,
    KEY_INSERT,
    KEY_DELETE,
    KEY_VOLUMEUP,
    KEY_VOLUMEDOWN,
    KEY_MUTE,
    KEY_PLAYPAUSE,
    KEY_BACK,
    KEY_HOMEPAGE,
    KEY_SYSRQ,
};

// USB HID Usage Page 0x07 scancodes for ESC and ENTER
constexpr int32_t kHidScanEsc   = 0x70029;
constexpr int32_t kHidScanEnter = 0x70028;

class VirtualGamepadServer {
public:
    VirtualGamepadServer() = default;
    ~VirtualGamepadServer() { stop(); }

    int start(int port) {
        std::lock_guard<std::mutex> lock(lifecycleMutex_);
        if (running_.load()) {
            return 0;
        }

        setError("");
        setXboxFdStatus("Initializing...");
        setMouseFdStatus("Initializing...");
        setKbdFdStatus("Initializing...");
        rxPacketCount_.store(0);
        droppedPacketCount_.store(0);
        activePlayersMask_.store(0);

        const int targetPort = (port > 0 && port <= 65535) ? port : static_cast<int>(kDefaultPort);

        uinputFd_ = createUinputXbox360Device();
        if (uinputFd_ < 0) {
            return -1;
        }

        mouseFd_ = createUinputMouseDevice();
        if (mouseFd_ < 0) {
            destroyUinputDevice(uinputFd_);
            setXboxFdStatus("Closed (mouse init failed)");
            return -3;
        }

        kbdFd_ = createUinputKeyboardDevice();
        if (kbdFd_ < 0) {
            destroyUinputDevice(mouseFd_);
            destroyUinputDevice(uinputFd_);
            setXboxFdStatus("Closed (kbd init failed)");
            setMouseFdStatus("Closed (kbd init failed)");
            return -4;
        }

        udpFd_ = createDualStackUdpSocket(targetPort);
        if (udpFd_ < 0) {
            destroyUinputDevice(kbdFd_);
            destroyUinputDevice(mouseFd_);
            destroyUinputDevice(uinputFd_);
            setXboxFdStatus("Closed (UDP bind failed)");
            setMouseFdStatus("Closed (UDP bind failed)");
            setKbdFdStatus("Closed (UDP bind failed)");
            return -2;
        }

        running_.store(true);
        clientConnected_.store(false);
        packetRateHz_.store(0);

        worker_ = std::thread(&VirtualGamepadServer::runLoop, this);
        LOGI("Dual-Stack UDP :%d + Xbox 360 + Mouse + Full USB Keyboard started (uid=%d)",
             targetPort, static_cast<int>(getuid()));
        return 0;
    }

    void stop() {
        std::lock_guard<std::mutex> lock(lifecycleMutex_);
        if (!running_.exchange(false)) {
            return;
        }
        if (worker_.joinable()) {
            worker_.join();
        }
        if (udpFd_ >= 0) {
            ::close(udpFd_);
            udpFd_ = -1;
        }
        if (uinputFd_ >= 0) {
            emitNeutralGamepadState();
            destroyUinputDevice(uinputFd_);
        }
        if (mouseFd_ >= 0) {
            emitNeutralMouseState();
            destroyUinputDevice(mouseFd_);
        }
        if (kbdFd_ >= 0) {
            emitNeutralKeyboardState();
            destroyUinputDevice(kbdFd_);
        }
        setXboxFdStatus("Stopped");
        setMouseFdStatus("Stopped");
        setKbdFdStatus("Stopped");
        clientConnected_.store(false);
        packetRateHz_.store(0);
        LOGI("Virtual Xbox 360 + Mouse + Keyboard stopped");
    }

    bool isRunning() const { return running_.load(); }
    bool isClientConnected() const { return clientConnected_.load(); }
    int getPacketRateHz() const { return packetRateHz_.load(); }
    uint64_t getRxPacketCount() const { return rxPacketCount_.load(); }
    uint64_t getDroppedPacketCount() const { return droppedPacketCount_.load(); }
    int getActivePlayersMask() const { return activePlayersMask_.load(); }

    void setPairingPin(const std::string& pin) {
        std::lock_guard<std::mutex> lock(diagMutex_);
        pairingPin_ = pin;
    }

    void setRequirePin(bool require) {
        requirePin_.store(require);
    }

    std::string getLastError() const {
        std::lock_guard<std::mutex> lock(diagMutex_);
        return lastError_;
    }

    std::string getXboxFdStatus() const {
        std::lock_guard<std::mutex> lock(diagMutex_);
        return xboxFdStatus_;
    }

    std::string getMouseFdStatus() const {
        std::lock_guard<std::mutex> lock(diagMutex_);
        return mouseFdStatus_;
    }

    std::string getKbdFdStatus() const {
        std::lock_guard<std::mutex> lock(diagMutex_);
        return kbdFdStatus_;
    }

private:
    void setError(const std::string& msg) {
        std::lock_guard<std::mutex> lock(diagMutex_);
        lastError_ = msg;
    }

    void setXboxFdStatus(const std::string& msg) {
        std::lock_guard<std::mutex> lock(diagMutex_);
        xboxFdStatus_ = msg;
    }

    void setMouseFdStatus(const std::string& msg) {
        std::lock_guard<std::mutex> lock(diagMutex_);
        mouseFdStatus_ = msg;
    }

    void setKbdFdStatus(const std::string& msg) {
        std::lock_guard<std::mutex> lock(diagMutex_);
        kbdFdStatus_ = msg;
    }

    bool setupAbsAxis(int fd, uint16_t code, int32_t minVal, int32_t maxVal, int32_t fuzz, int32_t flat) {
        if (ioctl(fd, UI_SET_ABSBIT, code) < 0) {
            return false;
        }
#ifdef UI_ABS_SETUP
        struct uinput_abs_setup absSetup {};
        absSetup.code = code;
        absSetup.absinfo.minimum = minVal;
        absSetup.absinfo.maximum = maxVal;
        absSetup.absinfo.fuzz = fuzz;
        absSetup.absinfo.flat = flat;
        if (ioctl(fd, UI_ABS_SETUP, &absSetup) == 0) {
            return true;
        }
#endif
        return true;
    }

    int createUinputXbox360Device() {
        int fd = ::open("/dev/uinput", O_WRONLY | O_NONBLOCK);
        if (fd < 0) {
            const int err = errno;
            const std::string msg = formatErrno("open(/dev/uinput)", err);
            setXboxFdStatus("ERR " + msg);
            setError("xbox_fd: " + msg);
            LOGE("xbox_fd: %s", msg.c_str());
            return -1;
        }

        if (ioctl(fd, UI_SET_EVBIT, EV_KEY) < 0 ||
            ioctl(fd, UI_SET_EVBIT, EV_ABS) < 0 ||
            ioctl(fd, UI_SET_EVBIT, EV_SYN) < 0) {
            const int err = errno;
            const std::string msg = formatErrno("UI_SET_EVBIT", err);
            setXboxFdStatus("ERR " + msg);
            setError("xbox_fd: " + msg);
            ::close(fd);
            return -1;
        }

        for (const auto& mapping : kButtonMap) {
            if (ioctl(fd, UI_SET_KEYBIT, mapping.code) < 0) {
                const int err = errno;
                const std::string msg = formatErrno("UI_SET_KEYBIT", err);
                setXboxFdStatus("ERR " + msg);
                setError("xbox_fd: " + msg);
                ::close(fd);
                return -1;
            }
        }

        const bool absOk =
            setupAbsAxis(fd, ABS_X,     -32768, 32767, 16, 128) &&
            setupAbsAxis(fd, ABS_Y,     -32768, 32767, 16, 128) &&
            setupAbsAxis(fd, ABS_RX,    -32768, 32767, 16, 128) &&
            setupAbsAxis(fd, ABS_RY,    -32768, 32767, 16, 128) &&
            setupAbsAxis(fd, ABS_Z,     0,      255,   0,  0) &&
            setupAbsAxis(fd, ABS_RZ,    0,      255,   0,  0) &&
            setupAbsAxis(fd, ABS_HAT0X, -1,     1,     0,  0) &&
            setupAbsAxis(fd, ABS_HAT0Y, -1,     1,     0,  0);

        if (!absOk) {
            const int err = errno;
            const std::string msg = formatErrno("UI_SET_ABSBIT", err);
            setXboxFdStatus("ERR " + msg);
            setError("xbox_fd: " + msg);
            ::close(fd);
            return -1;
        }

        bool setupDone = false;
#ifdef UI_DEV_SETUP
        struct uinput_setup usetup {};
        std::strncpy(usetup.name, "Microsoft X-Box 360 pad", UINPUT_MAX_NAME_SIZE - 1);
        usetup.id.bustype = BUS_USB;
        usetup.id.vendor  = 0x045E;
        usetup.id.product = 0x028E;
        usetup.id.version = 0x0110;
        if (ioctl(fd, UI_DEV_SETUP, &usetup) == 0) {
            setupDone = true;
        }
#endif

        if (!setupDone) {
            struct uinput_user_dev uidev {};
            std::strncpy(uidev.name, "Microsoft X-Box 360 pad", UINPUT_MAX_NAME_SIZE - 1);
            uidev.id.bustype = BUS_USB;
            uidev.id.vendor  = 0x045E;
            uidev.id.product = 0x028E;
            uidev.id.version = 0x0110;

            uidev.absmin[ABS_X] = -32768; uidev.absmax[ABS_X] = 32767; uidev.absfuzz[ABS_X] = 16; uidev.absflat[ABS_X] = 128;
            uidev.absmin[ABS_Y] = -32768; uidev.absmax[ABS_Y] = 32767; uidev.absfuzz[ABS_Y] = 16; uidev.absflat[ABS_Y] = 128;
            uidev.absmin[ABS_RX] = -32768; uidev.absmax[ABS_RX] = 32767; uidev.absfuzz[ABS_RX] = 16; uidev.absflat[ABS_RX] = 128;
            uidev.absmin[ABS_RY] = -32768; uidev.absmax[ABS_RY] = 32767; uidev.absfuzz[ABS_RY] = 16; uidev.absflat[ABS_RY] = 128;
            uidev.absmin[ABS_Z] = 0; uidev.absmax[ABS_Z] = 255;
            uidev.absmin[ABS_RZ] = 0; uidev.absmax[ABS_RZ] = 255;
            uidev.absmin[ABS_HAT0X] = -1; uidev.absmax[ABS_HAT0X] = 1;
            uidev.absmin[ABS_HAT0Y] = -1; uidev.absmax[ABS_HAT0Y] = 1;

            if (::write(fd, &uidev, sizeof(uidev)) != static_cast<ssize_t>(sizeof(uidev))) {
                const int err = errno;
                const std::string msg = formatErrno("write(uinput_user_dev)", err);
                setXboxFdStatus("ERR " + msg);
                setError("xbox_fd: " + msg);
                ::close(fd);
                return -1;
            }
        }

        if (ioctl(fd, UI_DEV_CREATE) < 0) {
            const int err = errno;
            const std::string msg = formatErrno("UI_DEV_CREATE", err);
            setXboxFdStatus("ERR " + msg);
            setError("xbox_fd: " + msg);
            ::close(fd);
            return -1;
        }

        setXboxFdStatus("OK (fd=" + std::to_string(fd) + ", errno=0)");
        return fd;
    }

    int createUinputMouseDevice() {
        int fd = ::open("/dev/uinput", O_WRONLY | O_NONBLOCK);
        if (fd < 0) {
            const int err = errno;
            const std::string msg = formatErrno("open(/dev/uinput)", err);
            setMouseFdStatus("ERR " + msg);
            setError("mouse_fd: " + msg);
            LOGE("mouse_fd: %s", msg.c_str());
            return -1;
        }

        if (ioctl(fd, UI_SET_EVBIT, EV_KEY) < 0 ||
            ioctl(fd, UI_SET_EVBIT, EV_REL) < 0 ||
            ioctl(fd, UI_SET_EVBIT, EV_SYN) < 0) {
            const int err = errno;
            const std::string msg = formatErrno("UI_SET_EVBIT", err);
            setMouseFdStatus("ERR " + msg);
            setError("mouse_fd: " + msg);
            ::close(fd);
            return -1;
        }

        if (ioctl(fd, UI_SET_KEYBIT, BTN_LEFT) < 0 ||
            ioctl(fd, UI_SET_KEYBIT, BTN_RIGHT) < 0 ||
            ioctl(fd, UI_SET_KEYBIT, BTN_MIDDLE) < 0) {
            const int err = errno;
            const std::string msg = formatErrno("UI_SET_KEYBIT", err);
            setMouseFdStatus("ERR " + msg);
            setError("mouse_fd: " + msg);
            ::close(fd);
            return -1;
        }

        if (ioctl(fd, UI_SET_RELBIT, REL_X) < 0 ||
            ioctl(fd, UI_SET_RELBIT, REL_Y) < 0 ||
            ioctl(fd, UI_SET_RELBIT, REL_WHEEL) < 0) {
            const int err = errno;
            const std::string msg = formatErrno("UI_SET_RELBIT", err);
            setMouseFdStatus("ERR " + msg);
            setError("mouse_fd: " + msg);
            ::close(fd);
            return -1;
        }

        bool setupDone = false;
#ifdef UI_DEV_SETUP
        struct uinput_setup usetup {};
        std::strncpy(usetup.name, "GFN Virtual Mouse", UINPUT_MAX_NAME_SIZE - 1);
        usetup.id.bustype = BUS_USB;
        usetup.id.vendor  = 0x045E;
        usetup.id.product = 0x028F;
        usetup.id.version = 0x0110;
        if (ioctl(fd, UI_DEV_SETUP, &usetup) == 0) {
            setupDone = true;
        }
#endif

        if (!setupDone) {
            struct uinput_user_dev uidev {};
            std::strncpy(uidev.name, "GFN Virtual Mouse", UINPUT_MAX_NAME_SIZE - 1);
            uidev.id.bustype = BUS_USB;
            uidev.id.vendor  = 0x045E;
            uidev.id.product = 0x028F;
            uidev.id.version = 0x0110;
            if (::write(fd, &uidev, sizeof(uidev)) != static_cast<ssize_t>(sizeof(uidev))) {
                const int err = errno;
                const std::string msg = formatErrno("write(uinput_user_dev)", err);
                setMouseFdStatus("ERR " + msg);
                setError("mouse_fd: " + msg);
                ::close(fd);
                return -1;
            }
        }

        if (ioctl(fd, UI_DEV_CREATE) < 0) {
            const int err = errno;
            const std::string msg = formatErrno("UI_DEV_CREATE", err);
            setMouseFdStatus("ERR " + msg);
            setError("mouse_fd: " + msg);
            ::close(fd);
            return -1;
        }

        setMouseFdStatus("OK (fd=" + std::to_string(fd) + ", errno=0)");
        return fd;
    }

    int createUinputKeyboardDevice() {
        int fd = ::open("/dev/uinput", O_WRONLY | O_NONBLOCK);
        if (fd < 0) {
            const int err = errno;
            const std::string msg = formatErrno("open(/dev/uinput)", err);
            setKbdFdStatus("ERR " + msg);
            setError("kbd_fd: " + msg);
            LOGE("kbd_fd: %s", msg.c_str());
            return -1;
        }

        if (ioctl(fd, UI_SET_EVBIT, EV_KEY) < 0 ||
            ioctl(fd, UI_SET_EVBIT, EV_SYN) < 0 ||
            ioctl(fd, UI_SET_EVBIT, EV_MSC) < 0 ||
            ioctl(fd, UI_SET_MSCBIT, MSC_SCAN) < 0) {
            const int err = errno;
            const std::string msg = formatErrno("UI_SET_EVBIT", err);
            setKbdFdStatus("ERR " + msg);
            setError("kbd_fd: " + msg);
            ::close(fd);
            return -1;
        }

        // Register full standard QWERTY keyset (KEY_ESC=1 .. KEY_F10=68)
        // so Android EventHub classifies this device as a full hardware keyboard
        // (INPUT_DEVICE_CLASS_KEYBOARD | INPUT_DEVICE_CLASS_ALPHAKEY).
        for (int code = KEY_ESC; code <= KEY_F10; ++code) {
            if (ioctl(fd, UI_SET_KEYBIT, code) < 0) {
                const int err = errno;
                const std::string msg = formatErrno("UI_SET_KEYBIT", err);
                setKbdFdStatus("ERR " + msg);
                setError("kbd_fd: " + msg);
                ::close(fd);
                return -1;
            }
        }
        for (const uint16_t code : kExtraKeyboardKeys) {
            if (ioctl(fd, UI_SET_KEYBIT, code) < 0) {
                const int err = errno;
                const std::string msg = formatErrno("UI_SET_KEYBIT", err);
                setKbdFdStatus("ERR " + msg);
                setError("kbd_fd: " + msg);
                ::close(fd);
                return -1;
            }
        }

        bool setupDone = false;
#ifdef UI_DEV_SETUP
        struct uinput_setup usetup {};
        std::strncpy(usetup.name, "GFN Virtual Keyboard", UINPUT_MAX_NAME_SIZE - 1);
        usetup.id.bustype = BUS_USB;
        usetup.id.vendor  = 0x045E;
        usetup.id.product = 0x0290;
        usetup.id.version = 0x0110;
        if (ioctl(fd, UI_DEV_SETUP, &usetup) == 0) {
            setupDone = true;
        }
#endif

        if (!setupDone) {
            struct uinput_user_dev uidev {};
            std::strncpy(uidev.name, "GFN Virtual Keyboard", UINPUT_MAX_NAME_SIZE - 1);
            uidev.id.bustype = BUS_USB;
            uidev.id.vendor  = 0x045E;
            uidev.id.product = 0x0290;
            uidev.id.version = 0x0110;
            if (::write(fd, &uidev, sizeof(uidev)) != static_cast<ssize_t>(sizeof(uidev))) {
                const int err = errno;
                const std::string msg = formatErrno("write(uinput_user_dev)", err);
                setKbdFdStatus("ERR " + msg);
                setError("kbd_fd: " + msg);
                ::close(fd);
                return -1;
            }
        }

        if (ioctl(fd, UI_DEV_CREATE) < 0) {
            const int err = errno;
            const std::string msg = formatErrno("UI_DEV_CREATE", err);
            setKbdFdStatus("ERR " + msg);
            setError("kbd_fd: " + msg);
            ::close(fd);
            return -1;
        }

        setKbdFdStatus("OK (fd=" + std::to_string(fd) + ", errno=0)");
        return fd;
    }

    void destroyUinputDevice(int& fd) {
        if (fd >= 0) {
            ioctl(fd, UI_DEV_DESTROY);
            ::close(fd);
            fd = -1;
        }
    }

    int createDualStackUdpSocket(int port) {
        int sock = ::socket(AF_INET6, SOCK_DGRAM, 0);
        if (sock >= 0) {
            int reuse = 1;
            setsockopt(sock, SOL_SOCKET, SO_REUSEADDR, &reuse, sizeof(reuse));

            // Dual-stack: accept both IPv6 Bonjour packets and IPv4-mapped manual packets
            int v6only = 0;
            if (setsockopt(sock, IPPROTO_IPV6, IPV6_V6ONLY, &v6only, sizeof(v6only)) < 0) {
                LOGE("IPV6_V6ONLY=0 warning: %s", std::strerror(errno));
            }

            int rcvBuf = 256 * 1024;
            setsockopt(sock, SOL_SOCKET, SO_RCVBUF, &rcvBuf, sizeof(rcvBuf));

            int flags = fcntl(sock, F_GETFL, 0);
            if (flags < 0 || fcntl(sock, F_SETFL, flags | O_NONBLOCK) < 0) {
                setError(formatErrno("fcntl(O_NONBLOCK)", errno));
                ::close(sock);
                return -1;
            }

            struct sockaddr_in6 addr6 {};
            addr6.sin6_family = AF_INET6;
            addr6.sin6_addr = in6addr_any;
            addr6.sin6_port = htons(static_cast<uint16_t>(port));

            if (::bind(sock, reinterpret_cast<struct sockaddr*>(&addr6), sizeof(addr6)) == 0) {
                return sock;
            }

            const int bindErr = errno;
            ::close(sock);
            if (bindErr != EAFNOSUPPORT && bindErr != EPROTONOSUPPORT) {
                setError(formatErrno("bind(UDPv6)", bindErr));
                return -1;
            }
        }

        // Fallback to IPv4-only if kernel has IPv6 disabled
        sock = ::socket(AF_INET, SOCK_DGRAM, 0);
        if (sock < 0) {
            setError(formatErrno("socket(AF_INET)", errno));
            return -1;
        }

        int reuse = 1;
        setsockopt(sock, SOL_SOCKET, SO_REUSEADDR, &reuse, sizeof(reuse));
        int rcvBuf = 256 * 1024;
        setsockopt(sock, SOL_SOCKET, SO_RCVBUF, &rcvBuf, sizeof(rcvBuf));

        int flags = fcntl(sock, F_GETFL, 0);
        if (flags < 0 || fcntl(sock, F_SETFL, flags | O_NONBLOCK) < 0) {
            setError(formatErrno("fcntl(O_NONBLOCK)", errno));
            ::close(sock);
            return -1;
        }

        struct sockaddr_in addr4 {};
        addr4.sin_family = AF_INET;
        addr4.sin_addr.s_addr = htonl(INADDR_ANY);
        addr4.sin_port = htons(static_cast<uint16_t>(port));

        if (::bind(sock, reinterpret_cast<struct sockaddr*>(&addr4), sizeof(addr4)) < 0) {
            setError(formatErrno("bind(UDPv4)", errno));
            ::close(sock);
            return -1;
        }

        return sock;
    }

    void emitEvent(int fd, uint16_t type, uint16_t code, int32_t value) {
        if (fd < 0) return;
        struct input_event ev {};
        ev.type = type;
        ev.code = code;
        ev.value = value;
        const ssize_t ignored = ::write(fd, &ev, sizeof(ev));
        (void)ignored;
    }

    void emitGamepadPacket(const GamepadPacket& pkt) {
        for (const auto& mapping : kButtonMap) {
            const int32_t pressed = (pkt.buttons & mapping.mask) ? 1 : 0;
            emitEvent(uinputFd_, EV_KEY, mapping.code, pressed);
        }

        const int32_t hatX = ((pkt.buttons & kBtnDpadRight) ? 1 : 0) - ((pkt.buttons & kBtnDpadLeft) ? 1 : 0);
        const int32_t hatY = ((pkt.buttons & kBtnDpadDown) ? 1 : 0) - ((pkt.buttons & kBtnDpadUp) ? 1 : 0);

        emitEvent(uinputFd_, EV_ABS, ABS_X, pkt.lx);
        emitEvent(uinputFd_, EV_ABS, ABS_Y, pkt.ly);
        emitEvent(uinputFd_, EV_ABS, ABS_RX, pkt.rx);
        emitEvent(uinputFd_, EV_ABS, ABS_RY, pkt.ry);
        emitEvent(uinputFd_, EV_ABS, ABS_Z, static_cast<int32_t>(pkt.lt));
        emitEvent(uinputFd_, EV_ABS, ABS_RZ, static_cast<int32_t>(pkt.rt));
        emitEvent(uinputFd_, EV_ABS, ABS_HAT0X, hatX);
        emitEvent(uinputFd_, EV_ABS, ABS_HAT0Y, hatY);
        emitEvent(uinputFd_, EV_SYN, SYN_REPORT, 0);
    }

    void emitMouseAndKeyboardPacket(const GamepadPacket& pkt,
                                    bool& prevLeft,
                                    bool& prevRight,
                                    bool& prevEsc,
                                    bool& prevEnter) {
        const int32_t dx = std::clamp<int32_t>(pkt.rx, -127, 127);
        const int32_t dy = std::clamp<int32_t>(pkt.ry, -127, 127);
        const int32_t wheel = std::clamp<int32_t>(pkt.ly, -1, 1);

        const bool leftPressed  = (pkt.buttons & kMouseLeft) != 0;
        const bool rightPressed = (pkt.buttons & kMouseRight) != 0;
        const bool escPressed   = (pkt.buttons & kMouseKeyEsc) != 0;
        const bool enterPressed = (pkt.buttons & kMouseKeyEnter) != 0;

        bool mouseEmitted = false;
        if (dx != 0) {
            emitEvent(mouseFd_, EV_REL, REL_X, dx);
            mouseEmitted = true;
        }
        if (dy != 0) {
            emitEvent(mouseFd_, EV_REL, REL_Y, dy);
            mouseEmitted = true;
        }
        if (wheel != 0) {
            emitEvent(mouseFd_, EV_REL, REL_WHEEL, wheel);
            mouseEmitted = true;
        }
        if (leftPressed != prevLeft) {
            emitEvent(mouseFd_, EV_KEY, BTN_LEFT, leftPressed ? 1 : 0);
            prevLeft = leftPressed;
            mouseEmitted = true;
        }
        if (rightPressed != prevRight) {
            emitEvent(mouseFd_, EV_KEY, BTN_RIGHT, rightPressed ? 1 : 0);
            prevRight = rightPressed;
            mouseEmitted = true;
        }
        if (mouseEmitted) {
            emitEvent(mouseFd_, EV_SYN, SYN_REPORT, 0);
        }

        // Emit keyboard keys exclusively on the dedicated full USB keyboard descriptor (kbdFd_)
        bool kbdEmitted = false;
        if (escPressed != prevEsc) {
            emitEvent(kbdFd_, EV_MSC, MSC_SCAN, kHidScanEsc);
            emitEvent(kbdFd_, EV_KEY, KEY_ESC, escPressed ? 1 : 0);
            prevEsc = escPressed;
            kbdEmitted = true;
        }
        if (enterPressed != prevEnter) {
            emitEvent(kbdFd_, EV_MSC, MSC_SCAN, kHidScanEnter);
            emitEvent(kbdFd_, EV_KEY, KEY_ENTER, enterPressed ? 1 : 0);
            prevEnter = enterPressed;
            kbdEmitted = true;
        }
        if (kbdEmitted) {
            emitEvent(kbdFd_, EV_SYN, SYN_REPORT, 0);
        }
    }

    void emitNeutralGamepadState() {
        GamepadPacket neutral {};
        neutral.magic = kPacketMagic;
        emitGamepadPacket(neutral);
    }

    void emitNeutralMouseState() {
        emitEvent(mouseFd_, EV_KEY, BTN_LEFT, 0);
        emitEvent(mouseFd_, EV_KEY, BTN_RIGHT, 0);
        emitEvent(mouseFd_, EV_KEY, BTN_MIDDLE, 0);
        emitEvent(mouseFd_, EV_SYN, SYN_REPORT, 0);
    }

    void emitNeutralKeyboardState() {
        emitEvent(kbdFd_, EV_KEY, KEY_ESC, 0);
        emitEvent(kbdFd_, EV_KEY, KEY_ENTER, 0);
        emitEvent(kbdFd_, EV_SYN, SYN_REPORT, 0);
    }

    bool mapAsciiToKey(char ch, uint16_t& code, bool& shift) {
        shift = false;
        if (ch >= 'a' && ch <= 'z') {
            static constexpr uint16_t kLower[26] = {
                KEY_A, KEY_B, KEY_C, KEY_D, KEY_E, KEY_F, KEY_G, KEY_H, KEY_I, KEY_J,
                KEY_K, KEY_L, KEY_M, KEY_N, KEY_O, KEY_P, KEY_Q, KEY_R, KEY_S, KEY_T,
                KEY_U, KEY_V, KEY_W, KEY_X, KEY_Y, KEY_Z
            };
            code = kLower[ch - 'a'];
            return true;
        }
        if (ch >= 'A' && ch <= 'Z') {
            static constexpr uint16_t kUpper[26] = {
                KEY_A, KEY_B, KEY_C, KEY_D, KEY_E, KEY_F, KEY_G, KEY_H, KEY_I, KEY_J,
                KEY_K, KEY_L, KEY_M, KEY_N, KEY_O, KEY_P, KEY_Q, KEY_R, KEY_S, KEY_T,
                KEY_U, KEY_V, KEY_W, KEY_X, KEY_Y, KEY_Z
            };
            code = kUpper[ch - 'A'];
            shift = true;
            return true;
        }
        if (ch >= '1' && ch <= '9') { code = static_cast<uint16_t>(KEY_1 + (ch - '1')); return true; }
        switch (ch) {
            case '0': code = KEY_0; return true;
            case ' ': code = KEY_SPACE; return true;
            case '\n': case '\r': code = KEY_ENTER; return true;
            case '\t': code = KEY_TAB; return true;
            case '\b': code = KEY_BACKSPACE; return true;
            case '-': code = KEY_MINUS; return true;
            case '_': code = KEY_MINUS; shift = true; return true;
            case '=': code = KEY_EQUAL; return true;
            case '+': code = KEY_EQUAL; shift = true; return true;
            case '.': code = KEY_DOT; return true;
            case '>': code = KEY_DOT; shift = true; return true;
            case ',': code = KEY_COMMA; return true;
            case '<': code = KEY_COMMA; shift = true; return true;
            case '/': code = KEY_SLASH; return true;
            case '?': code = KEY_SLASH; shift = true; return true;
            case ';': code = KEY_SEMICOLON; return true;
            case ':': code = KEY_SEMICOLON; shift = true; return true;
            case '\'': code = KEY_APOSTROPHE; return true;
            case '"': code = KEY_APOSTROPHE; shift = true; return true;
            case '[': code = KEY_LEFTBRACE; return true;
            case '{': code = KEY_LEFTBRACE; shift = true; return true;
            case ']': code = KEY_RIGHTBRACE; return true;
            case '}': code = KEY_RIGHTBRACE; shift = true; return true;
            case '\\': code = KEY_BACKSLASH; return true;
            case '|': code = KEY_BACKSLASH; shift = true; return true;
            case '!': code = KEY_1; shift = true; return true;
            case '@': code = KEY_2; shift = true; return true;
            case '#': code = KEY_3; shift = true; return true;
            case '$': code = KEY_4; shift = true; return true;
            case '%': code = KEY_5; shift = true; return true;
            case '^': code = KEY_6; shift = true; return true;
            case '&': code = KEY_7; shift = true; return true;
            case '*': code = KEY_8; shift = true; return true;
            case '(': code = KEY_9; shift = true; return true;
            case ')': code = KEY_0; shift = true; return true;
            default: return false;
        }
    }

    void tapKeyboardKey(uint16_t code, bool withShift) {
        if (kbdFd_ < 0) return;
        if (withShift) {
            emitEvent(kbdFd_, EV_KEY, KEY_LEFTSHIFT, 1);
            emitEvent(kbdFd_, EV_SYN, SYN_REPORT, 0);
        }
        emitEvent(kbdFd_, EV_KEY, code, 1);
        emitEvent(kbdFd_, EV_SYN, SYN_REPORT, 0);
        emitEvent(kbdFd_, EV_KEY, code, 0);
        emitEvent(kbdFd_, EV_SYN, SYN_REPORT, 0);
        if (withShift) {
            emitEvent(kbdFd_, EV_KEY, KEY_LEFTSHIFT, 0);
            emitEvent(kbdFd_, EV_SYN, SYN_REPORT, 0);
        }
    }

    void injectAsciiText(const uint8_t* data, size_t len) {
        const size_t maxLen = std::min<size_t>(len, 120);
        for (size_t i = 0; i < maxLen; ++i) {
            uint16_t code = 0;
            bool shift = false;
            if (mapAsciiToKey(static_cast<char>(data[i]), code, shift)) {
                tapKeyboardKey(code, shift);
            }
        }
    }

    void emitMediaKey(uint8_t mediaCode) {
        uint16_t keyCode = 0;
        switch (mediaCode) {
            case kMediaVolUp:      keyCode = KEY_VOLUMEUP; break;
            case kMediaVolDown:    keyCode = KEY_VOLUMEDOWN; break;
            case kMediaMute:       keyCode = KEY_MUTE; break;
            case kMediaPlayPause:  keyCode = KEY_PLAYPAUSE; break;
            case kMediaBack:       keyCode = KEY_BACK; break;
            case kMediaHome:       keyCode = KEY_HOMEPAGE; break;
            case kMediaEsc:        keyCode = KEY_ESC; break;
            case kMediaEnter:      keyCode = KEY_ENTER; break;
            case kMediaBackspace:  keyCode = KEY_BACKSPACE; break;
            case kMediaScreenshot: keyCode = KEY_SYSRQ; break;
            default: return;
        }
        tapKeyboardKey(keyCode, false);
    }

    void handleControlPacket(const uint8_t* buf,
                             size_t len,
                             const struct sockaddr_storage& peer,
                             socklen_t peerLen,
                             int64_t nowMs,
                             int64_t (&slotLastSeenMs)[4]) {
        if (len < 3) return;
        const uint8_t type = buf[2];

        if (type == kCtrlPing && len >= 8) {
            // [0..1]=0x4750, [2]=0x01, [3]=slot, [4..7]=clientTsMs
            const uint8_t slot = buf[3] & 0x03;
            slotLastSeenMs[slot] = nowMs;
            const uint32_t echoTs = readU32LE(buf + 4);
            uint8_t pong[12] {};
            writeU16LE(pong + 0, kCtrlMagic);
            pong[2] = kCtrlPong;
            pong[3] = kAllCapabilities;
            writeU32LE(pong + 4, echoTs);
            writeU16LE(pong + 8, kProtocolVersion);
            pong[10] = static_cast<uint8_t>(activePlayersMask_.load() & 0x0F);
            pong[11] = requirePin_.load() ? 1 : 0;
            ::sendto(udpFd_, pong, sizeof(pong), 0,
                     reinterpret_cast<const struct sockaddr*>(&peer), peerLen);
            return;
        }

        if (type == kCtrlPairReq && len >= 9) {
            // [0..1]=0x4750, [2]=0x03, [3..8]=6 ASCII PIN digits
            std::string incomingPin(reinterpret_cast<const char*>(buf + 3), 6);
            std::string expectedPin;
            {
                std::lock_guard<std::mutex> lock(diagMutex_);
                expectedPin = pairingPin_;
            }
            const bool accepted = (!requirePin_.load()) || (incomingPin == expectedPin);
            uint32_t token = 0;
            if (accepted) {
                token = static_cast<uint32_t>((nowMs & 0x7FFFFFFF) ^ 0x5A3C91E7u);
                if (token == 0) token = 0x13572468u;
                sessionToken_.store(token);
            }
            uint8_t ack[10] {};
            writeU16LE(ack + 0, kCtrlMagic);
            ack[2] = kCtrlPairAck;
            ack[3] = accepted ? 1 : 0;
            writeU32LE(ack + 4, token);
            writeU16LE(ack + 8, kProtocolVersion);
            ::sendto(udpFd_, ack, sizeof(ack), 0,
                     reinterpret_cast<const struct sockaddr*>(&peer), peerLen);
            return;
        }

        if (type == kCtrlTextInput && len >= 5) {
            const size_t textLen = std::min<size_t>(buf[3], len - 4);
            injectAsciiText(buf + 4, textLen);
            return;
        }

        if (type == kCtrlMediaKey && len >= 4) {
            emitMediaKey(buf[3]);
            return;
        }

        if (type == kCtrlRumbleFeedback && len >= 8) {
            // Echo rumble packet back to client (supports Test Rumble & bidirectional channel verification)
            ::sendto(udpFd_, buf, 8, 0,
                     reinterpret_cast<const struct sockaddr*>(&peer), peerLen);
            return;
        }

        if (type == kCtrlDisconnect) {
            emitNeutralGamepadState();
            emitNeutralMouseState();
            emitNeutralKeyboardState();
            clientConnected_.store(false);
            packetRateHz_.store(0);
            for (int i = 0; i < 4; ++i) slotLastSeenMs[i] = 0;
            activePlayersMask_.store(0);
            return;
        }
    }

    void runLoop() {
        bool hasSeq = false;
        uint16_t lastSeq = 0;
        int64_t lastPacketMs = 0;
        int64_t slotLastSeenMs[4] = {0, 0, 0, 0};

        bool gamepadNeedsNeutral = false;
        bool mouseLeftHeld = false;
        bool mouseRightHeld = false;
        bool mouseEscHeld = false;
        bool mouseEnterHeld = false;

        int64_t rateWindowStartMs = monotonicMillis();
        int packetsInWindow = 0;

        uint8_t buffer[160];
        struct pollfd pfd {};
        pfd.fd = udpFd_;
        pfd.events = POLLIN;

        while (running_.load()) {
            const int ready = ::poll(&pfd, 1, 20);
            const int64_t nowMs = monotonicMillis();

            if (ready > 0 && (pfd.revents & POLLIN)) {
                while (true) {
                    struct sockaddr_storage peer {};
                    socklen_t peerLen = sizeof(peer);
                    const ssize_t n = ::recvfrom(
                        udpFd_, buffer, sizeof(buffer), 0,
                        reinterpret_cast<struct sockaddr*>(&peer), &peerLen
                    );
                    if (n < 0) {
                        if (errno == EAGAIN || errno == EWOULDBLOCK) {
                            break;
                        }
                        break;
                    }

                    if (n >= 3 && readU16LE(buffer) == kCtrlMagic) {
                        // Slot-tagged v2 player input (18 bytes: GP + 0x07 + slot + 14B payload)
                        if (buffer[2] == kCtrlPlayerInput && n == 18) {
                            const uint8_t slot = buffer[3] & 0x03;
                            slotLastSeenMs[slot] = nowMs;
                            GamepadPacket pkt {};
                            pkt.magic   = kPacketMagic;
                            pkt.buttons = readU16LE(buffer + 4);
                            pkt.lx      = readI16LE(buffer + 6);
                            pkt.ly      = readI16LE(buffer + 8);
                            pkt.rx      = readI16LE(buffer + 10);
                            pkt.ry      = readI16LE(buffer + 12);
                            pkt.lt      = buffer[14];
                            pkt.rt      = buffer[15];
                            pkt.seq     = readU16LE(buffer + 16);

                            if (hasSeq && !isSequenceNewer(pkt.seq, lastSeq)) {
                                droppedPacketCount_.fetch_add(1, std::memory_order_relaxed);
                                continue;
                            }
                            hasSeq = true;
                            lastSeq = pkt.seq;
                            lastPacketMs = nowMs;
                            clientConnected_.store(true);
                            packetsInWindow++;
                            rxPacketCount_.fetch_add(1, std::memory_order_relaxed);

                            const bool isMouseMode = (pkt.buttons & kFlagMouseMode) != 0;
                            if (isMouseMode) {
                                if (gamepadNeedsNeutral) {
                                    emitNeutralGamepadState();
                                    gamepadNeedsNeutral = false;
                                }
                                emitMouseAndKeyboardPacket(pkt, mouseLeftHeld, mouseRightHeld, mouseEscHeld, mouseEnterHeld);
                            } else {
                                if (mouseLeftHeld || mouseRightHeld) {
                                    emitNeutralMouseState();
                                    mouseLeftHeld = false;
                                    mouseRightHeld = false;
                                }
                                if (mouseEscHeld || mouseEnterHeld) {
                                    emitNeutralKeyboardState();
                                    mouseEscHeld = false;
                                    mouseEnterHeld = false;
                                }
                                emitGamepadPacket(pkt);
                                gamepadNeedsNeutral = true;
                            }
                        } else {
                            handleControlPacket(buffer, static_cast<size_t>(n), peer, peerLen, nowMs, slotLastSeenMs);
                        }
                        continue;
                    }

                    GamepadPacket pkt {};
                    if (!parsePacket(buffer, static_cast<size_t>(n), pkt)) {
                        continue;
                    }

                    if (hasSeq && !isSequenceNewer(pkt.seq, lastSeq)) {
                        droppedPacketCount_.fetch_add(1, std::memory_order_relaxed);
                        continue;
                    }

                    hasSeq = true;
                    lastSeq = pkt.seq;
                    lastPacketMs = nowMs;
                    slotLastSeenMs[0] = nowMs;
                    clientConnected_.store(true);
                    packetsInWindow++;
                    rxPacketCount_.fetch_add(1, std::memory_order_relaxed);

                    const bool isMouseMode = (pkt.buttons & kFlagMouseMode) != 0;
                    if (isMouseMode) {
                        if (gamepadNeedsNeutral) {
                            emitNeutralGamepadState();
                            gamepadNeedsNeutral = false;
                        }
                        emitMouseAndKeyboardPacket(pkt, mouseLeftHeld, mouseRightHeld, mouseEscHeld, mouseEnterHeld);
                    } else {
                        if (mouseLeftHeld || mouseRightHeld) {
                            emitNeutralMouseState();
                            mouseLeftHeld = false;
                            mouseRightHeld = false;
                        }
                        if (mouseEscHeld || mouseEnterHeld) {
                            emitNeutralKeyboardState();
                            mouseEscHeld = false;
                            mouseEnterHeld = false;
                        }
                        emitGamepadPacket(pkt);
                        gamepadNeedsNeutral = true;
                    }
                }
            }

            // Refresh active player slots P1..P4 (3s presence window)
            int mask = 0;
            for (int i = 0; i < 4; ++i) {
                if (slotLastSeenMs[i] > 0 && (nowMs - slotLastSeenMs[i] < 3000)) {
                    mask |= (1 << i);
                }
            }
            activePlayersMask_.store(mask);

            // Dead-man failsafe: reset gamepad and release all mouse/keyboard keys after 250ms silence
            if (clientConnected_.load() && (nowMs - lastPacketMs >= kDeadmanTimeoutMs)) {
                emitNeutralGamepadState();
                emitNeutralMouseState();
                emitNeutralKeyboardState();
                gamepadNeedsNeutral = false;
                mouseLeftHeld = false;
                mouseRightHeld = false;
                mouseEscHeld = false;
                mouseEnterHeld = false;
                clientConnected_.store(false);
                hasSeq = false;
                packetRateHz_.store(0);
            }

            // Update packet rate once per second
            const int64_t windowElapsed = nowMs - rateWindowStartMs;
            if (windowElapsed >= 1000) {
                const int hz = static_cast<int>((packetsInWindow * 1000LL) / windowElapsed);
                packetRateHz_.store(clientConnected_.load() ? hz : 0);
                packetsInWindow = 0;
                rateWindowStartMs = nowMs;
            }
        }
    }

    mutable std::mutex lifecycleMutex_;
    mutable std::mutex diagMutex_;
    std::string lastError_;
    std::string xboxFdStatus_ = "Stopped";
    std::string mouseFdStatus_ = "Stopped";
    std::string kbdFdStatus_ = "Stopped";
    std::string pairingPin_ = "000000";

    int uinputFd_ = -1;
    int mouseFd_ = -1;
    int kbdFd_ = -1;
    int udpFd_ = -1;
    std::thread worker_;

    std::atomic<bool> running_{false};
    std::atomic<bool> clientConnected_{false};
    std::atomic<bool> requirePin_{false};
    std::atomic<uint32_t> sessionToken_{0};
    std::atomic<int> packetRateHz_{0};
    std::atomic<int> activePlayersMask_{0};
    std::atomic<uint64_t> rxPacketCount_{0};
    std::atomic<uint64_t> droppedPacketCount_{0};
};

VirtualGamepadServer gServer;

}  // namespace

}  // namespace gfnpad

#ifdef __ANDROID__

extern "C" JNIEXPORT jint JNICALL
Java_com_gfnpad_tv_NativeGamepadBridge_nativeStart(JNIEnv* /*env*/, jobject /*thiz*/, jint port) {
    return gfnpad::gServer.start(static_cast<int>(port));
}

extern "C" JNIEXPORT void JNICALL
Java_com_gfnpad_tv_NativeGamepadBridge_nativeStop(JNIEnv* /*env*/, jobject /*thiz*/) {
    gfnpad::gServer.stop();
}

extern "C" JNIEXPORT jboolean JNICALL
Java_com_gfnpad_tv_NativeGamepadBridge_nativeIsRunning(JNIEnv* /*env*/, jobject /*thiz*/) {
    return gfnpad::gServer.isRunning() ? JNI_TRUE : JNI_FALSE;
}

extern "C" JNIEXPORT jboolean JNICALL
Java_com_gfnpad_tv_NativeGamepadBridge_nativeIsClientConnected(JNIEnv* /*env*/, jobject /*thiz*/) {
    return gfnpad::gServer.isClientConnected() ? JNI_TRUE : JNI_FALSE;
}

extern "C" JNIEXPORT jint JNICALL
Java_com_gfnpad_tv_NativeGamepadBridge_nativeGetPacketRateHz(JNIEnv* /*env*/, jobject /*thiz*/) {
    return static_cast<jint>(gfnpad::gServer.getPacketRateHz());
}

extern "C" JNIEXPORT jlong JNICALL
Java_com_gfnpad_tv_NativeGamepadBridge_nativeGetRxPacketCount(JNIEnv* /*env*/, jobject /*thiz*/) {
    return static_cast<jlong>(gfnpad::gServer.getRxPacketCount());
}

extern "C" JNIEXPORT jlong JNICALL
Java_com_gfnpad_tv_NativeGamepadBridge_nativeGetDroppedPacketCount(JNIEnv* /*env*/, jobject /*thiz*/) {
    return static_cast<jlong>(gfnpad::gServer.getDroppedPacketCount());
}

extern "C" JNIEXPORT jint JNICALL
Java_com_gfnpad_tv_NativeGamepadBridge_nativeGetActivePlayersMask(JNIEnv* /*env*/, jobject /*thiz*/) {
    return static_cast<jint>(gfnpad::gServer.getActivePlayersMask());
}

extern "C" JNIEXPORT void JNICALL
Java_com_gfnpad_tv_NativeGamepadBridge_nativeSetPairingPin(JNIEnv* env, jobject /*thiz*/, jstring pin) {
    if (pin == nullptr) return;
    const char* chars = env->GetStringUTFChars(pin, nullptr);
    if (chars != nullptr) {
        gfnpad::gServer.setPairingPin(std::string(chars));
        env->ReleaseStringUTFChars(pin, chars);
    }
}

extern "C" JNIEXPORT void JNICALL
Java_com_gfnpad_tv_NativeGamepadBridge_nativeSetRequirePin(JNIEnv* /*env*/, jobject /*thiz*/, jboolean require) {
    gfnpad::gServer.setRequirePin(require == JNI_TRUE);
}

extern "C" JNIEXPORT jstring JNICALL
Java_com_gfnpad_tv_NativeGamepadBridge_nativeGetLastError(JNIEnv* env, jobject /*thiz*/) {
    const std::string err = gfnpad::gServer.getLastError();
    return env->NewStringUTF(err.c_str());
}

extern "C" JNIEXPORT jstring JNICALL
Java_com_gfnpad_tv_NativeGamepadBridge_nativeGetXboxFdStatus(JNIEnv* env, jobject /*thiz*/) {
    const std::string st = gfnpad::gServer.getXboxFdStatus();
    return env->NewStringUTF(st.c_str());
}

extern "C" JNIEXPORT jstring JNICALL
Java_com_gfnpad_tv_NativeGamepadBridge_nativeGetMouseFdStatus(JNIEnv* env, jobject /*thiz*/) {
    const std::string st = gfnpad::gServer.getMouseFdStatus();
    return env->NewStringUTF(st.c_str());
}

extern "C" JNIEXPORT jstring JNICALL
Java_com_gfnpad_tv_NativeGamepadBridge_nativeGetKbdFdStatus(JNIEnv* env, jobject /*thiz*/) {
    const std::string st = gfnpad::gServer.getKbdFdStatus();
    return env->NewStringUTF(st.c_str());
}

#endif
