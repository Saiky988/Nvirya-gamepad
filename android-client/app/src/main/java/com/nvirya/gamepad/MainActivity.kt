package com.nvirya.gamepad

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.content.pm.ActivityInfo
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.os.Build
import android.os.Bundle
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import android.provider.Settings
import android.view.KeyEvent
import android.view.WindowManager
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import kotlinx.coroutines.delay
import kotlin.math.abs
import kotlin.math.roundToInt

private val NvBg = Color(0xFF09090B)
private val NvSurface = Color(0xFF121216)
private val NvNavBar = Color(0xFF0E0E12)
private val NvDivider = Color(0x16FFFFFF)
private val NvMuted = Color(0xFF8E8E98)
private val NvViolet = Color(0xFF7C5CFF)
private val NvGreen = Color(0xFF22C55E)
private val NvRed = Color(0xFFEF4444)

class MainActivity : ComponentActivity(), SensorEventListener {
    private lateinit var store: ControllerSettingsStore
    private lateinit var discovery: NsdDiscoveryManager
    private lateinit var sensorManager: SensorManager
    private val client = UdpGamepadClient()

    private var surfaceViewRef: GamepadSurfaceView? = null
    private var inControllerRoute = false
    private var activeConfig = ControllerConfig()
    private var isLtHeld = false

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        store = ControllerSettingsStore(this)
        activeConfig = store.load()
        discovery = NsdDiscoveryManager(this)
        sensorManager = getSystemService(Context.SENSOR_SERVICE) as SensorManager

        client.onRumbleReceived = { low, high, durMs ->
            triggerAndroidRumble(low, high, durMs)
        }

