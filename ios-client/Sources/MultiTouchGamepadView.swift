import SwiftUI
import UIKit
import QuartzCore

/// SwiftUI bridge for the native 10-finger UIKit multi-touch controller & trackpad surface.
struct MultiTouchGamepadRepresentable: UIViewRepresentable {
    let client: UDPGamepadClient
    @ObservedObject var settings: ControllerSettings
    let haptics: CoreHapticsManager
    @ObservedObject var gyroManager: GyroAndHardwareManager
    @Binding var isMouseMode: Bool
    @Binding var isEditingLayout: Bool
    @Binding var selectedControlId: String?

    func makeUIView(context: Context) -> MultiTouchGamepadUIView {
        let view = MultiTouchGamepadUIView(client: client, settings: settings, haptics: haptics, gyroManager: gyroManager)
        view.onToggleMouseMode = { [self] in
            DispatchQueue.main.async {
                self.isMouseMode.toggle()
                self.client.state.setMouseMode(self.isMouseMode)
                self.client.sendImmediate()
                self.gyroManager.updateMotionTracking(isInController: true, isMouseMode: self.isMouseMode)
            }
        }
        view.onSelectControl = { [self] id in
            DispatchQueue.main.async {
                self.selectedControlId = id
            }
        }
        return view
    }

    func updateUIView(_ uiView: MultiTouchGamepadUIView, context: Context) {
        uiView.isMouseMode = isMouseMode
        uiView.isEditingLayout = isEditingLayout
        uiView.selectedControlId = selectedControlId
        uiView.applySettingsSnapshot()
    }
}

private struct ControlZone {
    let id: String
    let label: String
    let rect: CGRect
    let isCircle: Bool
    let button: GamepadButtons?
    let isLT: Bool
    let isRT: Bool
    let isMouseAction: MouseAction?
    let combo: CustomComboButton?
    let hapticGroup: HapticGroup

    enum MouseAction {
        case toggleMode
        case esc
        case lmb
        case rmb
    }
}

/// High-frequency UIKit multi-touch surface supporting:
/// - Stealth Matte & Hardware Caps themes + OLED Pure Black
/// - Fixed / Floating / Dynamic analog sticks with per-stick Response Curve Editor
/// - Digital & Analog Slide (0..255) LT/RT triggers
/// - Press / Hold / Toggle / Custom-Hz Turbo combo buttons
/// - Trackpad with inertia flick, tap-to-click, and 2-finger scroll
/// - Per-control Layout Editor with Snap-to-Grid & Safe Area guide
final class MultiTouchGamepadUIView: UIView {
    private let client: UDPGamepadClient
    private let settings: ControllerSettings
    private let haptics: CoreHapticsManager
    private let gyroManager: GyroAndHardwareManager

    var onToggleMouseMode: (() -> Void)?
    var onSelectControl: ((String?) -> Void)?

    var isMouseMode: Bool = false {
        didSet {
            if oldValue != isMouseMode {
                resetActiveTouches()
                rebuildGeometry()
                setNeedsDisplay()
            }
        }
    }

    var isEditingLayout: Bool = false {
        didSet {
            if oldValue != isEditingLayout {
                resetActiveTouches()
                rebuildGeometry()
                setNeedsDisplay()
            }
        }
    }

    var selectedControlId: String? = nil {
        didSet {
            if oldValue != selectedControlId {
                setNeedsDisplay()
            }
        }
    }

    // Geometry cache
    private var controlZones: [ControlZone] = []
    private var leftStickBaseCenter: CGPoint = .zero
    private var leftStickRadius: CGFloat = 58
    private var rightStickBaseCenter: CGPoint = .zero
    private var rightStickRadius: CGFloat = 58
    private var trackpadRect: CGRect = .zero

    // Active stick state (supports Fixed / Floating / Dynamic)
    private var leftStickTouch: UITouch?
    private var leftStickOrigin: CGPoint = .zero
    private var leftStickKnob: CGPoint = .zero
    private var leftStickHitEdge: Bool = false

    private var rightStickTouch: UITouch?
    private var rightStickOrigin: CGPoint = .zero
    private var rightStickKnob: CGPoint = .zero
    private var rightStickHitEdge: Bool = false

    // Active buttons & analog triggers
    private var buttonTouches: [ObjectIdentifier: String] = [:]
    private var pressedControlIds: Set<String> = []
    private var analogLTValue: UInt8 = 0
    private var analogRTValue: UInt8 = 0
    private var ltTouch: UITouch?
    private var rtTouch: UITouch?

    // Combos (Toggle & Turbo)
    private var toggledComboIds: Set<String> = []
    private var heldComboIds: Set<String> = []
    private var pulseComboIds: Set<String> = []
    private var displayLink: CADisplayLink?
    private var lastFrameTimestamp: CFTimeInterval = 0

    // Trackpad state (1-finger move + tap-to-click + inertia, 2-finger scroll)
    private var trackpadTouches: [UITouch] = []
    private var trackpadLastPoints: [ObjectIdentifier: CGPoint] = [:]
    private var trackpadDownTime: TimeInterval = 0
    private var trackpadMovedDistance: CGFloat = 0
    private var trackpadVelocity: CGPoint = .zero

    // Layout editor dragging
    private var editingTouch: UITouch?
    private var editingStartPoint: CGPoint = .zero
    private var editingInitialTransform: ControlTransform = ControlTransform()

    // Visual palette (Nvirya Stealth Violet)
    private let nvViolet = UIColor(red: 0.486, green: 0.361, blue: 1.0, alpha: 1.0)
    private let stealthFill = UIColor(red: 0.115, green: 0.115, blue: 0.135, alpha: 1.0)
    private let stealthBorder = UIColor(white: 1.0, alpha: 0.11)
    private let stealthText = UIColor(white: 0.84, alpha: 1.0)

