import Foundation

struct GamepadButtons: OptionSet {
    let rawValue: UInt16

    // Gamepad Mode (FLAG_MOUSE_MODE == 0)
    static let a          = GamepadButtons(rawValue: 1 << 0)
    static let b          = GamepadButtons(rawValue: 1 << 1)
    static let x          = GamepadButtons(rawValue: 1 << 2)
    static let y          = GamepadButtons(rawValue: 1 << 3)
    static let lb         = GamepadButtons(rawValue: 1 << 4)
    static let rb         = GamepadButtons(rawValue: 1 << 5)
    static let select     = GamepadButtons(rawValue: 1 << 6)
    static let start      = GamepadButtons(rawValue: 1 << 7)
    static let mode       = GamepadButtons(rawValue: 1 << 8)
    static let l3         = GamepadButtons(rawValue: 1 << 9)
    static let r3         = GamepadButtons(rawValue: 1 << 10)
    static let dpadUp     = GamepadButtons(rawValue: 1 << 11)
    static let dpadDown   = GamepadButtons(rawValue: 1 << 12)
    static let dpadLeft   = GamepadButtons(rawValue: 1 << 13)
    static let dpadRight  = GamepadButtons(rawValue: 1 << 14)

    // Virtual Mouse Mode extension (Bit 15 = 0x8000)
    static let mouseMode  = GamepadButtons(rawValue: 1 << 15)
    static let mouseLeft  = GamepadButtons(rawValue: 1 << 0)
    static let mouseRight = GamepadButtons(rawValue: 1 << 1)
    static let mouseEsc   = GamepadButtons(rawValue: 1 << 2)
    static let mouseEnter = GamepadButtons(rawValue: 1 << 3)
}

struct ReceiverCapabilities: OptionSet {
    let rawValue: UInt8
    static let mouse     = ReceiverCapabilities(rawValue: 1 << 0)
    static let keyboard  = ReceiverCapabilities(rawValue: 1 << 1)
    static let media     = ReceiverCapabilities(rawValue: 1 << 2)
    static let multiSlot = ReceiverCapabilities(rawValue: 1 << 3)
    static let rumble    = ReceiverCapabilities(rawValue: 1 << 4)
}

enum MediaKeyCode: UInt8 {
    case volumeUp   = 1
    case volumeDown = 2
    case mute       = 3
    case playPause  = 4
    case back       = 5
    case home       = 6
    case esc        = 7
    case enter      = 8
    case backspace  = 9
    case screenshot = 10
}

enum ProtocolV2 {
    static let ctrlMagic: UInt16 = 0x4750 // "GP"
    static let typePing: UInt8 = 0x01
    static let typePong: UInt8 = 0x02
    static let typePairReq: UInt8 = 0x03
    static let typePairAck: UInt8 = 0x04
    static let typeTextInput: UInt8 = 0x05
    static let typeMediaKey: UInt8 = 0x06
    static let typePlayerInput: UInt8 = 0x07
    static let typeRumbleFeedback: UInt8 = 0x08
    static let typeDisconnect: UInt8 = 0x09

    static func encodePing(slot: UInt8, timestampMs: UInt32) -> Data {
        var bytes = [UInt8](repeating: 0, count: 8)
        writeU16(ctrlMagic, to: &bytes, at: 0)
        bytes[2] = typePing
        bytes[3] = slot & 0x03
        writeU32(timestampMs, to: &bytes, at: 4)
        return Data(bytes)
    }

    static func encodePairRequest(pin6: String) -> Data {
        let padded = String((pin6 + "000000").prefix(6))
        var bytes = [UInt8](repeating: 0, count: 9)
        writeU16(ctrlMagic, to: &bytes, at: 0)
        bytes[2] = typePairReq
        for (i, ch) in padded.utf8.prefix(6).enumerated() {
            bytes[3 + i] = ch
        }
        return Data(bytes)
    }

    static func encodeTextInput(_ text: String) -> Data {
        let utf8 = Array(text.utf8.prefix(120))
        var bytes = [UInt8](repeating: 0, count: 4 + utf8.count)
        writeU16(ctrlMagic, to: &bytes, at: 0)
        bytes[2] = typeTextInput
        bytes[3] = UInt8(utf8.count)
        for (i, b) in utf8.enumerated() {
            bytes[4 + i] = b
        }
        return Data(bytes)
    }

    static func encodeMediaKey(_ key: MediaKeyCode) -> Data {
        var bytes = [UInt8](repeating: 0, count: 4)
        writeU16(ctrlMagic, to: &bytes, at: 0)
        bytes[2] = typeMediaKey
        bytes[3] = key.rawValue
        return Data(bytes)
    }

