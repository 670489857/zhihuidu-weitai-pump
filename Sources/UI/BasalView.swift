import SwiftUI

struct BasalView: View {
    @EnvironmentObject private var ble: EquilBLEManager
    @EnvironmentObject private var store: BolusStore

    @State private var draft = TempBasalDraft()
    @State private var showConfirm = false
    @State private var showCancelConfirm = false

    private var profile: BolusProfile { store.profile }
    private var plan: TempBasalPlan { TempBasalCalculator.plan(draft: draft, profile: profile) }
    private var isDryRun: Bool { !store.liveDeliveryEnabled }

    private var canDeliver: Bool {
        ble.linkState == .connected
            && ble.pairingState == .paired
            && plan.durationMinutes > 0
            && !ble.tempBasalDeliveryState.isBusy
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                if let warning = linkWarning {
                    Callout(text: warning, tone: .warning)
                }

                currentCard
                setupCard
                summaryCard
                deliverButton
                cancelButton

                if ble.tempBasalDeliveryState != .idle {
                    statusCard
                }

                recentCard
                caveatCard
            }
            .padding(.horizontal, 14)
            .padding(.top, 4)
            .padding(.bottom, 18)
        }
        .background(AppTheme.background)
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("基础率")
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
            Button("取消", role: .cancel) {}
            Button("确认取消", role: .destructive) { cancelTempBasal() }
        } message: {
            Text(isDryRun ? "当前为干跑，只会记录日志，不写泵。" : "将向已配对泵发送取消临时基础率命令。")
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

    // MARK: - 当前基础率

    private var currentCard: some View {
        AapsCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("当前基础率")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Spacer()
                    ValuePill(text: isDryRun ? "干跑" : "真实下发",
                              tint: isDryRun ? .orange : .green)
                }

                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(String(format: "%.2f", profile.safeBasalRate))
                        .font(.system(size: 40, weight: .bold, design: .rounded))
                        .foregroundStyle(AppTheme.accent)
                        .monospacedDigit()
                    Text("U/h")
                        .font(.headline)
                        .foregroundStyle(.secondary)
                }

                Text("来自下方的基础率基准；百分比模式按它换算。")
                    .font(.caption2)
                    .foregroundStyle(.secondary)

                HStack {
                    Text("基础率基准")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    TextField("0", value: $store.profile.basalRate, format: .number)
                        .keyboardType(.decimalPad)
                        .multilineTextAlignment(.trailing)
                        .font(.system(.subheadline, design: .rounded))
                        .monospacedDigit()
                        .frame(width: 74)
                    Text("U/h")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .onChange(of: store.profile.basalRate) { value in
                    let clamped = min(max(value, 0.05), 5)
                    if clamped != value {
                        store.profile.basalRate = clamped
                    }
                }

                if let last = store.lastTempRecord {
                    Divider()
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text("最近一次临时基础率")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            TempStatusBadge(status: last.status)
                        }
                        Text(last.detailText)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.primary)
                        Text(last.date.formatted(date: .abbreviated, time: .shortened))
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                }
            }
        }
    }

    // MARK: - 参数

    private var setupCard: some View {
        AapsCard {
            VStack(alignment: .leading, spacing: 12) {
                CardTitle(title: "临时基础率", caption: "按百分比或绝对值设置，到达时长后泵应自动恢复基础率。")

                Picker("模式", selection: $draft.mode) {
                    ForEach(TempBasalMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .pickerStyle(.segmented)

                if draft.mode == .percent {
                    VStack(spacing: 8) {
                        HStack {
                            Text("比例")
                                .font(.subheadline)
                            Spacer()
                            Text("\(Int(draft.percent))%")
                                .font(.system(.subheadline, design: .rounded).weight(.semibold))
                                .monospacedDigit()
                        }

                        Slider(value: $draft.percent, in: 0...200, step: 5)
                            .tint(AppTheme.accent)

                        HStack {
                            Text("0%")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text("100%")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text("200%")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }

                        HStack {
                            Text("换算速率")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text(String(format: "%.2f U/h", plan.rate))
                                .font(.caption.weight(.semibold))
                                .monospacedDigit()
                        }
                    }
                    .padding(.top, 2)
                } else {
                    TempBasalNumberRow(title: "目标速率", unit: "U/h", value: $draft.absoluteRate)
                        .onChange(of: draft.absoluteRate) { value in
                            let clamped = min(max(value, 0), 5)
                            if clamped != value {
                                draft.absoluteRate = clamped
                            }
                        }
                }

                Divider()

                HStack {
                    Text("持续时长")
                        .font(.subheadline)
                    Spacer()
                    Stepper(String(format: "%.1f 小时", draft.hours),
                            value: $draft.hours, in: 0.5...24, step: 0.5)
                        .fixedSize()
                }

                HStack {
                    Text("预计总量")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(String(format: "%.2f U", plan.totalUnits))
                        .font(.caption.weight(.semibold))
                        .monospacedDigit()
                }
            }
        }
    }

    // MARK: - 摘要

    private var summaryCard: some View {
        AapsCard {
            VStack(alignment: .leading, spacing: 10) {
                CardTitle(title: "本次摘要")
                InfoRow(label: "模式", value: plan.mode.title)
                if plan.mode == .percent {
                    InfoRow(label: "比例", value: String(format: "%.0f%%", plan.percent))
                }
                InfoRow(label: "基准速率", value: String(format: "%.2f U/h", profile.safeBasalRate))
                InfoRow(label: "目标速率", value: String(format: "%.2f U/h", plan.rate), valueColor: AppTheme.accent)
                InfoRow(label: "时长", value: String(format: "%.1f 小时", Double(plan.durationMinutes) / 60))
                InfoRow(label: "预计总量", value: String(format: "%.2f U", plan.totalUnits))
            }
        }
    }

    private var deliverButton: some View {
        Button {
            showConfirm = true
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "timer")
                Text(isDryRun ? "下一步：确认（干跑）" : "下一步：确认并下发")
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

    private var cancelButton: some View {
        Button {
            showCancelConfirm = true
        } label: {
            Text("取消临时基础率")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.red)
                .frame(maxWidth: .infinity)
                .frame(height: 44)
                .background(Color.red.opacity(0.10))
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(!(ble.linkState == .connected && ble.pairingState == .paired) || ble.tempBasalDeliveryState.isBusy)
        .opacity((ble.linkState == .connected && ble.pairingState == .paired) ? 1 : 0.5)
    }

    private var statusCard: some View {
        Callout(text: "临时基础率状态：\(ble.tempBasalDeliveryState.title)", tone: statusTone)
    }

    private var statusTone: StatusTone {
        switch ble.tempBasalDeliveryState {
        case .dryRun: return .warning
        case .accepted: return .success
        case .sending: return .normal
        default: return .critical
        }
    }

    private var recentCard: some View {
        AapsCard {
            VStack(alignment: .leading, spacing: 10) {
                CardTitle(title: "最近记录", caption: "本机保存，最多显示 5 条。")

                if store.tempRecords.isEmpty {
                    Text("暂无临时基础率记录")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(store.tempRecords.prefix(5)) { record in
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text(record.detailText)
                                    .font(.subheadline.weight(.medium))
                                    .monospacedDigit()
                                TempStatusBadge(status: record.status)
                                Spacer()
                            }
                            Text(record.date.formatted(date: .abbreviated, time: .shortened))
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                        .padding(.vertical, 3)
                    }
                }
            }
        }
    }

    private var caveatCard: some View {
        Callout(text: EquilDeliveryCommand.caveat, tone: .normal)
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
                                             status: dryRun ? .dryRun : .sent,
                                             note: "取消临时基础率")
                store.insertTemp(record)
            case .failure:
                break
            }
        }
    }
}

private struct TempBasalNumberRow: View {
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
                .frame(width: 44, alignment: .leading)
        }
    }
}

private struct TempStatusBadge: View {
    let status: BolusRecord.Status

    private var color: Color {
        switch status {
        case .sent: return .green
        case .dryRun: return .orange
        case .failed, .cancelled: return .red
        case .sending: return AppTheme.accent
        }
    }

    var body: some View {
        Text(status.title)
            .font(.caption2.weight(.medium))
            .foregroundStyle(color)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(color.opacity(0.12))
            .clipShape(Capsule())
    }
}
