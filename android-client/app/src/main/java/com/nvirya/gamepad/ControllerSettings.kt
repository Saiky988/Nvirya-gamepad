package com.nvirya.gamepad

import android.content.Context
import org.json.JSONArray
import org.json.JSONObject
import java.util.UUID
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.round

data class ControlTransform(
    val dx: Float = 0f,
    val dy: Float = 0f,
    val scale: Float = 1f,
    val hidden: Boolean = false
)

enum class ComboTriggerMode(val label: String) {
    PRESS("Press"),
    HOLD("Hold"),
    TOGGLE("Toggle"),
    TURBO("Turbo")
}

data class CustomComboButton(
    val id: String = UUID.randomUUID().toString(),
    val label: String,
    val buttonMask: Int,
    val includeLT: Boolean,
    val includeRT: Boolean,
    val mode: ComboTriggerMode,
    val turboHz: Int = 12
) {
    val elementId: String get() = "combo_$id"
}

enum class StickCurveType(val label: String) {
    LINEAR("Linear"),
    EXPONENTIAL("Exponential"),
    S_CURVE("S-Curve")
}

data class StickCurveSettings(
    val curveType: StickCurveType = StickCurveType.LINEAR,
    val innerDeadzone: Float = 0.05f,
    val outerDeadzone: Float = 0.96f,
    val antiDeadzone: Float = 0.0f,
    val exponent: Float = 1.65f
) {
    fun evaluate(normX: Double, normY: Double): Pair<Double, Double> {
        val mag = hypot(normX, normY)
        if (mag <= innerDeadzone || mag <= 0.0001) return 0.0 to 0.0
        val span = max((outerDeadzone - innerDeadzone).toDouble(), 0.15)
        val t = ((mag - innerDeadzone) / span).coerceIn(0.0, 1.0)
        val curved = when (curveType) {
            StickCurveType.LINEAR -> t
            StickCurveType.EXPONENTIAL -> t.pow(max(exponent.toDouble(), 1.0))
            StickCurveType.S_CURVE -> {
                val smooth = t * t * (3.0 - 2.0 * t)
                0.65 * smooth + 0.35 * t.pow(max(exponent.toDouble(), 1.2))
            }
        }
        val boosted = min(antiDeadzone.toDouble() + curved * (1.0 - antiDeadzone.toDouble()), 1.0)
        val scale = boosted / mag
        return (normX * scale).coerceIn(-1.0, 1.0) to (normY * scale).coerceIn(-1.0, 1.0)
    }
}

enum class StickPositionMode(val label: String) {
    FIXED("Fixed"),
    FLOATING("Floating"),
    DYNAMIC("Dynamic")
}

enum class TriggerInputMode(val label: String) {
    DIGITAL("Digital"),
    ANALOG_SLIDE("Analog Slide")
}

enum class ControllerThemeStyle(val label: String) {
    STEALTH_MATTE("Stealth Matte"),
    HARDWARE_CAPS("Hardware Caps")
}

enum class GyroMode(val label: String) {
    OFF("Off"),
    AIM_ALWAYS("Aim (Always)"),
    AIM_HOLD_LT("Aim (Hold LT)"),
    STEERING_WHEEL("Steering Wheel")
}

enum class VolumeKeyMapping(val label: String) {
    OFF("Off"),
    L1_R1("Vol → LB / RB"),
    L2_R2("Vol → LT / RT")
}

enum class LayoutPreset(val label: String) {
    STANDARD("Default"),
    CLAW("4-Finger Claw"),
    COMPACT("Compact"),
    FPS("FPS Shooter"),
    ACTION_RPG("Action RPG"),
    RACING("Racing"),
    FIGHTING("Fighting"),
    LEFT_HANDED("Left-Handed"),
    MINIMAL("Minimal Stealth")
}

data class LayoutProfile(
    val id: String = UUID.randomUUID().toString(),
    val name: String,
    val boundHostUuid: String? = null,
    val transforms: Map<String, ControlTransform> = emptyMap()
)

