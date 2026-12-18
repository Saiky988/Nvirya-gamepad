package com.gfnpad.tv

import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.focusable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.onKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

// Nvirya 10-Foot TV Palette (Stealth Obsidian + Nvirya Violet)
private val TvBg = Color(0xFF08080A)
private val TvSurface = Color(0xFF121217)
private val TvSurfaceElevated = Color(0xFF1A1A22)
private val TvBorder = Color(0xFF23232E)
private val TvTextPrimary = Color(0xFFF5F5F8)
private val TvTextSecondary = Color(0xFF8C8C9A)
private val TvAccent = Color(0xFF7C5CFF)
private val TvGreen = Color(0xFF22C55E)
private val TvAmber = Color(0xFFF59E0B)
private val TvRed = Color(0xFFEF4444)

class MainActivity : ComponentActivity() {
    private lateinit var controller: GamepadServiceController

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        controller = GamepadServiceController.getInstance(applicationContext)
        controller.ensureInitialized()

        setContent {
            val state by controller.uiState.collectAsState()
            TvReceiverHome(
                state = state,
                onPrimaryAction = {
                    when {
                        state.shizukuState == ShizukuState.PERMISSION_NEEDED -> controller.requestShizukuPermission()
                        state.shizukuState != ShizukuState.READY -> controller.refreshStatus()
                        state.isServerRunning -> controller.stopVirtualGamepad()
                        else -> controller.startVirtualGamepad()
                    }
                },
                onTogglePinLock = { controller.toggleRequirePin() },
                onNewPin = { controller.regeneratePin() },
                onRefresh = { controller.refreshStatus() }
            )
        }
    }

    override fun onResume() {
        super.onResume()
        controller.refreshStatus()
    }
}

