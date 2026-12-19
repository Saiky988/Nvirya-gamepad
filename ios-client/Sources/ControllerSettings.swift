import Foundation
import CoreGraphics
import SwiftUI

/// Individual transform for any single button, stick, trackpad, or custom combo button.
struct ControlTransform: Codable, Equatable {
    /// Normalized offset relative to screen width/height (-0.48 ... +0.48)
    var dx: Double = 0.0
    var dy: Double = 0.0
    /// Scale multiplier (0.70 ... 1.40)
    var scale: Double = 1.0
    /// Whether the control is hidden during gameplay
    var hidden: Bool = false
}

enum ComboTriggerMode: String, CaseIterable, Codable, Identifiable {
    case press = "Press"
    case hold = "Hold"
    case toggle = "Toggle"
    case turbo = "Turbo"

    var id: String { rawValue }
}

/// User-defined multi-button combo / macro button (e.g., A+B, LB+RB, Turbo A).
struct CustomComboButton: Codable, Equatable, Identifiable {
    var id: String
    var label: String
    /// Bitmask matching GamepadButtons rawValue (A..DPAD_RIGHT)
    var buttonMask: UInt16
    var includeLT: Bool
    var includeRT: Bool
    var mode: ComboTriggerMode
    var turboHz: Int = 12
    var stepDelayMs: Int = 0

    var elementId: String { "combo_\(id)" }

    enum CodingKeys: String, CodingKey {
        case id, label, buttonMask, includeLT, includeRT, mode, turboHz, stepDelayMs
    }

    init(
        id: String = UUID().uuidString,
        label: String,
        buttonMask: UInt16,
        includeLT: Bool,
        includeRT: Bool,
        mode: ComboTriggerMode,
        turboHz: Int = 12,
        stepDelayMs: Int = 0
    ) {
        self.id = id
        self.label = label
        self.buttonMask = buttonMask
        self.includeLT = includeLT
        self.includeRT = includeRT
        self.mode = mode
        self.turboHz = min(max(turboHz, 2), 30)
        self.stepDelayMs = min(max(stepDelayMs, 0), 250)
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        label = try c.decode(String.self, forKey: .label)
        buttonMask = try c.decode(UInt16.self, forKey: .buttonMask)
        includeLT = try c.decode(Bool.self, forKey: .includeLT)
        includeRT = try c.decode(Bool.self, forKey: .includeRT)
        mode = try c.decode(ComboTriggerMode.self, forKey: .mode)
        turboHz = try c.decodeIfPresent(Int.self, forKey: .turboHz) ?? 12
        stepDelayMs = try c.decodeIfPresent(Int.self, forKey: .stepDelayMs) ?? 0
    }
}

enum StickCurveType: String, CaseIterable, Codable, Identifiable {
    case linear = "Linear"
    case exponential = "Exponential"
    case sCurve = "S-Curve"

    var id: String { rawValue }
}

struct StickCurveSettings: Codable, Equatable {
    var curveType: StickCurveType = .linear
    /// Inner deadzone (0.00 ... 0.25)
    var innerDeadzone: Double = 0.05
    /// Outer deadzone threshold where stick saturates to 100% (0.75 ... 1.00)
    var outerDeadzone: Double = 0.96
    /// Anti-deadzone floor boost for games with large built-in deadzones (0.00 ... 0.25)
    var antiDeadzone: Double = 0.0
    /// Curve exponent / shaping factor (1.0 ... 2.6)
    var exponent: Double = 1.65

    func evaluate(normX: Double, normY: Double) -> (Double, Double) {
        let mag = hypot(normX, normY)
        guard mag > innerDeadzone, mag > 0.0001 else { return (0.0, 0.0) }
        let span = max(outerDeadzone - innerDeadzone, 0.15)
        let t = min(max((mag - innerDeadzone) / span, 0.0), 1.0)

        let curved: Double
        switch curveType {
        case .linear:
            curved = t
        case .exponential:
            curved = pow(t, max(exponent, 1.0))
        case .sCurve:
            // Smoothstep-blended S-curve for fine center + quick mid-range
            let smooth = t * t * (3.0 - 2.0 * t)
            curved = 0.65 * smooth + 0.35 * pow(t, max(exponent, 1.2))
        }

        let boosted = min(antiDeadzone + curved * (1.0 - antiDeadzone), 1.0)
        let scale = boosted / mag
        return (min(max(normX * scale, -1.0), 1.0), min(max(normY * scale, -1.0), 1.0))
    }
}

enum StickPositionMode: String, CaseIterable, Codable, Identifiable {
    case fixed = "Fixed"
    case floating = "Floating"
    case dynamic = "Dynamic"

    var id: String { rawValue }
}