    init(client: UDPGamepadClient, settings: ControllerSettings, haptics: CoreHapticsManager, gyroManager: GyroAndHardwareManager) {
        self.client = client
        self.settings = settings
        self.haptics = haptics
        self.gyroManager = gyroManager
        super.init(frame: .zero)
        isMultipleTouchEnabled = true
        isOpaque = true
        backgroundColor = .black
        startDisplayLink()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    deinit {
        displayLink?.invalidate()
    }

    private func startDisplayLink() {
        let link = CADisplayLink(target: self, selector: #selector(handleFrameTick(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
        link.add(to: .main, forMode: .common)
        self.displayLink = link
    }

    @objc private func handleFrameTick(_ link: CADisplayLink) {
        let now = link.timestamp
        let dt = lastFrameTimestamp == 0 ? (1.0 / 60.0) : min(max(now - lastFrameTimestamp, 0.004), 0.05)
        lastFrameTimestamp = now

        // Trackpad inertia flick
        if isMouseMode && settings.trackpadInertiaEnabled && trackpadTouches.isEmpty {
            let speed = hypot(trackpadVelocity.x, trackpadVelocity.y)
            if speed > 1.2 {
                let dx = Int32((trackpadVelocity.x * CGFloat(dt) * 60.0).rounded())
                let dy = Int32((trackpadVelocity.y * CGFloat(dt) * 60.0).rounded())
                if dx != 0 || dy != 0 {
                    client.state.addMouseDelta(dx: dx, dy: dy)
                }
                trackpadVelocity.x *= 0.86
                trackpadVelocity.y *= 0.86
            } else {
                trackpadVelocity = .zero
            }
        }

        // Turbo combo pulse evaluation
        let hasActiveTurbo = heldComboIds.contains { cid in
            settings.customCombos.first(where: { $0.id == cid })?.mode == .turbo
        }
        if hasActiveTurbo && !isMouseMode && !isEditingLayout {
            recomputeDigitalGamepadState(now: now)
        }
    }

    func applySettingsSnapshot() {
        backgroundColor = settings.oledPureBlackMode ? .black : UIColor(red: 0.035, green: 0.035, blue: 0.045, alpha: 1.0)
        rebuildGeometry()
        setNeedsDisplay()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        rebuildGeometry()
        setNeedsDisplay()
    }

    private func resetActiveTouches() {
        leftStickTouch = nil
        rightStickTouch = nil
        leftStickKnob = leftStickBaseCenter
        rightStickKnob = rightStickBaseCenter
        leftStickOrigin = leftStickBaseCenter
        rightStickOrigin = rightStickBaseCenter
        buttonTouches.removeAll()
        pressedControlIds.removeAll()
        heldComboIds.removeAll()
        pulseComboIds.removeAll()
        ltTouch = nil
        rtTouch = nil
        analogLTValue = 0
        analogRTValue = 0
        gyroManager.isGyroTriggerHeld = false
        trackpadTouches.removeAll()
        trackpadLastPoints.removeAll()
        trackpadVelocity = .zero
        editingTouch = nil
        client.state.resetAll()
    }

    // MARK: - Geometry Layout

    private func applyTransform(_ baseRect: CGRect, id: String) -> CGRect {
        let t = settings.transform(for: id)
        let w = baseRect.width * CGFloat(t.scale)
        let h = baseRect.height * CGFloat(t.scale)
        let cx = baseRect.midX + CGFloat(t.dx) * bounds.width
        let cy = baseRect.midY + CGFloat(t.dy) * bounds.height
        return CGRect(x: cx - w / 2, y: cy - h / 2, width: w, height: h)
    }

    private func rebuildGeometry() {
        guard bounds.width > 100, bounds.height > 100 else { return }
        let safe = safeAreaInsets
        let usable = bounds.inset(by: UIEdgeInsets(
            top: max(safe.top, 8),
            left: max(safe.left, 16),
            bottom: max(safe.bottom, 8),
            right: max(safe.right, 16)
        ))
        let w = usable.width
        let h = usable.height
        let unit = min(h / 7.2, 58)
        let isStealth = (settings.themeStyle == .stealthCircle)

        var zones: [ControlZone] = []

        func appendZone(_ zone: ControlZone) {
            let t = settings.transform(for: zone.id)
            if t.hidden && !isEditingLayout { return }
            zones.append(zone)
        }

        if isMouseMode {
            // Virtual Mouse Mode: Left scroll stick + Right trackpad + ESC / LMB / RMB / PAD
            let lsRect = applyTransform(
                CGRect(x: usable.minX + w * 0.06, y: usable.minY + h * 0.44, width: unit * 2.35, height: unit * 2.35),
                id: BuiltInControlID.leftStick
            )
            leftStickBaseCenter = CGPoint(x: lsRect.midX, y: lsRect.midY)
            leftStickRadius = lsRect.width * 0.46
            if leftStickTouch == nil {
                leftStickOrigin = leftStickBaseCenter
                leftStickKnob = leftStickBaseCenter
            }

            let tpBase = CGRect(x: usable.minX + w * 0.34, y: usable.minY + h * 0.16, width: w * 0.62, height: h * 0.62)
            trackpadRect = applyTransform(tpBase, id: BuiltInControlID.trackpad)

            let btnW = unit * 1.9
            let btnH = unit * 0.92
            appendZone(ControlZone(
                id: BuiltInControlID.mouseEsc, label: "ESC",
                rect: applyTransform(CGRect(x: usable.minX + w * 0.04, y: usable.minY + h * 0.10, width: btnW, height: btnH), id: BuiltInControlID.mouseEsc),
                isCircle: false, button: nil, isLT: false, isRT: false, isMouseAction: .esc, combo: nil, hapticGroup: .system
            ))
            appendZone(ControlZone(
                id: BuiltInControlID.mouseLmb, label: "LMB",
                rect: applyTransform(CGRect(x: usable.minX + w * 0.34, y: usable.minY + h * 0.82, width: w * 0.29, height: btnH), id: BuiltInControlID.mouseLmb),
                isCircle: false, button: nil, isLT: false, isRT: false, isMouseAction: .lmb, combo: nil, hapticGroup: .face
            ))
            appendZone(ControlZone(
                id: BuiltInControlID.mouseRmb, label: "RMB",
                rect: applyTransform(CGRect(x: usable.minX + w * 0.66, y: usable.minY + h * 0.82, width: w * 0.29, height: btnH), id: BuiltInControlID.mouseRmb),
                isCircle: false, button: nil, isLT: false, isRT: false, isMouseAction: .rmb, combo: nil, hapticGroup: .face
            ))
        } else {
            // Gamepad Mode — Stealth Matte / Hardware Caps
            let shoulderSize = isStealth ? CGSize(width: unit * 1.38, height: unit * 1.38) : CGSize(width: unit * 1.85, height: unit * 0.92)
            let ltBase = CGRect(x: usable.minX + w * 0.03, y: usable.minY + h * 0.14, width: shoulderSize.width, height: shoulderSize.height)
            let lbBase = isStealth
                ? CGRect(x: usable.minX + w * 0.16, y: usable.minY + h * 0.17, width: unit * 1.32, height: unit * 1.32)
                : CGRect(x: usable.minX + w * 0.03, y: usable.minY + h * 0.33, width: shoulderSize.width, height: shoulderSize.height)
            let rtBase = CGRect(x: usable.maxX - w * 0.03 - shoulderSize.width, y: usable.minY + h * 0.14, width: shoulderSize.width, height: shoulderSize.height)
            let rbBase = isStealth
                ? CGRect(x: usable.maxX - w * 0.16 - unit * 1.32, y: usable.minY + h * 0.17, width: unit * 1.32, height: unit * 1.32)
                : CGRect(x: usable.maxX - w * 0.03 - shoulderSize.width, y: usable.minY + h * 0.33, width: shoulderSize.width, height: shoulderSize.height)

            appendZone(ControlZone(id: BuiltInControlID.lt, label: "LT", rect: applyTransform(ltBase, id: BuiltInControlID.lt), isCircle: isStealth, button: nil, isLT: true, isRT: false, isMouseAction: nil, combo: nil, hapticGroup: .shoulder))
            appendZone(ControlZone(id: BuiltInControlID.lb, label: "LB", rect: applyTransform(lbBase, id: BuiltInControlID.lb), isCircle: isStealth, button: .lb, isLT: false, isRT: false, isMouseAction: nil, combo: nil, hapticGroup: .shoulder))
            appendZone(ControlZone(id: BuiltInControlID.rt, label: "RT", rect: applyTransform(rtBase, id: BuiltInControlID.rt), isCircle: isStealth, button: nil, isLT: false, isRT: true, isMouseAction: nil, combo: nil, hapticGroup: .shoulder))
            appendZone(ControlZone(id: BuiltInControlID.rb, label: "RB", rect: applyTransform(rbBase, id: BuiltInControlID.rb), isCircle: isStealth, button: .rb, isLT: false, isRT: false, isMouseAction: nil, combo: nil, hapticGroup: .shoulder))

            // L3 / R3 center-flank stealth buttons
            let smallDia = unit * 0.86
            appendZone(ControlZone(id: BuiltInControlID.l3, label: "L3", rect: applyTransform(CGRect(x: usable.midX - unit * 1.65, y: usable.minY + h * 0.28, width: smallDia, height: smallDia), id: BuiltInControlID.l3), isCircle: true, button: .l3, isLT: false, isRT: false, isMouseAction: nil, combo: nil, hapticGroup: .system))
            appendZone(ControlZone(id: BuiltInControlID.r3, label: "R3", rect: applyTransform(CGRect(x: usable.midX + unit * 0.79, y: usable.minY + h * 0.28, width: smallDia, height: smallDia), id: BuiltInControlID.r3), isCircle: true, button: .r3, isLT: false, isRT: false, isMouseAction: nil, combo: nil, hapticGroup: .system))

            // Optional utility row (SELECT / MODE / START / MOUSE)
            if settings.showUtilityRowOnCanvas || isEditingLayout {
                let utilW = unit * 1.15
                let utilH = unit * 0.64
                let utilY = usable.minY + h * 0.56
                appendZone(ControlZone(id: BuiltInControlID.select, label: "≡", rect: applyTransform(CGRect(x: usable.midX - utilW * 1.65, y: utilY, width: utilW, height: utilH), id: BuiltInControlID.select), isCircle: isStealth, button: .select, isLT: false, isRT: false, isMouseAction: nil, combo: nil, hapticGroup: .system))
                appendZone(ControlZone(id: BuiltInControlID.mode, label: "MODE", rect: applyTransform(CGRect(x: usable.midX - utilW * 0.50, y: utilY, width: utilW, height: utilH), id: BuiltInControlID.mode), isCircle: false, button: .mode, isLT: false, isRT: false, isMouseAction: nil, combo: nil, hapticGroup: .system))
                appendZone(ControlZone(id: BuiltInControlID.start, label: "▶", rect: applyTransform(CGRect(x: usable.midX + utilW * 0.65, y: utilY, width: utilW, height: utilH), id: BuiltInControlID.start), isCircle: isStealth, button: .start, isLT: false, isRT: false, isMouseAction: nil, combo: nil, hapticGroup: .system))
            }

            // Left Stick
            let stickDia = unit * 2.35
            let lsRect = applyTransform(CGRect(x: usable.minX + w * 0.08, y: usable.minY + h * 0.50, width: stickDia, height: stickDia), id: BuiltInControlID.leftStick)
            leftStickBaseCenter = CGPoint(x: lsRect.midX, y: lsRect.midY)
            leftStickRadius = lsRect.width * 0.48
            if leftStickTouch == nil {
                leftStickOrigin = leftStickBaseCenter
                leftStickKnob = leftStickBaseCenter
            }

            // Right Stick
            let rsRect = applyTransform(CGRect(x: usable.maxX - w * 0.36 - stickDia * 0.5, y: usable.minY + h * 0.56, width: stickDia * 0.92, height: stickDia * 0.92), id: BuiltInControlID.rightStick)
            rightStickBaseCenter = CGPoint(x: rsRect.midX, y: rsRect.midY)
            rightStickRadius = rsRect.width * 0.48
            if rightStickTouch == nil {
                rightStickOrigin = rightStickBaseCenter
                rightStickKnob = rightStickBaseCenter
            }

            // D-Pad (4 individual editable buttons)
            let dpCenter = CGPoint(x: usable.minX + w * 0.33, y: usable.minY + h * 0.72)
            let dpSize = unit * 0.84
            let dpSpread = unit * 0.88
            appendZone(ControlZone(id: BuiltInControlID.dpadUp, label: "▲", rect: applyTransform(CGRect(x: dpCenter.x - dpSize / 2, y: dpCenter.y - dpSpread - dpSize / 2, width: dpSize, height: dpSize), id: BuiltInControlID.dpadUp), isCircle: isStealth, button: .dpadUp, isLT: false, isRT: false, isMouseAction: nil, combo: nil, hapticGroup: .dpad))
            appendZone(ControlZone(id: BuiltInControlID.dpadDown, label: "▼", rect: applyTransform(CGRect(x: dpCenter.x - dpSize / 2, y: dpCenter.y + dpSpread - dpSize / 2, width: dpSize, height: dpSize), id: BuiltInControlID.dpadDown), isCircle: isStealth, button: .dpadDown, isLT: false, isRT: false, isMouseAction: nil, combo: nil, hapticGroup: .dpad))
            appendZone(ControlZone(id: BuiltInControlID.dpadLeft, label: "◀", rect: applyTransform(CGRect(x: dpCenter.x - dpSpread - dpSize / 2, y: dpCenter.y - dpSize / 2, width: dpSize, height: dpSize), id: BuiltInControlID.dpadLeft), isCircle: isStealth, button: .dpadLeft, isLT: false, isRT: false, isMouseAction: nil, combo: nil, hapticGroup: .dpad))
            appendZone(ControlZone(id: BuiltInControlID.dpadRight, label: "▶", rect: applyTransform(CGRect(x: dpCenter.x + dpSpread - dpSize / 2, y: dpCenter.y - dpSize / 2, width: dpSize, height: dpSize), id: BuiltInControlID.dpadRight), isCircle: isStealth, button: .dpadRight, isLT: false, isRT: false, isMouseAction: nil, combo: nil, hapticGroup: .dpad))

            // ABXY Diamond (supports Swap A/B & X/Y for Nintendo layout)
            let faceCenter = CGPoint(x: usable.maxX - w * 0.14, y: usable.minY + h * 0.62)
            let faceDia = unit * 1.12
            let faceSpread = unit * 1.06
            let topLabel = settings.swapABXY ? "X" : "Y"
            let bottomLabel = settings.swapABXY ? "B" : "A"
            let leftLabel = settings.swapABXY ? "Y" : "X"
            let rightLabel = settings.swapABXY ? "A" : "B"

            appendZone(ControlZone(id: BuiltInControlID.y, label: topLabel, rect: applyTransform(CGRect(x: faceCenter.x - faceDia / 2, y: faceCenter.y - faceSpread - faceDia / 2, width: faceDia, height: faceDia), id: BuiltInControlID.y), isCircle: true, button: settings.swapABXY ? .x : .y, isLT: false, isRT: false, isMouseAction: nil, combo: nil, hapticGroup: .face))
            appendZone(ControlZone(id: BuiltInControlID.a, label: bottomLabel, rect: applyTransform(CGRect(x: faceCenter.x - faceDia / 2, y: faceCenter.y + faceSpread - faceDia / 2, width: faceDia, height: faceDia), id: BuiltInControlID.a), isCircle: true, button: settings.swapABXY ? .b : .a, isLT: false, isRT: false, isMouseAction: nil, combo: nil, hapticGroup: .face))
            appendZone(ControlZone(id: BuiltInControlID.x, label: leftLabel, rect: applyTransform(CGRect(x: faceCenter.x - faceSpread - faceDia / 2, y: faceCenter.y - faceDia / 2, width: faceDia, height: faceDia), id: BuiltInControlID.x), isCircle: true, button: settings.swapABXY ? .y : .x, isLT: false, isRT: false, isMouseAction: nil, combo: nil, hapticGroup: .face))
            appendZone(ControlZone(id: BuiltInControlID.b, label: rightLabel, rect: applyTransform(CGRect(x: faceCenter.x + faceSpread - faceDia / 2, y: faceCenter.y - faceDia / 2, width: faceDia, height: faceDia), id: BuiltInControlID.b), isCircle: true, button: settings.swapABXY ? .a : .b, isLT: false, isRT: false, isMouseAction: nil, combo: nil, hapticGroup: .face))

            // Custom Combos / Macros
            for (idx, combo) in settings.customCombos.enumerated() {
                let cx = usable.midX + CGFloat(idx - settings.customCombos.count / 2) * (unit * 1.45)
                let base = CGRect(x: cx - unit * 0.65, y: usable.minY + h * 0.78, width: unit * 1.3, height: unit * 0.76)
                appendZone(ControlZone(id: combo.elementId, label: combo.label, rect: applyTransform(base, id: combo.elementId), isCircle: false, button: nil, isLT: false, isRT: false, isMouseAction: nil, combo: combo, hapticGroup: .face))
            }
        }

        self.controlZones = zones
    }

    // MARK: - Drawing (Stealth Matte / OLED)

    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }

        let bg = settings.oledPureBlackMode ? UIColor.black : UIColor(red: 0.035, green: 0.035, blue: 0.045, alpha: 1.0)
        ctx.setFillColor(bg.cgColor)
        ctx.fill(rect)

        let physicalDim: CGFloat = (gyroManager.isPhysicalControllerConnected && settings.physicalPassthroughEnabled && !isEditingLayout) ? 0.16 : 1.0
        let alpha = CGFloat(settings.buttonOpacity) * physicalDim

        // Editor Safe Area & Grid Guide
        if isEditingLayout {
            drawEditorGuides(ctx: ctx)
        }

        // Sticks or Trackpad
        if isMouseMode {
            drawStick(ctx: ctx, id: BuiltInControlID.leftStick, origin: leftStickOrigin, knob: leftStickKnob, radius: leftStickRadius, label: "SCROLL", active: leftStickTouch != nil, alpha: alpha)
            drawTrackpad(ctx: ctx, alpha: alpha)
        } else {
            if !settings.transform(for: BuiltInControlID.leftStick).hidden || isEditingLayout {
                drawStick(ctx: ctx, id: BuiltInControlID.leftStick, origin: leftStickOrigin, knob: leftStickKnob, radius: leftStickRadius, label: "L", active: leftStickTouch != nil, alpha: alpha)
            }
            if !settings.transform(for: BuiltInControlID.rightStick).hidden || isEditingLayout {
                drawStick(ctx: ctx, id: BuiltInControlID.rightStick, origin: rightStickOrigin, knob: rightStickKnob, radius: rightStickRadius, label: "R", active: rightStickTouch != nil, alpha: alpha)
            }
        }

        // Buttons & Triggers
        for zone in controlZones {
            let isHidden = settings.transform(for: zone.id).hidden
            let zoneAlpha = isHidden ? 0.25 : alpha
            let isPressed = pressedControlIds.contains(zone.id) || (zone.combo != nil && toggledComboIds.contains(zone.combo!.id))
            let isSelected = (isEditingLayout && selectedControlId == zone.id)
            drawControlZone(ctx: ctx, zone: zone, pressed: isPressed, selected: isSelected, alpha: zoneAlpha)
        }
    }

