import SwiftUI
import UIKit

private let setViolet = Color(red: 0.486, green: 0.361, blue: 1.0)

/// Complete v2.0.0 settings sheet: Unlimited Profiles, Per-Stick Response Curve Editor,
/// Gyro & Physical Pass-through, Haptics & Rumble, OLED Visuals, and EN/VI Localization.
struct SettingsView: View {
    @ObservedObject var settings: ControllerSettings
    @ObservedObject var client: UDPGamepadClient
    @ObservedObject var gyroManager: GyroAndHardwareManager
    let haptics: CoreHapticsManager
    let onOpenOnboarding: () -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var newProfileName: String = ""
    @State private var showResetAlert: Bool = false
    @State private var jsonNotice: String = ""
    @State private var editingCurveStick: Int = 0 // 0 = Left, 1 = Right

    private var activeCurveBinding: Binding<StickCurveSettings> {
        editingCurveStick == 0 ? $settings.leftStickCurve : $settings.rightStickCurve
    }

    var body: some View {
        NavigationStack {
            Form {
                // 1. Profiles & Presets
                Section(settings.t("Layout Profiles", "Quản lý Profile Bố cục")) {
                    Picker(settings.t("Active Profile", "Profile đang dùng"), selection: Binding(
                        get: { settings.activeProfileId },
                        set: { settings.selectProfile(id: $0) }
                    )) {
                        ForEach(settings.profiles) { profile in
                            Text(profile.name).tag(profile.id)
                        }
                    }

                    HStack(spacing: 8) {
                        TextField(settings.t("New profile name", "Tên profile mới"), text: $newProfileName)
                        Button(settings.t("Add", "Tạo")) {
                            settings.createProfile(name: newProfileName, copyCurrent: true)
                            newProfileName = ""
                        }
                        .foregroundColor(setViolet)
                    }

                    HStack(spacing: 12) {
                        Button(settings.t("Export JSON", "Xuất JSON")) {
                            UIPasteboard.general.string = settings.exportActiveProfileJSON()
                            jsonNotice = settings.t("Profile JSON copied to clipboard.", "Đã copy JSON profile vào clipboard.")
                        }
                        .foregroundColor(setViolet)

                        Spacer()

                        Button(settings.t("Import JSON", "Nhập JSON")) {
                            if let clip = UIPasteboard.general.string, settings.importProfileJSON(clip) {
                                jsonNotice = settings.t("Imported profile from clipboard.", "Đã nhập profile từ clipboard.")
                            } else {
                                jsonNotice = settings.t("Invalid JSON in clipboard.", "JSON trong clipboard không hợp lệ.")
                            }
                        }
                        .foregroundColor(.primary)
                    }

                    if !jsonNotice.isEmpty {
                        Text(jsonNotice)
                            .font(.caption)
                            .foregroundColor(setViolet)
                    }

                    if let uuid = client.connectedHostUuid, !uuid.isEmpty {
                        Button {
                            let alreadyBound = settings.activeProfile.boundHostUuid == uuid
                            settings.bindActiveProfile(toHostUuid: alreadyBound ? nil : uuid)
                        } label: {
                            HStack {
                                Text(settings.t("Auto-load for current TV", "Tự chọn khi nối TV hiện tại"))
                                Spacer()
                                Image(systemName: settings.activeProfile.boundHostUuid == uuid ? "checkmark.circle.fill" : "circle")
                                    .foregroundColor(setViolet)
                            }
                        }
                    }

                    Menu {
                        ForEach(LayoutPreset.allCases) { preset in
                            Button(preset.rawValue) {
                                settings.applyPreset(preset)
                            }
                        }
                    } label: {
                        HStack {
                            Text(settings.t("Apply Genre Preset (9)", "Áp dụng Preset theo thể loại (9)"))
                            Spacer()
                            Image(systemName: "square.grid.2x2")
                                .foregroundColor(setViolet)
                        }
                    }

                    HStack {
                        Button(settings.t("Mirror L ↔ R", "Đối xứng Trái ↔ Phải")) {
                            settings.mirrorActiveLayout()
                        }
                        Spacer()
                        Button(settings.t("Reset Profile", "Đặt lại Profile"), role: .destructive) {
                            showResetAlert = true
                        }
                    }

                    if settings.profiles.count > 1 {
                        Button(settings.t("Delete Active Profile", "Xoá Profile đang chọn"), role: .destructive) {
                            settings.deleteProfile(id: settings.activeProfileId)
                        }
                    }
                }

                // 2. Response Curve Editor
                Section(settings.t("Analog Stick Response Curve", "Đường cong phản hồi Analog Stick")) {
                    Picker("Stick", selection: $editingCurveStick) {
                        Text(settings.t("Left Stick", "Cần Trái")).tag(0)
                        Text(settings.t("Right Stick", "Cần Phải")).tag(1)
                    }
                    .pickerStyle(.segmented)

                    CurvePreviewCanvas(curve: activeCurveBinding.wrappedValue)
                        .frame(height: 110)
                        .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))

                    Picker(settings.t("Curve Shape", "Dạng đường cong"), selection: activeCurveBinding.curveType) {
                        ForEach(StickCurveType.allCases) { type in
                            Text(type.rawValue).tag(type)
                        }
                    }
                    .pickerStyle(.segmented)

                    sliderRow(
                        title: settings.t("Inner Deadzone", "Vùng chết trong"),
                        value: activeCurveBinding.innerDeadzone,
                        range: 0.0...0.25,
                        step: 0.01,
                        format: "\(Int(activeCurveBinding.wrappedValue.innerDeadzone * 100))%"
                    )

                    sliderRow(
                        title: settings.t("Outer Deadzone", "Chạm max sớm (Outer)"),
                        value: activeCurveBinding.outerDeadzone,
                        range: 0.75...1.0,
                        step: 0.01,
                        format: "\(Int(activeCurveBinding.wrappedValue.outerDeadzone * 100))%"
                    )

                    sliderRow(
                        title: settings.t("Anti-Deadzone", "Bù vùng chết game (Anti)"),
                        value: activeCurveBinding.antiDeadzone,
                        range: 0.0...0.25,
                        step: 0.01,
                        format: "\(Int(activeCurveBinding.wrappedValue.antiDeadzone * 100))%"
                    )

                    if activeCurveBinding.wrappedValue.curveType != .linear {
                        sliderRow(
                            title: settings.t("Curve Strength", "Độ cong (Exponent)"),
                            value: activeCurveBinding.exponent,
                            range: 1.0...2.6,
                            step: 0.05,
                            format: String(format: "%.2f", activeCurveBinding.wrappedValue.exponent)
                        )
                    }
                }

                // 3. Input Engine & Controls
                Section(settings.t("Input Engine & Controls", "Động cơ nhập liệu & Điều khiển")) {
                    Picker(settings.t("Stick Mode", "Chế độ Analog"), selection: $settings.stickPositionMode) {
                        ForEach(StickPositionMode.allCases) { m in
                            Text(m.rawValue).tag(m)
                        }
                    }
                    .pickerStyle(.segmented)

                    Picker(settings.t("Triggers (LT/RT)", "Cò súng (LT/RT)"), selection: $settings.triggerInputMode) {
                        ForEach(TriggerInputMode.allCases) { m in
                            Text(m.rawValue).tag(m)
                        }
                    }
                    .pickerStyle(.segmented)

                    Picker(settings.t("Polling Rate", "Tần số gửi UDP"), selection: $settings.pollingRateHz) {
                        Text("60 Hz").tag(60)
                        Text("100 Hz").tag(100)
                        Text("120 Hz").tag(120)
                    }
                    .pickerStyle(.segmented)

                    sliderRow(
                        title: settings.t("Trackpad Sensitivity", "Độ nhạy Trackpad"),
                        value: $settings.trackpadSensitivity,
                        range: 0.6...3.5,
                        step: 0.1,
                        format: String(format: "%.1fx", settings.trackpadSensitivity)
                    )

                    Toggle(settings.t("Trackpad Inertia Flick", "Quán tính vuốt Trackpad"), isOn: $settings.trackpadInertiaEnabled)
                    Toggle(settings.t("Nintendo Layout (Swap A/B, X/Y)", "Đổi A/B & X/Y kiểu Nintendo"), isOn: $settings.swapABXY)
                }

                // 4. Gyroscope & Physical Controller
                Section(settings.t("Gyroscope & Hardware Pass-Through", "Con quay hồi chuyển & Tay cầm vật lý")) {
                    Picker(settings.t("Gyro Mode", "Chế độ Gyro"), selection: $settings.gyroMode) {
                        ForEach(GyroMode.allCases) { m in
                            Text(m.rawValue).tag(m)
                        }
                    }

                    if settings.gyroMode != .off {
                        sliderRow(
                            title: settings.t("Gyro Sensitivity", "Độ nhạy Gyro"),
                            value: $settings.gyroSensitivity,
                            range: 0.3...2.5,
                            step: 0.1,
                            format: String(format: "%.1fx", settings.gyroSensitivity)
                        )
                    }

                    if settings.gyroMode == .steeringWheel {
                        sliderRow(
                            title: settings.t("Max Steering Angle", "Góc xoay vô-lăng tối đa"),
                            value: $settings.steeringMaxAngleDeg,
                            range: 30...85,
                            step: 5,
                            format: "\(Int(settings.steeringMaxAngleDeg))°"
                        )
                        Button(settings.t("Recenter Steering Wheel", "Đặt lại tâm vô-lăng")) {
                            gyroManager.recenterSteeringWheel()
                        }
                        .foregroundColor(setViolet)
                    }

                    Toggle(settings.t("Bluetooth / MFi Pass-Through", "Chuyển tiếp tay cầm Bluetooth / MFi"), isOn: $settings.physicalPassthroughEnabled)
                    if gyroManager.isPhysicalControllerConnected {
                        Label(
                            "\(settings.t("Connected", "Đang nối")): \(gyroManager.physicalControllerName)",
                            systemImage: "gamecontroller.fill"
                        )
                        .font(.caption)
                        .foregroundColor(.green)
                    }
                }

                // 5. Haptics & Bidirectional Rumble
                Section(settings.t("Haptics & Rumble", "Rung phản hồi & Phản hồi lực")) {
                    Toggle(settings.t("Button Haptics", "Rung khi bấm nút"), isOn: $settings.hapticsEnabled)
                    Toggle(settings.t("Subtle Micro-Click Audio", "Âm thanh click nhẹ"), isOn: $settings.microClickAudioEnabled)

                    sliderRow(
                        title: settings.t("Game Rumble Gain", "Cường độ rung Game"),
                        value: $settings.rumbleMasterGain,
                        range: 0.0...1.0,
                        step: 0.05,
                        format: "\(Int(settings.rumbleMasterGain * 100))%"
                    )

                    if settings.hapticsEnabled {
                        sliderRow(title: "ABXY", value: $settings.hapticFace, range: 0...1, step: 0.05, format: "\(Int(settings.hapticFace * 100))%")
                        sliderRow(title: "D-Pad", value: $settings.hapticDpad, range: 0...1, step: 0.05, format: "\(Int(settings.hapticDpad * 100))%")
                        sliderRow(title: "LT / RT / LB / RB", value: $settings.hapticShoulder, range: 0...1, step: 0.05, format: "\(Int(settings.hapticShoulder * 100))%")
                        sliderRow(title: settings.t("Stick Edge Tick", "Chạm viền Analog"), value: $settings.hapticStickEdge, range: 0...1, step: 0.05, format: "\(Int(settings.hapticStickEdge * 100))%")
                    }

                    Button {
                        haptics.playRumble(lowFreq: 200, highFreq: 130, durationMs: 220, masterGain: settings.rumbleMasterGain)
                        client.sendTestRumble()
                    } label: {
                        Label(settings.t("Test Core Haptics Rumble", "Thử rung Core Haptics"), systemImage: "iphone.radiowaves.left.and.right")
                            .foregroundColor(setViolet)
                    }
                }

                // 6. Visuals & OLED
                Section(settings.t("Appearance & OLED", "Giao diện & OLED")) {
                    Picker(settings.t("Button Style", "Kiểu nút"), selection: $settings.themeStyle) {
                        ForEach(ControllerThemeStyle.allCases) { style in
                            Text(style.rawValue).tag(style)
                        }
                    }
                    .pickerStyle(.segmented)

                    Toggle(settings.t("OLED Pure Black (#000000)", "Nền đen thuần OLED (#000000)"), isOn: $settings.oledPureBlackMode)
                    Toggle(settings.t("Violet Press Glow", "Viền sáng tím khi bấm"), isOn: $settings.pressGlowEnabled)

                    sliderRow(
                        title: settings.t("Control Opacity", "Độ mờ nút"),
                        value: $settings.buttonOpacity,
                        range: 0.25...1.0,
                        step: 0.05,
                        format: "\(Int(settings.buttonOpacity * 100))%"
                    )

                    sliderRow(
                        title: settings.t("Hitbox Forgiveness", "Mở rộng vùng chạm"),
                        value: $settings.hitboxPadding,
                        range: 0...14,
                        step: 1,
                        format: "+\(Int(settings.hitboxPadding)) pt"
                    )
                }

                // 6b. Layout Editor & HUD
                Section(settings.t("Layout Editor & HUD", "Trình sửa bố cục & HUD")) {
                    Toggle(settings.t("Snap to Grid in Editor", "Hít lưới khi chỉnh nút"), isOn: $settings.snapToGrid)
                    Toggle(settings.t("Safe Area Guide in Editor", "Hiện khung Safe Area"), isOn: $settings.showSafeAreaGuide)
                    Toggle(settings.t("Lock Layout", "Khoá bố cục chống kéo nhầm"), isOn: $settings.lockLayout)
                    Toggle(settings.t("Auto-Hide Idle HUD", "Tự ẩn thanh công cụ khi chơi"), isOn: $settings.autoHideIdleUI)
                    Toggle(settings.t("Show Live Ping Badge", "Hiện Ping góc trên"), isOn: $settings.showLiveHud)
                    Toggle(settings.t("Show Utility Row on Canvas", "Hiện hàng SELECT/START/MODE"), isOn: $settings.showUtilityRowOnCanvas)
                    Toggle(settings.t("Keep Screen Awake", "Giữ màn hình luôn sáng"), isOn: $settings.keepScreenAwake)
                }

                // 7. Language & Privacy
                Section(settings.t("General & Privacy", "Chung & Quyền riêng tư")) {
                    Picker(settings.t("Language", "Ngôn ngữ"), selection: $settings.appLanguage) {
                        ForEach(AppLanguage.allCases) { lang in
                            Text(lang.rawValue).tag(lang)
                        }
                    }
                    .pickerStyle(.segmented)

                    Button {
                        dismiss()
                        onOpenOnboarding()
                    } label: {
                        Label(settings.t("Setup Guide & Wi-Fi Checklist", "Hướng dẫn kết nối & Khắc phục"), systemImage: "checklist")
                            .foregroundColor(setViolet)
                    }

                    Text(settings.t(
                        "Nvirya Gamepad v2.0.0 • 100% local LAN/Tailscale UDP. No cloud telemetry or external servers.",
                        "Nvirya Gamepad v2.0.0 • 100% mạng LAN/Tailscale cục bộ. Không thu thập hay gửi dữ liệu ra ngoài."
                    ))
                    .font(.caption2)
                    .foregroundColor(.secondary)
                }
            }
            .navigationTitle(settings.t("Controller Settings", "Cài đặt Tay cầm"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(settings.t("Done", "Xong")) { dismiss() }
                        .foregroundColor(setViolet)
                }
            }
            .alert(
                settings.t("Reset Active Profile?", "Đặt lại Profile hiện tại?"),
                isPresented: $showResetAlert
            ) {
                Button(settings.t("Cancel", "Huỷ"), role: .cancel) {}
                Button(settings.t("Reset", "Đặt lại"), role: .destructive) {
                    settings.resetAllLayouts()
                }
            } message: {
                Text(settings.t(
                    "All custom button positions and sizes in '\(settings.activeProfile.name)' will return to default.",
                    "Toàn bộ vị trí và kích thước nút trong '\(settings.activeProfile.name)' sẽ về mặc định."
                ))
            }
        }
        .preferredColorScheme(.dark)
    }

    private func sliderRow(
        title: String,
        value: Binding<Double>,
        range: ClosedRange<Double>,
        step: Double,
        format: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                Spacer()
                Text(format)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundColor(setViolet)
            }
            Slider(value: value, in: range, step: step)
                .tint(setViolet)
        }
    }
}