enum TriggerInputMode: String, CaseIterable, Codable, Identifiable {
    case digital = "Digital"
    case analogSlide = "Analog Slide"

    var id: String { rawValue }
}

enum ControllerThemeStyle: String, CaseIterable, Codable, Identifiable {
    case stealthCircle = "Stealth Matte"
    case hardwareRounded = "Hardware Caps"

    var id: String { rawValue }
}

enum GyroMode: String, CaseIterable, Codable, Identifiable {
    case off = "Off"
    case aimAlways = "Aim (Always)"
    case aimHoldLT = "Aim (Hold LT)"
    case steeringWheel = "Steering Wheel"

    var id: String { rawValue }
}

enum AppLanguage: String, CaseIterable, Codable, Identifiable {
    case en = "EN"
    case vi = "VI"

    var id: String { rawValue }
}

enum LayoutPreset: String, CaseIterable, Identifiable {
    case standard = "Default"
    case claw = "4-Finger Claw"
    case compact = "Compact"
    case fps = "FPS Shooter"
    case actionRpg = "Action RPG"
    case racing = "Racing"
    case fighting = "Fighting"
    case leftHanded = "Left-Handed"
    case minimal = "Minimal Stealth"

    var id: String { rawValue }
}

/// Unlimited user-named layout profile, optionally auto-bound to a host UUID.
struct LayoutProfile: Codable, Equatable, Identifiable {
    var id: String = UUID().uuidString
    var name: String
    var boundHostUuid: String? = nil
    var transforms: [String: ControlTransform] = [:]
}

/// Persisted TV/PC receiver identity that survives DHCP IP changes via Host UUID matching.
struct SavedHost: Codable, Equatable, Identifiable {
    var id: String // hostUuid if known, otherwise lastHost:port
    var name: String
    var lastHost: String
    var port: UInt16
    var sessionToken: UInt32 = 0
    var lastVersion: String = ""
    var lastConnectedAt: TimeInterval = Date().timeIntervalSince1970
}

enum BuiltInControlID {
    static let lt = "lt"
    static let lb = "lb"
    static let rt = "rt"
    static let rb = "rb"
    static let l3 = "l3"
    static let r3 = "r3"
    static let a = "a"
    static let b = "b"
    static let x = "x"
    static let y = "y"
    static let dpadUp = "dpad_up"
    static let dpadDown = "dpad_down"
    static let dpadLeft = "dpad_left"
    static let dpadRight = "dpad_right"
    static let select = "select"
    static let mode = "mode"
    static let start = "start"
    static let mouseToggle = "mouse_toggle"
    static let mouseEsc = "mouse_esc"
    static let mouseLmb = "mouse_lmb"
    static let mouseRmb = "mouse_rmb"
    static let leftStick = "left_stick"
    static let rightStick = "right_stick"
    static let trackpad = "trackpad"

    static func displayName(for id: String, combos: [CustomComboButton]) -> String {
        if let combo = combos.first(where: { $0.elementId == id }) {
            return "Combo: \(combo.label)"
        }
        switch id {
        case lt: return "LT Trigger"
        case lb: return "LB Bumper"
        case rt: return "RT Trigger"
        case rb: return "RB Bumper"
        case l3: return "L3"
        case r3: return "R3"
        case a: return "Button A"
        case b: return "Button B"
        case x: return "Button X"
        case y: return "Button Y"
        case dpadUp: return "D-Pad ▲"
        case dpadDown: return "D-Pad ▼"
        case dpadLeft: return "D-Pad ◀"
        case dpadRight: return "D-Pad ▶"
        case select: return "SELECT"
        case mode: return "MODE"
        case start: return "START"
        case mouseToggle: return "MOUSE"
        case mouseEsc: return "ESC"
        case mouseLmb: return "LMB"
        case mouseRmb: return "RMB"
        case leftStick: return "Left Stick"
        case rightStick: return "Right Stick"
        case trackpad: return "Trackpad"
        default: return id
        }
    }
}