    static func encodeRumbleTest(low: UInt8 = 200, high: UInt8 = 180, durationMs: UInt16 = 220) -> Data {
        var bytes = [UInt8](repeating: 0, count: 8)
        writeU16(ctrlMagic, to: &bytes, at: 0)
        bytes[2] = typeRumbleFeedback
        bytes[3] = 0
        bytes[4] = low
        bytes[5] = high
        writeU16(durationMs, to: &bytes, at: 6)
        return Data(bytes)
    }

    static func encodeDisconnect() -> Data {
        var bytes = [UInt8](repeating: 0, count: 4)
        writeU16(ctrlMagic, to: &bytes, at: 0)
        bytes[2] = typeDisconnect
        bytes[3] = 0
        return Data(bytes)
    }

    static func writeU16(_ value: UInt16, to bytes: inout [UInt8], at offset: Int) {
        let le = value.littleEndian
        bytes[offset]     = UInt8(truncatingIfNeeded: le)
        bytes[offset + 1] = UInt8(truncatingIfNeeded: le >> 8)
    }

    static func writeU32(_ value: UInt32, to bytes: inout [UInt8], at offset: Int) {
        let le = value.littleEndian
        bytes[offset]     = UInt8(truncatingIfNeeded: le)
        bytes[offset + 1] = UInt8(truncatingIfNeeded: le >> 8)
        bytes[offset + 2] = UInt8(truncatingIfNeeded: le >> 16)
        bytes[offset + 3] = UInt8(truncatingIfNeeded: le >> 24)
    }

    static func readU16(_ bytes: [UInt8], at offset: Int) -> UInt16 {
        UInt16(bytes[offset]) | (UInt16(bytes[offset + 1]) << 8)
    }

    static func readU32(_ bytes: [UInt8], at offset: Int) -> UInt32 {
        UInt32(bytes[offset]) |
        (UInt32(bytes[offset + 1]) << 8) |
        (UInt32(bytes[offset + 2]) << 16) |
        (UInt32(bytes[offset + 3]) << 24)
    }
}

/// Strict 16-byte packed little-endian UDP payload matching Android TV C++ driver.
struct GamepadPacket {
    static let magic: UInt16 = 0x4746
    static let defaultPort: UInt16 = 55888
    static let byteCount = 16

    var buttons: UInt16 = 0
    var lx: Int16 = 0
    var ly: Int16 = 0
    var rx: Int16 = 0
    var ry: Int16 = 0
    var lt: UInt8 = 0
    var rt: UInt8 = 0
    var seq: UInt16 = 0

    func encode(playerSlot: Int = 0) -> Data {
        if playerSlot == 0 {
            var bytes = [UInt8](repeating: 0, count: Self.byteCount)
            ProtocolV2.writeU16(Self.magic, to: &bytes, at: 0)
            ProtocolV2.writeU16(buttons, to: &bytes, at: 2)
            ProtocolV2.writeU16(UInt16(bitPattern: lx), to: &bytes, at: 4)
            ProtocolV2.writeU16(UInt16(bitPattern: ly), to: &bytes, at: 6)
            ProtocolV2.writeU16(UInt16(bitPattern: rx), to: &bytes, at: 8)
            ProtocolV2.writeU16(UInt16(bitPattern: ry), to: &bytes, at: 10)
            bytes[12] = lt
            bytes[13] = rt
            ProtocolV2.writeU16(seq, to: &bytes, at: 14)
            return Data(bytes)
        } else {
            // Slot-tagged v2 packet (18 bytes) for Players P2..P4
            var bytes = [UInt8](repeating: 0, count: 18)
            ProtocolV2.writeU16(ProtocolV2.ctrlMagic, to: &bytes, at: 0)
            bytes[2] = ProtocolV2.typePlayerInput
            bytes[3] = UInt8(playerSlot & 0x03)
            ProtocolV2.writeU16(buttons, to: &bytes, at: 4)
            ProtocolV2.writeU16(UInt16(bitPattern: lx), to: &bytes, at: 6)
            ProtocolV2.writeU16(UInt16(bitPattern: ly), to: &bytes, at: 8)
            ProtocolV2.writeU16(UInt16(bitPattern: rx), to: &bytes, at: 10)
            ProtocolV2.writeU16(UInt16(bitPattern: ry), to: &bytes, at: 12)
            bytes[14] = lt
            bytes[15] = rt
            ProtocolV2.writeU16(seq, to: &bytes, at: 16)
            return Data(bytes)
        }
    }
}
