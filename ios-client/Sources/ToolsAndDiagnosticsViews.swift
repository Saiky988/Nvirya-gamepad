import SwiftUI
import UIKit
import Combine

private let nvViolet = Color(red: 0.486, green: 0.361, blue: 1.0)
private let nvBg = Color(red: 0.035, green: 0.035, blue: 0.045)
private let nvCard = Color(red: 0.082, green: 0.082, blue: 0.102)
private let nvBorder = Color.white.opacity(0.08)

// MARK: - 1. Remote Keyboard & Media Remote Sheet

struct RemoteToolsSheet: View {
    @ObservedObject var client: UDPGamepadClient
    @ObservedObject var settings: ControllerSettings
    var embeddedInTab: Bool = false
    @Environment(\.dismiss) private var dismiss

    @State private var textBuffer: String = ""
    @State private var statusBanner: String = ""

    var body: some View {
        NavigationStack {
            ZStack {
                nvBg.ignoresSafeArea()

                ScrollView {
                    VStack(spacing: 16) {
                        // Text & Clipboard Injection
                        VStack(alignment: .leading, spacing: 10) {
                            Label(
                                settings.t("REMOTE KEYBOARD & PASTE", "BÀN PHÍM & DÁN TỪ XA"),
                                systemImage: "keyboard"
                            )
                            .font(.system(size: 11, weight: .bold, design: .monospaced))
                            .foregroundColor(.gray)

                            TextField(
                                settings.t("Type text to send to TV...", "Nhập chữ để gửi sang TV..."),
                                text: $textBuffer
                            )
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .font(.system(size: 15, weight: .medium, design: .monospaced))
                            .foregroundColor(.white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                            .background(Color.black.opacity(0.55))
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 10).stroke(nvBorder, lineWidth: 1))

                            HStack(spacing: 8) {
                                Button {
                                    guard !textBuffer.isEmpty else { return }
                                    client.sendRemoteText(textBuffer)
                                    statusBanner = settings.t("Sent \(textBuffer.count) chars", "Đã gửi \(textBuffer.count) ký tự")
                                    textBuffer = ""
                                } label: {
                                    Label(settings.t("Send Text", "Gửi chữ"), systemImage: "paperplane.fill")
                                        .font(.system(size: 13, weight: .bold))
                                        .foregroundColor(.white)
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 10)
                                        .background(nvViolet)
                                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                }

                                Button {
                                    if let clip = UIPasteboard.general.string, !clip.isEmpty {
                                        client.sendRemoteText(clip)
                                        statusBanner = settings.t("Pasted clipboard (\(clip.count) chars)", "Đã dán clipboard (\(clip.count) ký tự)")
                                    } else {
                                        statusBanner = settings.t("Clipboard is empty", "Clipboard trống")
                                    }
                                } label: {
                                    Label(settings.t("Paste Clipboard", "Dán Clipboard"), systemImage: "doc.on.clipboard")
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundColor(.white)
                                        .padding(.horizontal, 14)
                                        .padding(.vertical, 10)
                                        .background(nvCard)
                                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(nvBorder, lineWidth: 1))
                                }
                            }

                            HStack(spacing: 8) {
                                quickKeyBtn("ESC", key: .esc)
                                quickKeyBtn("ENTER", key: .enter)
                                quickKeyBtn("BKSP", key: .backspace)
                                quickKeyBtn("SHOT", key: .screenshot)
                            }
                        }
                        .padding(14)
                        .background(nvCard)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 14).stroke(nvBorder, lineWidth: 1))