        setContent {
            NviryaGamepadApp()
        }
    }

    override fun onResume() {
        super.onResume()
        discovery.start()
        client.handleForeground()
        updateGyroRegistration()
    }

    override fun onPause() {
        super.onPause()
        sensorManager.unregisterListener(this)
        client.handleBackground()
    }

    override fun onDestroy() {
        discovery.stop()
        client.disconnect()
        super.onDestroy()
    }

    // Physical Volume Keys -> LB/RB or LT/RT shoulder trigger mapping
    override fun onKeyDown(keyCode: Int, event: KeyEvent?): Boolean {
        if (inControllerRoute && activeConfig.volumeKeyMapping != VolumeKeyMapping.OFF) {
            val view = surfaceViewRef
            if (keyCode == KeyEvent.KEYCODE_VOLUME_UP && view != null) {
                if (activeConfig.volumeKeyMapping == VolumeKeyMapping.L1_R1) view.externalButtonMask = view.externalButtonMask or GamepadButtons.RB
                else view.externalRT = 255
                view.notifyExternalKeyChanged()
                return true
            }
            if (keyCode == KeyEvent.KEYCODE_VOLUME_DOWN && view != null) {
                if (activeConfig.volumeKeyMapping == VolumeKeyMapping.L1_R1) view.externalButtonMask = view.externalButtonMask or GamepadButtons.LB
                else view.externalLT = 255
                view.notifyExternalKeyChanged()
                return true
            }
        }
        return super.onKeyDown(keyCode, event)
    }

    override fun onKeyUp(keyCode: Int, event: KeyEvent?): Boolean {
        if (inControllerRoute && activeConfig.volumeKeyMapping != VolumeKeyMapping.OFF) {
            val view = surfaceViewRef
            if (keyCode == KeyEvent.KEYCODE_VOLUME_UP && view != null) {
                if (activeConfig.volumeKeyMapping == VolumeKeyMapping.L1_R1) view.externalButtonMask = view.externalButtonMask and GamepadButtons.RB.inv()
                else view.externalRT = 0
                view.notifyExternalKeyChanged()
                return true
            }
            if (keyCode == KeyEvent.KEYCODE_VOLUME_DOWN && view != null) {
                if (activeConfig.volumeKeyMapping == VolumeKeyMapping.L1_R1) view.externalButtonMask = view.externalButtonMask and GamepadButtons.LB.inv()
                else view.externalLT = 0
                view.notifyExternalKeyChanged()
                return true
            }
        }
        return super.onKeyUp(keyCode, event)
    }

    private fun updateGyroRegistration() {
        sensorManager.unregisterListener(this)
        if (!inControllerRoute || activeConfig.gyroMode == GyroMode.OFF) return
        val sensorType = if (activeConfig.gyroMode == GyroMode.STEERING_WHEEL) Sensor.TYPE_ACCELEROMETER else Sensor.TYPE_GYROSCOPE
        sensorManager.getDefaultSensor(sensorType)?.let {
            sensorManager.registerListener(this, it, SensorManager.SENSOR_DELAY_GAME)
        }
    }

    override fun onSensorChanged(event: SensorEvent) {
        if (!inControllerRoute) return
        when (activeConfig.gyroMode) {
            GyroMode.OFF -> Unit
            GyroMode.AIM_ALWAYS, GyroMode.AIM_HOLD_LT -> {
                if (activeConfig.gyroMode == GyroMode.AIM_HOLD_LT && !isLtHeld) return
                if (event.sensor.type != Sensor.TYPE_GYROSCOPE) return
                val sens = activeConfig.gyroSensitivity * 9000f
                val rx = (-event.values[2] * sens).roundToInt().coerceIn(-32767, 32767).toShort()
                val ry = (-event.values[0] * sens).roundToInt().coerceIn(-32767, 32767).toShort()
                if (abs(rx.toInt()) > 400 || abs(ry.toInt()) > 400) {
                    client.state.setRightStick(rx, ry)
                }
            }
            GyroMode.STEERING_WHEEL -> {
                if (event.sensor.type != Sensor.TYPE_ACCELEROMETER) return
                val norm = (event.values[1] / 6.5f).coerceIn(-1f, 1f)
                client.state.setLeftStick((norm * 32767f).roundToInt().toShort(), 0)
            }
        }
    }

    override fun onAccuracyChanged(sensor: Sensor?, accuracy: Int) {}

    private fun triggerAndroidRumble(low: Int, high: Int, durationMs: Int) {
        val gain = activeConfig.rumbleMasterGain
        if (gain <= 0.02f) return
        val amp = (maxOf(low, high) * gain).roundToInt().coerceIn(1, 255)
        val dur = durationMs.toLong().coerceIn(40L, 1200L)
        val vibrator: Vibrator = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            (getSystemService(Context.VIBRATOR_MANAGER_SERVICE) as VibratorManager).defaultVibrator
        } else {
            @Suppress("DEPRECATION")
            getSystemService(Context.VIBRATOR_SERVICE) as Vibrator
        }
        if (vibrator.hasVibrator()) {
            vibrator.vibrate(VibrationEffect.createOneShot(dur, amp))
        }
    }

    private fun setControllerOrientation(landscape: Boolean) {
        inControllerRoute = landscape
        requestedOrientation = if (landscape) ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE
        else ActivityInfo.SCREEN_ORIENTATION_UNSPECIFIED

        val controller = WindowCompat.getInsetsController(window, window.decorView)
        if (landscape) {
            controller.hide(WindowInsetsCompat.Type.systemBars())
            controller.systemBarsBehavior = WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
            if (activeConfig.keepScreenAwake) window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        } else {
            controller.show(WindowInsetsCompat.Type.systemBars())
            window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        }
        updateGyroRegistration()
    }

    @Composable
    private fun NviryaGamepadApp() {
        var config by remember { mutableStateOf(activeConfig) }
        var inController by remember { mutableStateOf(false) }
        var selectedTab by remember { mutableIntStateOf(0) }
        var isMouseMode by remember { mutableStateOf(false) }
        var isEditingLayout by remember { mutableStateOf(false) }
        var selectedControlId by remember { mutableStateOf<String?>(null) }
        var isToolbarExpanded by remember { mutableStateOf(false) }
        var showRadialMenu by remember { mutableStateOf(false) }
        var playerSlot by remember { mutableIntStateOf(0) }

        var showSettingsDialog by remember { mutableStateOf(false) }
        var showCombos by remember { mutableStateOf(false) }
        var showRemoteToolsDialog by remember { mutableStateOf(false) }
        var showTester by remember { mutableStateOf(false) }
        var showOnboarding by remember { mutableStateOf(!config.onboardingDone) }
        var pinTargetHost by remember { mutableStateOf<String?>(null) }

        val status by client.status.collectAsState()
        val telemetry by client.telemetry.collectAsState()
        val receivers by discovery.receivers.collectAsState()

        fun updateConfig(transform: (ControllerConfig) -> ControllerConfig) {
            val next = transform(config)
            config = next
            activeConfig = next
            store.save(next)
            client.updatePollingRate(next.pollingRateHz)
            updateGyroRegistration()
        }

        MaterialTheme(
            colorScheme = darkColorScheme(
                primary = NvViolet,
                background = NvBg,
                surface = NvSurface,
                onBackground = Color.White,
                onSurface = Color.White
            )
        ) {
            Surface(modifier = Modifier.fillMaxSize(), color = NvBg) {
                if (!inController) {
                    Scaffold(
                        containerColor = NvBg,
                        bottomBar = {
                            Column {
                                HorizontalDivider(color = NvDivider, thickness = 0.75.dp)
                                NavigationBar(
                                    containerColor = NvNavBar,
                                    tonalElevation = 0.dp
                                ) {
                                    NavigationBarItem(
                                        selected = selectedTab == 0,
                                        onClick = { selectedTab = 0 },
                                        icon = { Icon(Icons.Default.SportsEsports, contentDescription = null) },
                                        label = { Text(config.t("Home", "Trang chủ"), fontSize = 11.sp) },
                                        colors = NavigationBarItemDefaults.colors(
                                            selectedIconColor = NvViolet,
                                            selectedTextColor = NvViolet,
                                            unselectedIconColor = NvMuted,
                                            unselectedTextColor = NvMuted,
                                            indicatorColor = NvViolet.copy(alpha = 0.14f)
                                        )
                                    )
                                    NavigationBarItem(
                                        selected = selectedTab == 1,
                                        onClick = { selectedTab = 1 },
                                        icon = { Icon(Icons.Default.Keyboard, contentDescription = null) },
                                        label = { Text(config.t("Remote", "Điều khiển"), fontSize = 11.sp) },
                                        colors = NavigationBarItemDefaults.colors(
                                            selectedIconColor = NvViolet,
                                            selectedTextColor = NvViolet,
                                            unselectedIconColor = NvMuted,
                                            unselectedTextColor = NvMuted,
                                            indicatorColor = NvViolet.copy(alpha = 0.14f)
                                        )
                                    )
                                    NavigationBarItem(
                                        selected = selectedTab == 2,
                                        onClick = { selectedTab = 2 },
                                        icon = { Icon(Icons.Default.Tune, contentDescription = null) },
                                        label = { Text(config.t("Settings", "Cài đặt"), fontSize = 11.sp) },
                                        colors = NavigationBarItemDefaults.colors(
                                            selectedIconColor = NvViolet,
                                            selectedTextColor = NvViolet,
                                            unselectedIconColor = NvMuted,
                                            unselectedTextColor = NvMuted,
                                            indicatorColor = NvViolet.copy(alpha = 0.14f)
                                        )
                                    )
                                }
                            }
                        }
                    ) { innerPadding ->
                        Box(modifier = Modifier.fillMaxSize().padding(innerPadding)) {
                            when (selectedTab) {
                                0 -> HomeTabScreen(
                                    config = config,
                                    playerSlot = playerSlot,
                                    receivers = receivers,
                                    onSelectSlot = { playerSlot = it; client.playerSlot = it },
                                    onToggleLang = { updateConfig { it.copy(isVietnamese = !it.isVietnamese) } },
                                    onConnectDiscovered = { r ->
                                        client.connect(r.host, r.port, r.hostUuid, config.pollingRateHz)
                                        val key = r.hostUuid ?: "${r.host}:${r.port}"
                                        val updatedHosts = (listOf(SavedHost(key, r.serviceName, r.host, r.port, r.receiverVersion ?: "")) + config.savedHosts.filterNot { it.id == key }).take(8)
                                        updateConfig { it.copy(savedHosts = updatedHosts) }
                                        if (r.requiresPin) {
                                            pinTargetHost = r.serviceName
                                        } else {
                                            inController = true; setControllerOrientation(true)
                                        }
                                    },
                                    onConnectSaved = { saved ->
                                        client.connect(saved.lastHost, saved.port, saved.id, config.pollingRateHz)
                                        inController = true; setControllerOrientation(true)
                                    },
                                    onForgetSaved = { id ->
                                        updateConfig { cfg -> cfg.copy(savedHosts = cfg.savedHosts.filterNot { it.id == id }) }
                                    },
                                    onConnectManual = { host, port ->
                                        client.connect(host, port, null, config.pollingRateHz)
                                        val key = "$host:$port"
                                        val updatedHosts = (listOf(SavedHost(key, host, host, port)) + config.savedHosts.filterNot { it.id == key }).take(8)
                                        updateConfig { it.copy(savedHosts = updatedHosts) }
                                        inController = true; setControllerOrientation(true)
                                    },
                                    onEnterOffline = { inController = true; setControllerOrientation(true) },
                                    onOpenTester = { showTester = true },
                                    onOpenOnboarding = { showOnboarding = true }
                                )
                                1 -> RemoteTabScreen(config = config, client = client)
                                2 -> SettingsTabScreen(
                                    config = config,
                                    store = store,
                                    onUpdate = { updateConfig(it) },
                                    onTestRumble = { triggerAndroidRumble(200, 140, 220); client.sendTestRumble() }
                                )
                            }
                        }
                    }
                } else {
                    Box(modifier = Modifier.fillMaxSize().background(if (config.oledPureBlack) Color.Black else NvBg)) {
                        AndroidView(
                            modifier = Modifier.fillMaxSize(),
                            factory = { ctx ->
                                GamepadSurfaceView(ctx, client).apply {
                                    surfaceViewRef = this
                                    this.config = config
                                    this.isMouseMode = isMouseMode
                                    this.isEditingLayout = isEditingLayout
                                    this.selectedControlId = selectedControlId
                                    this.onSelectControlCallback = { selectedControlId = it }
                                    this.onBeginDragCallback = { store.pushUndo(activeConfig.activeLayout) }
                                    this.onLtHeldChangedCallback = { isLtHeld = it }
                                    this.onUpdateOffsetCallback = { id, dx, dy ->
                                        val snappedDx = store.snapOffset(dx, activeConfig.snapToGrid)
                                        val snappedDy = store.snapOffset(dy, activeConfig.snapToGrid)
                                        updateConfig { cfg ->
                                            val cur = cfg.activeProfile
                                            val curT = cur.transforms[id] ?: ControlTransform()
                                            val nextMap = cur.transforms + (id to curT.copy(dx = snappedDx, dy = snappedDy))
                                            cfg.copy(profiles = cfg.profiles.map { if (it.id == cur.id) it.copy(transforms = nextMap) else it })
                                        }
                                    }
                                }
                            },
                            update = { view ->
                                view.config = config
                                view.isMouseMode = isMouseMode
                                view.isEditingLayout = isEditingLayout
                                view.selectedControlId = selectedControlId
                            }
                        )

                        // Minimal top-left stealth ping badge (4ms)
                        if (config.showLiveHud && !isEditingLayout) {
                            Row(
                                modifier = Modifier.align(Alignment.TopStart).padding(start = 14.dp, top = 8.dp),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(5.dp)
                            ) {
                                val dotColor = when (status) {
                                    is ConnectionStatus.Connected -> NvGreen
                                    is ConnectionStatus.Connecting -> Color(0xFFF59E0B)
                                    is ConnectionStatus.Failed -> NvRed
                                    else -> Color.Gray
                                }
                                Box(modifier = Modifier.size(6.dp).clip(CircleShape).background(dotColor))
                                Text(
                                    text = if (telemetry.rttPingMs > 0) "${telemetry.rttPingMs}ms" else "LIVE",
                                    color = Color.White.copy(alpha = 0.72f),
                                    fontSize = 11.sp,
                                    fontFamily = FontFamily.Monospace
                                )
                                if (playerSlot > 0) {
                                    Text("P${playerSlot + 1}", color = NvViolet, fontSize = 10.sp, fontWeight = FontWeight.Bold, fontFamily = FontFamily.Monospace)
                                }
                            }
                        }

                        // Top Center Control Pill or Layout Editor Bar
                        Column(
                            modifier = Modifier.align(Alignment.TopCenter).padding(top = 6.dp),
                            horizontalAlignment = Alignment.CenterHorizontally
                        ) {
                            if (isEditingLayout) {
                                LayoutEditorBar(
                                    config = config,
                                    selectedId = selectedControlId,
                                    canUndo = store.canUndo,
                                    canRedo = store.canRedo,
                                    onUndo = {
                                        store.undo(config.activeLayout)?.let { prev ->
                                            updateConfig { cfg -> cfg.copy(profiles = cfg.profiles.map { if (it.id == cfg.activeProfileId) it.copy(transforms = prev) else it }) }
                                        }
                                    },
                                    onRedo = {
                                        store.redo(config.activeLayout)?.let { next ->
                                            updateConfig { cfg -> cfg.copy(profiles = cfg.profiles.map { if (it.id == cfg.activeProfileId) it.copy(transforms = next) else it }) }
                                        }
                                    },
                                    onAdjustScale = { id, delta ->
                                        store.pushUndo(config.activeLayout)
                                        updateConfig { cfg ->
                                            val cur = cfg.activeProfile
                                            val t = cur.transforms[id] ?: ControlTransform()
                                            val nextMap = cur.transforms + (id to t.copy(scale = (t.scale + delta).coerceIn(0.7f, 1.4f)))
                                            cfg.copy(profiles = cfg.profiles.map { if (it.id == cur.id) it.copy(transforms = nextMap) else it })
                                        }
                                    },
                                    onToggleHide = { id ->
                                        store.pushUndo(config.activeLayout)
                                        updateConfig { cfg ->
                                            val cur = cfg.activeProfile
                                            val t = cur.transforms[id] ?: ControlTransform()
                                            val nextMap = cur.transforms + (id to t.copy(hidden = !t.hidden))
                                            cfg.copy(profiles = cfg.profiles.map { if (it.id == cur.id) it.copy(transforms = nextMap) else it })
                                        }
                                    },
                                    onToggleGrid = { updateConfig { it.copy(snapToGrid = !it.snapToGrid) } },
                                    onDone = { selectedControlId = null; isEditingLayout = false }
                                )
                            } else {
                                Row(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
                                    Row(
                                        modifier = Modifier
                                            .clip(CircleShape)
                                            .background(NvSurface.copy(alpha = 0.9f))
                                            .border(1.dp, NvDivider, CircleShape)
                                            .clickable { isToolbarExpanded = !isToolbarExpanded }
                                            .padding(horizontal = 12.dp, vertical = 6.dp),
                                        verticalAlignment = Alignment.CenterVertically,
                                        horizontalArrangement = Arrangement.spacedBy(6.dp)
                                    ) {
                                        Text(
                                            if (isMouseMode) "Mouse" else config.activeProfile.name,
                                            color = Color.White,
                                            fontSize = 11.sp,
                                            fontWeight = FontWeight.Medium
                                        )
                                        Icon(
                                            if (isToolbarExpanded) Icons.Default.KeyboardArrowUp else Icons.Default.KeyboardArrowDown,
                                            contentDescription = null,
                                            tint = NvMuted,
                                            modifier = Modifier.size(14.dp)
                                        )
                                    }

                                    Box(
                                        modifier = Modifier
                                            .size(28.dp)
                                            .clip(CircleShape)
                                            .background(NvSurface.copy(alpha = 0.9f))
                                            .border(1.dp, NvDivider, CircleShape)
                                            .clickable { showRadialMenu = !showRadialMenu },
                                        contentAlignment = Alignment.Center
                                    ) {
                                        Icon(Icons.Default.Apps, contentDescription = null, tint = if (showRadialMenu) NvViolet else Color.White, modifier = Modifier.size(14.dp))
                                    }
                                }

                                if (isToolbarExpanded) {
                                    Spacer(Modifier.height(6.dp))
                                    Row(
                                        modifier = Modifier
                                            .clip(CircleShape)
                                            .background(NvSurface.copy(alpha = 0.95f))
                                            .border(1.dp, NvDivider, CircleShape)
                                            .padding(horizontal = 8.dp, vertical = 5.dp),
                                        horizontalArrangement = Arrangement.spacedBy(6.dp)
                                    ) {
                                        MiniChip("Home") {
                                            isEditingLayout = false; isToolbarExpanded = false
                                            client.state.resetAll()
                                            inController = false; setControllerOrientation(false)
                                        }
                                        MiniChip(if (isMouseMode) "Pad" else "Mouse", active = isMouseMode) {
                                            isMouseMode = !isMouseMode
                                            client.state.setMouseMode(isMouseMode)
                                            client.sendImmediate()
                                        }
                                        MiniChip("TV") { showRemoteToolsDialog = true }
                                        MiniChip("Edit") { if (!config.lockLayout) { isToolbarExpanded = false; isEditingLayout = true } }
                                        MiniChip("Macro") { showCombos = true }
                                        MiniChip("Set") { showSettingsDialog = true }
                                    }
                                }
                            }
                        }

                        // Quick Actions Overlay
                        if (showRadialMenu && !isEditingLayout) {
                            Box(
                                modifier = Modifier.fillMaxSize().background(Color.Black.copy(alpha = 0.45f)).clickable { showRadialMenu = false },
                                contentAlignment = Alignment.Center
                            ) {
                                Column(
                                    modifier = Modifier.clip(RoundedCornerShape(16.dp)).background(NvSurface).border(1.dp, NvDivider, RoundedCornerShape(16.dp)).padding(14.dp),
                                    horizontalAlignment = Alignment.CenterHorizontally,
                                    verticalArrangement = Arrangement.spacedBy(10.dp)
                                ) {
                                    Text(config.t("Quick Actions", "Thao tác nhanh"), color = NvMuted, fontSize = 12.sp, fontWeight = FontWeight.Medium)
                                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                        MiniChip("Shot") { client.sendMediaKey(MediaKeyCode.SCREENSHOT); showRadialMenu = false }
                                        MiniChip("ESC") { client.sendMediaKey(MediaKeyCode.ESC); showRadialMenu = false }
                                        MiniChip("Enter") { client.sendMediaKey(MediaKeyCode.ENTER); showRadialMenu = false }
                                        MiniChip("Type") { showRadialMenu = false; showRemoteToolsDialog = true }
                                    }
                                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                        MiniChip("Tester") { showRadialMenu = false; showTester = true }
                                        MiniChip("Rumble") { triggerAndroidRumble(200, 140, 220); client.sendTestRumble(); showRadialMenu = false }
                                        MiniChip("Home") { showRadialMenu = false; inController = false; setControllerOrientation(false) }
                                    }
                                }
                            }
                        }
                    }
                }
            }

            // Modals
            if (showSettingsDialog) {
                SettingsDialog(
                    config = config,
                    store = store,
                    onUpdate = { updateConfig(it) },
                    onTestRumble = { triggerAndroidRumble(200, 140, 220); client.sendTestRumble() },
                    onDismiss = { showSettingsDialog = false }
                )
            }
            if (showCombos) {
                ComboDialog(config = config, onUpdate = { updateConfig(it) }, onDismiss = { showCombos = false })
            }
            if (showRemoteToolsDialog) {
                RemoteToolsDialog(config = config, client = client, onDismiss = { showRemoteToolsDialog = false })
            }
            if (showTester) {
                TesterDialog(config = config, client = client, telemetry = telemetry, onDismiss = { showTester = false })
            }
            if (showOnboarding) {
                OnboardingDialog(config = config, onDismiss = {
                    updateConfig { it.copy(onboardingDone = true) }
                    showOnboarding = false
                })
            }
            pinTargetHost?.let { hostName ->
                PinDialog(
                    config = config,
                    hostName = hostName,
                    telemetry = telemetry,
                    onSubmit = { client.sendPairPin(it) },
                    onPaired = { pinTargetHost = null; inController = true; setControllerOrientation(true) },
                    onDismiss = { pinTargetHost = null }
                )
            }
        }
    }
}

