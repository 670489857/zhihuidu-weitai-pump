import SwiftUI

struct BasalView: View {
    @EnvironmentObject private var ble: EquilBLEManager
    @EnvironmentObject private var store: BolusStore

    @State private var draft = TempBasalDraft()
    @State private var showConfirm = false
    @State private var showCancelConfirm = false
    @State private var actionMessage: String?

    private var plan: TempBasalPlan { TempBasalCalculator.plan(draft: draft, profile: store.profile) }
    private var isDryRun: Bool { !store.liveDeliveryEnabled }

    private var canSet: Bool {
        ble.linkState == .connected
            && ble.pairingState == .paired
            && plan.durationMinutes > 0
            && !ble.tempBasalDeliveryState.isBusy
    }

    private var canCancel: Bool {
        ble.linkState == .connected
            && ble.pairingState == .paired
            && !ble.tempBasalDeliveryState.isBusy
    }

    private var durationMinutes: Binding<Int> {
        Binding(
            get: { Int((draft.hours * 60).rounded()) },
            set: { newValue in
                let minutes = min(1440, max(30, newValue))
                draft.hours = Double(minutes) / 60
            }
        )
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                if let warning = linkWarning {
                    Callout(text: warning, tone: .warning)
                }

                tempBasalCard
                recentCard
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 32)
        }
        .background(AppTheme.background)
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("临时基础率")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("完成") { hideKeyboard() }
            }
        }
        .sheet(isPresented: $showConfirm) {
            TempBasalConfirmView(plan: plan)
                .environmentObject(ble)
                .environmentObject(store)
        }
        .alert("取消临时基础率？", isPresented: $showCancelConfirm) {
            Button("保留", role: .cancel) {}
            Button("取消临时基础率", role: .destructive) { cancelTempBasal() }
        } message: {
            Text(isDryRun ? "当前为干跑，只会记录日志，不写泵。" : "将向已配对泵发送取消临时基础率命令。")
        }
        .alert("操作结果", isPresented: Binding(
            get: { actionMessage != nil },
            set: { if !$0 { actionMessage = nil } }
        )) {
            Button("好", role: .cancel) { actionMessage = nil }
        } message: {
            Text(actionMessage ?? "")
        }
    }

    private var linkWarning: String? {
        if ble.linkState != .connected {
            return "蓝牙未连接。可以先设置参数，下发需要连接并配对泵。"
        }
        if ble.pairingState != .paired {
            return "泵尚未完成配对，暂时不能下发临时基础率。"
        }
        return nil
    }

    // MARK: - 卡片

    private var tempBasalCard: some View {
        AapsCard {
            VStack(alignment: .leading, spacing: 12) {
                CardTitle(title: "临时基础率")

                HStack(spacing: 10) {
                    FieldShell {
                        TextField("0.85", value: $draft.absoluteRate, format: .number)
                            .keyboardType(.decimalPad)
                            .monospacedDigit()
                            .onChange(of: draft.absoluteRate) { value in
                                let clamped = min(max(value, 0), 5)
                                if clamped != value {
                                    draft.absoluteRate = clamped
                                }
                            }
                    }
                    Text("U/h")
                        .font(.system(size: 14))
                        .foregroundStyle(.secondary)
                }

                HStack(spacing: 10) {
                    FieldShell {
                        TextField("120", value: durationMinutes, format: .number)
                            .keyboardType(.numberPad)
                            .monospacedDigit()
                    }
                    Text("分钟")
                        .font(.system(size: 14))
                        .foregroundStyle(.secondary)
                }

                HStack(spacing: 10) {
                    pillButton("设置", tint: AppTheme.accent, enabled: canSet) {
                        showConfirm = true
                    }
                    pillButton("取消", tint: .red, enabled: canCancel) {
                        showCancelConfirm = true
                    }
                }

                Text(currentText)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)

                Text("按绝对值下发，到达时长后泵应自动恢复基础率。30…1440 分钟（泵端最小 30 分钟）。")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var currentText: String {
        if let active = store.activeTempRecord {
            let remaining = max(0, active.date.addingTimeInterval(Double(active.durationMinutes) * 60).timeIntervalSinceNow / 60)
            return String(format: "当前：%.2f U/h · 剩余约 %.0f 分钟（%@）",
                          active.rate, remaining, Self.timeText(active.date))
        }
        if let last = store.lastTempRecord {
            return String(format: "当前：无 · 上次 %.2f U/h / %.0f 分钟（%@）",
                          last.rate, Double(last.durationMinutes), Self.timeText(last.date))
        }
        return "当前：无"
    }

    private var recentCard: some View {
        AapsCard {
            VStack(alignment: .leading, spacing: 10) {
                CardTitle(title: "最近记录")

                if store.tempRecords.isEmpty {
                    Text("暂无临时基础率记录")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(store.tempRecords.prefix(5)) { record in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(record.detailText)
                                .font(.system(size: 13, weight: .medium))
                                .monospacedDigit()
                            Spacer(minLength: 8)
                            Text(Self.timeText(record.date))
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 2)
                    }
                }
            }
        }
    }

    private func pillButton(_ title: String, tint: Color, enabled: Bool,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(tint)
                .frame(maxWidth: .infinity)
                .frame(height: 38)
                .background(tint.opacity(0.12))
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.45)
    }

    private func cancelTempBasal() {
        let dryRun = isDryRun
        ble.cancelTempBasal(dryRun: dryRun) { result in
            switch result {
            case .success:
                let record = TempBasalRecord(mode: plan.mode,
                                             percent: plan.percent,
                                             rate: plan.rate,
                                             durationMinutes: 0,
                                             status: dryRun ? .dryRun : .cancelled,
                                             note: dryRun ? "干跑：取消临时基础率" : "泵已回执，取消临时基础率")
                store.insertTemp(record)
                actionMessage = dryRun ? "干跑完成：取消命令只写日志。" : "泵已回执，取消临时基础率命令已下发。"
            case .failure(let error):
                actionMessage = "取消临时基础率失败：\(error.message)"
            }
        }
    }

    private static func timeText(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: date)
    }
}