    private func drawEditorGuides(ctx: CGContext) {
        if settings.snapToGrid {
            ctx.saveGState()
            ctx.setStrokeColor(UIColor(white: 1.0, alpha: 0.045).cgColor)
            ctx.setLineWidth(0.5)
            let stepX = bounds.width * 0.04
            let stepY = bounds.height * 0.08
            var x: CGFloat = stepX
            while x < bounds.width {
                ctx.move(to: CGPoint(x: x, y: 0))
                ctx.addLine(to: CGPoint(x: x, y: bounds.height))
                x += stepX
            }
            var y: CGFloat = stepY
            while y < bounds.height {
                ctx.move(to: CGPoint(x: 0, y: y))
                ctx.addLine(to: CGPoint(x: bounds.width, y: y))
                y += stepY
            }
            ctx.strokePath()
            ctx.restoreGState()
        }

        if settings.showSafeAreaGuide {
            let safeRect = bounds.inset(by: safeAreaInsets).insetBy(dx: 4, dy: 4)
            ctx.saveGState()
            ctx.setStrokeColor(nvViolet.withAlphaComponent(0.35).cgColor)
            ctx.setLineWidth(1.2)
            ctx.setLineDash(phase: 0, lengths: [6, 5])
            ctx.stroke(safeRect)
            ctx.restoreGState()
        }
    }