                        // TV Media Remote
                        VStack(alignment: .leading, spacing: 10) {
                            Label(
                                settings.t("TV MEDIA REMOTE", "ĐIỀU KHIỂN MEDIA TV"),
                                systemImage: "tv.and.mediabox"
                            )
                            .font(.system(size: 11, weight: .bold, design: .monospaced))
                            .foregroundColor(.gray)

                            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                                mediaTile(icon: "speaker.wave.3.fill", title: "Vol +", key: .volumeUp)
                                mediaTile(icon: "speaker.wave.1.fill", title: "Vol -", key: .volumeDown)
                                mediaTile(icon: "speaker.slash.fill", title: "Mute", key: .mute)
                                mediaTile(icon: "playpause.fill", title: "Play/Pause", key: .playPause)
                                mediaTile(icon: "chevron.backward", title: "Back", key: .back)
                                mediaTile(icon: "house.fill", title: "TV Home", key: .home)
                            }
                        }
                        .padding(14)
                        .background(nvCard)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 14).stroke(nvBorder, lineWidth: 1))

                        if !statusBanner.isEmpty {
                            Text(statusBanner)
                                .font(.system(size: 12, weight: .medium, design: .monospaced))
                                .foregroundColor(nvViolet)
                        }
                    }
                    .padding(16)
                }
            }
            .navigationTitle(settings.t("TV Remote", "Điều khiển TV"))
            .navigationBarTitleDisplayMode(embeddedInTab ? .large : .inline)
            .toolbar {
                if !embeddedInTab {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(settings.t("Done", "Xong")) { dismiss() }
                            .foregroundColor(nvViolet)
                    }
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private func quickKeyBtn(_ label: String, key: MediaKeyCode) -> some View {
        Button {
            client.sendMediaKey(key)
            statusBanner = "Key: \(label)"
        } label: {
            Text(label)
                .font(.system(size: 11, weight: .bold, design: .monospaced))
                .foregroundColor(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 9)
                .background(Color.black.opacity(0.45))
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(nvBorder, lineWidth: 1))
        }
    }

    private func mediaTile(icon: String, title: String, key: MediaKeyCode) -> some View {
        Button {
            client.sendMediaKey(key)
            statusBanner = "Media: \(title)"
        } label: {
            VStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(.white)
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(.gray)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .background(Color.black.opacity(0.45))
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(nvBorder, lineWidth: 1))
        }
    }
}

// MARK: - 2. Controller Tester & Diagnostics + Debug Log Export

struct ControllerTesterSheet: View {
    @ObservedObject var client: UDPGamepadClient
    @ObservedObject var settings: ControllerSettings
    let haptics: CoreHapticsManager
    @Environment(\.dismiss) private var dismiss

    @State private var snapshot = GamepadPacket(buttons: 0, lx: 0, ly: 0, rx: 0, ry: 0, lt: 0, rt: 0, seq: 0)
    @State private var copiedNotice = false
    private let timer = Timer.publish(every: 0.05, on: .main, in: .common).autoconnect()

