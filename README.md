<p align="center">
  <img src="docs/icon.png" width="128" height="128" alt="Nvirya Gamepad Icon" />
</p>

<h1 align="center">Nvirya Gamepad</h1>

<p align="center">
  <strong>Low-Latency LAN Virtual Xbox 360 Controller, Mouse, Keyboard & TV Remote for Android TV</strong>
</p>

<p align="center">
  <img src="https://img.shields.io/badge/Version-2.0.0-7C5CFF?style=flat-square" alt="Version 2.0.0" />
  <img src="https://img.shields.io/badge/Protocol-UDP%2016B%20LE%20%2B%20v2%20Control-22C55E?style=flat-square" alt="Protocol v2" />
  <img src="https://img.shields.io/badge/Platforms-iOS%2016%2B%20%7C%20Android%208%2B%20%7C%20Android%20TV-18181D?style=flat-square" alt="Platforms" />
  <img src="https://img.shields.io/badge/License-MIT-blue?style=flat-square" alt="MIT License" />
</p>

---

**Nvirya Gamepad** turns your **iPhone, iPad, or Android phone** into a sub-5ms virtual **Xbox 360 Controller + Mouse + USB Keyboard + Media Remote** for **Android TV** (designed for **GeForce NOW**, **OpenNOW**, **Moonlight**, **Steam Link**, and native Android TV games like Genshin Impact) — with **zero cloud relay, zero tracking, and 100% local LAN privacy**.

---

## Highlights (v2.0.0)

| Category | Capabilities |
| :--- | :--- |
| **Connectivity & Security** | Zero-config mDNS/Bonjour (`_nvirpad._udp.`) with **stable Host UUID matching** (survives DHCP IP changes), **6-digit PIN + QR Code pairing**, session token auth, **Multiplayer Slots P1–P4**, live RTT Ping / Packet Loss / Jitter telemetry, auto-reconnect heartbeat, and **Tailscale / LAN VPN** direct IP support. |
| **Input Engine** | **16-byte packed LE UDP fast-path** up to **120 Hz**, per-stick **Response Curve Editor** (Linear, Exponential, S-Curve, Inner/Outer/Anti-Deadzone), **Fixed / Floating / Dynamic** sticks, **Analog Slide (0–255) & Digital** triggers, **Gyro Aiming & Steering Wheel**, **Physical Bluetooth/MFi Controller Pass-through** (auto-hides virtual UI), **Volume Keys -> L1/R1 or L2/R2** (Android), **Radial Quick Menu**, and **Timed Macros / Combos** (`Press`, `Hold`, `Toggle`, `Turbo` with custom Hz). |
| **Haptics & Rumble** | Bidirectional **Rumble Forwarding** (`CHHapticEngine` Core Haptics on iOS, `Vibrator` on Android) with 0–100% master gain, **Test Rumble**, per-group haptic intensity (Face, D-Pad, Shoulders, Sticks, System), and optional subtle micro-click audio. |
| **Layout Editor & Profiles** | **Unlimited named profiles** (e.g. *Genshin*, *Forza*, *TV Menu*) with auto-bind per host, **9 genre presets** (*Default, 4-Finger Claw, FPS, Action RPG, Racing, Fighting, Retro, Compact, TV Remote*), individual per-button drag/scale/hide, **Snap-to-Grid**, **Mirror L↔R**, **Safe Area guide**, **Undo/Redo**, **Lock layout**, and **JSON Import/Export**. |
| **Stealth OLED UI** | Minimal matte charcoal surface inspired by dedicated hardware controllers, **Pure OLED Black (`#000000`)** mode, **Press Glow**, collapsible top telemetry pill (`4ms`), and iOS edge-gesture deferral (`prefersHomeIndicatorAutoHidden` + `preferredScreenEdgesDeferringSystemGestures`). |
| **Companion TV Utilities** | **Remote Keyboard & Paste** (type accounts/passwords/search straight to TV `kbd_fd`), **Virtual Trackpad** (relative + trackball inertia + tap-to-click + 2-finger scroll), **Media Remote** (Volume, Mute, Play/Pause, Back, Home, Screenshot), **Controller Tester**, **Debug Log Export**, and **EN / VI** language toggle. |