    private func drawStick(ctx: CGContext, id: String, origin: CGPoint, knob: CGPoint, radius: CGFloat, label: String, active: Bool, alpha: CGFloat) {
        let isSelected = (isEditingLayout && selectedControlId == id)
        let baseRect = CGRect(x: origin.x - radius, y: origin.y - radius, width: radius * 2, height: radius * 2)

        ctx.saveGState()
        ctx.setFillColor(stealthFill.withAlphaComponent(0.65 * alpha).cgColor)
        ctx.fillEllipse(in: baseRect)

        let ringColor: UIColor = isSelected ? nvViolet : (active && settings.pressGlowEnabled ? nvViolet.withAlphaComponent(0.75 * alpha) : stealthBorder.withAlphaComponent(0.14 * alpha))
        ctx.setStrokeColor(ringColor.cgColor)
        ctx.setLineWidth(isSelected ? 2.2 : (active ? 1.8 : 1.0))
        ctx.strokeEllipse(in: baseRect)

        // Minimal center dot / thumbstick cap (inspired by stealth matte reference)
        let knobR = radius * (settings.themeStyle == .stealthCircle ? 0.24 : 0.40)
        let knobRect = CGRect(x: knob.x - knobR, y: knob.y - knobR, width: knobR * 2, height: knobR * 2)
        let knobFill = (active && settings.pressGlowEnabled) ? nvViolet.withAlphaComponent(0.85 * alpha) : UIColor(white: 0.42, alpha: 0.72 * alpha)
        ctx.setFillColor(knobFill.cgColor)
        ctx.fillEllipse(in: knobRect)

        if isEditingLayout || settings.themeStyle == .hardwareRounded {
            drawCenteredText(label, in: knobRect, fontSize: 11, color: stealthText.withAlphaComponent(alpha))
        }
        ctx.restoreGState()
    }