private struct CurvePreviewCanvas: View {
    let curve: StickCurveSettings

    private var activeCurveBinding: Binding<StickCurveSettings> {
        editingCurveStick == 0 ? $settings.leftStickCurve : $settings.rightStickCurve
    }

    var body: some View {
        Canvas { ctx, size in
            let rect = CGRect(origin: .zero, size: size).insetBy(dx: 8, dy: 8)
            // Subtle grid
            var grid = Path()
            for i in 0...4 {
                let x = rect.minX + rect.width * CGFloat(i) / 4.0
                let y = rect.minY + rect.height * CGFloat(i) / 4.0
                grid.move(to: CGPoint(x: x, y: rect.minY))
                grid.addLine(to: CGPoint(x: x, y: rect.maxY))
                grid.move(to: CGPoint(x: rect.minX, y: y))
                grid.addLine(to: CGPoint(x: rect.maxX, y: y))
            }
            ctx.stroke(grid, with: .color(.white.opacity(0.08)), lineWidth: 1)

            // Diagonal reference
            var diag = Path()
            diag.move(to: CGPoint(x: rect.minX, y: rect.maxY))
            diag.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
            ctx.stroke(diag, with: .color(.white.opacity(0.18)), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))

            // Active response curve
            var path = Path()
            let steps = 40
            for i in 0...steps {
                let raw = Double(i) / Double(steps)
                let (outX, _) = curve.evaluate(normX: raw, normY: 0)
                let px = rect.minX + CGFloat(raw) * rect.width
                let py = rect.maxY - CGFloat(outX) * rect.height
                if i == 0 {
                    path.move(to: CGPoint(x: px, y: py))
                } else {
                    path.addLine(to: CGPoint(x: px, y: py))
                }
            }
            ctx.stroke(path, with: .color(setViolet), lineWidth: 2.5)
        }
        .background(Color.black.opacity(0.45))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}