@Composable
private fun SectionLabel(text: String) {
    Text(
        text = text,
        color = NvMuted,
        fontSize = 12.sp,
        fontWeight = FontWeight.Medium,
        modifier = Modifier.padding(start = 4.dp, bottom = 6.dp)
    )
}

@Composable
private fun GroupedCard(content: @Composable ColumnScope.() -> Unit) {
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(14.dp))
            .background(NvSurface),
        content = content
    )
}

@Composable
private fun MiniChip(label: String, active: Boolean = false, onClick: () -> Unit) {
    Box(
        modifier = Modifier
            .clip(RoundedCornerShape(8.dp))
            .background(if (active) NvViolet else Color.White.copy(alpha = 0.08f))
            .clickable(onClick = onClick)
            .padding(horizontal = 10.dp, vertical = 6.dp)
    ) {
        Text(
            label,
            color = Color.White,
            fontSize = 12.sp,
            fontWeight = if (active) FontWeight.SemiBold else FontWeight.Normal
        )
    }
}

@Composable
private fun LayoutEditorBar(
    config: ControllerConfig,
    selectedId: String?,
    canUndo: Boolean,
    canRedo: Boolean,
    onUndo: () -> Unit,
    onRedo: () -> Unit,
    onAdjustScale: (String, Float) -> Unit,
    onToggleHide: (String) -> Unit,
    onToggleGrid: () -> Unit,
    onDone: () -> Unit
) {
    Row(
        modifier = Modifier
            .clip(CircleShape)
            .background(NvSurface.copy(alpha = 0.95f))
            .border(1.dp, NvDivider, CircleShape)
            .padding(horizontal = 10.dp, vertical = 5.dp),
        horizontalArrangement = Arrangement.spacedBy(6.dp),
        verticalAlignment = Alignment.CenterVertically
    ) {
        if (canUndo) MiniChip("↶", onClick = onUndo)
        if (canRedo) MiniChip("↷", onClick = onRedo)
        if (selectedId != null) {
            Text(BuiltInControlID.displayName(selectedId, config.customCombos), color = NvViolet, fontSize = 11.sp, fontWeight = FontWeight.SemiBold)
            MiniChip("−") { onAdjustScale(selectedId, -0.06f) }
            MiniChip("+") { onAdjustScale(selectedId, 0.06f) }
            MiniChip(if (config.transformFor(selectedId).hidden) "Show" else "Hide") { onToggleHide(selectedId) }
        } else {
            Text(config.t("Drag any control", "Kéo nút bất kỳ"), color = NvMuted, fontSize = 11.sp)
        }
        MiniChip(if (config.snapToGrid) "Grid" else "Free", active = config.snapToGrid, onClick = onToggleGrid)
        MiniChip(config.t("Done", "Xong"), active = true, onClick = onDone)
    }
}

