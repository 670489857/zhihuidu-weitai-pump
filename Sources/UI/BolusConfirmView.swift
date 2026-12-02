import SwiftUI

struct BolusConfirmView: View {
    let plan: BolusPlan

    @EnvironmentObject private var ble: EquilBLEManager
    @EnvironmentObject private var store: BolusStore
    @Environment(\.dismiss) private var dismiss

    @State private var isPressing = false
    @State private var isSubmitting = false
    @State private var outcome: Outcome?

    private enum Outcome: Equatable {
        case success(String)
        case failure(String)

        var isSuccess: Bool {
            if case .success(_) = self { return true }
            return false
        }

        var text: String {
            switch self {
            case .success(let message), .failure(let message):
                return message
            }
        }
    }

    private var isDryRun: Bool { !store.liveDeliveryEnabled }

    private var canSubmit: Bool {
        ble.linkState == .connected
            && ble.pairingState == .paired
            && !isSubmitting
            && outcome == nil
            && plan.total > 0
            && (isDryRun || ble.pumpSettings != nil)
            && store.safetyViolation(for: plan.total) == nil
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    amountCard
                    detailCard
                    safetyCard
                    commandCard
                    confirmButton

                    if let outcome = outcome {
                        resultCard(outcome)
                    }
                }
                .padding(16)
            }
            .background(AppTheme.background)
            .navigationTitle("确认大剂量")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("取消") { dismiss() }
                        .disabled(isSubmitting)
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    if outcome != nil {
                        Button("完成") { dismiss() }
                    }
                }
            }
        }
        .interactiveDismissDisabled(isSubmitting)
    }

    private var planSplitText: String {
        guard plan.isExtended else { return "全部立即输注" }
        let hours = Double(plan.durationMinutes) / 60
        if plan.wave == .square {
            return String(format: "方波 %.2f U / %.1f h", plan.extended, hours)
        }
        return String(format: "双波：立即 %.2f U + 扩展 %.2f U / %.1f h",
                      plan.immediate, plan.extended, hours)
    }

    // MARK: - 卡片

    private var amountCard: some View {
        AapsCard {
            VStack(alignment: .leading, spacing: 8) {
                Text("即将下发")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)

                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(String(format: "%.2f", plan.total))
                        .font(.system(size: 52, weight: .bold, design: .rounded))
                        .foregroundStyle(AppTheme.accent)
                        .monospacedDigit()
                    Text("U")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(.secondary)
                }

                Text(planSplitText)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var detailCard: some View {
        AapsCard {
            VStack(alignment: .leading, spacing: 10) {
                CardTitle(title: "明细")
                InfoRow(label: "总量", value: String(format: "%.2f U", plan.total))
                InfoRow(label: "波形", value: plan.waveTitle)
                if plan.wave == .square {
                    InfoRow(label: "方波", value: String(format: "%.2f U", plan.extended))
                    InfoRow(label: "时长", value: String(format: "%.1f 小时", Double(plan.durationMinutes) / 60))
                } else {
                    InfoRow(label: "立即", value: String(format: "%.2f U", plan.immediate))
                }
                InfoRow(label: "速度", value: String(format: "%@ · %.0f 秒/U", store.profile.bolusRateText, store.profile.secondsPerUnit))
                if let carbs = plan.carbs, carbs > 0 {
                    InfoRow(label: "碳水", value: String(format: "%.0f g", carbs))
                }
                if let glucose = plan.glucose, glucose > 0 {
                    InfoRow(label: "血糖", value: String(format: "%.1f mmol/L", glucose))
                }
            }
        }
    }

    private var safetyCard: some View {
        VStack(spacing: 8) {
            Callout(text: isDryRun
                    ? "干跑模式：只把命令写入通信日志，不会向泵写入任何数据。"
                    : "真实下发：将向已配对泵写入大剂量命令。请确认剂量、泵敷贴状态与储药器余量。",
                    tone: isDryRun ? .warning : .critical)

            if let violation = store.safetyViolation(for: plan.total) {
                Callout(text: violation, tone: .critical)
            }

            Callout(text: EquilDeliveryCommand.caveat, tone: .normal)
        }
    }

    private var commandCard: some View {
        AapsCard {
            VStack(alignment: .leading, spacing: 6) {
                CardTitle(title: "命令预览", caption: "op=1 · param=3 · \(EquilDeliveryCommand.bolus(plan, bolusRate: store.profile.bolusRate).data.count) 字节")
                Text(EquilDeliveryCommand.bolus(plan, bolusRate: store.profile.bolusRate).payloadHex)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var confirmButton: some View {
        VStack(spacing: 8) {
            Text(isSubmitting ? "下发中…" : "按住 1.5 秒确认")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .frame(height: 56)
                .background(buttonColor)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .scaleEffect(isPressing ? 0.97 : 1)
                .animation(.easeOut(duration: 0.15), value: isPressing)
                .onLongPressGesture(minimumDuration: 1.5,
                                    maximumDistance: 40,
                                    pressing: { pressing in
                                        guard canSubmit else { return }
                                        isPressing = pressing
                                    },
                                    perform: submit)

            Text(canSubmit ? "松开即取消" : (outcome == nil ? "当前不可下发" : "本次已处理"))
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .opacity(canSubmit ? 1 : 0.55)
    }

    private var buttonColor: Color {
        if isSubmitting { return Color.gray }
        return isDryRun ? Color.orange : Color.red
    }

    private func resultCard(_ outcome: Outcome) -> some View {
        Callout(text: outcome.text, tone: outcome.isSuccess ? .success : .critical)
    }

    // MARK: - 下发

    private func submit() {
        guard canSubmit else { return }
        isPressing = false
        isSubmitting = true

        let dryRun = isDryRun
        let record = BolusRecord(total: plan.total,
                                 immediate: plan.immediate,
                                 extended: plan.extended,
                                 durationMinutes: plan.durationMinutes,
                                 carbs: plan.carbs,
                                 glucose: plan.glucose,
                                 source: plan.source,
                                 wave: plan.wave,
                                 status: .sending,
                                 note: dryRun ? "干跑" : "等待泵回执")
        let id = store.insert(record)

        ble.submitBolus(plan, bolusRate: store.profile.bolusRate, dryRun: dryRun) { result in
            isSubmitting = false
            switch result {
            case .success:
                store.update(id: id,
                             status: dryRun ? .dryRun : .sent,
                             note: dryRun ? "干跑，未写入泵" : "泵已回执")
                outcome = .success(dryRun
                                   ? "干跑完成：命令已生成并写入通信日志，未发送到泵。"
                                   : "泵已回执，大剂量命令已下发。")
            case .failure(let error):
                store.update(id: id, status: .failed, note: error.message)
                outcome = .failure("下发失败：\(error.message)")
            }
        }
    }
}
