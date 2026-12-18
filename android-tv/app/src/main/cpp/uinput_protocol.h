#pragma once

#include <cstdint>
#include <cstddef>

namespace gfnpad {

constexpr uint16_t kPacketMagic     = 0x4746;  // "GF" - 16-byte fast-path input
constexpr uint16_t kCtrlMagic       = 0x4750;  // "GP" - Protocol v2 control plane
constexpr uint16_t kProtocolVersion = 0x0200;  // v2.0
constexpr uint16_t kDefaultPort     = 55888;
constexpr int64_t  kDeadmanTimeoutMs = 250;

// Receiver capability bits returned in PONG
constexpr uint8_t kCapMouse      = 1u << 0;
constexpr uint8_t kCapKeyboard   = 1u << 1;
constexpr uint8_t kCapMedia      = 1u << 2;
constexpr uint8_t kCapMultiSlot  = 1u << 3;
constexpr uint8_t kCapRumble     = 1u << 4;
constexpr uint8_t kAllCapabilities = kCapMouse | kCapKeyboard | kCapMedia | kCapMultiSlot | kCapRumble;

// Control packet types (byte 2 when magic == kCtrlMagic)
constexpr uint8_t kCtrlPing           = 0x01;
constexpr uint8_t kCtrlPong           = 0x02;
constexpr uint8_t kCtrlPairReq        = 0x03;
constexpr uint8_t kCtrlPairAck        = 0x04;
constexpr uint8_t kCtrlTextInput      = 0x05;
constexpr uint8_t kCtrlMediaKey       = 0x06;
constexpr uint8_t kCtrlPlayerInput    = 0x07;
constexpr uint8_t kCtrlRumbleFeedback = 0x08;
constexpr uint8_t kCtrlDisconnect     = 0x09;

// Media / System key codes for kCtrlMediaKey (byte 3)
constexpr uint8_t kMediaVolUp      = 1;
constexpr uint8_t kMediaVolDown    = 2;
constexpr uint8_t kMediaMute       = 3;
constexpr uint8_t kMediaPlayPause  = 4;
constexpr uint8_t kMediaBack       = 5;
constexpr uint8_t kMediaHome       = 6;
constexpr uint8_t kMediaEsc        = 7;
constexpr uint8_t kMediaEnter      = 8;
constexpr uint8_t kMediaBackspace  = 9;
constexpr uint8_t kMediaScreenshot = 10;

// Gamepad button bitmask positions (FLAG_MOUSE_MODE == 0)
constexpr uint16_t kBtnA          = 1u << 0;   // BTN_SOUTH
constexpr uint16_t kBtnB          = 1u << 1;   // BTN_EAST
constexpr uint16_t kBtnX          = 1u << 2;   // BTN_X (0x133)
constexpr uint16_t kBtnY          = 1u << 3;   // BTN_Y (0x134)
constexpr uint16_t kBtnLB         = 1u << 4;   // BTN_TL
constexpr uint16_t kBtnRB         = 1u << 5;   // BTN_TR
constexpr uint16_t kBtnSelect     = 1u << 6;   // BTN_SELECT
constexpr uint16_t kBtnStart      = 1u << 7;   // BTN_START
constexpr uint16_t kBtnMode       = 1u << 8;   // BTN_MODE
constexpr uint16_t kBtnL3         = 1u << 9;   // BTN_THUMBL
constexpr uint16_t kBtnR3         = 1u << 10;  // BTN_THUMBR
constexpr uint16_t kBtnDpadUp     = 1u << 11;  // ABS_HAT0Y = -1
constexpr uint16_t kBtnDpadDown   = 1u << 12;  // ABS_HAT0Y = 1
constexpr uint16_t kBtnDpadLeft   = 1u << 13;  // ABS_HAT0X = -1
constexpr uint16_t kBtnDpadRight  = 1u << 14;  // ABS_HAT0X = 1

// Virtual Mouse Mode extension (Bit 15 = 0x8000)
constexpr uint16_t kFlagMouseMode = 1u << 15;
constexpr uint16_t kMouseLeft     = 1u << 0;   // BTN_LEFT
constexpr uint16_t kMouseRight    = 1u << 1;   // BTN_RIGHT
constexpr uint16_t kMouseKeyEsc   = 1u << 2;   // KEY_ESC (1)
constexpr uint16_t kMouseKeyEnter = 1u << 3;   // KEY_ENTER (28)

#pragma pack(push, 1)
struct GamepadPacket {
    uint16_t magic;
    uint16_t buttons;
    int16_t lx;
    int16_t ly;
    int16_t rx;
    int16_t ry;
    uint8_t lt;
    uint8_t rt;
    uint16_t seq;
};
#pragma pack(pop)

static_assert(sizeof(GamepadPacket) == 16, "GamepadPacket must be exactly 16 bytes");

inline uint16_t readU16LE(const uint8_t* p) {
    return static_cast<uint16_t>(p[0]) | (static_cast<uint16_t>(p[1]) << 8);
}

inline uint32_t readU32LE(const uint8_t* p) {
    return static_cast<uint32_t>(p[0]) |
           (static_cast<uint32_t>(p[1]) << 8) |
           (static_cast<uint32_t>(p[2]) << 16) |
           (static_cast<uint32_t>(p[3]) << 24);
}

inline void writeU16LE(uint8_t* p, uint16_t v) {
    p[0] = static_cast<uint8_t>(v & 0xFF);
    p[1] = static_cast<uint8_t>((v >> 8) & 0xFF);
}

inline void writeU32LE(uint8_t* p, uint32_t v) {
    p[0] = static_cast<uint8_t>(v & 0xFF);
    p[1] = static_cast<uint8_t>((v >> 8) & 0xFF);
    p[2] = static_cast<uint8_t>((v >> 16) & 0xFF);
    p[3] = static_cast<uint8_t>((v >> 24) & 0xFF);
}

inline int16_t readI16LE(const uint8_t* p) {
    return static_cast<int16_t>(readU16LE(p));
}

inline bool parsePacket(const uint8_t* buf, size_t len, GamepadPacket& out) {
    if (len != sizeof(GamepadPacket)) {
        return false;
    }
    out.magic = readU16LE(buf + 0);
    if (out.magic != kPacketMagic) {
        return false;
    }
    out.buttons = readU16LE(buf + 2);
    out.lx      = readI16LE(buf + 4);
    out.ly      = readI16LE(buf + 6);
    out.rx      = readI16LE(buf + 8);
    out.ry      = readI16LE(buf + 10);
    out.lt      = buf[12];
    out.rt      = buf[13];
    out.seq     = readU16LE(buf + 14);
    return true;
}

// Returns true if incomingSeq is strictly newer than lastSeq under 16-bit wrap-around.
inline bool isSequenceNewer(uint16_t incomingSeq, uint16_t lastSeq) {
    const int16_t delta = static_cast<int16_t>(incomingSeq - lastSeq);
    return delta > 0;
}

}  // namespace gfnpad
