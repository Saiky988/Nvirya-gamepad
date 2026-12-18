import Foundation
import Network
import UIKit

enum ConnectionStatus: Equatable {
    case disconnected
    case connecting(String)
    case connected(String)
    case failed(String)

    var displayLabel: String {
        switch self {
        case .disconnected:
            return "Offline"
        case .connecting(let target):
            return "Connecting \(target)"
        case .connected(let target):
            return target
        case .failed(let message):
            return message
        }
    }

    var isConnected: Bool {
        if case .connected = self { return true }
        return false
    }
}

/// Manages bidirectional UDP transmission (60/100/120 Hz), Protocol v2 heartbeat/RTT/Jitter/Loss,
/// 6-digit PIN pairing, Remote Keyboard/Media, Rumble reception, and auto-reconnect on foreground.
final class UDPGamepadClient: ObservableObject {
    @Published private(set) var status: ConnectionStatus = .disconnected
    @Published private(set) var activeTargetLabel: String = ""
    @Published private(set) var currentTxHz: Int = 0
    @Published private(set) var rttPingMs: Int = 0
    @Published private(set) var jitterMs: Int = 0
    @Published private(set) var packetLossPercent: Double = 0.0
    @Published private(set) var receiverVersion: String = "—"
    @Published private(set) var receiverCapabilities: ReceiverCapabilities = []
    @Published private(set) var activePlayersMask: UInt8 = 0
    @Published private(set) var lastPairAccepted: Bool? = nil
    @Published private(set) var sessionToken: UInt32 = 0
    @Published private(set) var thermalWarning: String? = nil
    @Published var playerSlot: Int = 0 // 0=P1 .. 3=P4
    @Published private(set) var connectedHostUuid: String? = nil

    let state = GamepadState()
    var onRumbleReceived: ((UInt8, UInt8, UInt16) -> Void)?

    private let queue = DispatchQueue(label: "com.nvirya.gamepad.udp.tx", qos: .userInteractive)
    private var connection: NWConnection?
    private var txTimer: DispatchSourceTimer?
    private var pingTimer: DispatchSourceTimer?
    private var sequence: UInt16 = 0
    private var isReady = false
    private var pollingRateHz: Int = 60

    private var lastEndpoint: NWEndpoint?
    private var lastDisplayName: String = ""
    private var txWindowStart: CFAbsoluteTime = CFAbsoluteTimeGetCurrent()
    private var txPacketsInWindow: Int = 0

    private var pingsSent: Int = 0
    private var pongsReceived: Int = 0
    private var previousRttMs: Int = 0
    private var debugLogs: [String] = []
    private let logLock = NSLock()