data class SavedHost(
    val id: String,
    val name: String,
    val lastHost: String,
    val port: Int,
    val lastVersion: String = ""
)

object BuiltInControlID {
    const val LT = "lt"
    const val LB = "lb"
    const val RT = "rt"
    const val RB = "rb"
    const val L3 = "l3"
    const val R3 = "r3"
    const val A = "a"
    const val B = "b"
    const val X = "x"
    const val Y = "y"
    const val DPAD_UP = "dpad_up"
    const val DPAD_DOWN = "dpad_down"
    const val DPAD_LEFT = "dpad_left"
    const val DPAD_RIGHT = "dpad_right"
    const val SELECT = "select"
    const val MODE = "mode"
    const val START = "start"
    const val MOUSE_ESC = "mouse_esc"
    const val MOUSE_LMB = "mouse_lmb"
    const val MOUSE_RMB = "mouse_rmb"
    const val LEFT_STICK = "left_stick"
    const val RIGHT_STICK = "right_stick"
    const val TRACKPAD = "trackpad"

    fun displayName(id: String, combos: List<CustomComboButton>): String {
        combos.firstOrNull { it.elementId == id }?.let { return "Combo: ${it.label}" }
        return when (id) {
            LT -> "LT Trigger"
            LB -> "LB Bumper"
            RT -> "RT Trigger"
            RB -> "RB Bumper"
            L3 -> "L3"
            R3 -> "R3"
            A -> "Button A"
            B -> "Button B"
            X -> "Button X"
            Y -> "Button Y"
            DPAD_UP -> "D-Pad ▲"
            DPAD_DOWN -> "D-Pad ▼"
            DPAD_LEFT -> "D-Pad ◀"
            DPAD_RIGHT -> "D-Pad ▶"
            SELECT -> "SELECT"
            MODE -> "MODE"
            START -> "START"
            MOUSE_ESC -> "ESC"
            MOUSE_LMB -> "LMB"
            MOUSE_RMB -> "RMB"
            LEFT_STICK -> "Left Stick"
            RIGHT_STICK -> "Right Stick"
            TRACKPAD -> "Trackpad"
            else -> id
        }
    }
}

