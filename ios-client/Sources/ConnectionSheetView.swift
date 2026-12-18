import SwiftUI

private let connViolet = Color(red: 0.486, green: 0.361, blue: 1.0)

/// Compact in-controller sheet for switching TV receiver, player slot, or entering manual IP/Tailscale without leaving landscape.
struct ConnectionSheetView: View {
    @ObservedObject var client: UDPGamepadClient
    @ObservedObject var discovery: BonjourDiscoveryManager
    @ObservedObject var settings: ControllerSettings
    @Environment(\.dismiss) private var dismiss

    @State private var manualHost: String = ""
    @State private var manualPort: String = "55888"

    var body: some View {
        NavigationStack {
            List {
                Section(settings.t("Player Slot (Co-Op P1–P4)", "Khe người chơi (P1–P4)")) {
                    Picker("Slot", selection: $client.playerSlot) {
                        Text("P1").tag(0)
                        Text("P2").tag(1)
                        Text("P3").tag(2)
                        Text("P4").tag(3)
                    }
                    .pickerStyle(.segmented)
                }

                Section(settings.t("Discovered Receivers", "Thiết bị TV tìm thấy")) {
                    if discovery.discoveredTVs.isEmpty {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text(settings.t("Scanning LAN (_nvirpad._udp)...", "Đang quét mạng LAN..."))
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                    } else {
                        ForEach(discovery.discoveredTVs) { tv in
                            Button {
                                client.connect(
                                    endpoint: tv.endpoint,
                                    displayName: tv.name,
                                    hostUuid: tv.hostUuid,
                                    pollingHz: settings.pollingRateHz
                                )
                                settings.autoSelectProfileForHost(uuid: tv.hostUuid)
                                dismiss()
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(tv.name)
                                            .font(.system(size: 14, weight: .semibold))
                                            .foregroundColor(.primary)
                                        Text(tv.receiverVersion ?? "UDP :55888")
                                            .font(.system(size: 11, design: .monospaced))
                                            .foregroundColor(.secondary)
                                    }
                                    Spacer()
                                    if tv.requiresPin {
                                        Image(systemName: "lock.fill")
                                            .font(.caption)
                                            .foregroundColor(connViolet)
                                    }
                                    Image(systemName: "chevron.right")
                                        .font(.caption)
                                        .foregroundColor(.secondary)
                                }
                            }
                        }
                    }
                }

                Section(settings.t("Manual IP / Tailscale", "Nhập IP thủ công / Tailscale")) {
                    HStack {
                        TextField("192.168.1.100", text: $manualHost)
                            .keyboardType(.numbersAndPunctuation)
                            .autocorrectionDisabled()
                            .font(.system(size: 14, design: .monospaced))
                        TextField("55888", text: $manualPort)
                            .keyboardType(.numberPad)
                            .frame(width: 72)
                            .font(.system(size: 14, design: .monospaced))
                    }

                    Button {
                        let port = UInt16(manualPort) ?? 55888
                        let cleaned = manualHost.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !cleaned.isEmpty else { return }
                        settings.recordSavedHost(uuid: nil, name: cleaned, host: cleaned, port: port)
                        client.connect(host: cleaned, port: port, pollingHz: settings.pollingRateHz)
                        dismiss()
                    } label: {
                        Label(settings.t("Connect Now", "Kết nối ngay"), systemImage: "bolt.fill")
                            .foregroundColor(connViolet)
                    }
                    .disabled(manualHost.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                if case .connected = client.status {
                    Section {
                        Button(role: .destructive) {
                            client.disconnect()
                            dismiss()
                        } label: {
                            Label(settings.t("Disconnect Receiver", "Ngắt kết nối TV"), systemImage: "xmark.circle")
                        }
                    }
                }
            }
            .navigationTitle(settings.t("Switch Receiver", "Đổi thiết bị TV"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(settings.t("Done", "Xong")) { dismiss() }
                        .foregroundColor(connViolet)
                }
            }
            .onAppear {
                if manualHost.isEmpty, let first = settings.savedHosts.first {
                    manualHost = first.lastHost
                    manualPort = String(first.port)
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}