@Composable
private fun HomeTabScreen(
    config: ControllerConfig,
    playerSlot: Int,
    receivers: List<DiscoveredReceiver>,
    onSelectSlot: (Int) -> Unit,
    onToggleLang: () -> Unit,
    onConnectDiscovered: (DiscoveredReceiver) -> Unit,
    onConnectSaved: (SavedHost) -> Unit,
    onForgetSaved: (String) -> Unit,
    onConnectManual: (String, Int) -> Unit,
    onEnterOffline: () -> Unit,
    onOpenTester: () -> Unit,
    onOpenOnboarding: () -> Unit
) {
    val ctx = LocalContext.current
    var manualHost by remember { mutableStateOf(config.savedHosts.firstOrNull()?.lastHost ?: "") }
    var manualPort by remember { mutableStateOf((config.savedHosts.firstOrNull()?.port ?: 55888).toString()) }

    LazyColumn(
        modifier = Modifier.fillMaxSize().padding(horizontal = 16.dp),
        contentPadding = PaddingValues(top = 20.dp, bottom = 28.dp),
        verticalArrangement = Arrangement.spacedBy(20.dp)
    ) {
        // Clean native title header (no logo box / no version badge)
        item {
            Row(
                modifier = Modifier.fillMaxWidth().padding(horizontal = 4.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.SpaceBetween
            ) {
                Text(
                    text = config.t("Connect", "Kết nối"),
                    color = Color.White,
                    fontSize = 28.sp,
                    fontWeight = FontWeight.SemiBold
                )
                TextButton(onClick = onToggleLang) {
                    Text(if (config.isVietnamese) "VI" else "EN", color = NvMuted, fontSize = 13.sp, fontWeight = FontWeight.Medium)
                }
            }
        }

        // Player Slot P1–P4
        item {
            Column {
                SectionLabel(config.t("Player Slot", "Khe tay cầm"))
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(12.dp))
                        .background(NvSurface)
                        .padding(4.dp),
                    horizontalArrangement = Arrangement.spacedBy(4.dp)
                ) {
                    (0..3).forEach { slot ->
                        val active = playerSlot == slot
                        Box(
                            modifier = Modifier
                                .weight(1f)
                                .clip(RoundedCornerShape(9.dp))
                                .background(if (active) NvViolet else Color.Transparent)
                                .clickable { onSelectSlot(slot) }
                                .padding(vertical = 8.dp),
                            contentAlignment = Alignment.Center
                        ) {
                            Text(
                                "P${slot + 1}",
                                color = if (active) Color.White else NvMuted,
                                fontSize = 13.sp,
                                fontWeight = if (active) FontWeight.SemiBold else FontWeight.Normal
                            )
                        }
                    }
                }
            }
        }

        // Paired Devices
        if (config.savedHosts.isNotEmpty()) {
            item {
                Column {
                    SectionLabel(config.t("Paired", "Đã ghép nối"))
                    GroupedCard {
                        config.savedHosts.forEachIndexed { idx, saved ->
                            Row(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .clickable { onConnectSaved(saved) }
                                    .padding(horizontal = 14.dp, vertical = 12.dp),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(12.dp)
                            ) {
                                Icon(Icons.Default.Tv, contentDescription = null, tint = NvMuted, modifier = Modifier.size(18.dp))
                                Column(modifier = Modifier.weight(1f)) {
                                    Text(saved.displayName, color = Color.White, fontSize = 15.sp, fontWeight = FontWeight.Medium)
                                    Text("${saved.lastHost}:${saved.port}", color = NvMuted, fontSize = 12.sp, fontFamily = FontFamily.Monospace)
                                }
                                IconButton(
                                    onClick = { onForgetSaved(saved.id) },
                                    modifier = Modifier.size(28.dp)
                                ) {
                                    Icon(Icons.Default.Close, contentDescription = null, tint = NvMuted, modifier = Modifier.size(16.dp))
                                }
                            }
                            if (idx < config.savedHosts.lastIndex) {
                                HorizontalDivider(color = NvDivider, thickness = 0.75.dp, modifier = Modifier.padding(start = 44.dp))
                            }
                        }
                    }
                }
            }
        }

        // Nearby Receivers
        item {
            Column {
                SectionLabel(config.t("Nearby Receivers", "TV trong mạng LAN"))
                GroupedCard {
                    if (receivers.isEmpty()) {
                        Column(
                            modifier = Modifier.fillMaxWidth().padding(14.dp),
                            verticalArrangement = Arrangement.spacedBy(6.dp)
                        ) {
                            Text(
                                config.t("Searching on local network…", "Đang tìm Receiver trên LAN…"),
                                color = Color.White,
                                fontSize = 14.sp,
                                fontWeight = FontWeight.Medium
                            )
                            Text(
                                config.t(
                                    "Make sure Receiver is running on Android TV (UDP 55888) on the same Wi-Fi.",
                                    "Đảm bảo Receiver đang chạy trên Android TV (UDP 55888) cùng mạng Wi-Fi."
                                ),
                                color = NvMuted,
                                fontSize = 12.sp
                            )
                            Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                                Text(
                                    config.t("Setup guide", "Hướng dẫn"),
                                    color = NvViolet,
                                    fontSize = 13.sp,
                                    fontWeight = FontWeight.Medium,
                                    modifier = Modifier.clickable(onClick = onOpenOnboarding).padding(vertical = 4.dp)
                                )
                                Text(
                                    config.t("Wi-Fi Settings", "Cài đặt Wi-Fi"),
                                    color = NvMuted,
                                    fontSize = 13.sp,
                                    modifier = Modifier.clickable { ctx.startActivity(Intent(Settings.ACTION_WIFI_SETTINGS)) }.padding(vertical = 4.dp)
                                )
                            }
                        }
                    } else {
                        receivers.forEachIndexed { idx, r ->
                            Row(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .clickable { onConnectDiscovered(r) }
                                    .padding(horizontal = 14.dp, vertical = 12.dp),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(12.dp)
                            ) {
                                Box(modifier = Modifier.size(8.dp).clip(CircleShape).background(NvGreen))
                                Column(modifier = Modifier.weight(1f)) {
                                    Text(r.serviceName, color = Color.White, fontSize = 15.sp, fontWeight = FontWeight.Medium)
                                    Text(
                                        "${r.host}:${r.port}${if (!r.receiverVersion.isNullOrBlank()) " • v${r.receiverVersion}" else ""}",
                                        color = NvMuted,
                                        fontSize = 12.sp,
                                        fontFamily = FontFamily.Monospace
                                    )
                                }
                                if (r.requiresPin) {
                                    Icon(Icons.Default.Lock, contentDescription = null, tint = NvMuted, modifier = Modifier.size(16.dp))
                                }
                                Icon(Icons.Default.ChevronRight, contentDescription = null, tint = NvMuted, modifier = Modifier.size(18.dp))
                            }
                            if (idx < receivers.lastIndex) {
                                HorizontalDivider(color = NvDivider, thickness = 0.75.dp, modifier = Modifier.padding(start = 34.dp))
                            }
                        }
                    }
                }
            }
        }

        // Direct IP / Tailscale
        item {
            Column {
                SectionLabel(config.t("Direct IP or Tailscale", "Nhập IP trực tiếp / Tailscale"))
                GroupedCard {
                    Column(
                        modifier = Modifier.fillMaxWidth().padding(14.dp),
                        verticalArrangement = Arrangement.spacedBy(10.dp)
                    ) {
                        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            OutlinedTextField(
                                value = manualHost,
                                onValueChange = { manualHost = it },
                                placeholder = { Text("192.168.1.100", color = NvMuted) },
                                singleLine = true,
                                modifier = Modifier.weight(1f)
                            )
                            OutlinedTextField(
                                value = manualPort,
                                onValueChange = { manualPort = it },
                                singleLine = true,
                                modifier = Modifier.width(92.dp)
                            )
                        }
                        Button(
                            onClick = { if (manualHost.isNotBlank()) onConnectManual(manualHost.trim(), manualPort.toIntOrNull() ?: 55888) },
                            modifier = Modifier.fillMaxWidth().height(46.dp),
                            colors = ButtonDefaults.buttonColors(containerColor = NvViolet),
                            shape = RoundedCornerShape(10.dp)
                        ) {
                            Text(config.t("Connect", "Kết nối"), fontWeight = FontWeight.SemiBold, fontSize = 15.sp)
                        }
                    }
                }
            }
        }

        // Utilities
        item {
            Column {
                SectionLabel(config.t("Tools", "Tiện ích"))
                GroupedCard {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clickable(onClick = onEnterOffline)
                            .padding(horizontal = 14.dp, vertical = 13.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.SpaceBetween
                    ) {
                        Text(config.t("Offline Controller Layout", "Thử bố cục tay cầm"), color = Color.White, fontSize = 15.sp)
                        Icon(Icons.Default.ChevronRight, contentDescription = null, tint = NvMuted, modifier = Modifier.size(18.dp))
                    }
                    HorizontalDivider(color = NvDivider, thickness = 0.75.dp, modifier = Modifier.padding(start = 14.dp))
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clickable(onClick = onOpenTester)
                            .padding(horizontal = 14.dp, vertical = 13.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.SpaceBetween
                    ) {
                        Text(config.t("Input Tester & Diagnostics", "Kiểm tra nút & Chẩn đoán"), color = Color.White, fontSize = 15.sp)
                        Icon(Icons.Default.ChevronRight, contentDescription = null, tint = NvMuted, modifier = Modifier.size(18.dp))
                    }
                }
            }
        }
    }
}

