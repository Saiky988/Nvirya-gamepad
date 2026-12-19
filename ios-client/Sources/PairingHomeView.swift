import SwiftUI
import UIKit

/// Native iOS inset-grouped Home tab: zero hero-banner clutter, pure hardware-utility clarity.
struct PairingHomeView: View {
    @ObservedObject var client: UDPGamepadClient
    @ObservedObject var discovery: BonjourDiscoveryManager
    @ObservedObject var settings: ControllerSettings

    let onEnterController: () -> Void
    let onOpenTester: () -> Void
    let onOpenOnboarding: () -> Void
    let onRequirePin: (String) -> Void

    @State private var manualHost: String = ""
    @State private var manualPort: String = "55888"

    private let accent = Color(red: 0.486, green: 0.361, blue: 1.0)

    var body: some View {
        NavigationStack {
            List {
                // Player Slot (P1–P4)
                Section {
                    HStack {
                        Text(settings.t("Player Slot", "Khe tay cầm"))
                            .font(.subheadline)
                        Spacer()
                        Picker("Slot", selection: $client.playerSlot) {
                            Text("P1").tag(0)
                            Text("P2").tag(1)
                            Text("P3").tag(2)
                            Text("P4").tag(3)
                        }
                        .pickerStyle(.segmented)
                        .frame(maxWidth: 200)
                    }
                }

                // Paired Receivers (UUID DHCP-resilient)
                if !settings.savedHosts.isEmpty {
                    Section(settings.t("Paired", "Đã ghép nối")) {
                        ForEach(settings.savedHosts) { host in
                            let liveMatch = discovery.discoveredTVs.first(where: { $0.hostUuid == host.id })
                            Button {
                                if let live = liveMatch {
                                    connectDiscovered(live)
                                } else {
                                    client.connect(host: host.lastHost, port: host.port, pollingHz: settings.pollingRateHz)
                                    settings.autoSelectProfileForHost(uuid: host.id)
                                    onEnterController()
                                }
                            } label: {
                                HStack(spacing: 12) {
                                    Circle()
                                        .fill(liveMatch != nil ? Color.green : Color.secondary.opacity(0.4))
                                        .frame(width: 8, height: 8)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(liveMatch?.name ?? host.name)
                                            .font(.body.weight(.medium))
                                            .foregroundColor(.primary)
                                        Text("\(host.lastHost):\(host.port)")
                                            .font(.caption.monospaced())
                                            .foregroundColor(.secondary)
                                    }
                                    Spacer()
                                    Image(systemName: "chevron.right")
                                        .font(.caption.weight(.semibold))
                                        .foregroundColor(.secondary.opacity(0.6))
                                }
                            }
                            .swipeActions(edge: .trailing) {
                                Button(role: .destructive) {
                                    settings.removeSavedHost(id: host.id)
                                } label: {
                                    Label(settings.t("Forget", "Xoá"), systemImage: "trash")
                                }
                            }
                        }
                    }
                }

                // Nearby Receivers on LAN (_nvirpad._udp)
                Section {
                    if discovery.discoveredTVs.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 8) {
                                ProgressView()
                                    .scaleEffect(0.85)
                                Text(settings.t("Searching local network…", "Đang tìm TV trong mạng LAN…"))
                                    .font(.subheadline)
                                    .foregroundColor(.secondary)
                            }
                            Text(settings.t(
                                "Open the receiver on Android TV on the same Wi-Fi, or enter its IP below.",
                                "Mở ứng dụng Receiver trên Android TV cùng Wi-Fi, hoặc nhập IP trực tiếp bên dưới."
                            ))
                            .font(.footnote)
                            .foregroundColor(.secondary)

                            HStack(spacing: 16) {
                                Button(settings.t("Setup Guide", "Hướng dẫn")) {
                                    onOpenOnboarding()
                                }
                                .font(.footnote.weight(.medium))
                                .foregroundColor(accent)

                                Button(settings.t("iOS Settings", "Cài đặt iOS")) {
                                    if let url = URL(string: UIApplication.openSettingsURLString) {
                                        UIApplication.shared.open(url)
                                    }
                                }
                                .font(.footnote.weight(.medium))
                                .foregroundColor(.secondary)
                            }
                            .padding(.top, 2)
                        }
                        .padding(.vertical, 4)
                    } else {
                        ForEach(discovery.discoveredTVs) { tv in
                            Button {
                                connectDiscovered(tv)
                            } label: {
                                HStack(spacing: 12) {
                                    Circle()
                                        .fill(Color.green)
                                        .frame(width: 8, height: 8)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(tv.name)
                                            .font(.body.weight(.medium))
                                            .foregroundColor(.primary)
                                        Text(tv.receiverVersion ?? "LAN • UDP :55888")
                                            .font(.caption.monospaced())
                                            .foregroundColor(.secondary)
                                    }
                                    Spacer()
                                    if tv.requiresPin {
                                        Image(systemName: "lock.fill")
                                            .font(.caption)
                                            .foregroundColor(.secondary)
                                    }
                                    Image(systemName: "chevron.right")
                                        .font(.caption.weight(.semibold))
                                        .foregroundColor(.secondary.opacity(0.6))
                                }
                            }
                        }
                    }
                } header: {
                    Text(settings.t("Nearby Receivers", "Thiết bị gần đây"))
                }

                // Direct IP / Tailscale
                Section(settings.t("Direct IP / Tailscale", "Kết nối IP trực tiếp")) {
                    HStack(spacing: 10) {
                        TextField("192.168.1.100", text: $manualHost)
                            .keyboardType(.numbersAndPunctuation)
                            .autocorrectionDisabled()
                            .font(.body.monospaced())
                        Divider()
                            .frame(height: 18)
                        TextField("55888", text: $manualPort)
                            .keyboardType(.numberPad)
                            .font(.body.monospaced())
                            .frame(width: 68)
                    }

                    Button {
                        let host = manualHost.trimmingCharacters(in: .whitespacesAndNewlines)
                        let port = UInt16(manualPort) ?? 55888
                        guard !host.isEmpty else { return }
                        settings.recordSavedHost(uuid: nil, name: host, host: host, port: port)
                        client.connect(host: host, port: port, pollingHz: settings.pollingRateHz)
                        onEnterController()
                    } label: {
                        Text(settings.t("Connect & Launch Controller", "Kết nối & Mở tay cầm"))
                            .font(.body.weight(.semibold))
                            .foregroundColor(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                    }
                    .listRowBackground(manualHost.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? accent.opacity(0.35) : accent)
                    .disabled(manualHost.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                // Quick Actions
                Section {
                    Button(action: onEnterController) {
                        Label(settings.t("Open Controller Layout (Offline)", "Mở bố cục tay cầm (Offline)"), systemImage: "gamecontroller")
                            .foregroundColor(.primary)
                    }
                    Button(action: onOpenTester) {
                        Label(settings.t("Controller Tester & Diagnostics", "Kiểm tra & Chẩn đoán"), systemImage: "waveform.path.ecg")
                            .foregroundColor(.primary)
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle(settings.t("Connect", "Kết nối"))
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        settings.appLanguage = (settings.appLanguage == .vi) ? .en : .vi
                    } label: {
                        Text(settings.appLanguage.rawValue)
                            .font(.footnote.weight(.semibold))
                            .foregroundColor(.secondary)
                    }
                }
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