    private func drawTrackpad(ctx: CGContext, alpha: CGFloat) {
        let isSelected = (isEditingLayout && selectedControlId == BuiltInControlID.trackpad)
        let path = UIBezierPath(roundedRect: trackpadRect, cornerRadius: 16)
        ctx.saveGState()
        ctx.setFillColor(stealthFill.withAlphaComponent(0.55 * alpha).cgColor)
        ctx.addPath(path.cgPath)
        ctx.fillPath()

        ctx.setStrokeColor((isSelected ? nvViolet : stealthBorder).withAlphaComponent(isSelected ? 0.9 : 0.16 * alpha).cgColor)
        ctx.setLineWidth(isSelected ? 2.2 : 1.0)
        ctx.addPath(path.cgPath)
        ctx.strokePath()

        drawCenteredText("TRACKPAD • 1F MOVE / TAP • 2F SCROLL", in: trackpadRect, fontSize: 11, color: UIColor(white: 0.55, alpha: alpha))
        ctx.restoreGState()
    }

    private func drawControlZone(ctx: CGContext, zone: ControlZone, pressed: Bool, selected: Bool, alpha: CGFloat) {
        let path = zone.isCircle
            ? UIBezierPath(ovalIn: zone.rect)
            : UIBezierPath(roundedRect: zone.rect, cornerRadius: min(zone.rect.height * 0.34, 14))

        ctx.saveGState()
        let fill: UIColor
        if pressed {
            fill = settings.pressGlowEnabled
                ? nvViolet.withAlphaComponent(0.38 * alpha)
                : UIColor(white: 0.28, alpha: 0.92 * alpha)
        } else {
            fill = stealthFill.withAlphaComponent(0.88 * alpha)
        }
        ctx.setFillColor(fill.cgColor)
        ctx.addPath(path.cgPath)
        ctx.fillPath()

        // Analog Slide visual progress fill for LT/RT
        if settings.triggerInputMode == .analogSlide && (zone.isLT || zone.isRT) {
            let val = zone.isLT ? analogLTValue : analogRTValue
            if val > 0 {
                let frac = CGFloat(val) / 255.0
                let fillH = zone.rect.height * frac
                let fillRect = CGRect(x: zone.rect.minX, y: zone.rect.maxY - fillH, width: zone.rect.width, height: fillH)
                ctx.saveGState()
                ctx.addPath(path.cgPath)
                ctx.clip()
                ctx.setFillColor(nvViolet.withAlphaComponent(0.42 * alpha).cgColor)
                ctx.fill(fillRect)
                ctx.restoreGState()
            }
        }

        let borderColor: UIColor = selected
            ? nvViolet
            : (pressed && settings.pressGlowEnabled ? nvViolet.withAlphaComponent(0.95 * alpha) : stealthBorder.withAlphaComponent(0.14 * alpha))
        ctx.setStrokeColor(borderColor.cgColor)
        ctx.setLineWidth(selected ? 2.2 : (pressed ? 1.8 : 1.0))
        ctx.addPath(path.cgPath)
        ctx.strokePath()

        let textColor = pressed ? UIColor.white.withAlphaComponent(alpha) : stealthText.withAlphaComponent(0.82 * alpha)
        drawCenteredText(zone.label, in: zone.rect, fontSize: zone.label.count > 3 ? 10 : 12, color: textColor)
        ctx.restoreGState()
    }