@Composable
private fun RemoteTabScreen(config: ControllerConfig, client: UdpGamepadClient) {
    val ctx = LocalContext.current
    var text by remember { mutableStateOf("") }

    LazyColumn(
        modifier = Modifier.fillMaxSize().padding(horizontal = 16.dp),
        contentPadding = PaddingValues(top = 20.dp, bottom = 28.dp),
        verticalArrangement = Arrangement.spacedBy(20.dp)
    ) {
        item {
            Text(
                text = config.t("TV Remote", "Điều khiển TV"),
                color = Color.White,
                fontSize = 28.sp,
                fontWeight = FontWeight.SemiBold,
                modifier = Modifier.padding(horizontal = 4.dp)
            )
        }

        item {
            Column {
                SectionLabel(config.t("Keyboard & Clipboard", "Bàn phím & Bộ nhớ tạm"))
                GroupedCard {
                    Column(
                        modifier = Modifier.fillMaxWidth().padding(14.dp),
                        verticalArrangement = Arrangement.spacedBy(10.dp)
                    ) {
                        OutlinedTextField(
                            value = text,
                            onValueChange = { text = it },
                            placeholder = { Text(config.t("Type text to send to TV…", "Nhập chữ để gửi lên TV…"), color = NvMuted) },
                            singleLine = true,
                            modifier = Modifier.fillMaxWidth()
                        )
                        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            Button(
                                onClick = { if (text.isNotEmpty()) { client.sendRemoteText(text); text = "" } },
                                colors = ButtonDefaults.buttonColors(containerColor = NvViolet),
                                shape = RoundedCornerShape(10.dp),
                                modifier = Modifier.weight(1f)
                            ) {
                                Text(config.t("Send", "Gửi"))
                            }
                            OutlinedButton(
                                onClick = {
                                    val cm = ctx.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
                                    val clip = cm.primaryClip?.getItemAt(0)?.text?.toString()
                                    if (!clip.isNullOrEmpty()) client.sendRemoteText(clip)
                                },
                                shape = RoundedCornerShape(10.dp),
                                modifier = Modifier.weight(1f)
                            ) {
                                Text(config.t("Paste Clipboard", "Dán bộ nhớ tạm"), color = Color.White)
                            }
                        }
                    }
                }
            }
        }

        item {
            Column {
                SectionLabel(config.t("Media & System Keys", "Phím Media & Hệ thống"))
                GroupedCard {
                    Column(
                        modifier = Modifier.fillMaxWidth().padding(14.dp),
                        verticalArrangement = Arrangement.spacedBy(8.dp)
                    ) {
                        Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            RemoteKeyButton("Vol +", Modifier.weight(1f)) { client.sendMediaKey(MediaKeyCode.VOLUME_UP) }
                            RemoteKeyButton("Vol −", Modifier.weight(1f)) { client.sendMediaKey(MediaKeyCode.VOLUME_DOWN) }
                            RemoteKeyButton("Mute", Modifier.weight(1f)) { client.sendMediaKey(MediaKeyCode.MUTE) }
                            RemoteKeyButton("Play", Modifier.weight(1f)) { client.sendMediaKey(MediaKeyCode.PLAY_PAUSE) }
                        }
                        Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            RemoteKeyButton("Back", Modifier.weight(1f)) { client.sendMediaKey(MediaKeyCode.BACK) }
                            RemoteKeyButton("Home", Modifier.weight(1f)) { client.sendMediaKey(MediaKeyCode.HOME) }
                            RemoteKeyButton("ESC", Modifier.weight(1f)) { client.sendMediaKey(MediaKeyCode.ESC) }
                            RemoteKeyButton("Shot", Modifier.weight(1f)) { client.sendMediaKey(MediaKeyCode.SCREENSHOT) }
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun RemoteKeyButton(label: String, modifier: Modifier = Modifier, onClick: () -> Unit) {
    Box(
        modifier = modifier
            .height(44.dp)
            .clip(RoundedCornerShape(10.dp))
            .background(Color.White.copy(alpha = 0.07f))
            .clickable(onClick = onClick),
        contentAlignment = Alignment.Center
    ) {
        Text(label, color = Color.White, fontSize = 13.sp, fontWeight = FontWeight.Medium)
    }
}

@Composable
private fun SettingsTabScreen(
    config: ControllerConfig,
    store: ControllerSettingsStore,
    onUpdate: ((ControllerConfig) -> ControllerConfig) -> Unit,
    onTestRumble: () -> Unit
) {
    var showResetConfirm by remember { mutableStateOf(false) }

    LazyColumn(
        modifier = Modifier.fillMaxSize().padding(horizontal = 16.dp),
        contentPadding = PaddingValues(top = 20.dp, bottom = 28.dp),
        verticalArrangement = Arrangement.spacedBy(20.dp)
    ) {
        item {
            Text(
                text = config.t("Settings", "Cài đặt"),
                color = Color.White,
                fontSize = 28.sp,
                fontWeight = FontWeight.SemiBold,
                modifier = Modifier.padding(horizontal = 4.dp)
            )
        }
        item {
            SettingsSections(
                config = config,
                store = store,
                onUpdate = onUpdate,
                onTestRumble = onTestRumble,
                onRequestReset = { showResetConfirm = true }
            )
        }
    }

    if (showResetConfirm) {
        ResetProfileConfirmDialog(
            config = config,
            onConfirm = {
                onUpdate { cfg -> cfg.copy(profiles = cfg.profiles.map { if (it.id == cfg.activeProfileId) it.copy(transforms = emptyMap()) else it }) }
                showResetConfirm = false
            },
            onDismiss = { showResetConfirm = false }
        )
    }
}

@Composable
private fun SettingsSections(
    config: ControllerConfig,
    store: ControllerSettingsStore,
    onUpdate: ((ControllerConfig) -> ControllerConfig) -> Unit,
    onTestRumble: () -> Unit,
    onRequestReset: () -> Unit
) {
    val ctx = LocalContext.current

    Column(verticalArrangement = Arrangement.spacedBy(18.dp)) {
        // Profiles & Presets
        Column {
            SectionLabel(config.t("Profiles & Presets", "Profile & Bố cục"))
            GroupedCard {
                Column(modifier = Modifier.padding(14.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    LazyRow(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                        items(config.profiles) { p ->
                            MiniChip(p.name, active = p.id == config.activeProfileId) {
                                onUpdate { it.copy(activeProfileId = p.id) }
                            }
                        }
                        item {
                            MiniChip("+ New") {
                                val np = LayoutProfile(name = "Profile ${config.profiles.size + 1}", transforms = config.activeLayout)
                                onUpdate { it.copy(profiles = it.profiles + np, activeProfileId = np.id) }
                            }
                        }
                    }
                    LazyRow(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                        items(LayoutPreset.entries) { preset ->
                            MiniChip(preset.label) {
                                onUpdate { cfg ->
                                    cfg.copy(profiles = cfg.profiles.map { if (it.id == cfg.activeProfileId) it.copy(transforms = ControllerConfig.presetTransforms(preset)) else it })
                                }
                            }
                        }
                    }
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        MiniChip("Export JSON") {
                            val cm = ctx.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
                            cm.setPrimaryClip(ClipData.newPlainText("NviryaProfile", store.exportProfileJson(config.activeProfile)))
                        }
                        MiniChip("Import JSON") {
                            val cm = ctx.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
                            val clip = cm.primaryClip?.getItemAt(0)?.text?.toString() ?: ""
                            store.importProfileJson(clip)?.let { imported ->
                                onUpdate { it.copy(profiles = it.profiles + imported, activeProfileId = imported.id) }
                            }
                        }
                        MiniChip("Reset", onClick = onRequestReset)
                    }
                }
            }
        }

        // Input Engine & Curves
        Column {
            SectionLabel(config.t("Input Engine & Curves", "Động cơ nhập liệu & Đường cong"))
            GroupedCard {
                Column(modifier = Modifier.padding(14.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                        StickCurveType.entries.forEach { t ->
                            MiniChip(t.label, active = config.rightStickCurve.curveType == t) {
                                onUpdate { it.copy(rightStickCurve = it.rightStickCurve.copy(curveType = t), leftStickCurve = it.leftStickCurve.copy(curveType = t)) }
                            }
                        }
                    }
                    Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                        StickPositionMode.entries.forEach { m ->
                            MiniChip(m.label, active = config.stickPositionMode == m) { onUpdate { it.copy(stickPositionMode = m) } }
                        }
                    }
                    Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                        TriggerInputMode.entries.forEach { m ->
                            MiniChip(m.label, active = config.triggerInputMode == m) { onUpdate { it.copy(triggerInputMode = m) } }
                        }
                    }
                    Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                        listOf(60, 100, 120).forEach { hz ->
                            MiniChip("${hz}Hz", active = config.pollingRateHz == hz) { onUpdate { it.copy(pollingRateHz = hz) } }
                        }
                    }
                }
            }
        }

        // Gyro & Hardware Keys
        Column {
            SectionLabel(config.t("Gyro & Volume Keys", "Cảm biến Gyro & Phím âm lượng"))
            GroupedCard {
                Column(modifier = Modifier.padding(14.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    LazyRow(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                        items(GyroMode.entries) { m ->
                            MiniChip(m.label, active = config.gyroMode == m) { onUpdate { it.copy(gyroMode = m) } }
                        }
                    }
                    LazyRow(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                        items(VolumeKeyMapping.entries) { m ->
                            MiniChip(m.label, active = config.volumeKeyMapping == m) { onUpdate { it.copy(volumeKeyMapping = m) } }
                        }
                    }
                }
            }
        }

        // Display & Haptics
        Column {
            SectionLabel(config.t("Display & Haptics", "Hiển thị & Rung"))
            GroupedCard {
                Column(modifier = Modifier.padding(horizontal = 14.dp, vertical = 6.dp)) {
                    ToggleRow("OLED Pure Black (#000000)", config.oledPureBlack) { v -> onUpdate { it.copy(oledPureBlack = v) } }
                    HorizontalDivider(color = NvDivider, thickness = 0.75.dp)
                    ToggleRow("Violet Press Glow", config.pressGlow) { v -> onUpdate { it.copy(pressGlow = v) } }
                    HorizontalDivider(color = NvDivider, thickness = 0.75.dp)
                    ToggleRow("Swap A/B & X/Y (Nintendo)", config.swapABXY) { v -> onUpdate { it.copy(swapABXY = v) } }
                    HorizontalDivider(color = NvDivider, thickness = 0.75.dp)
                    ToggleRow("Button Haptics", config.hapticsEnabled) { v -> onUpdate { it.copy(hapticsEnabled = v) } }
                    HorizontalDivider(color = NvDivider, thickness = 0.75.dp)
                    ToggleRow("Lock Layout", config.lockLayout) { v -> onUpdate { it.copy(lockLayout = v) } }
                    HorizontalDivider(color = NvDivider, thickness = 0.75.dp)
                    ToggleRow("Show Utility Row", config.showUtilityRowOnCanvas) { v -> onUpdate { it.copy(showUtilityRowOnCanvas = v) } }
                    Spacer(Modifier.height(8.dp))
                    Button(
                        onClick = onTestRumble,
                        colors = ButtonDefaults.buttonColors(containerColor = NvViolet),
                        shape = RoundedCornerShape(10.dp),
                        modifier = Modifier.fillMaxWidth().padding(bottom = 8.dp)
                    ) {
                        Text(config.t("Test Rumble Feedback", "Thử Rung Phản Hồi"))
                    }
                }
            }
        }
    }
}

@Composable
private fun SettingsDialog(
    config: ControllerConfig,
    store: ControllerSettingsStore,
    onUpdate: ((ControllerConfig) -> ControllerConfig) -> Unit,
    onTestRumble: () -> Unit,
    onDismiss: () -> Unit
) {
    var showResetConfirm by remember { mutableStateOf(false) }

    AlertDialog(
        onDismissRequest = onDismiss,
        containerColor = NvSurface,
        title = { Text(config.t("Settings", "Cài đặt"), fontWeight = FontWeight.SemiBold) },
        text = {
            LazyColumn(modifier = Modifier.heightIn(max = 440.dp)) {
                item {
                    SettingsSections(
                        config = config,
                        store = store,
                        onUpdate = onUpdate,
                        onTestRumble = onTestRumble,
                        onRequestReset = { showResetConfirm = true }
                    )
                }
            }
        },
        confirmButton = { TextButton(onClick = onDismiss) { Text(config.t("Done", "Xong"), color = NvViolet) } }
    )

    if (showResetConfirm) {
        ResetProfileConfirmDialog(
            config = config,
            onConfirm = {
                onUpdate { cfg -> cfg.copy(profiles = cfg.profiles.map { if (it.id == cfg.activeProfileId) it.copy(transforms = emptyMap()) else it }) }
                showResetConfirm = false
            },
            onDismiss = { showResetConfirm = false }
        )
    }
}

@Composable
private fun ResetProfileConfirmDialog(
    config: ControllerConfig,
    onConfirm: () -> Unit,
    onDismiss: () -> Unit
) {
    AlertDialog(
        onDismissRequest = onDismiss,
        containerColor = NvSurface,
        title = { Text(config.t("Reset Active Profile?", "Đặt lại Profile hiện tại?")) },
        text = { Text(config.t("All custom button positions in this profile will reset to default.", "Mọi vị trí nút tuỳ chỉnh trong profile này sẽ về mặc định.")) },
        confirmButton = {
            TextButton(onClick = onConfirm) { Text(config.t("Reset", "Đặt lại"), color = NvRed) }
        },
        dismissButton = { TextButton(onClick = onDismiss) { Text(config.t("Cancel", "Huỷ")) } }
    )
}

@Composable
private fun ToggleRow(label: String, checked: Boolean, onChange: (Boolean) -> Unit) {
    Row(
        modifier = Modifier.fillMaxWidth().padding(vertical = 4.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.SpaceBetween
    ) {
        Text(label, color = Color.White, fontSize = 14.sp)
        Switch(checked = checked, onCheckedChange = onChange)
    }
}

@Composable
private fun ComboDialog(config: ControllerConfig, onUpdate: ((ControllerConfig) -> ControllerConfig) -> Unit, onDismiss: () -> Unit) {
    var label by remember { mutableStateOf("") }
    var mask by remember { mutableIntStateOf(0) }
    var mode by remember { mutableStateOf(ComboTriggerMode.HOLD) }
    val choices = listOf("A" to GamepadButtons.A, "B" to GamepadButtons.B, "X" to GamepadButtons.X, "Y" to GamepadButtons.Y, "LB" to GamepadButtons.LB, "RB" to GamepadButtons.RB)

    AlertDialog(
        onDismissRequest = onDismiss,
        containerColor = NvSurface,
        title = { Text(config.t("Combo & Macro Editor", "Trình tạo Combo & Macro"), fontWeight = FontWeight.SemiBold) },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                OutlinedTextField(value = label, onValueChange = { label = it }, placeholder = { Text("A+B") }, singleLine = true, modifier = Modifier.fillMaxWidth())
                Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    choices.forEach { (n, bit) ->
                        val active = (mask and bit) != 0
                        MiniChip(n, active = active) { mask = if (active) mask and bit.inv() else mask or bit }
                    }
                }
                Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    ComboTriggerMode.entries.forEach { m -> MiniChip(m.label, active = mode == m) { mode = m } }
                }
                Button(
                    onClick = {
                        if (mask != 0) {
                            val c = CustomComboButton(label = label.ifBlank { "MACRO" }, buttonMask = mask, includeLT = false, includeRT = false, mode = mode)
                            onUpdate { it.copy(customCombos = it.customCombos + c) }
                            label = ""; mask = 0
                        }
                    },
                    colors = ButtonDefaults.buttonColors(containerColor = NvViolet),
                    modifier = Modifier.fillMaxWidth()
                ) { Text(config.t("Add Combo", "Thêm Combo")) }

                config.customCombos.forEach { c ->
                    Row(modifier = Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.SpaceBetween) {
                        Text("${c.label} (${c.mode.label})", color = Color.White, fontSize = 13.sp)
                        TextButton(onClick = { onUpdate { it.copy(customCombos = it.customCombos.filterNot { x -> x.id == c.id }) } }) {
                            Text("Del", color = NvRed)
                        }
                    }
                }
            }
        },
        confirmButton = { TextButton(onClick = onDismiss) { Text(config.t("Done", "Xong"), color = NvViolet) } }
    )
}

