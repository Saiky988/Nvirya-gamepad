import SwiftUI
import UIKit

/// Stealth obsidian Home screen for discovering receivers, choosing Player Slot P1–P4,
/// managing UUID-remembered hosts, PIN pairing, and launching the landscape controller.
struct PairingHomeView: View {
    @ObservedObject var client: UDPGamepadClient
    @ObservedObject var discovery: BonjourDiscoveryManager
    @ObservedObject var settings: ControllerSettings

    let onEnterController: () -> Void
    let onOpenSettings: () -> Void
    let onOpenTester: () -> Void
    let onOpenOnboarding: () -> Void
    let onRequirePin: (String) -> Void

    @State private var manualHost: String = ""
    @State private var manualPort: String = "55888"

    private let bgColor = Color(red: 0.032, green: 0.032, blue: 0.042)
    private let cardColor = Color(red: 0.078, green: 0.078, blue: 0.098)
    private let borderColor = Color.white.opacity(0.08)
    private let accent = Color(red: 0.486, green: 0.361, blue: 1.0)

    var body: some View {
        ZStack {
            bgColor.ignoresSafeArea()

            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 18) {
                    headerBar
                    playerSlotStrip

                    if !settings.savedHosts.isEmpty {
                        savedHostsSection
                    }

                    nearbyReceiversSection
                    manualConnectSection
                    quickActionsFooter
                }
                .padding(.horizontal, 18)
                .padding(.top, 14)
                .padding(.bottom, 32)
            }
        }
        .preferredColorScheme(.dark)
        .onAppear {
            if manualHost.isEmpty, let first = settings.savedHosts.first {
                manualHost = first.lastHost
                manualPort = String(first.port)
            } else if manualHost.isEmpty, let recent = settings.recentHosts.first {
                let parts = recent.split(separator: ":")
                manualHost = String(parts.first ?? "")
                if parts.count > 1 { manualPort = String(parts[1]) }
            }
        }
    }

    // MARK: - Header

    private var headerBar: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(cardColor)
                    .frame(width: 44, height: 44)
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(accent.opacity(0.35), lineWidth: 1))
                Image(systemName: "gamecontroller.fill")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundColor(accent)
            }

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text("NVIRYA GAMEPAD")
                        .font(.system(size: 16, weight: .black, design: .monospaced))
                        .foregroundColor(.white)
                    Text("v2.0")
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .foregroundColor(accent)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(accent.opacity(0.15))
                        .clipShape(Capsule())
                }
                Text(settings.t("LAN Xbox 360 • Mouse • Keyboard • UDP :55888", "Tay cầm LAN • Chuột • Bàn phím • UDP :55888"))
                    .font(.system(size: 11))
                    .foregroundColor(.gray)
            }

            Spacer()

            Button {
                settings.appLanguage = (settings.appLanguage == .vi) ? .en : .vi
            } label: {
                Text(settings.appLanguage.rawValue)
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .foregroundColor(.white)
                    .frame(width: 34, height: 34)
                    .background(cardColor)
                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 9).stroke(borderColor, lineWidth: 1))
            }

            Button(action: onOpenSettings) {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(.white)
                    .frame(width: 34, height: 34)
                    .background(cardColor)
                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 9).stroke(borderColor, lineWidth: 1))
            }
        }
    }

    // MARK: - Player Slot (P1–P4)

    private var playerSlotStrip: some View {
        HStack(spacing: 8) {
            Text(settings.t("PLAYER SLOT", "KHE TAY CẦM"))
                .font(.system(size: 10, weight: .bold, design: .monospaced))
                .foregroundColor(.gray)

            Spacer()

            ForEach(0..<4, id: \.self) { idx in
                let slot = idx
                let selected = client.playerSlot == slot
                Button {
                    client.playerSlot = slot
                } label: {
                    Text("P\(idx + 1)")
                        .font(.system(size: 12, weight: .bold, design: .monospaced))
                        .foregroundColor(selected ? .white : .gray)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(selected ? accent : cardColor)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(selected ? accent : borderColor, lineWidth: 1))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(cardColor.opacity(0.75))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(borderColor, lineWidth: 1))
    }

    // MARK: - Saved Hosts (UUID DHCP-Resilient)

    private var savedHostsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(settings.t("PAIRED RECEIVERS", "THIẾT BỊ ĐÃ GHÉP NỐI"))
                .font(.system(size: 11, weight: .bold, design: .monospaced))
                .foregroundColor(.gray)

            VStack(spacing: 8) {
                ForEach(settings.savedHosts) { host in
                    let liveMatch = discovery.discoveredTVs.first(where: { $0.hostUuid == host.id })
                    let isOnline = (liveMatch != nil)

                    HStack(spacing: 12) {
                        Circle()
                            .fill(isOnline ? Color.green : Color.gray.opacity(0.45))
                            .frame(width: 8, height: 8)

                        VStack(alignment: .leading, spacing: 2) {
                            Text(liveMatch?.name ?? host.name)
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundColor(.white)
                            Text("\(host.lastHost):\(host.port) • \(liveMatch?.receiverVersion ?? (host.lastVersion.isEmpty ? "LAN" : host.lastVersion))")
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundColor(.gray)
                        }

                        Spacer()

                        Button {
                            if let live = liveMatch {
                                connectDiscovered(live)
                            } else {
                                client.connect(host: host.lastHost, port: host.port, pollingHz: settings.pollingRateHz)
                                settings.autoSelectProfileForHost(uuid: host.id)
                                onEnterController()
                            }
                        } label: {
                            Text(settings.t("Connect", "Kết nối"))
                                .font(.system(size: 12, weight: .bold))
                                .foregroundColor(.white)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .background(accent)
                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }
                    }
                    .padding(12)
                    .background(cardColor)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(isOnline ? accent.opacity(0.35) : borderColor, lineWidth: 1))
                }
            }
        }
    }

    // MARK: - Nearby Receivers (Bonjour _nvirpad._udp)

    private var nearbyReceiversSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(settings.t("NEARBY ON LAN", "TV TRONG MẠNG LAN"))
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .foregroundColor(.gray)
                Spacer()
                HStack(spacing: 6) {
                    Circle()
                        .fill(discovery.discoveredTVs.isEmpty ? Color.orange : Color.green)
                        .frame(width: 6, height: 6)
                    Text(discovery.discoveredTVs.isEmpty ? settings.t("SCANNING", "ĐANG QUÉT") : "\(discovery.discoveredTVs.count) ONLINE")
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .foregroundColor(.gray)
                }
            }

            if discovery.discoveredTVs.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Text(settings.t("No receiver found yet", "Chưa tìm thấy Android TV Receiver"))
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(.white)

                    Text(settings.t(
                        "• Same Wi-Fi / LAN as TV (disable AP Isolation)\n• Start Receiver + Shizuku on TV (UDP 55888)\n• Different subnet? Enter Tailscale IP below",
                        "• Đảm bảo chung Wi-Fi / LAN với TV (tắt AP Isolation)\n• Mở Receiver + Shizuku trên TV (cổng UDP 55888)\n• Khác mạng LAN? Nhập IP Tailscale bên dưới"
                    ))
                    .font(.system(size: 12))
                    .foregroundColor(.gray)
                    .lineSpacing(3)

                    HStack(spacing: 10) {
                        Button(action: onOpenOnboarding) {
                            Label(settings.t("Checklist", "Hướng dẫn"), systemImage: "checklist")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundColor(accent)
                        }
                        Spacer()
                        Button {
                            if let url = URL(string: UIApplication.openSettingsURLString) {
                                UIApplication.shared.open(url)
                            }
                        } label: {
                            Label(settings.t("iOS Settings", "Cài đặt iOS"), systemImage: "gear")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundColor(.white.opacity(0.8))
                        }
                    }
                }
                .padding(14)
                .background(cardColor)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(borderColor, lineWidth: 1))
            } else {
                VStack(spacing: 8) {
                    ForEach(discovery.discoveredTVs) { tv in
                        let known = settings.isKnownHost(uuid: tv.hostUuid)
                        Button {
                            connectDiscovered(tv)
                        } label: {
                            HStack(spacing: 12) {
                                Circle()
                                    .fill(Color.green)
                                    .frame(width: 9, height: 9)

                                VStack(alignment: .leading, spacing: 3) {
                                    HStack(spacing: 6) {
                                        Text(tv.name)
                                            .font(.system(size: 14, weight: .bold))
                                            .foregroundColor(.white)
                                        Text(known ? settings.t("PAIRED", "ĐÃ LƯU") : settings.t("NEW", "MỚI"))
                                            .font(.system(size: 9, weight: .bold, design: .monospaced))
                                            .foregroundColor(known ? .green : accent)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background((known ? Color.green : accent).opacity(0.15))
                                            .clipShape(Capsule())
                                    }
                                    Text("v\(tv.receiverVersion ?? "1.x") • _nvirpad._udp\(tv.requiresPin ? " • PIN" : "")")
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundColor(.gray)
                                }

                                Spacer()

                                if tv.requiresPin {
                                    Image(systemName: "lock.fill")
                                        .font(.system(size: 12))
                                        .foregroundColor(accent)
                                }
                                Image(systemName: "arrow.right.circle.fill")
                                    .font(.system(size: 20))
                                    .foregroundColor(accent)
                            }
                            .padding(13)
                            .background(cardColor)
                            .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 13).stroke(accent.opacity(0.3), lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    // MARK: - Manual IP / Tailscale

    private var manualConnectSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(settings.t("DIRECT IP / TAILSCALE FALLBACK", "NHẬP IP TRỰC TIẾP / TAILSCALE"))
                .font(.system(size: 11, weight: .bold, design: .monospaced))
                .foregroundColor(.gray)

            VStack(spacing: 10) {
                HStack(spacing: 8) {
                    TextField("192.168.1.100", text: $manualHost)
                        .keyboardType(.numbersAndPunctuation)
                        .autocorrectionDisabled()
                        .font(.system(size: 15, weight: .semibold, design: .monospaced))
                        .foregroundColor(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 11)
                        .background(Color.black.opacity(0.45))
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(borderColor, lineWidth: 1))

                    TextField("55888", text: $manualPort)
                        .keyboardType(.numberPad)
                        .font(.system(size: 15, weight: .semibold, design: .monospaced))
                        .foregroundColor(.white)
                        .frame(width: 82)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 11)
                        .background(Color.black.opacity(0.45))
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(borderColor, lineWidth: 1))
                }

                Button {
                    let host = manualHost.trimmingCharacters(in: .whitespacesAndNewlines)
                    let port = UInt16(manualPort) ?? 55888
                    guard !host.isEmpty else { return }
                    settings.recordSavedHost(uuid: nil, name: host, host: host, port: port)
                    client.connect(host: host, port: port, pollingHz: settings.pollingRateHz)
                    onEnterController()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "bolt.fill")
                        Text(settings.t("CONNECT & LAUNCH CONTROLLER", "KẾT NỐI & MỞ TAY CẦM"))
                            .font(.system(size: 13, weight: .black, design: .monospaced))
                    }
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 13)
                    .background(manualHost.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? accent.opacity(0.35) : accent)
                    .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                }
                .disabled(manualHost.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(14)
            .background(cardColor)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(borderColor, lineWidth: 1))
        }
    }

    // MARK: - Footer Quick Actions

    private var quickActionsFooter: some View {
        HStack(spacing: 10) {
            Button(action: onEnterController) {
                Label(settings.t("Offline Layout", "Thử Tay cầm"), systemImage: "rectangle.landscape.rotate")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.white.opacity(0.85))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(cardColor)
                    .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 11).stroke(borderColor, lineWidth: 1))
            }

            Button(action: onOpenTester) {
                Label(settings.t("Diagnostics", "Chẩn đoán"), systemImage: "waveform.path.ecg")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.white.opacity(0.85))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(cardColor)
                    .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 11).stroke(borderColor, lineWidth: 1))
            }
        }
    }

    private func connectDiscovered(_ tv: DiscoveredTV) {
        client.connect(
            endpoint: tv.endpoint,
            displayName: tv.name,
            hostUuid: tv.hostUuid,
            pollingHz: settings.pollingRateHz
        )
        settings.recordSavedHost(
            uuid: tv.hostUuid,
            name: tv.name,
            host: tv.name,
            port: 55888,
            version: tv.receiverVersion ?? ""
        )
        settings.autoSelectProfileForHost(uuid: tv.hostUuid)
        if tv.requiresPin {
            onRequirePin(tv.name)
        } else {
            onEnterController()
        }
    }
}
