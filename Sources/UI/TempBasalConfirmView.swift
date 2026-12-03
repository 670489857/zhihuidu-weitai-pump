import SwiftUI

struct TempBasalConfirmView: View {
    let plan: TempBasalPlan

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

    private var actualTotal: Double {
        EquilDeliveryCommand.actualTempBasalUnits(plan)
    }

    private var pumpBasalLimit: Double? {
        ble.pumpSettings?.basalLimitUnits
    }

    private var pumpReservoir: Double? {
        ble.pumpMonitor?.reservoirUnits
    }

    private var canSubmit: Bool {
        ble.linkState == .connected
            && ble.pairingState == .paired
            && !isSubmitting
            && outcome == nil
            && plan.durationMinutes > 0
            && plan.rate > 0
            && (pumpBasalLimit.map { plan.rate <= $0 + 0.001 } ?? true)
            && (isDryRun || ble.pumpSettings != nil)
            && store.safetyViolation(for: actualTotal,
                                     reservoirUnits: pumpReservoir,
                                     kind: .tempBasal) == nil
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
                        Callout(text: outcome.text, tone: outcome.isSuccess ? .success : .critical)
                    }
                }
                .padding(16)
            }
            .background(AppTheme.background)
            .navigationTitle("确认临时基础率")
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

    private var amountCard: some View {
        AapsCard {
            VStack(alignment: .leading, spacing: 8) {
                Text("即将下发")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)

                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(String(format: "%.2f", plan.rate))
                        .font(.system(size: 48, weight: .bold, design: .rounded))
                        .foregroundStyle(AppTheme.accent)
                        .monospacedDigit()
                    Text("U/h")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(.secondary)
                }

                Text(String(format: "持续 %.1f 小时 · 预计 %.2f U",
                            Double(plan.durationMinutes) / 60, plan.totalUnits))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var detailCard: some View {
        AapsCard {
            VStack(alignment: .leading, spacing: 10) {
                CardTitle(title: "明细")
                InfoRow(label: "目标速率", value: String(format: "%.2f U/h", plan.rate))
                InfoRow(label: "时长", value: String(format: "%.1f 小时", Double(plan.durationMinutes) / 60))
                InfoRow(label: "预计总量", value: String(format: "%.2f U", plan.totalUnits))
                if abs(actualTotal - plan.totalUnits) > 0.0001 {
                    InfoRow(label: "泵端实际", value: String(format: "%.3f U（0.025 U 取整）", actualTotal))
                }
                if let pumpBasalLimit = pumpBasalLimit {
                    InfoRow(label: "泵端基础率上限", value: String(format: "%.2f U/h", pumpBasalLimit))
                }
                if let pumpReservoir = pumpReservoir {
                    InfoRow(label: "泵端余量", value: String(format: "%.0f U", pumpReservoir))
                }
            }
        }
    }

    private var safetyCard: some View {
        VStack(spacing: 8) {
            Callout(text: isDryRun
                    ? "干跑模式：只把命令写入通信日志，不会向泵写入任何数据。"
                    : "真实下发：将向已配对泵写入临时基础率命令。请确认目标速率与时长。",
                    tone: isDryRun ? .warning : .critical)
            if let violation = store.safetyViolation(for: actualTotal,
                                                      reservoirUnits: pumpReservoir,
                                                      kind: .tempBasal) {
                Callout(text: violation, tone: .critical)
            }
            if !isDryRun, pumpReservoir == nil {
                Callout(text: "还没有收到泵端余量；本次「余量保留下限」无法校验，请先确认储药器余量。",
                        tone: .warning)
            }
            Callout(text: EquilDeliveryCommand.caveat, tone: .normal)
        }
    }

    private var commandCard: some View {
        AapsCard {
            VStack(alignment: .leading, spacing: 6) {
                CardTitle(title: "命令预览", caption: "op=1 · param=4 · \(EquilDeliveryCommand.tempBasal(plan).data.count) 字节")
                Text(EquilDeliveryCommand.tempBasal(plan).payloadHex)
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
        if isSubmitting { return .gray }
        return isDryRun ? .orange : .red
    }

    private func submit() {
        guard canSubmit else { return }
        isPressing = false
        isSubmitting = true

        let dryRun = isDryRun
        let actual = actualTotal
        let record = TempBasalRecord(mode: plan.mode,
                                     percent: plan.percent,
                                     rate: plan.rate,
                                     durationMinutes: plan.durationMinutes,
                                     status: .sending,
                                     note: dryRun ? "干跑" : "等待泵回执",
                                     actualTotal: actual)
        let id = store.insertTemp(record)
        let ledgerID = dryRun ? nil : store.beginSafetyAttempt(kind: .tempBasal,
                                                              units: actual,
                                                              recordID: id,
                                                              pumpName: ble.connectedName)

        ble.submitTempBasal(plan, dryRun: dryRun) { result in
            isSubmitting = false
            switch result {
            case .success:
                store.updateTemp(id: id,
                                 status: dryRun ? .dryRun : .sent,
                                 note: dryRun ? "干跑，未写入泵" : "泵已回执（ack=1）")
                if let ledgerID = ledgerID {
                    store.confirmSafetyAttempt(id: ledgerID, actualUnits: actual, note: "泵已回执")
                }
                outcome = .success(dryRun
                                   ? "干跑完成：命令已生成并写入通信日志，未发送到泵。"
                                   : "泵已回执（ack=1），临时基础率命令已下发。")
            case .failure(let error):
                store.updateTemp(id: id, status: .failed, note: error.message)
                if let ledgerID = ledgerID {
                    store.failSafetyAttempt(id: ledgerID, note: error.message)
                }
                outcome = .failure("下发失败：\(error.message)")
            }
        }
    }
}