@Composable
private fun RemoteToolsDialog(config: ControllerConfig, client: UdpGamepadClient, onDismiss: () -> Unit) {
    val ctx = LocalContext.current
    var text by remember { mutableStateOf("") }
    AlertDialog(
        onDismissRequest = onDismiss,
        containerColor = NvSurface,
        title = { Text(config.t("TV Remote & Keyboard", "Bàn phím & Media TV"), fontWeight = FontWeight.SemiBold) },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                OutlinedTextField(value = text, onValueChange = { text = it }, placeholder = { Text("Type text...") }, singleLine = true, modifier = Modifier.fillMaxWidth())
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    Button(onClick = { if (text.isNotEmpty()) { client.sendRemoteText(text); text = "" } }, colors = ButtonDefaults.buttonColors(containerColor = NvViolet), modifier = Modifier.weight(1f)) {
                        Text(config.t("Send", "Gửi"))
                    }
                    OutlinedButton(onClick = {
                        val cm = ctx.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
                        val clip = cm.primaryClip?.getItemAt(0)?.text?.toString()
                        if (!clip.isNullOrEmpty()) client.sendRemoteText(clip)
                    }, modifier = Modifier.weight(1f)) { Text(config.t("Paste", "Dán")) }
                }
                Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    MiniChip("Vol+") { client.sendMediaKey(MediaKeyCode.VOLUME_UP) }
                    MiniChip("Vol-") { client.sendMediaKey(MediaKeyCode.VOLUME_DOWN) }
                    MiniChip("Mute") { client.sendMediaKey(MediaKeyCode.MUTE) }
                    MiniChip("Play") { client.sendMediaKey(MediaKeyCode.PLAY_PAUSE) }
                }
                Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    MiniChip("Back") { client.sendMediaKey(MediaKeyCode.BACK) }
                    MiniChip("Home") { client.sendMediaKey(MediaKeyCode.HOME) }
                    MiniChip("ESC") { client.sendMediaKey(MediaKeyCode.ESC) }
                    MiniChip("Shot") { client.sendMediaKey(MediaKeyCode.SCREENSHOT) }
                }
            }
        },
        confirmButton = { TextButton(onClick = onDismiss) { Text(config.t("Done", "Xong"), color = NvViolet) } }
    )
}