    var body: some View {
        NavigationStack {
            ZStack {
                nvBg.ignoresSafeArea()

                ScrollView {
                    VStack(spacing: 16) {
                        // Network Telemetry Strip
                        HStack(spacing: 10) {
                            metricCard(title: "PING", value: client.rttPingMs > 0 ? "\(client.rttPingMs) ms" : "--")
                            metricCard(title: "JITTER", value: "\(client.jitterMs) ms")
                            metricCard(title: "LOSS", value: String(format: "%.1f%%", client.packetLossPercent))
                            metricCard(title: "TX", value: "\(client.currentTxHz) Hz")
                        }

                        // Dual-Stick Live Visualizer + Trigger Bars
                        VStack(spacing: 14) {
                            HStack(spacing: 24) {
                                stickPlot(title: "LEFT STICK", x: snapshot.lx, y: snapshot.ly)
                                stickPlot(title: "RIGHT STICK", x: snapshot.rx, y: snapshot.ry)
                            }

                            HStack(spacing: 14) {
                                triggerBar(title: "LT", value: snapshot.lt)
                                triggerBar(title: "RT", value: snapshot.rt)
                            }

                            Text("MASK: 0x\(String(format: "%04X", snapshot.buttons))  •  SLOT: P\(client.playerSlot + 1)  •  VER: \(client.receiverVersion.isEmpty ? "v1/compat" : client.receiverVersion)")
                                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                .foregroundColor(.gray)
                        }
                        .padding(16)
                        .background(nvCard)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 14).stroke(nvBorder, lineWidth: 1))

                        // Rumble Test & Debug Log Export
                        HStack(spacing: 10) {
                            Button {
                                haptics.playRumble(lowFreq: 210, highFreq: 140, durationMs: 260, masterGain: settings.rumbleMasterGain)
                                client.sendTestRumble()
                            } label: {
                                Label(settings.t("Test Rumble", "Thử Rung"), systemImage: "iphone.radiowaves.left.and.right")
                                    .font(.system(size: 13, weight: .bold))
                                    .foregroundColor(.white)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 12)
                                    .background(nvViolet)
                                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            }

                            Button {
                                UIPasteboard.general.string = client.exportDebugLog()
                                copiedNotice = true
                            } label: {
                                Label(
                                    copiedNotice ? settings.t("Log Copied", "Đã copy Log") : settings.t("Copy Debug Log", "Copy Debug Log"),
                                    systemImage: copiedNotice ? "checkmark" : "doc.text"
                                )
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundColor(.white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .background(nvCard)
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 10).stroke(nvBorder, lineWidth: 1))
                            }
                        }

                        // Raw Debug Log Preview
                        VStack(alignment: .leading, spacing: 6) {
                            Text(settings.t("DIAGNOSTIC SNAPSHOT", "NHẬT KÝ CHẨN ĐOÁN"))
                                .font(.system(size: 10, weight: .bold, design: .monospaced))
                                .foregroundColor(.gray)
                            Text(client.exportDebugLog())
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundColor(.white.opacity(0.85))
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(12)
                        .background(Color.black.opacity(0.5))
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(nvBorder, lineWidth: 1))
                    }
                    .padding(16)
                }
            }
            .navigationTitle(settings.t("Controller Tester & Diagnostics", "Kiểm tra & Chẩn đoán"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(settings.t("Done", "Xong")) { dismiss() }
                        .foregroundColor(nvViolet)
                }
            }
            .onReceive(timer) { _ in
                snapshot = client.state.snapshot(seq: 0)
            }
        }
        .preferredColorScheme(.dark)
    }

    private func metricCard(title: String, value: String) -> some View {
        VStack(spacing: 4) {
            Text(title)
                .font(.system(size: 9, weight: .bold, design: .monospaced))
                .foregroundColor(.gray)
            Text(value)
                .font(.system(size: 14, weight: .bold, design: .monospaced))
                .foregroundColor(.white)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .background(nvCard)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(nvBorder, lineWidth: 1))
    }

    private func stickPlot(title: String, x: Int16, y: Int16) -> some View {
        let nx = Double(x) / 32767.0
        let ny = Double(y) / 32767.0
        return VStack(spacing: 6) {
            ZStack {
                Circle()
                    .stroke(Color.white.opacity(0.15), lineWidth: 1)
                    .frame(width: 96, height: 96)
                Circle()
                    .fill(nvViolet)
                    .frame(width: 14, height: 14)
                    .offset(x: nx * 38, y: ny * 38)
            }
            Text(title)
                .font(.system(size: 10, weight: .bold, design: .monospaced))
                .foregroundColor(.gray)
            Text("\(x), \(y)")
                .font(.system(size: 10, design: .monospaced))
                .foregroundColor(.white.opacity(0.7))
        }
    }

    private func triggerBar(title: String, value: UInt8) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title).font(.system(size: 11, weight: .bold, design: .monospaced)).foregroundColor(.gray)
                Spacer()
                Text("\(value)").font(.system(size: 11, design: .monospaced)).foregroundColor(.white)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.1))
                    Capsule()
                        .fill(nvViolet)
                        .frame(width: geo.size.width * CGFloat(Double(value) / 255.0))
                }
            }
            .frame(height: 8)
        }
    }
}

// MARK: - 3. 6-Digit PIN Pairing Sheet

struct PinPairingSheet: View {
    @ObservedObject var client: UDPGamepadClient
    @ObservedObject var settings: ControllerSettings
    let hostDisplayName: String
    let onPaired: () -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var pinInput: String = ""