    init() {
        UIDevice.current.isBatteryMonitoringEnabled = true
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleThermalOrPowerChange),
            name: ProcessInfo.thermalStateDidChangeNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleThermalOrPowerChange),
            name: Notification.Name.NSProcessInfoPowerStateDidChange,
            object: nil
        )
        evaluateThermalAndPower()
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    @objc private func handleThermalOrPowerChange() {
        evaluateThermalAndPower()
    }

    func evaluateThermalAndPower() {
        let thermal = ProcessInfo.processInfo.thermalState
        let lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        let warning: String?
        if thermal == .serious || thermal == .critical {
            warning = "Device warm — consider 60 Hz or OLED mode"
        } else if lowPower && pollingRateHz > 60 {
            warning = "Low Power Mode active — 60 Hz recommended"
        } else {
            warning = nil
        }
        DispatchQueue.main.async {
            self.thermalWarning = warning
        }
    }

    func updatePollingRate(_ hz: Int) {
        setPollingRateHz(hz)
    }

    func setPollingRateHz(_ hz: Int) {
        let clamped = [60, 100, 120].contains(hz) ? hz : 60
        queue.async { [weak self] in
            guard let self else { return }
            guard self.pollingRateHz != clamped else { return }
            self.pollingRateHz = clamped
            if self.isReady {
                self.startTxTimer()
            }
            self.evaluateThermalAndPower()
        }
    }

    func connect(endpoint: NWEndpoint, displayName: String, hostUuid: String? = nil, pollingHz: Int? = nil) {
        if let pollingHz { setPollingRateHz(pollingHz) }
        DispatchQueue.main.async { self.connectedHostUuid = hostUuid }
        queue.async { [weak self] in
            self?.lastEndpoint = endpoint
            self?.lastDisplayName = displayName
            self?.setupConnection(endpoint: endpoint, displayName: displayName)
        }
    }

    func connect(host: String, port: UInt16 = GamepadPacket.defaultPort, pollingHz: Int? = nil) {
        if let pollingHz { setPollingRateHz(pollingHz) }
        DispatchQueue.main.async { self.connectedHostUuid = nil }
        connectManual(host: host, port: port)
    }

    func connectManual(host: String, port: UInt16 = GamepadPacket.defaultPort) {
        let trimmed = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let nwPort = NWEndpoint.Port(rawValue: port) else {
            DispatchQueue.main.async {
                self.status = .failed("Invalid IP or Port")
            }
            return
        }
        let endpoint = NWEndpoint.hostPort(host: NWEndpoint.Host(trimmed), port: nwPort)
        connect(endpoint: endpoint, displayName: "\(trimmed):\(port)")
    }

    /// Auto-reconnects cleanly when returning from background (e.g. replying to a message).
    func handleAppForeground() {
        queue.async { [weak self] in
            guard let self, let ep = self.lastEndpoint else { return }
            if !self.isReady {
                self.appendLog("Foreground resume -> reconnecting to \(self.lastDisplayName)")
                self.setupConnection(endpoint: ep, displayName: self.lastDisplayName)
            } else {
                self.sendPingNow()
            }
        }
    }

    /// Cleanly neutralizes inputs when app enters background so buttons never stick.
    func handleAppBackground() {
        queue.async { [weak self] in
            guard let self else { return }
            self.state.resetAll()
            self.sendCurrentSnapshotIfReady()
            self.sendRawControl(ProtocolV2.encodeDisconnect())
            self.appendLog("Backgrounded -> sent clean neutral state")
        }
    }

    func disconnect() {
        queue.async { [weak self] in
            guard let self else { return }
            self.lastEndpoint = nil
            self.stopTimers()
            self.state.resetAll()
            self.sendCurrentSnapshotIfReady()
            self.sendRawControl(ProtocolV2.encodeDisconnect())
            self.connection?.cancel()
            self.connection = nil
            self.isReady = false
            self.appendLog("Disconnected cleanly")
            DispatchQueue.main.async {
                self.status = .disconnected
                self.activeTargetLabel = ""
                self.currentTxHz = 0
                self.rttPingMs = 0
                self.jitterMs = 0
                self.packetLossPercent = 0
                self.receiverVersion = "—"
            }
        }
    }

    func sendImmediate() {
        queue.async { [weak self] in
            self?.sendCurrentSnapshotIfReady()
        }
    }

    func sendPairPin(_ pin6: String) {
        DispatchQueue.main.async { self.lastPairAccepted = nil }
        queue.async { [weak self] in
            self?.sendRawControl(ProtocolV2.encodePairRequest(pin6: pin6))
            self?.appendLog("Sent 6-digit PIN pairing handshake")
        }
    }

    func sendRemoteText(_ text: String) {
        guard !text.isEmpty else { return }
        queue.async { [weak self] in
            self?.sendRawControl(ProtocolV2.encodeTextInput(text))
            self?.appendLog("Sent remote text (\(text.count) chars)")
        }
    }

    func sendMediaKey(_ key: MediaKeyCode) {
        queue.async { [weak self] in
            self?.sendRawControl(ProtocolV2.encodeMediaKey(key))
        }
    }

    func sendTestRumble() {
        queue.async { [weak self] in
            self?.sendRawControl(ProtocolV2.encodeRumbleTest())
        }
    }

    func exportDebugLog() -> String {
        logLock.lock()
        let lines = debugLogs
        logLock.unlock()
        let bat = UIDevice.current.batteryLevel >= 0 ? "\(Int(UIDevice.current.batteryLevel * 100))%" : "Unknown"
        let header = """
        === Nvirya Gamepad v2.0.0 Diagnostics ===
        Target: \(activeTargetLabel.isEmpty ? "None" : activeTargetLabel)
        Status: \(status.displayLabel)
        Player Slot: P\(playerSlot + 1)
        TX Rate: \(currentTxHz) Hz (target \(pollingRateHz) Hz)
        RTT Ping: \(rttPingMs) ms | Jitter: \(jitterMs) ms | Loss: \(String(format: "%.1f%%", packetLossPercent))
        Receiver Version: \(receiverVersion)
        Battery: \(bat) | LowPower: \(ProcessInfo.processInfo.isLowPowerModeEnabled) | Thermal: \(ProcessInfo.processInfo.thermalState.rawValue)
        --- Recent Events ---
        """
        return header + "\n" + lines.joined(separator: "\n")
    }

    private func appendLog(_ line: String) {
        let ts = ISO8601DateFormatter().string(from: Date())
        logLock.lock()
        debugLogs.append("[\(ts)] \(line)")
        if debugLogs.count > 120 {
            debugLogs.removeFirst(debugLogs.count - 120)
        }
        logLock.unlock()
    }

    private func setupConnection(endpoint: NWEndpoint, displayName: String) {
        stopTimers()
        connection?.cancel()
        connection = nil
        isReady = false
        sequence = 0
        txPacketsInWindow = 0
        pingsSent = 0
        pongsReceived = 0
        previousRttMs = 0
        txWindowStart = CFAbsoluteTimeGetCurrent()

        let params = NWParameters.udp
        params.serviceClass = .interactiveVideo
        if let ipOptions = params.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options {
            ipOptions.version = .v4
        }

        let conn = NWConnection(to: endpoint, using: params)
        connection = conn
        appendLog("Connecting to \(displayName)")

        DispatchQueue.main.async {
            self.status = .connecting(displayName)
            self.activeTargetLabel = displayName
            self.currentTxHz = 0
        }

        conn.stateUpdateHandler = { [weak self] newState in
            guard let self else { return }
            switch newState {
            case .ready:
                self.isReady = true
                self.startTxTimer()
                self.startPingTimer()
                self.startReceiveLoop(conn)
                self.sendCurrentSnapshotIfReady()
                self.sendPingNow()
                self.appendLog("Connected to \(displayName)")
                DispatchQueue.main.async {
                    self.status = .connected(displayName)
                }
            case .failed(let error):
                self.isReady = false
                self.stopTimers()
                self.appendLog("Connection failed: \(error.localizedDescription)")
                DispatchQueue.main.async {
                    self.status = .failed(error.localizedDescription)
                    self.currentTxHz = 0
                }
            case .cancelled:
                self.isReady = false
                self.stopTimers()
            case .waiting(let error):
                self.isReady = false
                self.appendLog("Connection waiting: \(error.localizedDescription)")
                DispatchQueue.main.async {
                    self.status = .failed(error.localizedDescription)
                    self.currentTxHz = 0
                }
            default:
                break
            }
        }

        conn.start(queue: queue)
    }

    private func startReceiveLoop(_ conn: NWConnection) {
        conn.receiveMessage { [weak self] data, _, _, error in
            guard let self else { return }
            if let data, data.count >= 4 {
                self.handleIncomingPacket(data)
            }
            if error == nil && self.isReady && self.connection === conn {
                self.startReceiveLoop(conn)
            }
        }
    }

    private func handleIncomingPacket(_ data: Data) {
        let bytes = [UInt8](data)
        guard bytes.count >= 4, ProtocolV2.readU16(bytes, at: 0) == ProtocolV2.ctrlMagic else { return }
        let type = bytes[2]

        if type == ProtocolV2.typePong && bytes.count >= 12 {
            let caps = ReceiverCapabilities(rawValue: bytes[3])
            let echoTs = ProtocolV2.readU32(bytes, at: 4)
            let verRaw = ProtocolV2.readU16(bytes, at: 8)
            let players = bytes[10]
            let nowMs = UInt32(truncatingIfNeeded: Int64(CFAbsoluteTimeGetCurrent() * 1000.0))
            let rtt = Int(min(max(nowMs &- echoTs, 0), 999))
            let jitter = previousRttMs > 0 ? abs(rtt - previousRttMs) : 0
            previousRttMs = rtt
            pongsReceived += 1
            let loss = pingsSent > 0 ? max(0.0, Double(pingsSent - pongsReceived) / Double(pingsSent) * 100.0) : 0.0
            let major = (verRaw >> 8) & 0xFF
            let minor = verRaw & 0xFF

            DispatchQueue.main.async {
                self.rttPingMs = rtt
                self.jitterMs = jitter
                self.packetLossPercent = loss
                self.receiverCapabilities = caps
                self.receiverVersion = "v\(major).\(minor)"
                self.activePlayersMask = players
            }
        } else if type == ProtocolV2.typePairAck && bytes.count >= 10 {
            let accepted = bytes[3] == 1
            let token = ProtocolV2.readU32(bytes, at: 4)
            appendLog("Pair ACK: accepted=\(accepted)")
            DispatchQueue.main.async {
                self.lastPairAccepted = accepted
                if accepted { self.sessionToken = token }
            }
        } else if type == ProtocolV2.typeRumbleFeedback && bytes.count >= 8 {
            let low = bytes[4]
            let high = bytes[5]
            let dur = ProtocolV2.readU16(bytes, at: 6)
            DispatchQueue.main.async {
                self.onRumbleReceived?(low, high, dur)
            }
        }
    }

    private func startTxTimer() {
        txTimer?.cancel()
        let intervalNs = Int(1_000_000_000 / max(pollingRateHz, 30))
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now(), repeating: .nanoseconds(intervalNs), leeway: .microseconds(500))
        t.setEventHandler { [weak self] in
            self?.sendCurrentSnapshotIfReady()
        }
        txTimer = t
        t.resume()
    }

    private func startPingTimer() {
        pingTimer?.cancel()
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + .milliseconds(400), repeating: .seconds(1))
        t.setEventHandler { [weak self] in
            self?.sendPingNow()
        }
        pingTimer = t
        t.resume()
    }

    private func stopTimers() {
        txTimer?.cancel()
        txTimer = nil
        pingTimer?.cancel()
        pingTimer = nil
    }

    private func sendPingNow() {
        guard isReady else { return }
        pingsSent += 1
        let nowMs = UInt32(truncatingIfNeeded: Int64(CFAbsoluteTimeGetCurrent() * 1000.0))
        sendRawControl(ProtocolV2.encodePing(slot: UInt8(playerSlot & 0x03), timestampMs: nowMs))
    }

    private func sendRawControl(_ payload: Data) {
        guard isReady, let conn = connection else { return }
        conn.send(content: payload, completion: .contentProcessed { _ in })
    }

    private func sendCurrentSnapshotIfReady() {
        guard isReady, let conn = connection else { return }
        sequence &+= 1
        if sequence == 0 { sequence = 1 }
        let payload = state.snapshot(seq: sequence).encode(playerSlot: playerSlot)
        conn.send(content: payload, completion: .contentProcessed { _ in })

        txPacketsInWindow += 1
        let now = CFAbsoluteTimeGetCurrent()
        let elapsed = now - txWindowStart
        if elapsed >= 1.0 {
            let measuredHz = Int((Double(txPacketsInWindow) / elapsed).rounded())
            txPacketsInWindow = 0
            txWindowStart = now
            DispatchQueue.main.async {
                self.currentTxHz = measuredHz
            }
        }
    }
}
