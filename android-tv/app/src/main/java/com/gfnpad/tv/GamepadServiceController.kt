package com.gfnpad.tv

import android.content.ComponentName
import android.content.Context
import android.content.ServiceConnection
import android.content.pm.PackageManager
import android.os.Build
import android.os.IBinder
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import rikka.shizuku.Shizuku
import java.security.SecureRandom
import java.util.UUID

enum class ShizukuState {
    NOT_INSTALLED,
    NOT_RUNNING,
    PERMISSION_NEEDED,
    READY
}

enum class VirtualDeviceState {
    STOPPED,
    IDLE,
    CONNECTED
}

data class ReceiverUiState(
    val hostName: String = "Nvirya TV (${Build.MODEL})",
    val hostUuid: String = "",
    val pairingPin: String = "000000",
    val requirePin: Boolean = false,
    val localIp: String = "Unavailable",
    val port: Int = GamepadServiceController.DEFAULT_PORT,
    val shizukuState: ShizukuState = ShizukuState.NOT_INSTALLED,
    val serviceUid: Int? = null,
    val isServiceBound: Boolean = false,
    val isServerRunning: Boolean = false,
    val virtualDeviceState: VirtualDeviceState = VirtualDeviceState.STOPPED,
    val packetRateHz: Int = 0,
    val rxPacketCount: Long = 0L,
    val droppedPacketCount: Long = 0L,
    val activePlayersMask: Int = 0,
    val xboxFdStatus: String = "Stopped",
    val mouseFdStatus: String = "Stopped",
    val kbdFdStatus: String = "Stopped",
    val mdnsName: String? = null,
    val lastError: String? = null
) {
    val pairUri: String
        get() = "gfnpad://pair?host=$localIp&port=$port&uuid=$hostUuid&pin=$pairingPin&name=${hostName.replace(" ", "%20")}"
}

class GamepadServiceController private constructor(private val appContext: Context) {
    companion object {
        const val DEFAULT_PORT = 55888
        private const val SHIZUKU_PERMISSION_REQUEST_CODE = 55888
        private const val SHIZUKU_MANAGER_PACKAGE = "moe.shizuku.privileged.api"
        private const val PREFS_NAME = "nvirya_tv_receiver_prefs"

        @Volatile
        private var instance: GamepadServiceController? = null

        fun getInstance(context: Context): GamepadServiceController {
            return instance ?: synchronized(this) {
                instance ?: GamepadServiceController(context.applicationContext).also { instance = it }
            }
        }
    }

    private val prefs = appContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
    private val random = SecureRandom()
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val nsdAdvertiser = NsdAdvertiser(appContext)

    private val persistentUuid: String = prefs.getString("host_uuid", null) ?: run {
        val created = UUID.randomUUID().toString().uppercase()
        prefs.edit().putString("host_uuid", created).apply()
        created
    }

    private val _uiState = MutableStateFlow(
        ReceiverUiState(
            hostUuid = persistentUuid,
            pairingPin = generateSixDigitPin(),
            requirePin = prefs.getBoolean("require_pin", false),
            localIp = LanIpResolver.resolveLocalIpv4()
        )
    )
    val uiState: StateFlow<ReceiverUiState> = _uiState.asStateFlow()

    @Volatile
    private var initialized = false
    @Volatile
    private var userService: IGamepadUserService? = null
    private var pollJob: Job? = null
    private var pendingStartAfterBind = false

    private val userServiceArgs: Shizuku.UserServiceArgs by lazy {
        Shizuku.UserServiceArgs(ComponentName(appContext, GamepadUserService::class.java))
            .daemon(true)
            .processNameSuffix("uinput_service")
            .debuggable(BuildConfig.DEBUG)
            .version(BuildConfig.VERSION_CODE)
    }

    private val serviceConnection = object : ServiceConnection {
        override fun onServiceConnected(name: ComponentName?, binder: IBinder?) {
            if (binder == null || !binder.pingBinder()) {
                _uiState.update { it.copy(lastError = "Shizuku binder ping failed") }
                return
            }
            val service = IGamepadUserService.Stub.asInterface(binder)
            userService = service
            scope.launch {
                val uid = runCatching { service.processUid }.getOrNull()
                pushSecurityConfig(service)
                _uiState.update {
                    it.copy(
                        isServiceBound = true,
                        serviceUid = uid,
                        lastError = null
                    )
                }
                if (pendingStartAfterBind) {
                    pendingStartAfterBind = false
                    startServerInternal(service)
                } else {
                    syncServiceStatus(service)
                }
            }
        }

        override fun onServiceDisconnected(name: ComponentName?) {
            userService = null
            nsdAdvertiser.stop()
            GamepadForegroundService.stop(appContext)
            _uiState.update {
                it.copy(
                    isServiceBound = false,
                    isServerRunning = false,
                    virtualDeviceState = VirtualDeviceState.STOPPED,
                    packetRateHz = 0,
                    activePlayersMask = 0,
                    xboxFdStatus = "Disconnected",
                    mouseFdStatus = "Disconnected",
                    kbdFdStatus = "Disconnected",
                    mdnsName = null
                )
            }
        }
    }