@Composable
private fun TesterDialog(config: ControllerConfig, client: UdpGamepadClient, telemetry: TelemetryState, onDismiss: () -> Unit) {
    val ctx = LocalContext.current
    var snap by remember { mutableStateOf(client.state.snapshot(0)) }
    LaunchedEffect(Unit) {
        while (true) {
            snap = client.state.snapshot(0)
            delay(60)
        }
    }
    AlertDialog(
        onDismissRequest = onDismiss,
        containerColor = NvSurface,
        title = { Text(config.t("Input Tester & Diagnostics", "Kiểm tra & Chẩn đoán"), fontWeight = FontWeight.SemiBold) },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Text("Ping: ${telemetry.rttPingMs}ms • Jitter: ${telemetry.jitterMs}ms • Loss: ${"%.1f".format(telemetry.packetLossPercent)}%", color = NvViolet, fontFamily = FontFamily.Monospace, fontSize = 12.sp)
                Text("LS: (${snap.lx}, ${snap.ly})  |  RS: (${snap.rx}, ${snap.ry})", color = Color.White, fontFamily = FontFamily.Monospace, fontSize = 11.sp)
                Text("LT: ${snap.lt}  |  RT: ${snap.rt}  |  Mask: 0x${snap.buttons.toString(16)}", color = NvMuted, fontFamily = FontFamily.Monospace, fontSize = 11.sp)
                Text(client.exportDebugLog(), color = Color.White.copy(alpha = 0.8f), fontFamily = FontFamily.Monospace, fontSize = 10.sp)
                Button(onClick = {
                    val cm = ctx.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
                    cm.setPrimaryClip(ClipData.newPlainText("NviryaDebugLog", client.exportDebugLog()))
                }, colors = ButtonDefaults.buttonColors(containerColor = NvViolet), modifier = Modifier.fillMaxWidth()) {
                    Text(config.t("Copy Debug Log", "Copy Debug Log"))
                }
            }
        },
        confirmButton = { TextButton(onClick = onDismiss) { Text(config.t("Done", "Xong"), color = NvViolet) } }
    )
}