    var body: some View {
        NavigationStack {
            ZStack {
                nvBg.ignoresSafeArea()
                VStack(spacing: 20) {
                    Image(systemName: "lock.shield.fill")
                        .font(.system(size: 36))
                        .foregroundColor(nvViolet)

                    Text(settings.t("Enter TV 6-Digit PIN", "Nhập mã PIN 6 số trên TV"))
                        .font(.system(size: 18, weight: .bold))
                        .foregroundColor(.white)

                    Text(settings.t(
                        "Check the Nvirya Gamepad screen on \(hostDisplayName) to verify your session.",
                        "Xem màn hình Nvirya Gamepad trên \(hostDisplayName) để xác thực phiên kết nối."
                    ))
                    .font(.system(size: 13))
                    .foregroundColor(.gray)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 16)

                    TextField("000000", text: $pinInput)
                        .keyboardType(.numberPad)
                        .multilineTextAlignment(.center)
                        .font(.system(size: 28, weight: .bold, design: .monospaced))
                        .foregroundColor(.white)
                        .padding(.vertical, 12)
                        .frame(maxWidth: 220)
                        .background(nvCard)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(nvViolet.opacity(0.6), lineWidth: 1.5))

                    if let accepted = client.lastPairAccepted {
                        Text(accepted
                             ? settings.t("Paired! Session token issued.", "Ghép nối thành công! Đã cấp token.")
                             : settings.t("Invalid PIN. Please check TV screen.", "Sai mã PIN. Vui lòng kiểm tra lại trên TV."))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(accepted ? .green : .red)
                    }

                    Button {
                        let digits = String(pinInput.filter { $0.isNumber }.prefix(6))
                        guard digits.count == 6 else { return }
                        client.sendPairPin(digits)
                    } label: {
                        Text(settings.t("Verify & Pair", "Xác thực & Ghép nối"))
                            .font(.system(size: 14, weight: .bold))
                            .foregroundColor(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .background(pinInput.filter { $0.isNumber }.count == 6 ? nvViolet : Color.gray.opacity(0.3))
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .padding(.horizontal, 24)
                    .disabled(pinInput.filter { $0.isNumber }.count != 6)

                    Spacer()
                }
                .padding(.top, 28)
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(settings.t("Close", "Đóng")) { dismiss() }
                        .foregroundColor(.gray)
                }
            }
            .onChange(of: client.lastPairAccepted) { accepted in
                if accepted == true {
                    onPaired()
                    dismiss()
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}

// MARK: - 4. Onboarding & Empty-State Wi-Fi Checklist Sheet

struct OnboardingChecklistSheet: View {
    @ObservedObject var settings: ControllerSettings
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ZStack {
                nvBg.ignoresSafeArea()
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        stepCard(
                            num: "1",
                            title: settings.t("Same Wi-Fi / LAN (or Tailscale)", "Cùng mạng Wi-Fi / LAN (hoặc Tailscale)"),
                            body: settings.t(
                                "Connect both iPhone and Android TV to the same router. Disable AP Isolation if devices cannot see each other, or use Tailscale IP.",
                                "Kết nối iPhone và Android TV chung router. Tắt AP Isolation nếu không thấy TV, hoặc nhập IP Tailscale."
                            )
                        )
                        stepCard(
                            num: "2",
                            title: settings.t("Start Receiver + Shizuku on TV", "Bật Receiver + Shizuku trên TV"),
                            body: settings.t(
                                "Open Nvirya Gamepad on Android TV, grant Shizuku permission, and press Start Virtual Gamepad (UDP Port 55888).",
                                "Mở Nvirya Gamepad trên Android TV, cấp quyền Shizuku rồi bấm Start Virtual Gamepad (cổng UDP 55888)."
                            )
                        )
                        stepCard(
                            num: "3",
                            title: settings.t("100% Local Network Privacy", "100% cục bộ, không gửi dữ liệu ra ngoài"),
                            body: settings.t(
                                "All inputs, PIN handshakes, and profiles stay strictly on your local network. Zero cloud tracking or analytics.",
                                "Mọi thao tác tay cầm, xác thực PIN và profile chỉ chạy trong mạng nội bộ. Không thu thập dữ liệu đám mây."
                            )
                        )

                        Button {
                            if let url = URL(string: UIApplication.openSettingsURLString) {
                                UIApplication.shared.open(url)
                            }
                        } label: {
                            Label(settings.t("Open iOS Network Settings", "Mở Cài đặt mạng iOS"), systemImage: "gear")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundColor(.white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .background(nvCard)
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 10).stroke(nvBorder, lineWidth: 1))
                        }

                        Button {
                            settings.hasCompletedOnboarding = true
                            dismiss()
                        } label: {
                            Text(settings.t("Got It", "Đã hiểu"))
                                .font(.system(size: 14, weight: .bold))
                                .foregroundColor(.white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 14)
                                .background(nvViolet)
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                    }
                    .padding(16)
                }
            }
            .navigationTitle(settings.t("Quick Setup & Checklist", "Hướng dẫn kết nối nhanh"))
            .navigationBarTitleDisplayMode(.inline)
        }
        .preferredColorScheme(.dark)
    }

    private func stepCard(num: String, title: String, body: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text(num)
                .font(.system(size: 13, weight: .bold, design: .monospaced))
                .foregroundColor(.white)
                .frame(width: 26, height: 26)
                .background(nvViolet)
                .clipShape(Circle())
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.system(size: 14, weight: .bold))
                    .foregroundColor(.white)
                Text(body)
                    .font(.system(size: 12))
                    .foregroundColor(.gray)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(nvCard)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(nvBorder, lineWidth: 1))
    }
}
