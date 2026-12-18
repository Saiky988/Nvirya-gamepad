import Foundation
import CoreMotion
import GameController

/// Manages iOS Gyroscope Aiming / Steering Wheel (CoreMotion) and Physical Bluetooth/MFi Controller Pass-Through (GameController).
final class GyroAndHardwareManager: ObservableObject {
    @Published private(set) var isPhysicalControllerConnected: Bool = false
    @Published private(set) var physicalControllerName: String = ""

    private let motionManager = CMMotionManager()
    private var wheelCenterRoll: Double = 0.0
    private var gyroActive = false

    private weak var client: UDPGamepadClient?
    private weak var settings: ControllerSettings?

    var isGyroTriggerHeld: Bool = false

    func attach(client: UDPGamepadClient, settings: ControllerSettings) {
        self.client = client
        self.settings = settings
        setupPhysicalControllers()
    }

    func recenterSteeringWheel() {
        if let attitude = motionManager.deviceMotion?.attitude {
            wheelCenterRoll = attitude.pitch
        }
    }

    func updateMotionTracking(isInController: Bool, isMouseMode: Bool) {
        guard let settings else { return }
        let wantsMotion = isInController && !isMouseMode && (settings.gyroMode != .off)
        if wantsMotion && !gyroActive {
            startMotion()
        } else if !wantsMotion && gyroActive {
            stopMotion()
        }
    }

    private func startMotion() {
        guard motionManager.isDeviceMotionAvailable else { return }
        gyroActive = true
        motionManager.deviceMotionUpdateInterval = 1.0 / 60.0
        motionManager.startDeviceMotionUpdates(to: .main) { [weak self] motion, _ in
            guard let self, let motion, let client = self.client, let settings = self.settings else { return }
            switch settings.gyroMode {
            case .off:
                break
            case .aimAlways, .aimHoldLT:
                if settings.gyroMode == .aimHoldLT && !self.isGyroTriggerHeld {
                    return
                }
                let sens = settings.gyroSensitivity * 9500.0
                let rx = Int16(clamping: Int((-motion.rotationRate.z * sens).rounded()))
                let ry = Int16(clamping: Int((-motion.rotationRate.x * sens).rounded()))
                if abs(rx) > 400 || abs(ry) > 400 {
                    client.state.setRightStick(x: rx, y: ry)
                }
            case .steeringWheel:
                let maxRad = max(settings.steeringMaxAngleDeg, 25.0) * .pi / 180.0
                let delta = motion.attitude.pitch - self.wheelCenterRoll
                let norm = min(max(delta / maxRad, -1.0), 1.0)
                let lx = Int16(clamping: Int((norm * 32767.0).rounded()))
                client.state.setLeftStick(x: lx, y: 0)
            }
        }
    }

    private func stopMotion() {
        gyroActive = false
        motionManager.stopDeviceMotionUpdates()
    }

    // MARK: - Physical Controller Pass-Through (Xbox / DualSense / MFi)

    private func setupPhysicalControllers() {
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleControllerChanged),
            name: .GCControllerDidConnect,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleControllerChanged),
            name: .GCControllerDidDisconnect,
            object: nil
        )
        bindAvailableController()
    }

    @objc private func handleControllerChanged() {
        bindAvailableController()
    }

    private func bindAvailableController() {
        guard let gc = GCController.controllers().first, let pad = gc.extendedGamepad else {
            DispatchQueue.main.async {
                self.isPhysicalControllerConnected = false
                self.physicalControllerName = ""
            }
            return
        }

        DispatchQueue.main.async {
            self.isPhysicalControllerConnected = true
            self.physicalControllerName = gc.vendorName ?? "Bluetooth Gamepad"
        }

        pad.valueChangedHandler = { [weak self] gamepad, _ in
            guard let self, let client = self.client, let settings = self.settings,
                  settings.physicalPassthroughEnabled else { return }

            var mask: UInt16 = 0
            if gamepad.buttonA.isPressed { mask |= GamepadButtons.a.rawValue }
            if gamepad.buttonB.isPressed { mask |= GamepadButtons.b.rawValue }
            if gamepad.buttonX.isPressed { mask |= GamepadButtons.x.rawValue }
            if gamepad.buttonY.isPressed { mask |= GamepadButtons.y.rawValue }
            if gamepad.leftShoulder.isPressed { mask |= GamepadButtons.lb.rawValue }
            if gamepad.rightShoulder.isPressed { mask |= GamepadButtons.rb.rawValue }
            if gamepad.buttonMenu.isPressed { mask |= GamepadButtons.start.rawValue }
            if gamepad.buttonOptions?.isPressed == true { mask |= GamepadButtons.select.rawValue }
            if gamepad.buttonHome?.isPressed == true { mask |= GamepadButtons.mode.rawValue }
            if gamepad.leftThumbstickButton?.isPressed == true { mask |= GamepadButtons.l3.rawValue }
            if gamepad.rightThumbstickButton?.isPressed == true { mask |= GamepadButtons.r3.rawValue }
            if gamepad.dpad.up.isPressed { mask |= GamepadButtons.dpadUp.rawValue }
            if gamepad.dpad.down.isPressed { mask |= GamepadButtons.dpadDown.rawValue }
            if gamepad.dpad.left.isPressed { mask |= GamepadButtons.dpadLeft.rawValue }
            if gamepad.dpad.right.isPressed { mask |= GamepadButtons.dpadRight.rawValue }

            let lt = UInt8(clamping: Int((gamepad.leftTrigger.value * 255.0).rounded()))
            let rt = UInt8(clamping: Int((gamepad.rightTrigger.value * 255.0).rounded()))
            let lx = Int16(clamping: Int((gamepad.leftThumbstick.xAxis.value * 32767.0).rounded()))
            let ly = Int16(clamping: Int((-gamepad.leftThumbstick.yAxis.value * 32767.0).rounded()))
            let rx = Int16(clamping: Int((gamepad.rightThumbstick.xAxis.value * 32767.0).rounded()))
            let ry = Int16(clamping: Int((-gamepad.rightThumbstick.yAxis.value * 32767.0).rounded()))

            _ = client.state.setGamepadDigitalState(mask: mask, lt: lt, rt: rt)
            client.state.setLeftStick(x: lx, y: ly)
            client.state.setRightStick(x: rx, y: ry)
            client.sendImmediate()
        }
    }

    deinit {
        stopMotion()
        NotificationCenter.default.removeObserver(self)
    }
}