---

## Monorepo Architecture

```text
gfn-lan-gamepad/
├── android-tv/                  # Android TV Receiver APK (com.nvirya.gamepad.tv)
│   └── app/src/main/
│       ├── cpp/                 # Native C++ /dev/uinput driver (Xbox 360 + Mouse + Full USB Keyboard)
│       ├── aidl/                # Shizuku UserService IPC (runs as UID 2000 shell)
│       └── java/com/gfnpad/tv/  # 10-foot Jetpack Compose TV UI, QR Pairing, FGS & NsdManager
├── ios-client/                  # iOS 16+ Controller IPA (com.nvirya.gamepad)
│   ├── project.yml              # XcodeGen specification (Swift 5.9)
│   └── Sources/                 # SwiftUI + UIKit 10-finger Multi-Touch + Core Haptics + CoreMotion + GameController
├── android-client/              # Android Phone Controller APK (com.nvirya.gamepad)
│   └── app/src/main/java/       # Jetpack Compose Material 3 + Native MotionEvent Canvas + Gyro + Volume Keys
├── .github/workflows/build.yml  # CI building all 3 artifacts (TV APK, Phone APK, Unsigned iOS IPA)
├── docs/icon.png                # Product Icon
└── LICENSE                      # MIT License
```

---

## Installation Guide

### 1. Download Artifacts
Go to **GitHub Actions → Latest Build Run → Artifacts** (or **Releases**) and download:
- `tv-receiver-debug.apk` — install on **Android TV** (Sony Bravia, Nvidia Shield, Chromecast w/ Google TV, Mi Box, etc.)
- `ios-controller-unsigned.ipa` — sideload onto **iPhone / iPad**
- `android-controller-debug.apk` — install on **Android phone / tablet**

---

### 2. Setup Android TV Receiver (One-Time Setup)
Android TV restricts `/dev/uinput` to `shell` (`UID 2000`) or `root`. **Nvirya Gamepad TV** uses **Shizuku** so **no root is required**.

1. Install **Shizuku** and `tv-receiver-debug.apk` on your Android TV (via `adb install`, Send Files to TV, or USB drive):
   ```bash
   adb connect <TV_IP>:5555
   adb install -r tv-receiver-debug.apk
   ```
2. Start **Shizuku** on your TV via Wireless Debugging (Android 11+) or ADB:
   ```bash
   adb shell sh /sdcard/Android/data/moe.shizuku.privileged.api/start.sh
   ```
3. Open **Nvirya Gamepad TV** on your TV:
   - Press **Grant Shizuku Permission** (allow permanently).
   - Press **Start Receiver** — the foreground service starts and displays your **6-digit Pairing PIN**, **QR Code**, and LAN IP (`:55888`).
4. Press Home on your TV remote and launch **GeForce NOW / OpenNOW** — the receiver stays alive in the background via Android Foreground Service protection.

---

### 3. Install iOS Controller (`ios-controller-unsigned.ipa`)
Choose any standard iOS sideloading method (Bundle ID: `com.nvirya.gamepad`):
- **TrollStore** (recommended if supported — permanent, no 7-day resign): Share `.ipa` → Open in TrollStore.
- **SideStore / AltStore**: Tap `+` → select `ios-controller-unsigned.ipa`.
- **Sideloadly (Windows/macOS)**: Drag `.ipa`, sign with your Apple ID, and trust the developer certificate in **Settings → General → VPN & Device Management**.
- On first launch, tap **Allow** when iOS prompts for **Local Network** permission.

---

### 4. Install Android Phone Controller (`android-controller-debug.apk`)
1. Copy `android-controller-debug.apk` to your phone and install it (enable *Install unknown apps* if prompted).
2. Open **Nvirya Gamepad**, ensure both phone and TV are on the same Wi-Fi, tap your TV in **Receivers**, and enter the **6-digit PIN** shown on TV (only required once per device).

---

## Network & Remote Play (Subnets / VLANs / Tailscale)

