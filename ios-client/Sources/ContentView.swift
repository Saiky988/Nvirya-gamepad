import SwiftUI
import UIKit

private enum AppRoute {
    case home
    case controller
}

private enum ActiveSheet: Identifiable {
    case connection
    case settings
    case combos
    case remoteTools
    case tester
    case onboarding
    case pinPairing(String)

    var id: String {
        switch self {
        case .connection: return "connection"
        case .settings: return "settings"
        case .combos: return "combos"
        case .remoteTools: return "remoteTools"
        case .tester: return "tester"
        case .onboarding: return "onboarding"
        case .pinPairing(let host): return "pin_\(host)"
        }
    }
}

struct ContentView: View {
    @StateObject private var client = UDPGamepadClient()
    @StateObject private var discovery = BonjourDiscoveryManager()
    @StateObject private var settings = ControllerSettings()
    @StateObject private var gyroManager = GyroAndHardwareManager()

    @Environment(\.scenePhase) private var scenePhase

    @State private var haptics = CoreHapticsManager()
    @State private var route: AppRoute = .home
    @State private var isMouseMode = false
    @State private var isEditingLayout = false
    @State private var selectedControlId: String? = nil
    @State private var isToolbarExpanded = false
    @State private var showRadialMenu = false
    @State private var activeSheet: ActiveSheet? = nil

    private let accent = Color(red: 0.486, green: 0.361, blue: 1.0)
    private let glassBg = Color(red: 0.08, green: 0.08, blue: 0.10).opacity(0.92)
    private let glassBorder = Color.white.opacity(0.10)

    var body: some View {
        ZStack {
            SystemEdgeGestureDeferral(active: route == .controller)
                .frame(width: 0, height: 0)

            switch route {
            case .home:
                PairingHomeView(
                    client: client,
                    discovery: discovery,
                    settings: settings,
                    onEnterController: { enterControllerMode() },
                    onOpenSettings: { activeSheet = .settings },
                    onOpenTester: { activeSheet = .tester },
                    onOpenOnboarding: { activeSheet = .onboarding },
                    onRequirePin: { hostName in activeSheet = .pinPairing(hostName) }
                )
            case .controller:
                controllerWorkspace
            }
        }
        .statusBarHidden(route == .controller)
        .sheet(item: $activeSheet) { sheet in
            switch sheet {
            case .connection:
                ConnectionSheetView(client: client, discovery: discovery, settings: settings)
            case .settings:
                SettingsView(
                    settings: settings,
                    client: client,
                    gyroManager: gyroManager,
                    haptics: haptics,
                    onOpenOnboarding: { activeSheet = .onboarding }
                )
            case .combos:
                ComboEditorSheet(settings: settings)
            case .remoteTools:
                RemoteToolsSheet(client: client, settings: settings)
            case .tester:
                ControllerTesterSheet(client: client, settings: settings, haptics: haptics)
            case .onboarding:
                OnboardingChecklistSheet(settings: settings)
            case .pinPairing(let hostName):
                PinPairingSheet(client: client, settings: settings, hostDisplayName: hostName) {
                    enterControllerMode()
                }
            }
        }
        .onAppear {
            discovery.startBrowsing()
            OrientationManager.unlockForHome()
            UIApplication.shared.isIdleTimerDisabled = settings.keepScreenAwake
            gyroManager.attach(client: client, settings: settings)
            client.onRumbleReceived = { low, high, dur in
                DispatchQueue.main.async {
                    haptics.playRumble(lowFreq: low, highFreq: high, durationMs: dur, masterGain: settings.rumbleMasterGain)
                }
            }
            if !settings.hasCompletedOnboarding {
                activeSheet = .onboarding
            }
        }
        .onChange(of: settings.pollingRateHz) { newRate in
            client.updatePollingRate(newRate)
        }
        .onChange(of: settings.keepScreenAwake) { awake in
            UIApplication.shared.isIdleTimerDisabled = awake
        }
        .onChange(of: settings.gyroMode) { _ in
            gyroManager.updateMotionTracking(isInController: route == .controller, isMouseMode: isMouseMode)
        }
        .onChange(of: scenePhase) { phase in
            if phase == .active {
                client.handleAppForeground()
            } else if phase == .background {
                client.handleAppBackground()
            }
        }
    }