    private val binderReceivedListener = Shizuku.OnBinderReceivedListener { refreshStatus() }

    private val binderDeadListener = Shizuku.OnBinderDeadListener {
        userService = null
        nsdAdvertiser.stop()
        GamepadForegroundService.stop(appContext)
        _uiState.update {
            it.copy(
                shizukuState = if (isShizukuInstalled()) ShizukuState.NOT_RUNNING else ShizukuState.NOT_INSTALLED,
                isServiceBound = false,
                isServerRunning = false,
                virtualDeviceState = VirtualDeviceState.STOPPED,
                packetRateHz = 0,
                activePlayersMask = 0,
                serviceUid = null,
                xboxFdStatus = "Stopped",
                mouseFdStatus = "Stopped",
                kbdFdStatus = "Stopped",
                mdnsName = null
            )
        }
    }

    private val permissionResultListener = Shizuku.OnRequestPermissionResultListener { requestCode, grantResult ->
        if (requestCode == SHIZUKU_PERMISSION_REQUEST_CODE) {
            refreshStatus()
            if (grantResult == PackageManager.PERMISSION_GRANTED) {
                startVirtualGamepad()
            }
        }
    }

    private fun generateSixDigitPin(): String = String.format("%06d", random.nextInt(1_000_000))

    fun regeneratePin() {
        val nextPin = generateSixDigitPin()
        _uiState.update { it.copy(pairingPin = nextPin) }
        val svc = userService ?: return
        scope.launch { runCatching { svc.setPairingPin(nextPin) } }
    }

    fun toggleRequirePin() {
        val nextRequire = !_uiState.value.requirePin
        prefs.edit().putBoolean("require_pin", nextRequire).apply()
        _uiState.update { it.copy(requirePin = nextRequire) }
        val svc = userService
        scope.launch {
            runCatching { svc?.setRequirePin(nextRequire) }
            if (_uiState.value.isServerRunning) {
                nsdAdvertiser.stop()
                nsdAdvertiser.start(DEFAULT_PORT, persistentUuid, nextRequire)
            }
        }
    }

    private fun pushSecurityConfig(service: IGamepadUserService) {
        val s = _uiState.value
        runCatching {
            service.setPairingPin(s.pairingPin)
            service.setRequirePin(s.requirePin)
        }
    }

    fun ensureInitialized() {
        if (initialized) return
        synchronized(this) {
            if (initialized) return
            initialized = true
            Shizuku.addBinderReceivedListenerSticky(binderReceivedListener)
            Shizuku.addBinderDeadListener(binderDeadListener)
            Shizuku.addRequestPermissionResultListener(permissionResultListener)
            refreshStatus()
            startTelemetryPolling()
        }
    }

    fun refreshStatus() {
        val ip = LanIpResolver.resolveLocalIpv4()
        val state = evaluateShizukuState()
        val uid = if (state == ShizukuState.READY) runCatching { Shizuku.getUid() }.getOrNull() else null

        _uiState.update { current ->
            current.copy(
                localIp = ip,
                shizukuState = state,
                serviceUid = current.serviceUid ?: uid
            )
        }

        if (state == ShizukuState.READY && userService == null) {
            bindUserService()
        }
    }

    fun requestShizukuPermission() {
        if (!Shizuku.pingBinder()) {
            refreshStatus()
            return
        }
        if (Shizuku.isPreV11()) {
            _uiState.update { it.copy(lastError = "Shizuku v11+ is required") }
            return
        }
        if (Shizuku.checkSelfPermission() == PackageManager.PERMISSION_GRANTED) {
            refreshStatus()
            startVirtualGamepad()
        } else {
            Shizuku.requestPermission(SHIZUKU_PERMISSION_REQUEST_CODE)
        }
    }

    fun startVirtualGamepad() {
        if (evaluateShizukuState() != ShizukuState.READY) {
            requestShizukuPermission()
            return
        }
        val svc = userService
        if (svc != null) {
            scope.launch { startServerInternal(svc) }
        } else {
            pendingStartAfterBind = true
            bindUserService()
        }
    }

    fun stopVirtualGamepad() {
        pendingStartAfterBind = false
        nsdAdvertiser.stop()
        GamepadForegroundService.stop(appContext)
        val svc = userService
        scope.launch {
            runCatching { svc?.stopServer() }
            _uiState.update {
                it.copy(
                    isServerRunning = false,
                    virtualDeviceState = VirtualDeviceState.STOPPED,
                    packetRateHz = 0,
                    activePlayersMask = 0,
                    xboxFdStatus = "Stopped",
                    mouseFdStatus = "Stopped",
                    kbdFdStatus = "Stopped",
                    mdnsName = null
                )
            }
        }
    }