/// Persistent v2.0.0 settings: unlimited profiles, per-stick curves, haptics, gyro, saved hosts, undo/redo, JSON export/import.
final class ControllerSettings: ObservableObject {
    private enum Keys {
        static let leftCurve = "nvirya.gamepad.v2.leftCurve"
        static let rightCurve = "nvirya.gamepad.v2.rightCurve"
        static let stickPositionMode = "nvirya.gamepad.v2.stickPosMode"
        static let triggerInputMode = "nvirya.gamepad.v2.triggerMode"
        static let themeStyle = "nvirya.gamepad.v2.themeStyle"
        static let trackpadSens = "nvirya.gamepad.trackpadSens"
        static let trackpadInertia = "nvirya.gamepad.v2.trackpadInertia"
        static let haptics = "nvirya.gamepad.haptics"
        static let rumbleMasterGain = "nvirya.gamepad.v2.rumbleGain"
        static let hapticFace = "nvirya.gamepad.v2.hapticFace"
        static let hapticDpad = "nvirya.gamepad.v2.hapticDpad"
        static let hapticShoulder = "nvirya.gamepad.v2.hapticShoulder"
        static let hapticStickEdge = "nvirya.gamepad.v2.hapticStickEdge"
        static let hapticSystem = "nvirya.gamepad.v2.hapticSystem"
        static let microClick = "nvirya.gamepad.v2.microClick"
        static let opacity = "nvirya.gamepad.opacity"
        static let oledPureBlack = "nvirya.gamepad.v2.oledBlack"
        static let pressGlow = "nvirya.gamepad.v2.pressGlow"
        static let hitboxPadding = "nvirya.gamepad.v2.hitboxPadding"
        static let snapToGrid = "nvirya.gamepad.v2.snapGrid"
        static let showSafeArea = "nvirya.gamepad.v2.safeArea"
        static let lockLayout = "nvirya.gamepad.v2.lockLayout"
        static let autoHideIdle = "nvirya.gamepad.v2.autoHideIdle"
        static let pollingRate = "nvirya.gamepad.pollingRate"
        static let swapABXY = "nvirya.gamepad.swapABXY"
        static let keepAwake = "nvirya.gamepad.keepAwake"
        static let showLiveHud = "nvirya.gamepad.showLiveHud"
        static let showUtilityRow = "nvirya.gamepad.showUtilityRow"
        static let gyroMode = "nvirya.gamepad.v2.gyroMode"
        static let gyroSens = "nvirya.gamepad.v2.gyroSens"
        static let steeringAngle = "nvirya.gamepad.v2.steeringAngle"
        static let physicalPassthrough = "nvirya.gamepad.v2.physicalPassthrough"
        static let language = "nvirya.gamepad.v2.language"
        static let onboardingDone = "nvirya.gamepad.v2.onboardingDone"
        static let profiles = "nvirya.gamepad.v2.namedProfiles"
        static let activeProfileId = "nvirya.gamepad.v2.activeProfileId"
        static let savedHosts = "nvirya.gamepad.v2.savedHosts"
        static let recentHosts = "nvirya.gamepad.recentHosts"
        static let combos = "nvirya.gamepad.combos.v1"
    }

    // MARK: - Analog & Input Engine
    @Published var leftStickCurve: StickCurveSettings {
        didSet { persistCodable(leftStickCurve, forKey: Keys.leftCurve) }
    }
    @Published var rightStickCurve: StickCurveSettings {
        didSet { persistCodable(rightStickCurve, forKey: Keys.rightCurve) }
    }
    @Published var stickPositionMode: StickPositionMode {
        didSet { UserDefaults.standard.set(stickPositionMode.rawValue, forKey: Keys.stickPositionMode) }
    }
    @Published var triggerInputMode: TriggerInputMode {
        didSet { UserDefaults.standard.set(triggerInputMode.rawValue, forKey: Keys.triggerInputMode) }
    }
    @Published var trackpadSensitivity: Double {
        didSet { UserDefaults.standard.set(trackpadSensitivity, forKey: Keys.trackpadSens) }
    }
    @Published var trackpadInertiaEnabled: Bool {
        didSet { UserDefaults.standard.set(trackpadInertiaEnabled, forKey: Keys.trackpadInertia) }
    }
    @Published var pollingRateHz: Int {
        didSet { UserDefaults.standard.set(pollingRateHz, forKey: Keys.pollingRate) }
    }
    @Published var swapABXY: Bool {
        didSet { UserDefaults.standard.set(swapABXY, forKey: Keys.swapABXY) }
    }

    // MARK: - Gyro & Physical Controller
    @Published var gyroMode: GyroMode {
        didSet { UserDefaults.standard.set(gyroMode.rawValue, forKey: Keys.gyroMode) }
    }
    @Published var gyroSensitivity: Double {
        didSet { UserDefaults.standard.set(gyroSensitivity, forKey: Keys.gyroSens) }
    }
    @Published var steeringMaxAngleDeg: Double {
        didSet { UserDefaults.standard.set(steeringMaxAngleDeg, forKey: Keys.steeringAngle) }
    }
    @Published var physicalPassthroughEnabled: Bool {
        didSet { UserDefaults.standard.set(physicalPassthroughEnabled, forKey: Keys.physicalPassthrough) }
    }