    // MARK: - Fullscreen Landscape Controller Workspace

    private var controllerWorkspace: some View {
        ZStack {
            (settings.oledPureBlackMode ? Color.black : Color(red: 0.035, green: 0.035, blue: 0.045))
                .ignoresSafeArea()

            // Core UIKit multi-touch surface (10-finger touch, zero SwiftUI gesture lag)
            MultiTouchGamepadRepresentable(
                client: client,
                settings: settings,
                haptics: haptics,
                gyroManager: gyroManager,
                isMouseMode: $isMouseMode,
                isEditingLayout: $isEditingLayout,
                selectedControlId: $selectedControlId
            )
            .ignoresSafeArea()

            // Physical Controller Pass-Through Stealth Overlay
            if gyroManager.isPhysicalControllerConnected && settings.physicalPassthroughEnabled && !isEditingLayout {
                VStack(spacing: 8) {
                    Image(systemName: "gamecontroller.fill")
                        .font(.system(size: 28))
                        .foregroundColor(accent)
                    Text(gyroManager.physicalControllerName)
                        .font(.system(size: 13, weight: .bold, design: .monospaced))
                        .foregroundColor(.white)
                    Text(settings.t("Physical pass-through active • Virtual UI dimmed", "Đang truyền tay cầm vật lý • Đã làm mờ nút ảo"))
                        .font(.system(size: 11))
                        .foregroundColor(.gray)
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
                .background(Color.black.opacity(0.75))
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(accent.opacity(0.4), lineWidth: 1))
                .allowsHitTesting(false)
            }

            // Minimal Stealth Ping Badge (top-left, inspired by stealth matte reference)
            if settings.showLiveHud && !isEditingLayout {
                VStack {
                    HStack {
                        pingBadge
                        Spacer()
                    }
                    .padding(.leading, 14)
                    .padding(.top, 8)
                    Spacer()
                }
                .allowsHitTesting(false)
            }

            // Thermal / Low Power Mode gentle hint
            if let warning = client.thermalWarning, !isEditingLayout {
                VStack {
                    Spacer()
                    HStack(spacing: 8) {
                        Image(systemName: "thermometer.medium")
                            .foregroundColor(.orange)
                        Text(warning)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundColor(.white)
                        if settings.pollingRateHz > 60 {
                            Button("60 Hz") {
                                settings.pollingRateHz = 60
                            }
                            .font(.system(size: 11, weight: .bold, design: .monospaced))
                            .foregroundColor(accent)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(glassBg)
                    .clipShape(Capsule())
                    .overlay(Capsule().stroke(Color.orange.opacity(0.4), lineWidth: 1))
                    .padding(.bottom, 10)
                }
            }

            // Top Center Compact Control Pill / Drawer
            VStack {
                if isEditingLayout {
                    layoutEditorBar
                } else {
                    topControlPill
                }
                Spacer()
            }
            .padding(.top, 6)

            // Radial Quick Menu Overlay
            if showRadialMenu && !isEditingLayout {
                radialQuickMenuOverlay
            }
        }
    }

    // MARK: - Minimal Ping Badge

    private var pingBadge: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(statusColor)
                .frame(width: 6, height: 6)
            if client.rttPingMs > 0 {
                Text("\(client.rttPingMs)ms")
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundColor(.white.opacity(0.72))
            } else {
                Text(statusShortText)
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundColor(.white.opacity(0.55))
            }
            if client.playerSlot > 0 {
                Text("P\(client.playerSlot + 1)")
                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                    .foregroundColor(accent)
            }
        }
    }

    // MARK: - Collapsible Top Pill