    private fun startServerInternal(service: IGamepadUserService) {
        pushSecurityConfig(service)
        val rc = runCatching { service.startServer(DEFAULT_PORT) }.getOrElse { -1 }
        val xboxStatus = runCatching { service.xboxFdStatus }.getOrDefault("Unknown")
        val mouseStatus = runCatching { service.mouseFdStatus }.getOrDefault("Unknown")
        val kbdStatus = runCatching { service.kbdFdStatus }.getOrDefault("Unknown")
        if (rc == 0) {
            GamepadForegroundService.start(appContext)
            nsdAdvertiser.start(DEFAULT_PORT, persistentUuid, _uiState.value.requirePin)
            val uid = runCatching { service.processUid }.getOrNull()
            _uiState.update {
                it.copy(
                    isServerRunning = true,
                    serviceUid = uid,
                    virtualDeviceState = VirtualDeviceState.IDLE,
                    xboxFdStatus = xboxStatus,
                    mouseFdStatus = mouseStatus,
                    kbdFdStatus = kbdStatus,
                    mdnsName = nsdAdvertiser.registeredName ?: NsdAdvertiser.SERVICE_TYPE,
                    lastError = null
                )
            }
        } else {
            val err = runCatching { service.lastError }.getOrNull().orEmpty()
                .ifBlank { "Failed to start native server (code $rc)" }
            _uiState.update {
                it.copy(
                    isServerRunning = false,
                    virtualDeviceState = VirtualDeviceState.STOPPED,
                    xboxFdStatus = xboxStatus,
                    mouseFdStatus = mouseStatus,
                    kbdFdStatus = kbdStatus,
                    lastError = err
                )
            }
        }
    }

    private fun bindUserService() {
        try {
            Shizuku.bindUserService(userServiceArgs, serviceConnection)
        } catch (t: Throwable) {
            _uiState.update { it.copy(lastError = "Bind failed: ${t.message}") }
        }
    }

    private fun startTelemetryPolling() {
        pollJob?.cancel()
        pollJob = scope.launch {
            while (isActive) {
                val svc = userService
                if (svc != null) {
                    syncServiceStatus(svc)
                }
                delay(500)
            }
        }
    }

    private fun syncServiceStatus(service: IGamepadUserService) {
        try {
            val running = service.isServerRunning
            val connected = if (running) service.isClientConnected else false
            val hz = if (running) service.packetRateHz else 0
            val rxCount = service.rxPacketCount
            val dropped = runCatching { service.droppedPacketCount }.getOrDefault(0L)
            val players = runCatching { service.activePlayersMask }.getOrDefault(0)
            val xboxStatus = service.xboxFdStatus
            val mouseStatus = service.mouseFdStatus
            val kbdStatus = service.kbdFdStatus
            val uid = service.processUid
            val err = service.lastError.takeIf { it.isNotBlank() }

            if (running) {
                nsdAdvertiser.start(DEFAULT_PORT, persistentUuid, _uiState.value.requirePin)
                GamepadForegroundService.start(appContext)
            }

            _uiState.update {
                it.copy(
                    localIp = LanIpResolver.resolveLocalIpv4(),
                    shizukuState = evaluateShizukuState(),
                    serviceUid = uid,
                    isServiceBound = true,
                    isServerRunning = running,
                    virtualDeviceState = when {
                        !running -> VirtualDeviceState.STOPPED
                        connected -> VirtualDeviceState.CONNECTED
                        else -> VirtualDeviceState.IDLE
                    },
                    packetRateHz = hz,
                    rxPacketCount = rxCount,
                    droppedPacketCount = dropped,
                    activePlayersMask = players,
                    xboxFdStatus = xboxStatus,
                    mouseFdStatus = mouseStatus,
                    kbdFdStatus = kbdStatus,
                    mdnsName = if (running) (nsdAdvertiser.registeredName ?: NsdAdvertiser.SERVICE_TYPE) else null,
                    lastError = err
                )
            }
        } catch (_: Throwable) {
            userService = null
            _uiState.update {
                it.copy(
                    isServiceBound = false,
                    isServerRunning = false,
                    virtualDeviceState = VirtualDeviceState.STOPPED,
                    packetRateHz = 0,
                    activePlayersMask = 0
                )
            }
        }
    }

    private fun evaluateShizukuState(): ShizukuState {
        if (!Shizuku.pingBinder()) {
            return if (isShizukuInstalled()) ShizukuState.NOT_RUNNING else ShizukuState.NOT_INSTALLED
        }
        return if (Shizuku.checkSelfPermission() == PackageManager.PERMISSION_GRANTED) {
            ShizukuState.READY
        } else {
            ShizukuState.PERMISSION_NEEDED
        }
    }

    private fun isShizukuInstalled(): Boolean {
        return try {
            appContext.packageManager.getPackageInfo(SHIZUKU_MANAGER_PACKAGE, 0)
            true
        } catch (_: Throwable) {
            false
        }
    }
}