data class ControllerConfig(
    val leftStickCurve: StickCurveSettings = StickCurveSettings(),
    val rightStickCurve: StickCurveSettings = StickCurveSettings(),
    val stickPositionMode: StickPositionMode = StickPositionMode.FIXED,
    val triggerInputMode: TriggerInputMode = TriggerInputMode.DIGITAL,
    val themeStyle: ControllerThemeStyle = ControllerThemeStyle.STEALTH_MATTE,
    val trackpadSensitivity: Float = 1.6f,
    val pollingRateHz: Int = 60,
    val swapABXY: Boolean = false,
    val gyroMode: GyroMode = GyroMode.OFF,
    val gyroSensitivity: Float = 1.0f,
    val volumeKeyMapping: VolumeKeyMapping = VolumeKeyMapping.OFF,
    val hapticsEnabled: Boolean = true,
    val rumbleMasterGain: Float = 0.85f,
    val buttonOpacity: Float = 0.88f,
    val oledPureBlack: Boolean = true,
    val pressGlow: Boolean = true,
    val hitboxPaddingDp: Float = 4f,
    val snapToGrid: Boolean = true,
    val showSafeAreaGuide: Boolean = true,
    val lockLayout: Boolean = false,
    val showLiveHud: Boolean = true,
    val showUtilityRowOnCanvas: Boolean = false,
    val keepScreenAwake: Boolean = true,
    val isVietnamese: Boolean = true,
    val onboardingDone: Boolean = false,
    val profiles: List<LayoutProfile> = defaultProfiles(),
    val activeProfileId: String = "default",
    val savedHosts: List<SavedHost> = emptyList(),
    val customCombos: List<CustomComboButton> = emptyList()
) {
    val activeProfile: LayoutProfile
        get() = profiles.firstOrNull { it.id == activeProfileId } ?: profiles.first()

    val activeLayout: Map<String, ControlTransform>
        get() = activeProfile.transforms

    fun t(en: String, vi: String): String = if (isVietnamese) vi else en

    fun transformFor(id: String): ControlTransform = activeLayout[id] ?: ControlTransform()

    companion object {
        fun defaultProfiles(): List<LayoutProfile> = listOf(
            LayoutProfile(id = "default", name = "Default", transforms = emptyMap()),
            LayoutProfile(id = "claw", name = "4-Finger Claw", transforms = presetTransforms(LayoutPreset.CLAW)),
            LayoutProfile(id = "fps", name = "FPS Stealth", transforms = presetTransforms(LayoutPreset.FPS))
        )

        fun presetTransforms(preset: LayoutPreset): Map<String, ControlTransform> = when (preset) {
            LayoutPreset.STANDARD -> emptyMap()
            LayoutPreset.CLAW -> mapOf(
                BuiltInControlID.LT to ControlTransform(0.01f, 0.01f, 1.12f),
                BuiltInControlID.LB to ControlTransform(0.14f, -0.09f, 1.04f),
                BuiltInControlID.RT to ControlTransform(-0.01f, 0.01f, 1.12f),
                BuiltInControlID.RB to ControlTransform(-0.14f, -0.09f, 1.04f)
            )
            LayoutPreset.COMPACT -> mapOf(
                BuiltInControlID.LT to ControlTransform(0f, 0f, 0.88f),
                BuiltInControlID.LB to ControlTransform(0f, -0.02f, 0.88f),
                BuiltInControlID.RT to ControlTransform(0f, 0f, 0.88f),
                BuiltInControlID.RB to ControlTransform(0f, -0.02f, 0.88f)
            )
            LayoutPreset.FPS -> mapOf(
                BuiltInControlID.LT to ControlTransform(0.01f, 0.02f, 1.18f),
                BuiltInControlID.RT to ControlTransform(-0.01f, 0.02f, 1.18f),
                BuiltInControlID.RIGHT_STICK to ControlTransform(-0.02f, 0.02f, 1.15f)
            )
            LayoutPreset.ACTION_RPG -> mapOf(
                BuiltInControlID.A to ControlTransform(0f, 0.01f, 1.12f),
                BuiltInControlID.B to ControlTransform(0.01f, 0f, 1.12f),
                BuiltInControlID.X to ControlTransform(-0.01f, 0f, 1.12f),
                BuiltInControlID.Y to ControlTransform(0f, -0.01f, 1.12f)
            )
            LayoutPreset.RACING -> mapOf(
                BuiltInControlID.LT to ControlTransform(0.02f, 0.14f, 1.25f),
                BuiltInControlID.RT to ControlTransform(-0.02f, 0.14f, 1.25f),
                BuiltInControlID.RIGHT_STICK to ControlTransform(0f, 0f, 0.8f, hidden = true)
            )
            LayoutPreset.FIGHTING -> mapOf(
                BuiltInControlID.LEFT_STICK to ControlTransform(0f, 0f, 0.85f, hidden = true),
                BuiltInControlID.RIGHT_STICK to ControlTransform(0f, 0f, 0.85f, hidden = true)
            )
            LayoutPreset.LEFT_HANDED -> mapOf(
                BuiltInControlID.LEFT_STICK to ControlTransform(0.44f, 0.02f, 1.0f),
                BuiltInControlID.RIGHT_STICK to ControlTransform(-0.44f, 0.02f, 1.0f)
            )
            LayoutPreset.MINIMAL -> mapOf(
                BuiltInControlID.DPAD_UP to ControlTransform(0f, 0f, 0.9f, hidden = true),
                BuiltInControlID.DPAD_DOWN to ControlTransform(0f, 0f, 0.9f, hidden = true),
                BuiltInControlID.DPAD_LEFT to ControlTransform(0f, 0f, 0.9f, hidden = true),
                BuiltInControlID.DPAD_RIGHT to ControlTransform(0f, 0f, 0.9f, hidden = true)
            )
        }
    }
}

