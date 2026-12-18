import SwiftUI

private let comboViolet = Color(red: 0.486, green: 0.361, blue: 1.0)

/// Sheet for creating and managing custom multi-button combo / macro buttons (e.g., A+B, LB+RB, Turbo A).
struct ComboEditorSheet: View {
    @ObservedObject var settings: ControllerSettings
    @Environment(\.dismiss) private var dismiss

    @State private var labelText: String = ""
    @State private var selectedMask: UInt16 = 0
    @State private var includeLT: Bool = false
    @State private var includeRT: Bool = false
    @State private var triggerMode: ComboTriggerMode = .hold
    @State private var turboHz: Double = 12
    @State private var stepDelayMs: Double = 0

    private let selectableButtons: [(String, GamepadButtons)] = [
        ("A", .a), ("B", .b), ("X", .x), ("Y", .y),
        ("LB", .lb), ("RB", .rb), ("L3", .l3), ("R3", .r3),
        ("▲", .dpadUp), ("▼", .dpadDown), ("◀", .dpadLeft), ("▶", .dpadRight),
        ("SELECT", .select), ("START", .start)
    ]

    var body: some View {
        NavigationStack {
            Form {
                Section(settings.t("Create New Combo / Macro", "Tạo nút Combo / Macro mới")) {
                    TextField(settings.t("Button label (e.g. A+B, Dodge)", "Tên nút (vd: A+B, Né đòn)"), text: $labelText)
                        .textInputAutocapitalization(.characters)

                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 56), spacing: 8)], spacing: 8) {
                        ForEach(selectableButtons, id: \.0) { name, btn in
                            let active = (selectedMask & btn.rawValue) != 0
                            Button {
                                if active {
                                    selectedMask &= ~btn.rawValue
                                } else {
                                    selectedMask |= btn.rawValue
                                }
                            } label: {
                                Text(name)
                                    .font(.system(size: 12, weight: .bold, design: .monospaced))
                                    .foregroundColor(active ? .white : .gray)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 8)
                                    .background(active ? comboViolet : Color.white.opacity(0.08))
                                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }

                        triggerChip("LT", active: $includeLT)
                        triggerChip("RT", active: $includeRT)
                    }
                    .padding(.vertical, 4)

                    Picker(settings.t("Trigger Mode", "Chế độ kích hoạt"), selection: $triggerMode) {
                        ForEach(ComboTriggerMode.allCases) { mode in
                            Text(mode.rawValue).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)

                    if triggerMode == .turbo {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(settings.t("Turbo Rate", "Tốc độ Turbo"))
                                Spacer()
                                Text("\(Int(turboHz)) Hz")
                                    .font(.system(.caption, design: .monospaced))
                                    .foregroundColor(comboViolet)
                            }
                            Slider(value: $turboHz, in: 2...30, step: 1)
                                .tint(comboViolet)
                        }
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(settings.t("Macro Step Delay", "Độ trễ bước Macro"))
                            Spacer()
                            Text("\(Int(stepDelayMs)) ms")
                                .font(.system(.caption, design: .monospaced))
                                .foregroundColor(.secondary)
                        }
                        Slider(value: $stepDelayMs, in: 0...250, step: 10)
                            .tint(comboViolet)
                    }

                    Button {
                        let finalLabel = labelText.trimmingCharacters(in: .whitespacesAndNewlines)
                        let autoLabel = buildAutoLabel()
                        let combo = CustomComboButton(
                            label: finalLabel.isEmpty ? autoLabel : finalLabel,
                            buttonMask: selectedMask,
                            includeLT: includeLT,
                            includeRT: includeRT,
                            mode: triggerMode,
                            turboHz: Int(turboHz),
                            stepDelayMs: Int(stepDelayMs)
                        )
                        settings.addCombo(combo)
                        labelText = ""
                        selectedMask = 0
                        includeLT = false
                        includeRT = false
                        stepDelayMs = 0
                    } label: {
                        Label(settings.t("Add Combo Button to Canvas", "Thêm nút Combo vào màn hình"), systemImage: "plus.circle.fill")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundColor(canCreate ? comboViolet : .gray)
                    }
                    .disabled(!canCreate)
                }

                if !settings.customCombos.isEmpty {
                    Section(settings.t("Active Combos (\(settings.customCombos.count))", "Combo đang bật (\(settings.customCombos.count))")) {
                        ForEach(settings.customCombos) { combo in
                            HStack {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(combo.label)
                                        .font(.system(size: 14, weight: .bold, design: .monospaced))
                                    Text("\(combo.mode.rawValue)\(combo.mode == .turbo ? " \(combo.turboHz)Hz" : "")\(combo.stepDelayMs > 0 ? " • \(combo.stepDelayMs)ms" : "")")
                                        .font(.caption)
                                        .foregroundColor(.secondary)
                                }
                                Spacer()
                                Button(role: .destructive) {
                                    settings.removeCombo(id: combo.id)
                                } label: {
                                    Image(systemName: "trash")
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle(settings.t("Combo & Macro Editor", "Trình tạo Combo & Macro"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(settings.t("Done", "Xong")) { dismiss() }
                        .foregroundColor(comboViolet)
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private var canCreate: Bool {
        selectedMask != 0 || includeLT || includeRT
    }

    private func triggerChip(_ title: String, active: Binding<Bool>) -> some View {
        Button {
            active.wrappedValue.toggle()
        } label: {
            Text(title)
                .font(.system(size: 12, weight: .bold, design: .monospaced))
                .foregroundColor(active.wrappedValue ? .white : .gray)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .background(active.wrappedValue ? comboViolet : Color.white.opacity(0.08))
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func buildAutoLabel() -> String {
        var parts: [String] = []
        for (name, btn) in selectableButtons where (selectedMask & btn.rawValue) != 0 {
            parts.append(name)
        }
        if includeLT { parts.append("LT") }
        if includeRT { parts.append("RT") }
        return parts.isEmpty ? "MACRO" : parts.prefix(3).joined(separator: "+")
    }
}