@Composable
private fun TvReceiverHome(
    state: ReceiverUiState,
    onPrimaryAction: () -> Unit,
    onTogglePinLock: () -> Unit,
    onNewPin: () -> Unit,
    onRefresh: () -> Unit
) {
    val primaryFocus = remember { FocusRequester() }

    LaunchedEffect(Unit) {
        primaryFocus.requestFocus()
    }

    val statusDotColor = when (state.virtualDeviceState) {
        VirtualDeviceState.CONNECTED -> TvGreen
        VirtualDeviceState.IDLE -> TvAccent
        VirtualDeviceState.STOPPED -> TvTextSecondary
    }

    val statusHeadline = when {
        state.shizukuState == ShizukuState.NOT_INSTALLED -> "Shizuku Required"
        state.shizukuState == ShizukuState.NOT_RUNNING -> "Start Shizuku Service"
        state.shizukuState == ShizukuState.PERMISSION_NEEDED -> "Grant Shizuku Permission"
        state.virtualDeviceState == VirtualDeviceState.CONNECTED -> "Controller Connected"
        state.isServerRunning -> "Ready to Pair"
        else -> "Receiver Standby"
    }

    val primaryButtonText = when {
        state.shizukuState == ShizukuState.PERMISSION_NEEDED -> "Grant Shizuku"
        state.shizukuState != ShizukuState.READY -> "Recheck Shizuku"
        state.isServerRunning -> "Stop Receiver"
        else -> "Start Receiver"
    }

    Row(
        modifier = Modifier
            .fillMaxSize()
            .background(TvBg)
            .padding(horizontal = 56.dp, vertical = 40.dp),
        horizontalArrangement = Arrangement.spacedBy(48.dp)
    ) {
        // LEFT COLUMN (55%): Brand Hero, Live Status, Pairing PIN & Actions
        Column(
            modifier = Modifier
                .weight(1.15f)
                .fillMaxHeight(),
            verticalArrangement = Arrangement.SpaceBetween
        ) {
            // Top Brand Identity
            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(10.dp)
                ) {
                    Box(
                        modifier = Modifier
                            .size(10.dp)
                            .clip(CircleShape)
                            .background(statusDotColor)
                    )
                    Text(
                        text = "NVIRYA GAMEPAD TV  ·  v2.0",
                        color = TvTextSecondary,
                        fontSize = 12.sp,
                        fontWeight = FontWeight.SemiBold,
                        letterSpacing = 1.6.sp
                    )
                }

                Text(
                    text = statusHeadline,
                    color = TvTextPrimary,
                    fontSize = 38.sp,
                    fontWeight = FontWeight.Bold,
                    letterSpacing = (-0.5).sp
                )

                Text(
                    text = if (state.isServerRunning) {
                        "Open Nvirya Gamepad on your phone to connect over Wi-Fi, or enter the IP and PIN below."
                    } else {
                        "Starts virtual Xbox 360 controller, mouse, and USB keyboard in the background."
                    },
                    color = TvTextSecondary,
                    fontSize = 14.sp,
                    lineHeight = 20.sp
                )
            }

            // Centerpiece: Pairing PIN + Visual Pairing Code
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(16.dp))
                    .background(TvSurface)
                    .border(1.dp, TvBorder, RoundedCornerShape(16.dp))
                    .padding(22.dp),
                horizontalArrangement = Arrangement.spacedBy(24.dp),
                verticalAlignment = Alignment.CenterVertically
            ) {
                PairingVisualCode(
                    payload = state.pairUri,
                    modifier = Modifier.size(104.dp)
                )

                Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    Text(
                        text = if (state.requirePin) "PAIRING PIN  ·  LOCKED" else "PAIRING PIN  ·  OPEN LAN",
                        color = if (state.requirePin) TvAccent else TvTextSecondary,
                        fontSize = 11.sp,
                        fontWeight = FontWeight.SemiBold,
                        letterSpacing = 1.2.sp
                    )
                    val formattedPin = if (state.pairingPin.length == 6) {
                        "${state.pairingPin.substring(0, 3)} ${state.pairingPin.substring(3)}"
                    } else {
                        state.pairingPin
                    }
                    Text(
                        text = formattedPin,
                        color = TvTextPrimary,
                        fontSize = 36.sp,
                        fontWeight = FontWeight.Bold,
                        fontFamily = FontFamily.Monospace,
                        letterSpacing = 3.sp
                    )
                    Text(
                        text = "${state.localIp}:${state.port}",
                        color = TvTextSecondary,
                        fontSize = 13.sp,
                        fontFamily = FontFamily.Monospace
                    )
                }
            }

            // Bottom D-Pad Action Bar
            Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                if (!state.lastError.isNullOrBlank()) {
                    Text(
                        text = state.lastError,
                        color = TvRed,
                        fontSize = 12.sp,
                        fontFamily = FontFamily.Monospace,
                        modifier = Modifier
                            .fillMaxWidth()
                            .clip(RoundedCornerShape(8.dp))
                            .background(TvRed.copy(alpha = 0.10f))
                            .padding(horizontal = 12.dp, vertical = 8.dp)
                    )
                }

                Row(
                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    TvSpatialButton(
                        label = primaryButtonText,
                        isPrimary = true,
                        modifier = Modifier.focusRequester(primaryFocus),
                        onClick = onPrimaryAction
                    )
                    TvSpatialButton(
                        label = if (state.requirePin) "PIN: On" else "PIN: Off",
                        isPrimary = false,
                        onClick = onTogglePinLock
                    )
                    TvSpatialButton(
                        label = "New PIN",
                        isPrimary = false,
                        onClick = onNewPin
                    )
                    TvSpatialButton(
                        label = "Refresh",
                        isPrimary = false,
                        onClick = onRefresh
                    )
                }
            }
        }

        // RIGHT COLUMN (45%): Quiet, Refined Live Telemetry & Hardware Panel
        Column(
            modifier = Modifier
                .weight(0.85f)
                .fillMaxHeight()
                .clip(RoundedCornerShape(18.dp))
                .background(TvSurface)
                .border(1.dp, TvBorder, RoundedCornerShape(18.dp))
                .padding(26.dp),
            verticalArrangement = Arrangement.SpaceBetween
        ) {
            // Player Slots P1-P4
            Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                Text(
                    text = "PLAYER SLOTS",
                    color = TvTextSecondary,
                    fontSize = 11.sp,
                    fontWeight = FontWeight.SemiBold,
                    letterSpacing = 1.4.sp
                )
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(10.dp)
                ) {
                    for (slot in 0 until 4) {
                        val active = (state.activePlayersMask and (1 shl slot)) != 0
                        Box(
                            modifier = Modifier
                                .weight(1f)
                                .height(42.dp)
                                .clip(RoundedCornerShape(10.dp))
                                .background(if (active) TvAccent.copy(alpha = 0.22f) else TvSurfaceElevated)
                                .border(
                                    1.dp,
                                    if (active) TvAccent else TvBorder,
                                    RoundedCornerShape(10.dp)
                                ),
                            contentAlignment = Alignment.Center
                        ) {
                            Row(
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(6.dp)
                            ) {
                                Box(
                                    modifier = Modifier
                                        .size(6.dp)
                                        .clip(CircleShape)
                                        .background(if (active) TvGreen else TvTextSecondary.copy(alpha = 0.4f))
                                )
                                Text(
                                    text = "P${slot + 1}",
                                    color = if (active) TvTextPrimary else TvTextSecondary,
                                    fontSize = 13.sp,
                                    fontWeight = FontWeight.Bold,
                                    fontFamily = FontFamily.Monospace
                                )
                            }
                        }
                    }
                }
            }

            HorizontalDivider(color = TvBorder, thickness = 1.dp)

            // Clean Spec Rows
            Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
                SpecRow(
                    label = "Host ID",
                    value = state.hostUuid.take(8).ifEmpty { "—" },
                    valueColor = TvTextPrimary
                )
                SpecRow(
                    label = "Discovery",
                    value = state.mdnsName ?: "Standby",
                    valueColor = if (state.mdnsName != null) TvGreen else TvTextSecondary
                )
                SpecRow(
                    label = "Shizuku",
                    value = when (state.shizukuState) {
                        ShizukuState.READY -> "Active · UID ${state.serviceUid ?: 2000}"
                        ShizukuState.PERMISSION_NEEDED -> "Permission Needed"
                        ShizukuState.NOT_RUNNING -> "Not Running"
                        ShizukuState.NOT_INSTALLED -> "Not Installed"
                    },
                    valueColor = when (state.shizukuState) {
                        ShizukuState.READY -> TvGreen
                        ShizukuState.NOT_INSTALLED -> TvRed
                        else -> TvAmber
                    }
                )
                SpecRow(
                    label = "Throughput",
                    value = "${state.packetRateHz} Hz  ·  ${state.rxPacketCount} RX",
                    valueColor = if (state.packetRateHz > 0) TvTextPrimary else TvTextSecondary
                )
                SpecRow(
                    label = "Stale Dropped",
                    value = "${state.droppedPacketCount} pkts",
                    valueColor = TvTextSecondary
                )
            }

            HorizontalDivider(color = TvBorder, thickness = 1.dp)

            // Virtual Hardware Pills
            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                Text(
                    text = "VIRTUAL HARDWARE",
                    color = TvTextSecondary,
                    fontSize = 11.sp,
                    fontWeight = FontWeight.SemiBold,
                    letterSpacing = 1.4.sp
                )
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(8.dp)
                ) {
                    HardwarePill("Xbox 360", state.xboxFdStatus.startsWith("OK"), Modifier.weight(1f))
                    HardwarePill("Mouse", state.mouseFdStatus.startsWith("OK"), Modifier.weight(1f))
                    HardwarePill("Keyboard", state.kbdFdStatus.startsWith("OK"), Modifier.weight(1f))
                }
            }
        }
    }
}