@Composable
private fun PinDialog(
    config: ControllerConfig,
    hostName: String,
    telemetry: TelemetryState,
    onSubmit: (String) -> Unit,
    onPaired: () -> Unit,
    onDismiss: () -> Unit
) {
    var pin by remember { mutableStateOf("") }
    LaunchedEffect(telemetry.lastPairAccepted) {
        if (telemetry.lastPairAccepted == true) onPaired()
    }
    AlertDialog(
        onDismissRequest = onDismiss,
        containerColor = NvSurface,
        title = { Text(config.t("Enter TV 6-Digit PIN", "Nhập mã PIN 6 số trên TV")) },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Text(hostName, color = NvMuted, fontSize = 12.sp)
                OutlinedTextField(value = pin, onValueChange = { pin = it.filter { c -> c.isDigit() }.take(6) }, placeholder = { Text("000000") }, singleLine = true)
                if (telemetry.lastPairAccepted == false) {
                    Text(config.t("Invalid PIN", "Sai mã PIN"), color = NvRed, fontSize = 12.sp)
                }
            }
        },
        confirmButton = {
            TextButton(onClick = { if (pin.length == 6) onSubmit(pin) }) { Text(config.t("Verify", "Xác thực"), color = NvViolet) }
        },
        dismissButton = { TextButton(onClick = onDismiss) { Text(config.t("Cancel", "Huỷ")) } }
    )
}

@Composable
private fun OnboardingDialog(config: ControllerConfig, onDismiss: () -> Unit) {
    AlertDialog(
        onDismissRequest = onDismiss,
        containerColor = NvSurface,
        title = { Text(config.t("Quick Setup", "Hướng dẫn kết nối nhanh"), fontWeight = FontWeight.SemiBold) },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Text(config.t("1. Same Wi-Fi/LAN as Android TV (or Tailscale IP).", "1. Dùng chung Wi-Fi/LAN với Android TV (hoặc IP Tailscale)."), fontSize = 13.sp)
                Text(config.t("2. Start Receiver + Shizuku on TV (UDP Port 55888).", "2. Mở Receiver + Shizuku trên TV (cổng UDP 55888)."), fontSize = 13.sp)
                Text(config.t("3. 100% local network only — zero cloud tracking.", "3. 100% cục bộ — không gửi dữ liệu ra máy chủ ngoài."), fontSize = 13.sp, color = NvMuted)
            }
        },
        confirmButton = { TextButton(onClick = onDismiss) { Text(config.t("Got It", "Đã hiểu"), color = NvViolet) } }
    )
}