    // MARK: - Haptics & Rumble
    @Published var hapticsEnabled: Bool {
        didSet { UserDefaults.standard.set(hapticsEnabled, forKey: Keys.haptics) }
    }
    @Published var rumbleMasterGain: Double {
        didSet { UserDefaults.standard.set(rumbleMasterGain, forKey: Keys.rumbleMasterGain) }
    }
    @Published var hapticFace: Double {
        didSet { UserDefaults.standard.set(hapticFace, forKey: Keys.hapticFace) }
    }
    @Published var hapticDpad: Double {
        didSet { UserDefaults.standard.set(hapticDpad, forKey: Keys.hapticDpad) }
    }
    @Published var hapticShoulder: Double {
        didSet { UserDefaults.standard.set(hapticShoulder, forKey: Keys.hapticShoulder) }
    }
    @Published var hapticStickEdge: Double {
        didSet { UserDefaults.standard.set(hapticStickEdge, forKey: Keys.hapticStickEdge) }
    }
    @Published var hapticSystem: Double {
        didSet { UserDefaults.standard.set(hapticSystem, forKey: Keys.hapticSystem) }
    }
    @Published var microClickAudioEnabled: Bool {
        didSet { UserDefaults.standard.set(microClickAudioEnabled, forKey: Keys.microClick) }
    }

    // MARK: - Visuals, OLED & Editor
    @Published var themeStyle: ControllerThemeStyle {
        didSet { UserDefaults.standard.set(themeStyle.rawValue, forKey: Keys.themeStyle) }
    }
    @Published var buttonOpacity: Double {
        didSet { UserDefaults.standard.set(buttonOpacity, forKey: Keys.opacity) }
    }
    @Published var oledPureBlackMode: Bool {
        didSet { UserDefaults.standard.set(oledPureBlackMode, forKey: Keys.oledPureBlack) }
    }
    @Published var pressGlowEnabled: Bool {
        didSet { UserDefaults.standard.set(pressGlowEnabled, forKey: Keys.pressGlow) }
    }
    @Published var hitboxPadding: Double {
        didSet { UserDefaults.standard.set(hitboxPadding, forKey: Keys.hitboxPadding) }
    }
    @Published var snapToGrid: Bool {
        didSet { UserDefaults.standard.set(snapToGrid, forKey: Keys.snapToGrid) }
    }
    @Published var showSafeAreaGuide: Bool {
        didSet { UserDefaults.standard.set(showSafeAreaGuide, forKey: Keys.showSafeArea) }
    }
    @Published var lockLayout: Bool {
        didSet { UserDefaults.standard.set(lockLayout, forKey: Keys.lockLayout) }
    }
    @Published var autoHideIdleUI: Bool {
        didSet { UserDefaults.standard.set(autoHideIdleUI, forKey: Keys.autoHideIdle) }
    }
    @Published var keepScreenAwake: Bool {
        didSet { UserDefaults.standard.set(keepScreenAwake, forKey: Keys.keepAwake) }
    }
    @Published var showLiveHud: Bool {
        didSet { UserDefaults.standard.set(showLiveHud, forKey: Keys.showLiveHud) }
    }
    @Published var showUtilityRowOnCanvas: Bool {
        didSet { UserDefaults.standard.set(showUtilityRowOnCanvas, forKey: Keys.showUtilityRow) }
    }

    // MARK: - Localization, Onboarding, Profiles, Hosts & Combos
    @Published var appLanguage: AppLanguage {
        didSet { UserDefaults.standard.set(appLanguage.rawValue, forKey: Keys.language) }
    }
    @Published var hasCompletedOnboarding: Bool {
        didSet { UserDefaults.standard.set(hasCompletedOnboarding, forKey: Keys.onboardingDone) }
    }
    @Published var profiles: [LayoutProfile] {
        didSet { persistCodable(profiles, forKey: Keys.profiles) }
    }
    @Published var activeProfileId: String {
        didSet { UserDefaults.standard.set(activeProfileId, forKey: Keys.activeProfileId) }
    }
    @Published var savedHosts: [SavedHost] {
        didSet { persistCodable(savedHosts, forKey: Keys.savedHosts) }
    }
    @Published var recentHosts: [String] {
        didSet { UserDefaults.standard.set(recentHosts, forKey: Keys.recentHosts) }
    }
    @Published var customCombos: [CustomComboButton] {
        didSet { persistCodable(customCombos, forKey: Keys.combos) }
    }

