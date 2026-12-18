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
  <img src="https://img.shields.io/badge/mDNS-_nvirpad._udp-7C5CFF?style=flat-square" alt="mDNS _nvirpad._udp" />
  <img src="https://img.shields.io/badge/Platforms-iOS%2016%2B%20%7C%20Android%208%2B%20%7C%20Android%20TV-18181D?style=flat-square" alt="Platforms" />
  <img src="https://img.shields.io/badge/License-MIT-blue?style=flat-square" alt="MIT License" />
</p>

---

**Nvirya Gamepad** turns your **iPhone, iPad, or Android phone** into a sub-5ms virtual **Xbox 360 Controller + Mouse + USB Keyboard + Media Remote** for **Android TV** (built for **GeForce NOW**, **OpenNOW**, **Moonlight**, **Steam Link**, and native Android TV games) — with **zero root, zero cloud relay, and 100% local LAN privacy**.

---

## Highlights (v2.0.0)

| Category | Capabilities |
| :--- | :--- |
| **Connectivity & Security** | Zero-config mDNS/Bonjour (`_nvirpad._udp.`) with **stable Host UUID matching** (survives DHCP IP changes), **6-digit PIN pairing + session token**, **Multiplayer Slots P1–P4**, live RTT Ping / Packet Loss / Jitter telemetry, auto-reconnect heartbeat, and **Tailscale / LAN VPN** direct IP support. |
| **Input Engine** | **16-byte packed LE UDP fast-path** up to **120 Hz**, per-stick **Response Curve Editor** (`Linear`, `Exponential`, `S-Curve`, Inner/Outer/Anti-Deadzone), **Fixed / Floating / Dynamic** sticks, **Analog Slide (0–255) & Digital** triggers, **Gyro Aiming & Steering Wheel**, **Physical Bluetooth/MFi Controller Pass-through** (iOS), **Volume Keys → LB/RB or LT/RT** (Android), **Radial Quick Menu**, and **Macros / Combos** (`Press`, `Hold`, `Toggle`, `Turbo` custom Hz). |
| **Haptics & Rumble** | Bidirectional **Rumble Forwarding** (`CHHapticEngine` on iOS, `Vibrator` on Android) with 0–100% gain, **Test Rumble**, per-group haptic intensity (Face, D-Pad, Shoulders, Sticks, System), and optional micro-click audio. |
| **Layout Editor & Profiles** | **Unlimited named profiles** with auto-bind per TV host, **9 genre presets**, individual per-button drag/scale/hide, **Snap-to-Grid**, **Mirror L↔R**, **Safe Area guide**, **Undo/Redo**, **Lock layout**, and **JSON Import/Export**. |
| **Stealth OLED UI** | Minimal matte charcoal surface, **Pure OLED Black (`#000000`)** mode, Nvirya Violet (`#7C5CFF`) press glow, quiet `4ms` ping badge, and iOS edge-gesture deferral (`prefersHomeIndicatorAutoHidden` + `preferredScreenEdgesDeferringSystemGestures`). |
| **Companion TV Utilities** | **Remote Keyboard & Paste** (type logins/search straight to TV `kbd_fd`), **Virtual Trackpad** (inertia flick + tap-to-click + 2-finger scroll), **Media Remote** (Vol, Mute, Play/Pause, Back, Home, Screenshot), **Controller Tester**, **Debug Log Export**, and **EN / VI** toggle. |

---

## Step-by-Step Installation Guide

