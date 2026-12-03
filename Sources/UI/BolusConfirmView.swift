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

    /// 泵端按 0.025 U 取整后的实际剂量；安全校核用这个值，而不是界面上的计划值。
    private var actualTotal: Double {
        EquilDeliveryCommand.actualBolusUnits(plan)
    }

    private var pumpBolusLimit: Double? {
        ble.pumpSettings?.bolusLimitUnits
    }

    private var effectiveLimit: Double {
        min(store.profile.effectiveSingleLimit, pumpBolusLimit ?? store.profile.effectiveSingleLimit)
    }

    /// 真实下发时优先使用泵上回读的 bolusRatio，避免界面显示 3 U/min、泵端实际 1.5 U/min。
    private var effectiveBolusRate: Double {
        if ble.pumpSettings != nil, ble.pumpBolusRatioRaw > 0 {
            return EquilBolusRate.unitsPerMinute(forRatio: ble.pumpBolusRatioRaw)
        }
        return store.profile.bolusRate
    }

    private var effectiveBolusRateText: String {
        let seconds = effectiveBolusRate > 0 ? 60 / effectiveBolusRate : 0
        return String(format: "%.1f U/min · %.0f 秒/U", effectiveBolusRate, seconds)
    }

    private var pumpReservoir: Double? {
        ble.pumpMonitor?.reservoirUnits
    }

    private var canSubmit: Bool {
        ble.linkState == .connected
            && ble.pairingState == .paired
            && !isSubmitting
            && outcome == nil
            && plan.total > 0
            && actualTotal > 0
            && actualTotal <= effectiveLimit + 0.001
            && store.activeExtendedBolus == nil
            && (isDryRun || ble.pumpSettings != nil)
            && store.safetyViolation(for: actualTotal,
                                     reservoirUnits: pumpReservoir,
                                     kind: .bolus) == nil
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
                InfoRow(label: "计划总量", value: String(format: "%.2f U", plan.total))
                if actualTotal > plan.total + 0.0001 {
                    InfoRow(label: "泵端实际", value: String(format: "%.3f U（0.025 U 取整）", actualTotal))
                }
                InfoRow(label: "波形", value: plan.waveTitle)
                if plan.wave == .square {
                    InfoRow(label: "方波", value: String(format: "%.2f U", plan.extended))
                    InfoRow(label: "时长", value: String(format: "%.1f 小时", Double(plan.durationMinutes) / 60))
                } else {
                    InfoRow(label: "立即", value: String(format: "%.2f U", plan.immediate))
                }
                InfoRow(label: "速度", value: effectiveBolusRateText)
                if let pumpBolusLimit = pumpBolusLimit {
                    InfoRow(label: "泵端单次上限", value: String(format: "%.2f U", pumpBolusLimit))
                }
                if let pumpReservoir = pumpReservoir {
                    InfoRow(label: "泵端余量", value: String(format: "%.0f U", pumpReservoir))
                }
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

            if let violation = store.safetyViolation(for: actualTotal,
                                                      reservoirUnits: pumpReservoir,
                                                      kind: .bolus) {
                Callout(text: violation, tone: .critical)
            }

            if actualTotal > plan.total + 0.0001 {
                Callout(text: String(format: "泵端按 0.025 U 取整：计划 %.2f U，实际会下发 %.3f U。",
                                     plan.total, actualTotal),
                        tone: .warning)
            }

            if !isDryRun, pumpReservoir == nil {
                Callout(text: "还没有收到泵端余量；本次「余量保留下限」无法校验，请先确认储药器余量。",
                        tone: .warning)
            }

            if let active = store.activeExtendedBolus {
                Callout(text: String(format: "已有方波/双波扩展段仍在输注（记录于 %@，约剩 %.0f 分钟）；不能叠加新的大剂量。",
                                     Self.timeText(active.date),
                                     max(0, active.date.addingTimeInterval(Double(active.durationMinutes) * 60).timeIntervalSinceNow / 60)),
                        tone: .critical)
            }

            Callout(text: EquilDeliveryCommand.caveat, tone: .normal)
        }
    }

    private var commandCard: some View {
        AapsCard {
            VStack(alignment: .leading, spacing: 6) {
                CardTitle(title: "命令预览", caption: "op=1 · param=3 · \(EquilDeliveryCommand.bolus(plan, bolusRate: effectiveBolusRate).data.count) 字节")
                Text(EquilDeliveryCommand.bolus(plan, bolusRate: effectiveBolusRate).payloadHex)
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

    private static func timeText(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "MM/dd HH:mm"
        return formatter.string(from: date)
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
        let actual = actualTotal
        let record = BolusRecord(total: plan.total,
                                 actualTotal: actual,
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
        let ledgerID = dryRun ? nil : store.beginSafetyAttempt(kind: .bolus,
                                                              units: actual,
                                                              recordID: id,
                                                              pumpName: ble.connectedName)

        ble.submitBolus(plan, bolusRate: effectiveBolusRate, dryRun: dryRun) { result in
            isSubmitting = false
            switch result {
            case .success:
                store.update(id: id,
                             status: dryRun ? .dryRun : .sent,
                             note: dryRun ? "干跑，未写入泵" : "泵已回执（ack=1）")
                if let ledgerID = ledgerID {
                    store.confirmSafetyAttempt(id: ledgerID, actualUnits: actual, note: "泵已回执")
                }
                outcome = .success(dryRun
                                   ? "干跑完成：命令已生成并写入通信日志，未发送到泵。"
                                   : "泵已回执（ack=1），大剂量命令已下发。")
            case .failure(let error):
                store.update(id: id, status: .failed, note: error.message)
                if let ledgerID = ledgerID {
                    store.failSafetyAttempt(id: ledgerID, note: error.message)
                }
                outcome = .failure("下发失败：\(error.message)")
            }
        }
    }
}