class ControllerSettingsStore(context: Context) {
    private val prefs = context.getSharedPreferences("nvirya_gamepad_v2", Context.MODE_PRIVATE)
    private val undoStack = ArrayDeque<Map<String, ControlTransform>>()
    private val redoStack = ArrayDeque<Map<String, ControlTransform>>()

    val canUndo: Boolean get() = undoStack.isNotEmpty()
    val canRedo: Boolean get() = redoStack.isNotEmpty()

    fun pushUndo(current: Map<String, ControlTransform>) {
        undoStack.addLast(current)
        if (undoStack.size > 25) undoStack.removeFirst()
        redoStack.clear()
    }

    fun undo(current: Map<String, ControlTransform>): Map<String, ControlTransform>? {
        val prev = undoStack.removeLastOrNull() ?: return null
        redoStack.addLast(current)
        return prev
    }

    fun redo(current: Map<String, ControlTransform>): Map<String, ControlTransform>? {
        val next = redoStack.removeLastOrNull() ?: return null
        undoStack.addLast(current)
        return next
    }

    fun load(): ControllerConfig {
        val profiles = parseProfiles(prefs.getString("profiles_json", null)) ?: ControllerConfig.defaultProfiles()
        val activeId = prefs.getString("active_profile_id", profiles.first().id) ?: profiles.first().id
        return ControllerConfig(
            leftStickCurve = parseCurve(prefs.getString("left_curve", null)),
            rightStickCurve = parseCurve(prefs.getString("right_curve", null)),
            stickPositionMode = enumOrDefault(prefs.getString("stick_pos", null), StickPositionMode.FIXED),
            triggerInputMode = enumOrDefault(prefs.getString("trigger_mode", null), TriggerInputMode.DIGITAL),
            themeStyle = enumOrDefault(prefs.getString("theme_style", null), ControllerThemeStyle.STEALTH_MATTE),
            trackpadSensitivity = prefs.getFloat("trackpad_sens", 1.6f),
            pollingRateHz = prefs.getInt("polling_hz", 60),
            swapABXY = prefs.getBoolean("swap_abxy", false),
            gyroMode = enumOrDefault(prefs.getString("gyro_mode", null), GyroMode.OFF),
            gyroSensitivity = prefs.getFloat("gyro_sens", 1.0f),
            volumeKeyMapping = enumOrDefault(prefs.getString("vol_map", null), VolumeKeyMapping.OFF),
            hapticsEnabled = prefs.getBoolean("haptics", true),
            rumbleMasterGain = prefs.getFloat("rumble_gain", 0.85f),
            buttonOpacity = prefs.getFloat("opacity", 0.88f),
            oledPureBlack = prefs.getBoolean("oled_black", true),
            pressGlow = prefs.getBoolean("press_glow", true),
            hitboxPaddingDp = prefs.getFloat("hitbox_pad", 4f),
            snapToGrid = prefs.getBoolean("snap_grid", true),
            showSafeAreaGuide = prefs.getBoolean("safe_area", true),
            lockLayout = prefs.getBoolean("lock_layout", false),
            showLiveHud = prefs.getBoolean("show_hud", true),
            showUtilityRowOnCanvas = prefs.getBoolean("show_util", false),
            keepScreenAwake = prefs.getBoolean("keep_awake", true),
            isVietnamese = prefs.getBoolean("is_vi", true),
            onboardingDone = prefs.getBoolean("onboarding_done", false),
            profiles = profiles,
            activeProfileId = if (profiles.any { it.id == activeId }) activeId else profiles.first().id,
            savedHosts = parseHosts(prefs.getString("saved_hosts", null)),
            customCombos = parseCombos(prefs.getString("combos_json", null))
        )
    }