### Step 1 — Download the Apps
Go to **GitHub Actions → Latest Build Run → Artifacts** (or **Releases**) and download the files for your devices:
- **Android TV**: `Nvirya-Gamepad-TV-v2.0.0-release.apk` *(or `-debug.apk` if built without a release keystore)*
- **iPhone / iPad**: `Nvirya-Gamepad-iOS-v2.0.0-unsigned.ipa`
- **Android Phone / Tablet**: `Nvirya-Gamepad-Android-v2.0.0-release.apk`
- **Shizuku (Android TV Recommended Fork)**: Download the latest APK from **[thedjchi/Shizuku Releases](https://github.com/thedjchi/Shizuku/releases)** — this fork adds **Android/Google TV D-Pad UI**, **Android 14+ TV Wireless Debugging**, **MediaTek TV fixes** (e.g., Sony Bravia), **Start on Boot**, and **Watchdog auto-restart**.

---

### Step 2 — Setup Android TV Receiver (One-Time Setup, No Root)
Android TV restricts `/dev/uinput` to `shell` (`UID 2000`) or `root`. **Nvirya Gamepad TV** runs its C++ `/dev/uinput` driver inside a **Shizuku UserService** (`UID 2000`) so **root is not required**.

#### 2.1. Enable Developer Options & Debugging on Android TV
1. On your TV, open **Settings → System → About** (or **Device Preferences → About**).
2. Scroll to **Android TV OS build** and press **OK / Enter** on your TV remote **7 times** until you see *"You are now a developer!"*.
3. Go back to **Settings → System → Developer options** and turn ON:
   - **USB debugging** *(and **Wireless debugging** if your TV runs Android 11+)*
   - *(Optional)* **Stay awake** if you want the TV to stay responsive during setup.

#### 2.2. Install `thedjchi/Shizuku` and `Nvirya-Gamepad-TV` on Android TV
Transfer both APKs to your TV using **Send Files to TV**, a **USB flash drive**, or **ADB from a PC/Phone**:
```bash
adb connect <TV_LAN_IP>:5555
adb install -r shizuku-v*.apk
adb install -r Nvirya-Gamepad-TV-v2.0.0-release.apk
```
*(Enable "Install unknown apps" for your file manager if installing from USB/Send Files to TV.)*

#### 2.3. Start Shizuku on Android TV
Choose **Method A** (no PC needed on Android 11+ TVs) or **Method B** (works on every Android TV version):

- **Method A — Wireless Debugging directly on TV (Recommended with `thedjchi/Shizuku`)**:
  1. Open **Shizuku** (`thedjchi/Shizuku`) on your TV using your TV remote D-Pad.
  2. Select **Start via Wireless debugging → Pairing**.
  3. Open **Settings → Developer options → Wireless debugging → Pair device with pairing code** and enter the 6-digit pairing code into Shizuku's notification/prompt.
  4. Return to **Shizuku** and press **Start**. Wait until the banner shows **Shizuku is running**.
  5. *(Recommended)* Inside Shizuku **Settings**, turn ON **Start on boot** and **Watchdog** so Shizuku automatically restarts after a TV reboot once Wi-Fi connects.

- **Method B — Start via ADB from a PC / Mac / Android phone (Termux / Bugjaeger)**:
  ```bash
  adb connect <TV_LAN_IP>:5555
  adb shell sh /sdcard/Android/data/moe.shizuku.privileged.api/start.sh
  ```

#### 2.4. Start Nvirya Gamepad TV Receiver
1. Open **Nvirya Gamepad TV** on your Android TV.
2. Select **Grant Shizuku Permission** → choose **Allow all the time**.
3. Select **Start Virtual Gamepad**.
4. Confirm the right telemetry panel shows:
   - **Shizuku**: `Active (UID 2000)`
   - **Hardware**: `Xbox OK • Mouse OK • Kbd OK`
   - **Network**: Your TV's LAN IP + port `:55888` + **6-digit Pairing PIN**.
5. Press **Home** on your TV remote and launch **GeForce NOW / OpenNOW / Moonlight** — Nvirya Gamepad TV stays alive in the background via Android Foreground Service protection.

---

### Step 3 — Install Controller on iPhone / iPad (`Nvirya-Gamepad-iOS-v2.0.0-unsigned.ipa`)
Bundle ID: `com.nvirya.gamepad` (iOS 16.0+)

1. Pick your sideloading tool:
   - **TrollStore** *(best if supported — permanent, no 7-day resign)*: Share `.ipa` → **Open in TrollStore**.
   - **SideStore / AltStore**: Tap **+** → select `Nvirya-Gamepad-iOS-v2.0.0-unsigned.ipa`.
   - **Sideloadly (Windows / macOS)**: Connect iPhone → drag `.ipa` → sign with your Apple ID → on iPhone open **Settings → General → VPN & Device Management** → **Trust** your certificate.
2. Open **Nvirya Gamepad** on iPhone. When iOS asks for **Local Network** permission, tap **Allow** *(required for `_nvirpad._udp` discovery and UDP packets)*.

---

### Step 4 — Install Controller on Android Phone (`Nvirya-Gamepad-Android-v2.0.0-release.apk`)
1. Copy `Nvirya-Gamepad-Android-v2.0.0-release.apk` to your Android phone and tap to install *(allow "Install unknown apps" if prompted)*.
2. Open **Nvirya Gamepad** on your phone.

---

### Step 5 — Pair & Play (First Connection)
1. Ensure your phone and Android TV are on the **same Wi-Fi / LAN** *(not Guest Wi-Fi)*.
2. On your phone's **Home** screen:
   - Select your **Player Slot** (`P1` for single player, or `P2–P4` for co-op).
   - Tap your TV under **Nearby on LAN** *(or type the TV's IP + port `55888` in **Direct IP / Tailscale**)*.
   - Enter the **6-digit PIN** shown on the TV screen *(only required if PIN Lock is enabled on TV)*.
3. Your phone automatically rotates into **Fullscreen Landscape Controller Mode**.
4. **Tip for PC Cloud Games (e.g., Genshin Impact on OpenNOW / GeForce NOW)**:
   - If the game starts in Keyboard/Mouse mode, tap the top center pill → **Mouse** (or tap the **Radial Menu** button → **ESC**).
   - Use the **Trackpad** + **LMB** to open **Settings → Controls → Control Type → Controller**, then switch back to **Pad**.

---

## Network & Remote Play (Subnets / VLANs / Tailscale)

- **Same Wi-Fi / LAN**: Automatic discovery via mDNS (`_nvirpad._udp.`). Paired TVs are remembered by **Host UUID**, so even if your router changes the TV's IP address via DHCP, Nvirya Gamepad reconnects automatically.
- **Guest Wi-Fi / AP Isolation / Separate 2.4GHz & 5GHz VLANs**: If auto-discovery cannot see the TV, use **Direct IP** with the TV's IPv4 address (`port 55888`). Make sure AP / Client Isolation is disabled on your router.
- **Playing Across Different Networks (4G/5G → Home TV)**: Install **Tailscale** on both your Android TV and phone, then enter the TV's `100.x.y.z` Tailscale IP in **Direct IP**.

---

## Building with Release Keystore (GitHub Actions)

Both `android-tv` and `android-client` automatically sign release APKs in `.github/workflows/build.yml` when you add these 4 repository secrets under **GitHub Repo → Settings → Secrets and variables → Actions**:

| Secret Name | Value |
| :--- | :--- |
| `KEYSTORE_BASE64` | Base64-encoded `.jks` keystore (`base64 -w 0 nvirya-gamepad.jks`) |
| `KEYSTORE_PASSWORD` | Keystore password |
| `KEY_ALIAS` | Key alias inside the keystore |
| `KEY_PASSWORD` | Key password |

If `KEYSTORE_BASE64` is not set, CI automatically falls back to building debug APKs so forks build cleanly out of the box.

---

## Monorepo Architecture

```text
Nvirya-Gamepad/
├── android-tv/                  # Android TV Receiver APK (com.nvirya.gamepad.tv)
│   └── app/src/main/
│       ├── cpp/                 # Native C++ /dev/uinput driver (Xbox 360 + Mouse + Full USB Keyboard)
│       ├── aidl/                # Shizuku UserService IPC (runs as UID 2000 shell)
│       └── java/com/gfnpad/tv/  # 10-foot Jetpack Compose TV UI, PIN Pairing, FGS & NsdManager
├── ios-client/                  # iOS 16+ Controller IPA (com.nvirya.gamepad)
│   ├── project.yml              # XcodeGen specification (Swift 5.9)
│   └── Sources/                 # SwiftUI + UIKit 10-finger Multi-Touch + Core Haptics + CoreMotion + GameController
├── android-client/              # Android Phone Controller APK (com.nvirya.gamepad)
│   └── app/src/main/java/       # Jetpack Compose Material 3 + Native MotionEvent Canvas + Gyro + Volume Keys
├── .github/workflows/build.yml  # CI building all 3 Nvirya-Gamepad-* artifacts
├── docs/icon.png                # Product Icon
└── LICENSE                      # MIT License
```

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
| `0x01 PING` / `0x02 PONG` | Client ↔ TV | RTT Ping (ms), Packet Loss (%), Jitter, Protocol Version (`2.0`), Capabilities, Active Players Mask (`P1–P4`) |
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
| **No receivers found on Home** | Confirm phone & TV share the same Wi-Fi (not Guest network). On iOS, verify **Settings → Nvirya Gamepad → Local Network** is ON. Use **Direct IP** as fallback. |
| **Shizuku stops after TV reboot** | Use **[thedjchi/Shizuku](https://github.com/thedjchi/Shizuku)** and enable **Start on boot** + **Watchdog** in Shizuku Settings. |
| **Connected but TV ignores input** | Open **Nvirya Gamepad TV** and verify **Shizuku = Active (UID 2000)** and `Xbox / Mouse / Kbd` all show `OK`. |
| **Phone gets warm at 120 Hz** | Switch Polling Rate to **60 Hz** in Settings and keep **OLED Pure Black (`#000000`)** enabled. |
| **Accidental swipe to Home on iPhone** | Edge gestures are deferred by default (requires 2 swipes). For 100% lock, enable iOS **Guided Access** (triple-click side button). |

---

## Privacy & License

- **100% Local-Only**: All discovery (`_nvirpad._udp.`), pairing, input, keyboard text, and telemetry stay strictly inside your local network (or your private Tailscale VPN). Zero analytics, zero third-party servers.
- Released under the **[MIT License](LICENSE)**.