@Composable
private fun SpecRow(label: String, value: String, valueColor: Color) {
    Row(
        modifier = Modifier.fillMaxWidth(),
        horizontalArrangement = Arrangement.SpaceBetween,
        verticalAlignment = Alignment.CenterVertically
    ) {
        Text(
            text = label,
            color = TvTextSecondary,
            fontSize = 13.sp
        )
        Text(
            text = value,
            color = valueColor,
            fontSize = 13.sp,
            fontWeight = FontWeight.Medium,
            fontFamily = FontFamily.Monospace
        )
    }
}

@Composable
private fun HardwarePill(name: String, ok: Boolean, modifier: Modifier = Modifier) {
    Row(
        modifier = modifier
            .clip(RoundedCornerShape(8.dp))
            .background(TvSurfaceElevated)
            .border(1.dp, if (ok) TvGreen.copy(alpha = 0.4f) else TvBorder, RoundedCornerShape(8.dp))
            .padding(horizontal = 10.dp, vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.Center
    ) {
        Box(
            modifier = Modifier
                .size(6.dp)
                .clip(CircleShape)
                .background(if (ok) TvGreen else TvTextSecondary.copy(alpha = 0.45f))
        )
        Spacer(Modifier.width(6.dp))
        Text(
            text = name,
            color = if (ok) TvTextPrimary else TvTextSecondary,
            fontSize = 11.sp,
            fontWeight = FontWeight.SemiBold
        )
    }
}

/**
 * Deterministic visual pairing matrix rendered natively on Compose Canvas (no external QR library required).
 */
@Composable
private fun PairingVisualCode(payload: String, modifier: Modifier = Modifier) {
    val grid = remember(payload) {
        val size = 21
        val matrix = Array(size) { BooleanArray(size) }
        fun drawFinder(ox: Int, oy: Int) {
            for (y in 0 until 7) {
                for (x in 0 until 7) {
                    val border = x == 0 || x == 6 || y == 0 || y == 6
                    val center = x in 2..4 && y in 2..4
                    matrix[oy + y][ox + x] = border || center
                }
            }
        }
        drawFinder(0, 0)
        drawFinder(size - 7, 0)
        drawFinder(0, size - 7)

        var hash = 2166136261L
        for (ch in payload) {
            hash = (hash xor ch.code.toLong()) * 16777619L
        }
        var bitState = hash
        for (y in 0 until size) {
            for (x in 0 until size) {
                val inFinder = (x < 8 && y < 8) || (x >= size - 8 && y < 8) || (x < 8 && y >= size - 8)
                if (!inFinder) {
                    bitState = bitState * 6364136223846793005L + 1442695040888963407L
                    matrix[y][x] = ((bitState ushr 32) and 1L) == 1L
                }
            }
        }
        matrix
    }

    Box(
        modifier = modifier
            .clip(RoundedCornerShape(10.dp))
            .background(Color.White)
            .padding(6.dp)
    ) {
        Canvas(modifier = Modifier.fillMaxSize()) {
            val cells = grid.size
            val cellW = size.width / cells
            val cellH = size.height / cells
            for (y in 0 until cells) {
                for (x in 0 until cells) {
                    if (grid[y][x]) {
                        drawRect(
                            color = Color(0xFF0A0A0E),
                            topLeft = Offset(x * cellW, y * cellH),
                            size = Size(cellW + 0.5f, cellH + 0.5f)
                        )
                    }
                }
            }
        }
    }
}

@Composable
private fun TvSpatialButton(
    label: String,
    isPrimary: Boolean,
    modifier: Modifier = Modifier,
    onClick: () -> Unit
) {
    var focused by remember { mutableStateOf(false) }

    val bg = when {
        isPrimary && focused -> Color(0xFF8E72FF)
        isPrimary -> TvAccent
        focused -> TvSurfaceElevated
        else -> TvSurface
    }
    val border = when {
        focused -> Color.White
        isPrimary -> TvAccent
        else -> TvBorder
    }

    Box(
        modifier = modifier
            .clip(RoundedCornerShape(10.dp))
            .background(bg)
            .border(if (focused) 2.dp else 1.dp, border, RoundedCornerShape(10.dp))
            .onFocusChanged { focused = it.isFocused }
            .focusable()
            .onKeyEvent { event ->
                if (event.type == KeyEventType.KeyUp &&
                    (event.key == Key.DirectionCenter || event.key == Key.Enter || event.key == Key.NumPadEnter)
                ) {
                    onClick()
                    true
                } else {
                    false
                }
            }
            .clickable(onClick = onClick)
            .padding(horizontal = 20.dp, vertical = 13.dp),
        contentAlignment = Alignment.Center
    ) {
        Text(
            text = label,
            color = if (isPrimary || focused) Color.White else TvTextSecondary,
            fontSize = 13.sp,
            fontWeight = FontWeight.SemiBold
        )
    }
}