    fun save(cfg: ControllerConfig) {
        prefs.edit()
            .putString("left_curve", encodeCurve(cfg.leftStickCurve))
            .putString("right_curve", encodeCurve(cfg.rightStickCurve))
            .putString("stick_pos", cfg.stickPositionMode.name)
            .putString("trigger_mode", cfg.triggerInputMode.name)
            .putString("theme_style", cfg.themeStyle.name)
            .putFloat("trackpad_sens", cfg.trackpadSensitivity)
            .putInt("polling_hz", cfg.pollingRateHz)
            .putBoolean("swap_abxy", cfg.swapABXY)
            .putString("gyro_mode", cfg.gyroMode.name)
            .putFloat("gyro_sens", cfg.gyroSensitivity)
            .putString("vol_map", cfg.volumeKeyMapping.name)
            .putBoolean("haptics", cfg.hapticsEnabled)
            .putFloat("rumble_gain", cfg.rumbleMasterGain)
            .putFloat("opacity", cfg.buttonOpacity)
            .putBoolean("oled_black", cfg.oledPureBlack)
            .putBoolean("press_glow", cfg.pressGlow)
            .putFloat("hitbox_pad", cfg.hitboxPaddingDp)
            .putBoolean("snap_grid", cfg.snapToGrid)
            .putBoolean("safe_area", cfg.showSafeAreaGuide)
            .putBoolean("lock_layout", cfg.lockLayout)
            .putBoolean("show_hud", cfg.showLiveHud)
            .putBoolean("show_util", cfg.showUtilityRowOnCanvas)
            .putBoolean("keep_awake", cfg.keepScreenAwake)
            .putBoolean("is_vi", cfg.isVietnamese)
            .putBoolean("onboarding_done", cfg.onboardingDone)
            .putString("profiles_json", encodeProfiles(cfg.profiles))
            .putString("active_profile_id", cfg.activeProfileId)
            .putString("saved_hosts", encodeHosts(cfg.savedHosts))
            .putString("combos_json", encodeCombos(cfg.customCombos))
            .apply()
    }

    fun exportProfileJson(profile: LayoutProfile): String {
        val obj = JSONObject()
        obj.put("name", profile.name)
        val mapObj = JSONObject()
        profile.transforms.forEach { (k, v) ->
            mapObj.put(k, JSONObject().apply {
                put("dx", v.dx)
                put("dy", v.dy)
                put("scale", v.scale)
                put("hidden", v.hidden)
            })
        }
        obj.put("transforms", mapObj)
        return obj.toString(2)
    }

    fun importProfileJson(raw: String): LayoutProfile? = try {
        val obj = JSONObject(raw)
        val name = obj.optString("name", "Imported Profile")
        val tObj = obj.optJSONObject("transforms") ?: JSONObject()
        val map = mutableMapOf<String, ControlTransform>()
        tObj.keys().forEach { k ->
            val v = tObj.getJSONObject(k)
            map[k] = ControlTransform(
                dx = v.optDouble("dx", 0.0).toFloat(),
                dy = v.optDouble("dy", 0.0).toFloat(),
                scale = v.optDouble("scale", 1.0).toFloat(),
                hidden = v.optBoolean("hidden", false)
            )
        }
        LayoutProfile(name = name, transforms = map)
    } catch (_: Exception) {
        null
    }

    fun snapOffset(v: Float, snap: Boolean): Float {
        val clamped = v.coerceIn(-0.48f, 0.48f)
        return if (snap) (round(clamped * 100f) / 100f) else clamped
    }

    private inline fun <reified T : Enum<T>> enumOrDefault(name: String?, fallback: T): T =
        try { if (name != null) enumValueOf<T>(name) else fallback } catch (_: Exception) { fallback }

    private fun encodeCurve(c: StickCurveSettings): String = JSONObject().apply {
        put("type", c.curveType.name)
        put("in", c.innerDeadzone)
        put("out", c.outerDeadzone)
        put("anti", c.antiDeadzone)
        put("exp", c.exponent)
    }.toString()

    private fun parseCurve(raw: String?): StickCurveSettings {
        if (raw.isNullOrEmpty()) return StickCurveSettings()
        return try {
            val o = JSONObject(raw)
            StickCurveSettings(
                curveType = enumOrDefault(o.optString("type"), StickCurveType.LINEAR),
                innerDeadzone = o.optDouble("in", 0.05).toFloat(),
                outerDeadzone = o.optDouble("out", 0.96).toFloat(),
                antiDeadzone = o.optDouble("anti", 0.0).toFloat(),
                exponent = o.optDouble("exp", 1.65).toFloat()
            )
        } catch (_: Exception) { StickCurveSettings() }
    }

