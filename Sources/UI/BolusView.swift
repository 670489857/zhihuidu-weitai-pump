import SwiftUI

struct BolusView: View {
    @EnvironmentObject private var ble: EquilBLEManager
    @EnvironmentObject private var store: BolusStore

    @State private var draft = BolusDraft()
    @State private var showConfirm = false

    private var profile: BolusProfile { store.profile }
    private var plan: BolusPlan { BolusCalculator.plan(draft: draft, profile: profile) }

    private var canDeliver: Bool {
        ble.linkState == .connected
            && ble.pairingState == .paired
            && plan.total > 0
            && !ble.bolusDeliveryState.isBusy
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                if let warning = linkWarning {
                    Callout(text: warning, tone: .warning)
                }

                totalCard
                inputCard
                extendedCard
                summaryCard
                deliverButton

                if ble.bolusDeliveryState != .idle {
                    statusCard
                }

                profileCard
            }
            .padding(.horizontal, 14)
            .padding(.top, 4)
            .padding(.bottom, 18)
        }
        .background(AppTheme.background)
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("大剂量")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showConfirm) {
            BolusConfirmView(plan: plan)
                .environmentObject(ble)
                .environmentObject(store)
        }
        .onChange(of: draft.manualUnits) { value in
            let capped = min(max(0, value), profile.safeMaxBolus)
            if capped != value {
                draft.manualUnits = capped
            }
        }
    }

    private var linkWarning: String? {
        if ble.linkState != .connected {
            return "蓝牙未连接。可以先用计算器与记录，下发需要连接并配对泵。"
        }
        if ble.pairingState != .paired {
            return "泵尚未完成配对，暂时不能下发大剂量。"
        }
        return nil
    }

    // MARK: - 总量

    private var totalCard: some View {
        AapsCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top) {
                    Text("大剂量总量")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Spacer()
                    ValuePill(text: store.liveDeliveryEnabled ? "真实下发" : "干跑",
                              tint: store.liveDeliveryEnabled ? .green : .orange)
                }

                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(String(format: "%.2f", plan.total))
                        .font(.system(size: 44, weight: .bold, design: .rounded))
                        .foregroundStyle(AppTheme.accent)
                        .monospacedDigit()
                    Text("U")
                        .font(.headline)
                        .foregroundStyle(.secondary)
                    Spacer()
                }

                Text(splitSummary)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)

                Divider()

                HStack(spacing: 10) {
                    metric("碳水比", String(format: "1:%.1f", profile.icr))
                    metric("敏感系数", String(format: "%.2f", profile.isf))
                    metric("目标", String(format: "%.1f", profile.target))
                    metric("上限", String(format: "%.1f", profile.maxBolus))
                }
            }
        }
    }

    private func metric(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.caption.weight(.medium))
                .monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var splitSummary: String {
        guard plan.isExtended else { return "全部立即输注" }
        let hours = Double(plan.durationMinutes) / 60
        if plan.wave == .square {
            return String(format: "方波 %.2f U / %.1f h", plan.extended, hours)
        }
        return String(format: "双波：立即 %.2f U（%.0f%%）+ 扩展 %.2f U / %.1f h",
                      plan.immediate, plan.immediatePercent, plan.extended, hours)
    }

    // MARK: - 输入

    private var inputCard: some View {
        AapsCard {
            VStack(alignment: .leading, spacing: 14) {
                CardTitle(title: "输入", caption: "计算器按 ICR / ISF / 目标血糖估算，结果会按最大大剂量截断。")

                Picker("输入方式", selection: $draft.mode) {
                    ForEach(BolusInputMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .pickerStyle(.segmented)

                if draft.mode == .calculator {
                    calculatorRows
                } else {
                    manualInput
                }
            }
        }
    }

    private var calculatorRows: some View {
        VStack(spacing: 10) {
            NumberRow(title: "碳水", unit: "g", value: $draft.carbs)

            Divider().opacity(0.5)

            NumberRow(title: "当前血糖", unit: "mmol/L", value: $draft.glucose)

            Divider().opacity(0.5)

            NumberRow(title: "体内活性胰岛素", unit: "U", value: $draft.iob)

            Divider()

            VStack(spacing: 8) {
                InfoRow(label: "碳水覆盖",
                        value: String(format: "%.2f U", BolusCalculator.carbDose(carbs: draft.carbs, profile: profile)))
                InfoRow(label: "血糖校正",
                        value: String(format: "%+.2f U", BolusCalculator.correctionDose(glucose: draft.glucose, profile: profile)))
                InfoRow(label: "建议量",
                        value: String(format: "%.2f U", BolusCalculator.recommended(draft: draft, profile: profile)),
                        valueColor: AppTheme.accent)
            }
        }
        .padding(.top, 2)
    }

    private var manualInput: some View {
        VStack(spacing: 14) {
            HStack(spacing: 18) {
                stepButton(system: "minus", enabled: draft.manualUnits > 0) {
                    draft.manualUnits = max(0, draft.manualUnits - 0.1)
                }

                VStack(spacing: 2) {
                    Text(String(format: "%.2f", draft.manualUnits))
                        .font(.system(size: 34, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                    Text("U")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)

                stepButton(system: "plus", enabled: draft.manualUnits < profile.safeMaxBolus) {
                    draft.manualUnits = min(profile.safeMaxBolus, draft.manualUnits + 0.1)
                }
            }

            HStack(spacing: 8) {
                ForEach([0.5, 1.0, 2.0, 5.0], id: \.self) { value in
                    Button {
                        draft.manualUnits = min(profile.safeMaxBolus, draft.manualUnits + value)
                    } label: {
                        Text(String(format: "+%.1f", value))
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(AppTheme.accent)
                            .frame(maxWidth: .infinity)
                            .frame(height: 34)
                            .background(AppTheme.accent.opacity(0.12))
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.top, 2)
    }

    private func stepButton(system: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: system)
                .font(.system(size: 18, weight: .bold))
                .foregroundStyle(enabled ? AppTheme.accent : Color.secondary)
                .frame(width: 54, height: 54)
                .background(enabled ? AppTheme.accent.opacity(0.12) : Color(uiColor: .tertiarySystemFill))
                .clipShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }

    // MARK: - 波形

    private var extendedCard: some View {
        AapsCard {
            VStack(alignment: .leading, spacing: 12) {
                CardTitle(title: "大剂量波形", caption: draft.wave.caption)

                Picker("波形", selection: $draft.wave) {
                    ForEach(BolusWave.allCases) { wave in
                        Text(wave.title).tag(wave)
                    }
                }
                .pickerStyle(.segmented)

                if draft.wave != .normal {
                    VStack(spacing: 10) {
                        if draft.wave == .dual {
                            HStack {
                                Text("立即 \(Int(draft.immediatePercent))%")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Text("扩展 \(Int(100 - draft.immediatePercent))%")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }

                            Slider(value: $draft.immediatePercent, in: 0...100, step: 5)
                                .tint(AppTheme.accent)
                        }

                        HStack {
                            Text(draft.wave == .square ? "方波时长" : "扩展时长")
                                .font(.subheadline)
                            Spacer()
                            Stepper(String(format: "%.1f 小时", draft.extendedHours),
                                    value: $draft.extendedHours, in: 0.5...8, step: 0.5)
                                .fixedSize()
                        }

                        HStack {
                            Text(String(format: "立即 %.2f U", plan.immediate))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text(String(format: "%@ %.2f U",
                                        draft.wave == .square ? "方波" : "扩展",
                                        plan.extended))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.top, 2)
                }
            }
        }
    }

    // MARK: - 摘要

    private var summaryCard: some View {
        AapsCard {
            VStack(alignment: .leading, spacing: 10) {
                CardTitle(title: "本次摘要")

                InfoRow(label: "总量", value: String(format: "%.2f U", plan.total), valueColor: AppTheme.accent)
                InfoRow(label: "波形", value: plan.waveTitle)
                InfoRow(label: "立即", value: String(format: "%.2f U", plan.immediate))

                if plan.isExtended {
                    InfoRow(label: "扩展", value: String(format: "%.2f U", plan.extended))
                    InfoRow(label: "时长", value: String(format: "%.1f 小时", Double(plan.durationMinutes) / 60))
                }

                InfoRow(label: "速度", value: profile.speed.title + " · " + profile.speed.detail)

                if isCapped {
                    Text("已按最大大剂量 \(String(format: "%.1f", profile.maxBolus)) U 截断。")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }
        }
    }

    private var isCapped: Bool {
        switch draft.mode {
        case .calculator:
            let raw = BolusCalculator.carbDose(carbs: draft.carbs, profile: profile)
                + BolusCalculator.correctionDose(glucose: draft.glucose, profile: profile)
                - max(0, draft.iob)
            return raw > profile.safeMaxBolus
        case .manual:
            return draft.manualUnits > profile.safeMaxBolus
        }
    }

    private var deliverButton: some View {
        Button {
            showConfirm = true
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "checkmark.shield.fill")
                Text(store.liveDeliveryEnabled ? "下一步：确认并下发" : "下一步：确认（干跑）")
            }
            .font(.system(size: 17, weight: .semibold))
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .frame(height: 52)
            .background(canDeliver ? AppTheme.accent : Color.gray.opacity(0.45))
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(!canDeliver)
    }

    private var statusCard: some View {
        Callout(text: "大剂量状态：\(ble.bolusDeliveryState.title)", tone: statusTone)
    }

    private var statusTone: StatusTone {
        switch ble.bolusDeliveryState {
        case .dryRun: return .warning
        case .accepted: return .success
        case .sending: return .normal
        default: return .critical
        }
    }

    private var profileCard: some View {
        AapsCard {
            VStack(alignment: .leading, spacing: 8) {
                CardTitle(title: "使用中的参数", caption: "在「设置」里修改，立即生效。")
                InfoRow(label: "碳水比 ICR", value: String(format: "1 U : %.1f g", profile.icr))
                InfoRow(label: "敏感系数 ISF", value: String(format: "%.2f mmol/L/U", profile.isf))
                InfoRow(label: "目标血糖", value: String(format: "%.1f mmol/L", profile.target))
                InfoRow(label: "最大大剂量", value: String(format: "%.1f U", profile.maxBolus))
                InfoRow(label: "作用时间 DIA", value: String(format: "%.1f h", profile.dia))
                InfoRow(label: "大剂量速度", value: profile.speed.title)
            }
        }
    }
}

// MARK: - 数字输入行

private struct NumberRow: View {
    let title: String
    let unit: String
    @Binding var value: Double

    var body: some View {
        HStack {
            Text(title)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Spacer()
            TextField("0", value: $value, format: .number)
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
                .font(.system(.body, design: .rounded))
                .monospacedDigit()
                .frame(width: 92)
            Text(unit)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 58, alignment: .leading)
        }
    }
}
