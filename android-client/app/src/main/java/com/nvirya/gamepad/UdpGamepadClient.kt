package com.nvirya.gamepad

import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import java.net.DatagramPacket
import java.net.DatagramSocket
import java.net.InetAddress
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.concurrent.Executors
import java.util.concurrent.ScheduledFuture
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger
import kotlin.math.abs

sealed class ConnectionStatus {
    data object Disconnected : ConnectionStatus()
    data class Connecting(val host: String) : ConnectionStatus()
    data class Connected(val host: String) : ConnectionStatus()
    data class Failed(val reason: String) : ConnectionStatus()
}

data class TelemetryState(
    val txHz: Int = 0,
    val rttPingMs: Int = 0,
    val jitterMs: Int = 0,
    val packetLossPercent: Double = 0.0,
    val receiverVersion: String = "",
    val activePlayersMask: Int = 0,
    val requirePin: Boolean = false,
    val lastPairAccepted: Boolean? = null,
    val sessionToken: Int = 0
)

class UdpGamepadClient {
    val state = GamepadState()

    private val _status = MutableStateFlow<ConnectionStatus>(ConnectionStatus.Disconnected)
    val status: StateFlow<ConnectionStatus> = _status.asStateFlow()

    private val _telemetry = MutableStateFlow(TelemetryState())
    val telemetry: StateFlow<TelemetryState> = _telemetry.asStateFlow()

    @Volatile var playerSlot: Int = 0
    @Volatile var connectedHostUuid: String? = null
    @Volatile var onRumbleReceived: ((low: Int, high: Int, durationMs: Int) -> Unit)? = null

    private val txExecutor = Executors.newSingleThreadScheduledExecutor()
    private val rxExecutor = Executors.newSingleThreadExecutor()
    private var txTask: ScheduledFuture<*>? = null
    private var pingTask: ScheduledFuture<*>? = null

    @Volatile private var socket: DatagramSocket? = null
    @Volatile private var targetAddress: InetAddress? = null
    @Volatile private var targetPort: Int = 55888
    @Volatile private var targetHostString: String = ""
    @Volatile private var pollingHz: Int = 60

    private val running = AtomicBoolean(false)
    private val seq = AtomicInteger(0)
    private val txCount = AtomicInteger(0)
    private var lastHzWindowMs = System.currentTimeMillis()
    private var pingsSent = 0
    private var pongsReceived = 0
    private var lastRttMs = 0

    fun connect(host: String, port: Int, hostUuid: String? = null, pollingRateHz: Int = 60) {
        disconnect()
        targetHostString = host
        targetPort = port
        connectedHostUuid = hostUuid
        pollingHz = pollingRateHz.coerceIn(30, 120)
        _status.value = ConnectionStatus.Connecting(host)
        _telemetry.value = TelemetryState()
        pingsSent = 0
        pongsReceived = 0
        lastRttMs = 0

        txExecutor.execute {
            try {
                val addr = InetAddress.getByName(host)
                val sock = DatagramSocket()
                sock.soTimeout = 400
                targetAddress = addr
                socket = sock
                running.set(true)
                _status.value = ConnectionStatus.Connected(host)
                startLoops()
            } catch (e: Exception) {
                _status.value = ConnectionStatus.Failed(e.message ?: "Resolve error")
            }
        }
    }

    fun updatePollingRate(hz: Int) {
        pollingHz = hz.coerceIn(30, 120)
        if (running.get()) {
            txTask?.cancel(false)
            scheduleTxLoop()
        }
    }

    private fun startLoops() {
        scheduleTxLoop()
        pingTask = txExecutor.scheduleAtFixedRate({
            if (!running.get()) return@scheduleAtFixedRate
            pingsSent++
            val nowMs = (System.currentTimeMillis() and 0x7FFFFFFFL).toInt()
            sendRaw(ProtocolV2.encodePing(playerSlot, nowMs))
            val loss = if (pingsSent > 2) ((pingsSent - pongsReceived).coerceAtLeast(0) * 100.0 / pingsSent) else 0.0
            _telemetry.value = _telemetry.value.copy(packetLossPercent = loss)
        }, 100, 1000, TimeUnit.MILLISECONDS)

        rxExecutor.execute {
            val buf = ByteArray(128)
            while (running.get()) {
                val sock = socket ?: break
                try {
                    val pkt = DatagramPacket(buf, buf.size)
                    sock.receive(pkt)
                    handleIncomingPacket(pkt.data, pkt.length)
                } catch (_: Exception) {
                    // Timeout or closed
                }
            }
        }
    }

    private fun scheduleTxLoop() {
        val periodUs = (1_000_000L / pollingHz.coerceAtLeast(30)).coerceAtLeast(4000L)
        txTask = txExecutor.scheduleAtFixedRate({
            if (!running.get()) return@scheduleAtFixedRate
            sendSnapshotNow()
        }, 0, periodUs, TimeUnit.MICROSECONDS)
    }

    fun sendImmediate() {
        if (!running.get()) return
        txExecutor.execute { sendSnapshotNow() }
    }