    private var topControlPill: some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                Button {
                    withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                        isToolbarExpanded.toggle()
                    }
                } label: {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(statusColor)
                            .frame(width: 7, height: 7)
                        Text(isMouseMode ? "MOUSE" : settings.activeProfile.name.uppercased())
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                            .foregroundColor(.white.opacity(0.88))
                            .lineLimit(1)
                        Image(systemName: isToolbarExpanded ? "chevron.up" : "chevron.down")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundColor(.gray)
                    }
                    .padding(.horizontal, 11)
                    .padding(.vertical, 6)
                    .background(glassBg)
                    .clipShape(Capsule())
                    .overlay(Capsule().stroke(glassBorder, lineWidth: 1))
                }

                // Quick Radial Menu trigger
                Button {
                    withAnimation(.spring(response: 0.22, dampingFraction: 0.85)) {
                        showRadialMenu.toggle()
                    }
                } label: {
                    Image(systemName: "circle.grid.cross.fill")
                        .font(.system(size: 12))
                        .foregroundColor(showRadialMenu ? accent : .white.opacity(0.75))
                        .frame(width: 28, height: 28)
                        .background(glassBg)
                        .clipShape(Circle())
                        .overlay(Circle().stroke(glassBorder, lineWidth: 1))
                }
            }

            if isToolbarExpanded {
                HStack(spacing: 6) {
                    pillBtn(icon: "house.fill", label: "Home") {
                        exitControllerMode()
                    }
                    pillBtn(icon: isMouseMode ? "gamecontroller.fill" : "cursorarrow.motionlines", label: isMouseMode ? "Pad" : "Mouse", active: isMouseMode) {
                        toggleMouseMode()
                    }
                    pillBtn(icon: "keyboard", label: "TV") {
                        activeSheet = .remoteTools
                    }
                    pillBtn(icon: "arrow.up.and.down.and.arrow.left.and.right", label: "Edit") {
                        if !settings.lockLayout {
                            isToolbarExpanded = false
                            isEditingLayout = true
                        }
                    }
                    pillBtn(icon: "sparkles", label: "Macro") {
                        activeSheet = .combos
                    }
                    pillBtn(icon: "antenna.radiowaves.left.and.right", label: "Host") {
                        activeSheet = .connection
                    }
                    pillBtn(icon: "slider.horizontal.3", label: "Set") {
                        activeSheet = .settings
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(glassBg)
                .clipShape(Capsule())
                .overlay(Capsule().stroke(glassBorder, lineWidth: 1))
            }
        }
    }

    private func pillBtn(icon: String, label: String, active: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .semibold))
                Text(label)
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
            }
            .foregroundColor(active ? .white : .white.opacity(0.85))
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(active ? accent : Color.white.opacity(0.06))
            .clipShape(Capsule())
        }
    }

    // MARK: - Layout Editor Top Bar (Undo/Redo, Scale, Hide, Snap, Mirror, Done)

    private var layoutEditorBar: some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                Button { settings.undo() } label: {
                    Image(systemName: "arrow.uturn.backward")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundColor(settings.canUndo ? .white : .gray.opacity(0.4))
                        .frame(width: 30, height: 28)
                        .background(glassBg)
                        .clipShape(RoundedRectangle(cornerRadius: 7))
                }
                .disabled(!settings.canUndo)

                Button { settings.redo() } label: {
                    Image(systemName: "arrow.uturn.forward")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundColor(settings.canRedo ? .white : .gray.opacity(0.4))
                        .frame(width: 30, height: 28)
                        .background(glassBg)
                        .clipShape(RoundedRectangle(cornerRadius: 7))
                }
                .disabled(!settings.canRedo)

                if let sel = selectedControlId {
                    Text(BuiltInControlID.displayName(for: sel, combos: settings.customCombos))
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .foregroundColor(accent)
                        .padding(.horizontal, 6)

                    editorChip("−") { settings.adjustScale(for: sel, delta: -0.06) }
                    editorChip("+") { settings.adjustScale(for: sel, delta: 0.06) }
                    editorChip(settings.transform(for: sel).hidden ? "Show" : "Hide") {
                        settings.toggleHidden(for: sel)
                    }
                    editorChip("Reset") { settings.resetControl(sel) }
                } else {
                    Text(settings.t("Tap & drag any control", "Chạm & kéo nút bất kỳ"))
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundColor(.gray)
                        .padding(.horizontal, 6)
                }

                editorChip(settings.snapToGrid ? "Grid:ON" : "Grid:OFF", active: settings.snapToGrid) {
                    settings.snapToGrid.toggle()
                }

                editorChip("L↔R") {
                    settings.mirrorActiveLayout()
                }

                Button {
                    selectedControlId = nil
                    isEditingLayout = false
                } label: {
                    Text(settings.t("DONE", "XONG"))
                        .font(.system(size: 10, weight: .black, design: .monospaced))
                        .foregroundColor(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(accent)
                        .clipShape(Capsule())
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(glassBg)
            .clipShape(Capsule())
            .overlay(Capsule().stroke(accent.opacity(0.45), lineWidth: 1))
        }
    }

    private func editorChip(_ text: String, active: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(text)
                .font(.system(size: 10, weight: .bold, design: .monospaced))
                .foregroundColor(.white)
                .padding(.horizontal, 7)
                .padding(.vertical, 5)
                .background(active ? accent : Color.white.opacity(0.1))
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
    }

    // MARK: - Radial Quick Menu Overlay

    private var radialQuickMenuOverlay: some View {
        ZStack {
            Color.black.opacity(0.45)
                .ignoresSafeArea()
                .onTapGesture { showRadialMenu = false }

            VStack(spacing: 12) {
                Text(settings.t("QUICK ACTIONS", "THAO TÁC NHANH"))
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundColor(.gray)

                HStack(spacing: 10) {
                    radialBtn(icon: "camera.viewfinder", title: "Shot") {
                        client.sendMediaKey(.screenshot)
                        showRadialMenu = false
                    }
                    radialBtn(icon: "escape", title: "ESC") {
                        client.sendMediaKey(.esc)
                        showRadialMenu = false
                    }
                    radialBtn(icon: "return", title: "Enter") {
                        client.sendMediaKey(.enter)
                        showRadialMenu = false
                    }
                    radialBtn(icon: "keyboard", title: "Type") {
                        showRadialMenu = false
                        activeSheet = .remoteTools
                    }
                }

                HStack(spacing: 10) {
                    radialBtn(icon: "gyroscope", title: settings.gyroMode == .off ? "Gyro Off" : "Gyro On") {
                        settings.gyroMode = (settings.gyroMode == .off) ? .aimHoldLT : .off
                        showRadialMenu = false
                    }
                    radialBtn(icon: "cursorarrow.motionlines", title: isMouseMode ? "Gamepad" : "Mouse") {
                        toggleMouseMode()
                        showRadialMenu = false
                    }
                    radialBtn(icon: "waveform.path.ecg", title: "Tester") {
                        showRadialMenu = false
                        activeSheet = .tester
                    }
                    radialBtn(icon: "house.fill", title: "Home") {
                        showRadialMenu = false
                        exitControllerMode()
                    }
                }
            }
            .padding(16)
            .background(glassBg)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18).stroke(accent.opacity(0.4), lineWidth: 1))
        }
    }

    private func radialBtn(icon: String, title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(.white)
                Text(title)
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundColor(.gray)
            }
            .frame(width: 68, height: 58)
            .background(Color.white.opacity(0.06))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(glassBorder, lineWidth: 1))
        }
    }

    // MARK: - Helpers

    private var statusColor: Color {
        switch client.status {
        case .connected: return .green
        case .connecting: return .orange
        case .failed: return .red
        case .disconnected: return .gray
        }
    }

    private var statusShortText: String {
        switch client.status {
        case .connected: return "LIVE"
        case .connecting: return "SYNC"
        case .failed: return "ERR"
        case .disconnected: return "OFFLINE"
        }
    }

    private func enterControllerMode() {
        route = .controller
        OrientationManager.lockLandscape()
        gyroManager.updateMotionTracking(isInController: true, isMouseMode: isMouseMode)
    }

    private func exitControllerMode() {
        isEditingLayout = false
        isToolbarExpanded = false
        showRadialMenu = false
        client.state.resetAll()
        gyroManager.updateMotionTracking(isInController: false, isMouseMode: false)
        route = .home
        OrientationManager.unlockForHome()
    }

    private func toggleMouseMode() {
        isMouseMode.toggle()
        client.state.setMouseMode(isMouseMode)
        client.sendImmediate()
        gyroManager.updateMotionTracking(isInController: route == .controller, isMouseMode: isMouseMode)
    }
}