    // MARK: - Editor Undo / Redo Stack
    @Published private(set) var undoStack: [[String: ControlTransform]] = []
    @Published private(set) var redoStack: [[String: ControlTransform]] = []

    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }

    init() {
        let ud = UserDefaults.standard
        self.leftStickCurve = Self.loadCodable(StickCurveSettings.self, forKey: Keys.leftCurve) ?? StickCurveSettings()
        self.rightStickCurve = Self.loadCodable(StickCurveSettings.self, forKey: Keys.rightCurve) ?? StickCurveSettings()
        self.stickPositionMode = StickPositionMode(rawValue: ud.string(forKey: Keys.stickPositionMode) ?? "") ?? .fixed
        self.triggerInputMode = TriggerInputMode(rawValue: ud.string(forKey: Keys.triggerInputMode) ?? "") ?? .digital
        self.trackpadSensitivity = ud.object(forKey: Keys.trackpadSens) as? Double ?? 1.6
        self.trackpadInertiaEnabled = ud.object(forKey: Keys.trackpadInertia) as? Bool ?? true
        let rate = ud.object(forKey: Keys.pollingRate) as? Int ?? 60
        self.pollingRateHz = [60, 100, 120].contains(rate) ? rate : 60
        self.swapABXY = ud.object(forKey: Keys.swapABXY) as? Bool ?? false

        self.gyroMode = GyroMode(rawValue: ud.string(forKey: Keys.gyroMode) ?? "") ?? .off
        self.gyroSensitivity = ud.object(forKey: Keys.gyroSens) as? Double ?? 1.0
        self.steeringMaxAngleDeg = ud.object(forKey: Keys.steeringAngle) as? Double ?? 55.0
        self.physicalPassthroughEnabled = ud.object(forKey: Keys.physicalPassthrough) as? Bool ?? true

        self.hapticsEnabled = ud.object(forKey: Keys.haptics) as? Bool ?? true
        self.rumbleMasterGain = ud.object(forKey: Keys.rumbleMasterGain) as? Double ?? 0.85
        self.hapticFace = ud.object(forKey: Keys.hapticFace) as? Double ?? 0.70
        self.hapticDpad = ud.object(forKey: Keys.hapticDpad) as? Double ?? 0.65
        self.hapticShoulder = ud.object(forKey: Keys.hapticShoulder) as? Double ?? 0.85
        self.hapticStickEdge = ud.object(forKey: Keys.hapticStickEdge) as? Double ?? 0.45
        self.hapticSystem = ud.object(forKey: Keys.hapticSystem) as? Double ?? 0.55
        self.microClickAudioEnabled = ud.object(forKey: Keys.microClick) as? Bool ?? false

        self.themeStyle = ControllerThemeStyle(rawValue: ud.string(forKey: Keys.themeStyle) ?? "") ?? .stealthCircle
        self.buttonOpacity = ud.object(forKey: Keys.opacity) as? Double ?? 0.88
        self.oledPureBlackMode = ud.object(forKey: Keys.oledPureBlack) as? Bool ?? true
        self.pressGlowEnabled = ud.object(forKey: Keys.pressGlow) as? Bool ?? true
        self.hitboxPadding = ud.object(forKey: Keys.hitboxPadding) as? Double ?? 4.0
        self.snapToGrid = ud.object(forKey: Keys.snapToGrid) as? Bool ?? true
        self.showSafeAreaGuide = ud.object(forKey: Keys.showSafeArea) as? Bool ?? true
        self.lockLayout = ud.object(forKey: Keys.lockLayout) as? Bool ?? false
        self.autoHideIdleUI = ud.object(forKey: Keys.autoHideIdle) as? Bool ?? false
        self.keepScreenAwake = ud.object(forKey: Keys.keepAwake) as? Bool ?? true
        self.showLiveHud = ud.object(forKey: Keys.showLiveHud) as? Bool ?? true
        self.showUtilityRowOnCanvas = ud.object(forKey: Keys.showUtilityRow) as? Bool ?? false

        self.appLanguage = AppLanguage(rawValue: ud.string(forKey: Keys.language) ?? "") ?? .vi
        self.hasCompletedOnboarding = ud.object(forKey: Keys.onboardingDone) as? Bool ?? false

        let loadedProfiles = Self.loadCodable([LayoutProfile].self, forKey: Keys.profiles)
        let initialProfiles: [LayoutProfile]
        if let loadedProfiles, !loadedProfiles.isEmpty {
            initialProfiles = loadedProfiles
        } else {
            initialProfiles = [
                LayoutProfile(id: "default", name: "Default", transforms: [:]),
                LayoutProfile(id: "claw", name: "4-Finger Claw", transforms: Self.presetTransforms(.claw)),
                LayoutProfile(id: "fps", name: "FPS Stealth", transforms: Self.presetTransforms(.fps))
            ]
        }
        self.profiles = initialProfiles

        let storedActiveId = ud.string(forKey: Keys.activeProfileId)
        if let storedActiveId, initialProfiles.contains(where: { $0.id == storedActiveId }) {
            self.activeProfileId = storedActiveId
        } else {
            self.activeProfileId = initialProfiles[0].id
        }

        self.savedHosts = Self.loadCodable([SavedHost].self, forKey: Keys.savedHosts) ?? []
        self.recentHosts = ud.stringArray(forKey: Keys.recentHosts) ?? []
        self.customCombos = Self.loadCodable([CustomComboButton].self, forKey: Keys.combos) ?? []
    }

    // MARK: - Localization Helper
    func t(_ en: String, _ vi: String) -> String {
        appLanguage == .vi ? vi : en
    }

    // MARK: - Haptic Group Lookup
    func hapticIntensity(for group: HapticGroup) -> Double {
        switch group {
        case .face: return hapticFace
        case .dpad: return hapticDpad
        case .shoulder: return hapticShoulder
        case .stickEdge: return hapticStickEdge
        case .system: return hapticSystem
        }
    }

    // MARK: - Active Profile & Transform Management
    var activeProfileIndex: Int {
        profiles.firstIndex(where: { $0.id == activeProfileId }) ?? 0
    }

    var activeProfile: LayoutProfile {
        get { profiles[activeProfileIndex] }
        set { profiles[activeProfileIndex] = newValue }
    }

    var activeLayout: [String: ControlTransform] {
        get { profiles[activeProfileIndex].transforms }
        set { profiles[activeProfileIndex].transforms = newValue }
    }

    func selectProfile(id: String) {
        guard profiles.contains(where: { $0.id == id }) else { return }
        activeProfileId = id
        undoStack.removeAll()
        redoStack.removeAll()
    }

    func autoSelectProfileForHost(uuid: String?) {
        guard let uuid, !uuid.isEmpty else { return }
        if let bound = profiles.first(where: { $0.boundHostUuid == uuid }) {
            selectProfile(id: bound.id)
        }
    }

    func createProfile(name: String, copyCurrent: Bool = false) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalName = trimmed.isEmpty ? "Profile \(profiles.count + 1)" : trimmed
        let newProfile = LayoutProfile(
            id: UUID().uuidString,
            name: finalName,
            transforms: copyCurrent ? activeLayout : [:]
        )
        profiles.append(newProfile)
        selectProfile(id: newProfile.id)
    }

    func renameActiveProfile(to newName: String) {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        profiles[activeProfileIndex].name = trimmed
    }

    func deleteProfile(id: String) {
        guard profiles.count > 1 else { return }
        profiles.removeAll { $0.id == id }
        if activeProfileId == id {
            activeProfileId = profiles[0].id
        }
    }

    func bindActiveProfile(toHostUuid uuid: String?) {
        profiles[activeProfileIndex].boundHostUuid = uuid
    }

    func pushUndoSnapshot() {
        undoStack.append(activeLayout)
        if undoStack.count > 25 {
            undoStack.removeFirst()
        }
        redoStack.removeAll()
    }

    func undo() {
        guard let prev = undoStack.popLast() else { return }
        redoStack.append(activeLayout)
        activeLayout = prev
    }

    func redo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(activeLayout)
        activeLayout = next
    }

    func transform(for id: String) -> ControlTransform {
        activeLayout[id] ?? ControlTransform()
    }

    func updateOffset(for id: String, dx: Double, dy: Double) {
        var finalDx = min(max(dx, -0.48), 0.48)
        var finalDy = min(max(dy, -0.48), 0.48)
        if snapToGrid {
            let step = 0.01
            finalDx = (finalDx / step).rounded() * step
            finalDy = (finalDy / step).rounded() * step
        }
        var map = activeLayout
        var t = map[id] ?? ControlTransform()
        t.dx = finalDx
        t.dy = finalDy
        map[id] = t
        activeLayout = map
    }

    func adjustScale(for id: String, delta: Double) {
        pushUndoSnapshot()
        var map = activeLayout
        var t = map[id] ?? ControlTransform()
        t.scale = min(max(((t.scale + delta) * 100.0).rounded() / 100.0, 0.70), 1.40)
        map[id] = t
        activeLayout = map
    }

    func toggleHidden(for id: String) {
        pushUndoSnapshot()
        var map = activeLayout
        var t = map[id] ?? ControlTransform()
        t.hidden.toggle()
        map[id] = t
        activeLayout = map
    }

    func resetControl(_ id: String) {
        pushUndoSnapshot()
        var map = activeLayout
        map.removeValue(forKey: id)
        activeLayout = map
    }

    func resetAllLayouts() {
        pushUndoSnapshot()
        activeLayout = [:]
    }

    /// Mirrors left-side transforms onto corresponding right-side controls (and vice versa).
    func mirrorActiveLayout() {
        pushUndoSnapshot()
        let pairs: [(String, String)] = [
            (BuiltInControlID.lt, BuiltInControlID.rt),
            (BuiltInControlID.lb, BuiltInControlID.rb),
            (BuiltInControlID.l3, BuiltInControlID.r3),
            (BuiltInControlID.leftStick, BuiltInControlID.rightStick)
        ]
        var map = activeLayout
        for (leftId, rightId) in pairs {
            if let lt = map[leftId] {
                map[rightId] = ControlTransform(dx: -lt.dx, dy: lt.dy, scale: lt.scale, hidden: lt.hidden)
            }
        }
        activeLayout = map
    }

    func applyPreset(_ preset: LayoutPreset) {
        pushUndoSnapshot()
        activeLayout = Self.presetTransforms(preset)
    }

    static func presetTransforms(_ preset: LayoutPreset) -> [String: ControlTransform] {
        switch preset {
        case .standard:
            return [:]
        case .claw:
            return [
                BuiltInControlID.lt: ControlTransform(dx: 0.01, dy: 0.01, scale: 1.12),
                BuiltInControlID.lb: ControlTransform(dx: 0.14, dy: -0.09, scale: 1.04),
                BuiltInControlID.rt: ControlTransform(dx: -0.01, dy: 0.01, scale: 1.12),
                BuiltInControlID.rb: ControlTransform(dx: -0.14, dy: -0.09, scale: 1.04),
                BuiltInControlID.leftStick: ControlTransform(dx: 0.01, dy: 0.03, scale: 1.05),
                BuiltInControlID.rightStick: ControlTransform(dx: 0.0, dy: 0.03, scale: 1.05)
            ]
        case .compact:
            return [
                BuiltInControlID.lt: ControlTransform(dx: 0.0, dy: 0.0, scale: 0.88),
                BuiltInControlID.lb: ControlTransform(dx: 0.0, dy: -0.02, scale: 0.88),
                BuiltInControlID.rt: ControlTransform(dx: 0.0, dy: 0.0, scale: 0.88),
                BuiltInControlID.rb: ControlTransform(dx: 0.0, dy: -0.02, scale: 0.88),
                BuiltInControlID.leftStick: ControlTransform(dx: 0.02, dy: 0.02, scale: 0.90),
                BuiltInControlID.rightStick: ControlTransform(dx: -0.02, dy: 0.02, scale: 0.90)
            ]
        case .fps:
            return [
                BuiltInControlID.lt: ControlTransform(dx: 0.01, dy: 0.02, scale: 1.18),
                BuiltInControlID.rt: ControlTransform(dx: -0.01, dy: 0.02, scale: 1.18),
                BuiltInControlID.lb: ControlTransform(dx: 0.14, dy: -0.08, scale: 0.95),
                BuiltInControlID.rb: ControlTransform(dx: -0.14, dy: -0.08, scale: 0.95),
                BuiltInControlID.rightStick: ControlTransform(dx: -0.02, dy: 0.02, scale: 1.15),
                BuiltInControlID.l3: ControlTransform(dx: -0.08, dy: 0.04, scale: 0.95),
                BuiltInControlID.r3: ControlTransform(dx: 0.08, dy: 0.04, scale: 0.95)
            ]
        case .actionRpg:
            return [
                BuiltInControlID.a: ControlTransform(dx: 0.0, dy: 0.01, scale: 1.12),
                BuiltInControlID.b: ControlTransform(dx: 0.01, dy: 0.0, scale: 1.12),
                BuiltInControlID.x: ControlTransform(dx: -0.01, dy: 0.0, scale: 1.12),
                BuiltInControlID.y: ControlTransform(dx: 0.0, dy: -0.01, scale: 1.12),
                BuiltInControlID.rt: ControlTransform(dx: -0.01, dy: 0.02, scale: 1.12),
                BuiltInControlID.rb: ControlTransform(dx: -0.13, dy: -0.08, scale: 1.05)
            ]
        case .racing:
            return [
                BuiltInControlID.lt: ControlTransform(dx: 0.02, dy: 0.14, scale: 1.25),
                BuiltInControlID.rt: ControlTransform(dx: -0.02, dy: 0.14, scale: 1.25),
                BuiltInControlID.leftStick: ControlTransform(dx: 0.02, dy: 0.04, scale: 1.15),
                BuiltInControlID.rightStick: ControlTransform(dx: 0.0, dy: 0.0, scale: 0.80, hidden: true),
                BuiltInControlID.l3: ControlTransform(dx: 0.0, dy: 0.0, scale: 1.0, hidden: true),
                BuiltInControlID.r3: ControlTransform(dx: 0.0, dy: 0.0, scale: 1.0, hidden: true)
            ]
        case .fighting:
            return [
                BuiltInControlID.leftStick: ControlTransform(dx: -0.05, dy: 0.06, scale: 0.85, hidden: true),
                BuiltInControlID.dpadUp: ControlTransform(dx: -0.10, dy: -0.02, scale: 1.18),
                BuiltInControlID.dpadDown: ControlTransform(dx: -0.10, dy: 0.02, scale: 1.18),
                BuiltInControlID.dpadLeft: ControlTransform(dx: -0.12, dy: 0.0, scale: 1.18),
                BuiltInControlID.dpadRight: ControlTransform(dx: -0.08, dy: 0.0, scale: 1.18),
                BuiltInControlID.a: ControlTransform(dx: 0.0, dy: 0.0, scale: 1.18),
                BuiltInControlID.b: ControlTransform(dx: 0.01, dy: 0.0, scale: 1.18),
                BuiltInControlID.x: ControlTransform(dx: -0.01, dy: 0.0, scale: 1.18),
                BuiltInControlID.y: ControlTransform(dx: 0.0, dy: 0.0, scale: 1.18),
                BuiltInControlID.rightStick: ControlTransform(dx: 0.0, dy: 0.0, scale: 0.85, hidden: true)
            ]
        case .leftHanded:
            return [
                BuiltInControlID.leftStick: ControlTransform(dx: 0.44, dy: 0.02, scale: 1.0),
                BuiltInControlID.rightStick: ControlTransform(dx: -0.44, dy: 0.02, scale: 1.0)
            ]
        case .minimal:
            return [
                BuiltInControlID.dpadUp: ControlTransform(dx: 0, dy: 0, scale: 0.9, hidden: true),
                BuiltInControlID.dpadDown: ControlTransform(dx: 0, dy: 0, scale: 0.9, hidden: true),
                BuiltInControlID.dpadLeft: ControlTransform(dx: 0, dy: 0, scale: 0.9, hidden: true),
                BuiltInControlID.dpadRight: ControlTransform(dx: 0, dy: 0, scale: 0.9, hidden: true),
                BuiltInControlID.l3: ControlTransform(dx: 0, dy: 0, scale: 0.88),
                BuiltInControlID.r3: ControlTransform(dx: 0, dy: 0, scale: 0.88)
            ]
        }
    }

    // MARK: - Profile JSON Import / Export
    func exportActiveProfileJSON() -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(activeProfile),
              let json = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return json
    }

    @discardableResult
    func importProfileJSON(_ json: String) -> Bool {
        guard let data = json.data(using: .utf8),
              var decoded = try? JSONDecoder().decode(LayoutProfile.self, from: data) else {
            return false
        }
        decoded.id = UUID().uuidString
        profiles.append(decoded)
        selectProfile(id: decoded.id)
        return true
    }

    // MARK: - Combos
    func addCombo(_ combo: CustomComboButton) {
        customCombos.append(combo)
    }

    func removeCombo(id: String) {
        customCombos.removeAll { $0.id == id }
        for idx in 0..<profiles.count {
            profiles[idx].transforms.removeValue(forKey: "combo_\(id)")
        }
    }

    // MARK: - Saved Hosts (UUID-based DHCP resilience)
    func recordSavedHost(uuid: String?, name: String, host: String, port: UInt16, token: UInt32 = 0, version: String = "") {
        let cleanHost = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanHost.isEmpty else { return }
        recordRecentHost("\(cleanHost):\(port)")

        let key = (uuid != nil && !uuid!.isEmpty) ? uuid! : "\(cleanHost):\(port)"
        var list = savedHosts
        if let idx = list.firstIndex(where: { $0.id == key || ($0.lastHost == cleanHost && $0.port == port) }) {
            list[idx].name = name.isEmpty ? list[idx].name : name
            list[idx].lastHost = cleanHost
            list[idx].port = port
            if token != 0 { list[idx].sessionToken = token }
            if !version.isEmpty { list[idx].lastVersion = version }
            list[idx].lastConnectedAt = Date().timeIntervalSince1970
        } else {
            list.insert(
                SavedHost(
                    id: key,
                    name: name.isEmpty ? cleanHost : name,
                    lastHost: cleanHost,
                    port: port,
                    sessionToken: token,
                    lastVersion: version
                ),
                at: 0
            )
        }
        if list.count > 8 {
            list = Array(list.prefix(8))
        }
        savedHosts = list
    }

    func removeSavedHost(id: String) {
        savedHosts.removeAll { $0.id == id }
    }

    func isKnownHost(uuid: String?) -> Bool {
        guard let uuid, !uuid.isEmpty else { return false }
        return savedHosts.contains { $0.id == uuid }
    }

    func recordRecentHost(_ hostPort: String) {
        let cleaned = hostPort.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }
        var list = recentHosts.filter { $0 != cleaned }
        list.insert(cleaned, at: 0)
        if list.count > 4 {
            list = Array(list.prefix(4))
        }
        recentHosts = list
    }

    private func persistCodable<T: Encodable>(_ value: T, forKey key: String) {
        if let data = try? JSONEncoder().encode(value) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    private static func loadCodable<T: Decodable>(_ type: T.Type, forKey key: String) -> T? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }
}