    private func drawCenteredText(_ text: String, in rect: CGRect, fontSize: CGFloat, color: UIColor) {
        let attrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.monospacedSystemFont(ofSize: fontSize, weight: .semibold),
            .foregroundColor: color
        ]
        let size = (text as NSString).size(withAttributes: attrs)
        let pt = CGPoint(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2)
        (text as NSString).draw(at: pt, withAttributes: attrs)
    }

    // MARK: - Multi-Touch Handling

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        if isEditingLayout {
            handleEditTouchesBegan(touches)
            return
        }

        let pad = CGFloat(settings.hitboxPadding)
        var dirty = false

        for touch in touches {
            let pt = touch.location(in: self)

            // 1. Check Trackpad in Mouse Mode
            if isMouseMode && trackpadRect.insetBy(dx: -pad, dy: -pad).contains(pt) {
                trackpadTouches.append(touch)
                trackpadLastPoints[ObjectIdentifier(touch)] = pt
                trackpadVelocity = .zero
                if trackpadTouches.count == 1 {
                    trackpadDownTime = touch.timestamp
                    trackpadMovedDistance = 0
                }
                continue
            }

            // 2. Check Control Zones (Buttons, Triggers, Combos)
            if let zone = hitTestZone(pt, padding: pad) {
                buttonTouches[ObjectIdentifier(touch)] = zone.id
                pressedControlIds.insert(zone.id)
                haptics.playButtonTap(group: zone.hapticGroup, settings: settings)
                handleZoneDown(zone, touch: touch, point: pt)
                dirty = true
                continue
            }

            // 3. Check Left Stick (Fixed or Floating/Dynamic left half)
            let lsDist = hypot(pt.x - leftStickBaseCenter.x, pt.y - leftStickBaseCenter.y)
            let canClaimLeft = (leftStickTouch == nil) && (
                lsDist <= leftStickRadius * 1.45 ||
                (settings.stickPositionMode != .fixed && pt.x < bounds.midX && pt.y > bounds.height * 0.22)
            )
            if canClaimLeft {
                leftStickTouch = touch
                leftStickOrigin = (settings.stickPositionMode == .fixed) ? leftStickBaseCenter : pt
                updateStick(isLeft: true, point: pt)
                dirty = true
                continue
            }

            // 4. Check Right Stick (Gamepad mode only)
            if !isMouseMode {
                let rsDist = hypot(pt.x - rightStickBaseCenter.x, pt.y - rightStickBaseCenter.y)
                let canClaimRight = (rightStickTouch == nil) && (
                    rsDist <= rightStickRadius * 1.45 ||
                    (settings.stickPositionMode != .fixed && pt.x >= bounds.midX && pt.y > bounds.height * 0.22)
                )
                if canClaimRight {
                    rightStickTouch = touch
                    rightStickOrigin = (settings.stickPositionMode == .fixed) ? rightStickBaseCenter : pt
                    updateStick(isLeft: false, point: pt)
                    dirty = true
                    continue
                }
            }
        }

        if dirty {
            recomputeDigitalGamepadState(now: CACurrentMediaTime())
            setNeedsDisplay()
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        if isEditingLayout {
            handleEditTouchesMoved(touches)
            return
        }

        var dirty = false

        for touch in touches {
            let pt = touch.location(in: self)

            if isMouseMode && trackpadTouches.contains(touch) {
                let key = ObjectIdentifier(touch)
                if let prev = trackpadLastPoints[key] {
                    let dxPt = pt.x - prev.x
                    let dyPt = pt.y - prev.y
                    trackpadMovedDistance += hypot(dxPt, dyPt)
                    if trackpadTouches.count >= 2 {
                        // 2-finger vertical scroll
                        let scrollNorm = min(max(Double(-dyPt) / 14.0, -1.0), 1.0)
                        client.state.setMouseScrollStick(normY: scrollNorm)
                    } else {
                        let sens = CGFloat(settings.trackpadSensitivity)
                        let dx = Int32((dxPt * sens).rounded())
                        let dy = Int32((dyPt * sens).rounded())
                        if dx != 0 || dy != 0 {
                            client.state.addMouseDelta(dx: dx, dy: dy)
                        }
                        trackpadVelocity = CGPoint(x: dxPt * sens, y: dyPt * sens)
                    }
                }
                trackpadLastPoints[key] = pt
                continue
            }

            if touch == ltTouch && settings.triggerInputMode == .analogSlide,
               let zone = controlZones.first(where: { $0.id == BuiltInControlID.lt }) {
                let frac = min(max((zone.rect.maxY - pt.y) / max(zone.rect.height, 1), 0.15), 1.0)
                analogLTValue = UInt8((frac * 255.0).rounded())
                dirty = true
                continue
            }

            if touch == rtTouch && settings.triggerInputMode == .analogSlide,
               let zone = controlZones.first(where: { $0.id == BuiltInControlID.rt }) {
                let frac = min(max((zone.rect.maxY - pt.y) / max(zone.rect.height, 1), 0.15), 1.0)
                analogRTValue = UInt8((frac * 255.0).rounded())
                dirty = true
                continue
            }

            if touch == leftStickTouch {
                updateStick(isLeft: true, point: pt)
                dirty = true
            } else if touch == rightStickTouch {
                updateStick(isLeft: false, point: pt)
                dirty = true
            }
        }

        if dirty {
            recomputeDigitalGamepadState(now: CACurrentMediaTime())
            setNeedsDisplay()
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        handleTouchesFinished(touches)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        handleTouchesFinished(touches)
    }

    private func handleTouchesFinished(_ touches: Set<UITouch>) {
        if isEditingLayout {
            for t in touches where t == editingTouch {
                editingTouch = nil
            }
            return
        }

        var dirty = false

        for touch in touches {
            if let idx = trackpadTouches.firstIndex(of: touch) {
                trackpadTouches.remove(at: idx)
                trackpadLastPoints.removeValue(forKey: ObjectIdentifier(touch))
                if trackpadTouches.isEmpty {
                    client.state.setMouseScrollStick(normY: 0.0)
                    // Tap-to-click detection
                    if (touch.timestamp - trackpadDownTime) < 0.22 && trackpadMovedDistance < 12.0 {
                        client.state.setMouseTapActive(true)
                        client.sendImmediate()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
                            self?.client.state.setMouseTapActive(false)
                            self?.client.sendImmediate()
                        }
                    }
                }
                continue
            }

            if let id = buttonTouches.removeValue(forKey: ObjectIdentifier(touch)) {
                if !buttonTouches.values.contains(id) {
                    pressedControlIds.remove(id)
                    if let zone = controlZones.first(where: { $0.id == id }) {
                        handleZoneUp(zone, touch: touch)
                    }
                }
                dirty = true
            }

            if touch == leftStickTouch {
                leftStickTouch = nil
                leftStickHitEdge = false
                leftStickOrigin = leftStickBaseCenter
                leftStickKnob = leftStickBaseCenter
                if isMouseMode {
                    client.state.setMouseScrollStick(normY: 0.0)
                } else {
                    client.state.setLeftStick(x: 0, y: 0)
                }
                dirty = true
            }

            if touch == rightStickTouch {
                rightStickTouch = nil
                rightStickHitEdge = false
                rightStickOrigin = rightStickBaseCenter
                rightStickKnob = rightStickBaseCenter
                client.state.setRightStick(x: 0, y: 0)
                dirty = true
            }
        }

        if dirty {
            recomputeDigitalGamepadState(now: CACurrentMediaTime())
            setNeedsDisplay()
        }
    }

    // MARK: - Stick & Zone Logic

    private func hitTestZone(_ pt: CGPoint, padding: CGFloat) -> ControlZone? {
        for zone in controlZones.reversed() {
            if zone.rect.insetBy(dx: -padding, dy: -padding).contains(pt) {
                return zone
            }
        }
        return nil
    }

    private func updateStick(isLeft: Bool, point: CGPoint) {
        let radius = isLeft ? leftStickRadius : rightStickRadius
        var origin = isLeft ? leftStickOrigin : rightStickOrigin

        var dx = point.x - origin.x
        var dy = point.y - origin.y
        var dist = hypot(dx, dy)

        // Dynamic mode drags the stick origin along when thumb exceeds max travel
        if settings.stickPositionMode == .dynamic && dist > radius {
            let excess = dist - radius
            let nx = dx / dist
            let ny = dy / dist
            origin = CGPoint(x: origin.x + nx * excess, y: origin.y + ny * excess)
            if isLeft { leftStickOrigin = origin } else { rightStickOrigin = origin }
            dx = point.x - origin.x
            dy = point.y - origin.y
            dist = radius
        }

        let clampedDist = min(dist, radius)
        let angle = atan2(dy, dx)
        let knob = CGPoint(x: origin.x + cos(angle) * clampedDist, y: origin.y + sin(angle) * clampedDist)

        if isLeft {
            leftStickKnob = knob
        } else {
            rightStickKnob = knob
        }

        let rawNormX = Double((knob.x - origin.x) / max(radius, 1))
        let rawNormY = Double((knob.y - origin.y) / max(radius, 1))
        let mag = hypot(rawNormX, rawNormY)

        // Subtle haptic tick when hitting outer rim
        if mag >= 0.94 {
            if isLeft && !leftStickHitEdge {
                leftStickHitEdge = true
                haptics.playButtonTap(group: .stickEdge, settings: settings)
            } else if !isLeft && !rightStickHitEdge {
                rightStickHitEdge = true
                haptics.playButtonTap(group: .stickEdge, settings: settings)
            }
        } else if mag < 0.80 {
            if isLeft { leftStickHitEdge = false } else { rightStickHitEdge = false }
        }

        if isMouseMode && isLeft {
            client.state.setMouseScrollStick(normY: rawNormY)
            return
        }

        let curve = isLeft ? settings.leftStickCurve : settings.rightStickCurve
        let (sx, sy) = curve.evaluate(normX: rawNormX, normY: rawNormY)
        let ix = Int16(clamping: Int((sx * 32767.0).rounded()))
        let iy = Int16(clamping: Int((sy * 32767.0).rounded()))
        if isLeft {
            client.state.setLeftStick(x: ix, y: iy)
        } else {
            client.state.setRightStick(x: ix, y: iy)
        }
    }

    private func handleZoneDown(_ zone: ControlZone, touch: UITouch, point: CGPoint) {
        if let action = zone.isMouseAction {
            switch action {
            case .toggleMode:
                onToggleMouseMode?()
            case .esc:
                _ = client.state.setMouseEsc(pressed: true)
                client.sendImmediate()
            case .lmb:
                _ = client.state.setMouseLeft(pressed: true)
                client.sendImmediate()
            case .rmb:
                _ = client.state.setMouseRight(pressed: true)
                client.sendImmediate()
            }
            return
        }

        if zone.isLT {
            ltTouch = touch
            gyroManager.isGyroTriggerHeld = true
            if settings.triggerInputMode == .analogSlide {
                let frac = min(max((zone.rect.maxY - point.y) / max(zone.rect.height, 1), 0.25), 1.0)
                analogLTValue = UInt8((frac * 255.0).rounded())
            } else {
                analogLTValue = 255
            }
            return
        }

        if zone.isRT {
            rtTouch = touch
            if settings.triggerInputMode == .analogSlide {
                let frac = min(max((zone.rect.maxY - point.y) / max(zone.rect.height, 1), 0.25), 1.0)
                analogRTValue = UInt8((frac * 255.0).rounded())
            } else {
                analogRTValue = 255
            }
            return
        }

        if let combo = zone.combo {
            switch combo.mode {
            case .press:
                pulseComboIds.insert(combo.id)
                let delaySec = max(Double(combo.stepDelayMs) / 1000.0, 0.08)
                DispatchQueue.main.asyncAfter(deadline: .now() + delaySec) { [weak self] in
                    self?.pulseComboIds.remove(combo.id)
                    self?.recomputeDigitalGamepadState(now: CACurrentMediaTime())
                    self?.setNeedsDisplay()
                }
            case .hold, .turbo:
                heldComboIds.insert(combo.id)
            case .toggle:
                if toggledComboIds.contains(combo.id) {
                    toggledComboIds.remove(combo.id)
                } else {
                    toggledComboIds.insert(combo.id)
                }
            }
        }
    }

    private func handleZoneUp(_ zone: ControlZone, touch: UITouch) {
        if let action = zone.isMouseAction {
            switch action {
            case .toggleMode: break
            case .esc:
                _ = client.state.setMouseEsc(pressed: false)
                client.sendImmediate()
            case .lmb:
                _ = client.state.setMouseLeft(pressed: false)
                client.sendImmediate()
            case .rmb:
                _ = client.state.setMouseRight(pressed: false)
                client.sendImmediate()
            }
            return
        }

        if zone.isLT && touch == ltTouch {
            ltTouch = nil
            analogLTValue = 0
            gyroManager.isGyroTriggerHeld = false
        }
        if zone.isRT && touch == rtTouch {
            rtTouch = nil
            analogRTValue = 0
        }
        if let combo = zone.combo {
            heldComboIds.remove(combo.id)
        }
    }

    private func recomputeDigitalGamepadState(now: CFTimeInterval) {
        guard !isMouseMode else { return }

        var mask: UInt16 = 0
        var lt: UInt8 = analogLTValue
        var rt: UInt8 = analogRTValue

        for id in pressedControlIds {
            if let zone = controlZones.first(where: { $0.id == id }), let btn = zone.button {
                mask |= btn.rawValue
            }
        }

        for combo in settings.customCombos {
            let active: Bool
            switch combo.mode {
            case .press:
                active = pulseComboIds.contains(combo.id)
            case .hold:
                active = heldComboIds.contains(combo.id)
            case .toggle:
                active = toggledComboIds.contains(combo.id)
            case .turbo:
                if heldComboIds.contains(combo.id) {
                    let phase = Int((now * Double(max(combo.turboHz, 2)) * 2.0).rounded(.down))
                    active = (phase % 2 == 0)
                } else {
                    active = false
                }
            }
            if active {
                mask |= combo.buttonMask
                if combo.includeLT { lt = 255 }
                if combo.includeRT { rt = 255 }
            }
        }

        if client.state.setGamepadDigitalState(mask: mask, lt: lt, rt: rt) {
            client.sendImmediate()
        }
    }

    // MARK: - Layout Editor Dragging

    private func handleEditTouchesBegan(_ touches: Set<UITouch>) {
        guard let touch = touches.first else { return }
        let pt = touch.location(in: self)

        if let zone = hitTestZone(pt, padding: 8) {
            beginEditing(id: zone.id, touch: touch, point: pt)
            return
        }
        if hypot(pt.x - leftStickBaseCenter.x, pt.y - leftStickBaseCenter.y) <= leftStickRadius * 1.15 {
            beginEditing(id: BuiltInControlID.leftStick, touch: touch, point: pt)
            return
        }
        if !isMouseMode && hypot(pt.x - rightStickBaseCenter.x, pt.y - rightStickBaseCenter.y) <= rightStickRadius * 1.15 {
            beginEditing(id: BuiltInControlID.rightStick, touch: touch, point: pt)
            return
        }
        if isMouseMode && trackpadRect.contains(pt) {
            beginEditing(id: BuiltInControlID.trackpad, touch: touch, point: pt)
            return
        }
        selectedControlId = nil
        onSelectControl?(nil)
        setNeedsDisplay()
    }

    private func beginEditing(id: String, touch: UITouch, point: CGPoint) {
        settings.pushUndoSnapshot()
        editingTouch = touch
        editingStartPoint = point
        editingInitialTransform = settings.transform(for: id)
        selectedControlId = id
        onSelectControl?(id)
        setNeedsDisplay()
    }

    private func handleEditTouchesMoved(_ touches: Set<UITouch>) {
        guard let touch = editingTouch, touches.contains(touch), let id = selectedControlId else { return }
        let pt = touch.location(in: self)
        let dNormX = Double((pt.x - editingStartPoint.x) / max(bounds.width, 1))
        let dNormY = Double((pt.y - editingStartPoint.y) / max(bounds.height, 1))
        settings.updateOffset(
            for: id,
            dx: editingInitialTransform.dx + dNormX,
            dy: editingInitialTransform.dy + dNormY
        )
        rebuildGeometry()
        setNeedsDisplay()
    }
}