- **Same Wi-Fi / LAN**: Automatic discovery via mDNS (`_nvirpad._udp.`). Paired TVs are remembered by **Host UUID**, so even if your router changes the TV's IP address via DHCP, Nvirya Gamepad reconnects automatically.
- **Guest Wi-Fi / AP Isolation / Separate 2.4GHz & 5GHz VLANs**: If auto-discovery cannot see the TV, use **Direct Connection** with the TV's IPv4 address (`port 55888`). Ensure UDP `55888` is not blocked by client isolation.
- **Playing Across Different Networks (4G/5G -> Home TV)**: Install **Tailscale** on both your Android TV and iPhone/Android phone, then enter the TV's `100.x.y.z` Tailscale IP in **Direct Connection**.

---

## Protocol Specification (v2.0.0)

### Fast-Path Input Packet (16 Bytes, Packed Little-Endian, UDP `:55888`)
```c
struct __attribute__((packed)) GamepadPacket {
    uint16_t magic;    // 0x4746 ("GF")
    uint16_t buttons;  // Bit 15 = FLAG_MOUSE_MODE; Bits 0..14 = Xbox 360 buttons / D-Pad
    int16_t  lx;       // Left Stick X (-32768..32767)
    int16_t  ly;       // Left Stick Y (-32768..32767) | Mouse Mode: Scroll Wheel (-1/0/1)
    int16_t  rx;       // Right Stick X (-32768..32767) | Mouse Mode: Cursor dX (-127..127)
    int16_t  ry;       // Right Stick Y (-32768..32767) | Mouse Mode: Cursor dY (-127..127)
    uint8_t  lt;       // Left Trigger (0..255)
    uint8_t  rt;       // Right Trigger (0..255)
    uint16_t seq;      // Monotonic wrapping sequence ID (drops stale out-of-order packets)
};
```

### Extended Control Plane (`magic = 0x4750` "GP", UDP `:55888`)
| Type | Direction | Purpose |
| :--- | :--- | :--- |
| `0x01 PING` / `0x02 PONG` | Client ↔ TV | RTT Ping (ms), Packet Loss (%), Jitter, Protocol Version (`2.0`), Capability Negotiation, Active Players Mask (`P1–P4`) |
| `0x03 PAIR_REQ` / `0x04 PAIR_ACK` | Client ↔ TV | 6-digit PIN verification & 32-bit Session Token issuance |
| `0x05 TEXT_INPUT` | Client → TV | UTF-8/ASCII text injection directly into virtual USB keyboard (`kbd_fd`) |
| `0x06 MEDIA_KEY` | Client → TV | TV Media & System keys (`Vol+`, `Vol-`, `Mute`, `Play/Pause`, `Back`, `Home`, `Esc`, `Enter`, `Backspace`, `Screenshot`) |
| `0x07 PLAYER_INPUT` | Client → TV | Multi-player slot-tagged 16B input (`P1–P4`) |
| `0x08 RUMBLE_FEEDBACK` | TV → Client | Bidirectional low/high-frequency rumble motor forwarding |
| `0x09 DISCONNECT` | Client → TV | Immediate clean state reset on app background / exit |

---

## Troubleshooting

| Symptom | Fix |
| :--- | :--- |
| **No receivers found on Home** | Confirm phone & TV share the same Wi-Fi (not Guest network). On iOS, verify **Settings → Nvirya Gamepad → Local Network** is ON. Use Direct IP as fallback. |
| **Connected but TV ignores input** | Open Nvirya Gamepad TV and verify **Shizuku = Active (UID 2000)** and `xbox_fd / mouse_fd / kbd_fd` all show `OK`. |
| **Phone gets warm at 120 Hz** | Switch Polling Rate to **60 Hz** in Settings or enable **OLED Black Mode** to reduce screen heat and power draw. |
| **Accidental swipe to Home on iPhone** | Edge gestures are deferred by default (requires 2 swipes). For 100% lock, enable iOS **Guided Access** (triple-click side button). |

---

## Privacy & License

- **100% Local-Only**: All discovery, pairing, input, keyboard text, and telemetry stay strictly inside your local network (or your private VPN). Zero analytics, zero third-party servers.
- Released under the **[MIT License](LICENSE)**.