    private fun sendSnapshotNow() {
        val packet = state.snapshot(seq.incrementAndGet() and 0xFFFF)
        sendRaw(packet.encode(playerSlot))
        val c = txCount.incrementAndGet()
        val now = System.currentTimeMillis()
        if (now - lastHzWindowMs >= 1000) {
            _telemetry.value = _telemetry.value.copy(txHz = c)
            txCount.set(0)
            lastHzWindowMs = now
        }
    }

    fun sendPairPin(pin6: String) {
        txExecutor.execute { sendRaw(ProtocolV2.encodePairReq(pin6)) }
    }

    fun sendRemoteText(text: String) {
        if (text.isEmpty()) return
        txExecutor.execute { sendRaw(ProtocolV2.encodeTextInput(text)) }
    }

    fun sendMediaKey(key: MediaKeyCode) {
        txExecutor.execute { sendRaw(ProtocolV2.encodeMediaKey(key)) }
    }

    fun sendTestRumble() {
        txExecutor.execute { sendRaw(ProtocolV2.encodeTestRumble(playerSlot, 200, 130, 220)) }
    }

    private fun sendRaw(bytes: ByteArray) {
        val sock = socket ?: return
        val addr = targetAddress ?: return
        try {
            sock.send(DatagramPacket(bytes, bytes.size, addr, targetPort))
        } catch (_: Exception) {
        }
    }

    private fun handleIncomingPacket(data: ByteArray, length: Int) {
        if (length < 4) return
        val buf = ByteBuffer.wrap(data, 0, length).order(ByteOrder.LITTLE_ENDIAN)
        val magic = buf.short
        if (magic != ProtocolV2.MAGIC_CTRL) return

        when (buf.get()) {
            ProtocolV2.TYPE_PONG -> {
                if (length < 12) return
                val caps = buf.get().toInt() and 0xFF
                val echoTs = buf.int
                val verMajor = buf.get().toInt() and 0xFF
                val verMinor = buf.get().toInt() and 0xFF
                val playersMask = buf.get().toInt() and 0xFF
                val requirePin = buf.get().toInt() != 0
                val nowMs = (System.currentTimeMillis() and 0x7FFFFFFFL).toInt()
                val rtt = (nowMs - echoTs).coerceIn(1, 999)
                val jitter = if (lastRttMs > 0) abs(rtt - lastRttMs) else 0
                lastRttMs = rtt
                pongsReceived++
                val loss = if (pingsSent > 0) ((pingsSent - pongsReceived).coerceAtLeast(0) * 100.0 / pingsSent) else 0.0
                _telemetry.value = _telemetry.value.copy(
                    rttPingMs = rtt,
                    jitterMs = jitter,
                    packetLossPercent = loss,
                    receiverVersion = "$verMajor.$verMinor (caps:$caps)",
                    activePlayersMask = playersMask,
                    requirePin = requirePin
                )
            }
            ProtocolV2.TYPE_PAIR_ACK -> {
                if (length < 10) return
                val accepted = buf.get().toInt() == 1
                val token = buf.int
                _telemetry.value = _telemetry.value.copy(
                    lastPairAccepted = accepted,
                    sessionToken = if (accepted) token else 0
                )
            }
            ProtocolV2.TYPE_RUMBLE_FEEDBACK -> {
                if (length < 8) return
                buf.get() // slot
                val low = buf.get().toInt() and 0xFF
                val high = buf.get().toInt() and 0xFF
                val dur = buf.short.toInt() and 0xFFFF
                onRumbleReceived?.invoke(low, high, dur)
            }
        }
    }

    fun handleForeground() {
        if (!running.get() && targetHostString.isNotEmpty()) {
            connect(targetHostString, targetPort, connectedHostUuid, pollingHz)
        }
    }

    fun handleBackground() {
        state.resetAll()
        sendImmediate()
    }

    fun disconnect() {
        if (running.getAndSet(false)) {
            sendRaw(ProtocolV2.encodeDisconnect(playerSlot))
        }
        txTask?.cancel(false)
        pingTask?.cancel(false)
        txTask = null
        pingTask = null
        try {
            socket?.close()
        } catch (_: Exception) {}
        socket = null
        state.resetAll()
        _status.value = ConnectionStatus.Disconnected
    }

    fun exportDebugLog(): String {
        val t = _telemetry.value
        return buildString {
            appendLine("=== Nvirya Gamepad Android v2.0.0 Diagnostics ===")
            appendLine("Target: ${targetHostString.ifEmpty { "None" }}:$targetPort (UUID: ${connectedHostUuid ?: "manual"})")
            appendLine("Status: ${_status.value}")
            appendLine("Player Slot: P${playerSlot + 1} | Active Mask: 0x${t.activePlayersMask.toString(16)}")
            appendLine("TX Rate: ${t.txHz} Hz (target $pollingHz Hz)")
            appendLine("RTT Ping: ${t.rttPingMs} ms | Jitter: ${t.jitterMs} ms | Loss: ${"%.1f".format(t.packetLossPercent)}%")
            appendLine("Receiver: ${t.receiverVersion.ifEmpty { "v1/compat" }} | PIN Required: ${t.requirePin}")
        }
    }
}
