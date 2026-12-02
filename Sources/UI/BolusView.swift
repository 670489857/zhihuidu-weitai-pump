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
                extendedCard
                summaryCard
                deliverButton

                if ble.bolusDeliveryState != .idle {
                    statusCard
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 4)
            .padding(.bottom, 18)
        }
        .background(AppTheme.background)
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("大剂量")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("完成") { hideKeyboard() }
            }
        }
        .sheet(isPresented: $showConfirm) {
            BolusConfirmView(plan: plan)
                .environmentObject(ble)
                .environmentObject(store)
        }
        .onChange(of: draft.manualUnits) { value in
            let clamped = min(max(0, value), profile.safeMaxBolus)
            if clamped != value {
                draft.manualUnits = clamped
            }
        }
    }

    private var linkWarning: String? {
        if ble.linkState != .connected {
            return "蓝牙未连接。可以先设置剂量，下发需要连接并配对泵。"
        }
        if ble.pairingState != .paired {
            return "泵尚未完成配对，暂时不能下发大剂量。"
        }
        return nil
    }

    // MARK: - 总量

    private var totalCard: some View {
        AapsCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top) {
                    Text("大剂量总量")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Spacer()
                    ValuePill(text: store.liveDeliveryEnabled ? "真实下发" : "干跑",
                              tint: store.liveDeliveryEnabled ? .green : .orange)
                }

                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    TextField("0", value: $draft.manualUnits, format: .number)
                        .keyboardType(.decimalPad)
                        .font(.system(size: 44, weight: .bold, design: .rounded))
                        .foregroundStyle(AppTheme.accent)
                        .monospacedDigit()
                        .frame(maxWidth: 190, alignment: .leading)
                    Text("U")
                        .font(.headline)
                        .foregroundStyle(.secondary)
                    Spacer()
                }

                Text(splitSummary)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)

                Divider()

                HStack(spacing: 8) {
                    stepButton(system: "minus", enabled: draft.manualUnits > 0) {
                        draft.manualUnits = max(0, draft.manualUnits - 0.1)
                    }

                    stepButton(system: "plus", enabled: draft.manualUnits < profile.safeMaxBolus) {
                        draft.manualUnits = min(profile.safeMaxBolus, draft.manualUnits + 0.1)
                    }

                    Spacer(minLength: 4)

                    ForEach([0.5, 1.0, 2.0, 5.0], id: \.self) { value in
                        Button {
                            draft.manualUnits = min(profile.safeMaxBolus, draft.manualUnits + value)
                        } label: {
                            Text(String(format: "+%.1f", value))
                                .font(.system(size: 14, weight: .medium))
                                .foregroundStyle(AppTheme.accent)
                                .frame(width: 48, height: 34)
                                .background(AppTheme.accent.opacity(0.12))
                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func stepButton(system: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: system)
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(enabled ? AppTheme.accent : Color.secondary)
                .frame(width: 42, height: 42)
                .background(enabled ? AppTheme.accent.opacity(0.12) : Color(uiColor: .tertiarySystemFill))
                .clipShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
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

                Divider()

                HStack {
                    Text("大剂量速度")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(profile.speed.title + " · " + profile.speed.detail)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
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
            }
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
}