    private fun encodeProfiles(list: List<LayoutProfile>): String {
        val arr = JSONArray()
        list.forEach { p ->
            val obj = JSONObject()
            obj.put("id", p.id)
            obj.put("name", p.name)
            p.boundHostUuid?.let { obj.put("boundHostUuid", it) }
            val tObj = JSONObject()
            p.transforms.forEach { (k, v) ->
                tObj.put(k, JSONObject().apply {
                    put("dx", v.dx); put("dy", v.dy); put("scale", v.scale); put("hidden", v.hidden)
                })
            }
            obj.put("transforms", tObj)
            arr.put(obj)
        }
        return arr.toString()
    }

    private fun parseProfiles(raw: String?): List<LayoutProfile>? {
        if (raw.isNullOrEmpty()) return null
        return try {
            val arr = JSONArray(raw)
            val list = mutableListOf<LayoutProfile>()
            for (i in 0 until arr.length()) {
                val o = arr.getJSONObject(i)
                val tObj = o.optJSONObject("transforms") ?: JSONObject()
                val map = mutableMapOf<String, ControlTransform>()
                tObj.keys().forEach { k ->
                    val v = tObj.getJSONObject(k)
                    map[k] = ControlTransform(
                        v.optDouble("dx", 0.0).toFloat(),
                        v.optDouble("dy", 0.0).toFloat(),
                        v.optDouble("scale", 1.0).toFloat(),
                        v.optBoolean("hidden", false)
                    )
                }
                list.add(LayoutProfile(
                    id = o.optString("id", UUID.randomUUID().toString()),
                    name = o.optString("name", "Profile ${i + 1}"),
                    boundHostUuid = if (o.has("boundHostUuid")) o.optString("boundHostUuid") else null,
                    transforms = map
                ))
            }
            list.takeIf { it.isNotEmpty() }
        } catch (_: Exception) { null }
    }

    private fun encodeHosts(list: List<SavedHost>): String {
        val arr = JSONArray()
        list.forEach { h ->
            arr.put(JSONObject().apply {
                put("id", h.id); put("name", h.name); put("host", h.lastHost); put("port", h.port); put("ver", h.lastVersion)
            })
        }
        return arr.toString()
    }

    private fun parseHosts(raw: String?): List<SavedHost> {
        if (raw.isNullOrEmpty()) return emptyList()
        return try {
            val arr = JSONArray(raw)
            (0 until arr.length()).map { i ->
                val o = arr.getJSONObject(i)
                SavedHost(o.getString("id"), o.getString("name"), o.getString("host"), o.optInt("port", 55888), o.optString("ver", ""))
            }
        } catch (_: Exception) { emptyList() }
    }

    private fun encodeCombos(list: List<CustomComboButton>): String {
        val arr = JSONArray()
        list.forEach { c ->
            arr.put(JSONObject().apply {
                put("id", c.id); put("label", c.label); put("mask", c.buttonMask)
                put("lt", c.includeLT); put("rt", c.includeRT); put("mode", c.mode.name); put("hz", c.turboHz)
            })
        }
        return arr.toString()
    }

    private fun parseCombos(raw: String?): List<CustomComboButton> {
        if (raw.isNullOrEmpty()) return emptyList()
        return try {
            val arr = JSONArray(raw)
            (0 until arr.length()).map { i ->
                val o = arr.getJSONObject(i)
                CustomComboButton(
                    id = o.optString("id", UUID.randomUUID().toString()),
                    label = o.optString("label", "MACRO"),
                    buttonMask = o.optInt("mask", 0),
                    includeLT = o.optBoolean("lt", false),
                    includeRT = o.optBoolean("rt", false),
                    mode = enumOrDefault(o.optString("mode"), ComboTriggerMode.HOLD),
                    turboHz = o.optInt("hz", 12)
                )
            }
        } catch (_: Exception) { emptyList() }
    }
}
