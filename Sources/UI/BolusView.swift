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
            && store.activeExtendedBolus == nil
    }

    private var durationMinutes: Binding<Int> {
        Binding(
            get: { Int((draft.extendedHours * 60).rounded()) },
            set: { newValue in
                let minutes = min(480, max(1, newValue))
                draft.extendedHours = Double(minutes) / 60
            }
        )
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                if let warning = linkWarning {
                    Callout(text: warning, tone: .warning)
                }

                amountCard
                waveCard
                speedCard
                actionCard
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 32)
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

    // MARK: - 剂量

    private var amountCard: some View {
        AapsCard {
            VStack(alignment: .leading, spacing: 12) {
                CardTitle(title: "大剂量", caption: draft.wave.caption)

                HStack(spacing: 10) {
                    FieldShell {
                        TextField("0", value: $draft.manualUnits, format: .number)
                            .keyboardType(.decimalPad)
                            .monospacedDigit()
                    }
                    Text("U")
                        .font(.system(size: 14))
                        .foregroundStyle(.secondary)
                }

                Text(summaryText)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)

                if let last = store.lastRecord {
                    Text(String(format: "最近一次 %.2f U（%@）",
                                last.total, Self.timeText(last.date)))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var summaryText: String {
        if plan.wave == .square {
            let hours = Double(plan.durationMinutes) / 60
            return String(format: "方波 %.2f U / %.1f 小时", plan.extended, hours)
        }
        return "普通大剂量 · 全部立即输注"
    }

    // MARK: - 波形

    private var waveCard: some View {
        AapsCard {
            VStack(alignment: .leading, spacing: 12) {
                CardTitle(title: "大剂量波形")

                Picker("波形", selection: $draft.wave) {
                    ForEach(BolusWave.selectable) { wave in
                        Text(wave.title).tag(wave)
                    }
                }
                .pickerStyle(.segmented)

                if draft.wave == .square {
                    HStack(spacing: 10) {
                        FieldShell {
                            TextField("60", value: durationMinutes, format: .number)
                                .keyboardType(.numberPad)
                                .monospacedDigit()
                        }
                        Text("分钟")
                            .font(.system(size: 14))
                            .foregroundStyle(.secondary)
                    }
                }

                Text(draft.wave == .square
                     ? "总量在设定时长内匀速推完，1…480 分钟。"
                     : "普通大剂量一次性推完。")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - 速度

    private var speedCard: some View {
        AapsCard {
            VStack(alignment: .leading, spacing: 10) {
                CardTitle(title: "大剂量速度")

                HStack(spacing: 10) {
                    Text(profile.bolusRateText)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(AppTheme.accent)
                        .padding(.horizontal, 12)
                        .frame(height: 34)
                        .background(AppTheme.accent.opacity(0.14))
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    Text(String(format: "1 U 约 %.0f 秒", profile.secondsPerUnit))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                }

                Text("在「设置 → 大剂量输注速率」里修改。")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - 操作

    private var actionCard: some View {
        AapsCard {
            VStack(alignment: .leading, spacing: 10) {
                Button {
                    showConfirm = true
                } label: {
                    Text(store.liveDeliveryEnabled ? "下一步：确认并下发" : "下一步：确认（干跑）")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(canDeliver ? AppTheme.accent : Color.secondary)
                        .frame(maxWidth: .infinity)
                        .frame(height: 44)
                        .background((canDeliver ? AppTheme.accent : Color.secondary).opacity(0.12))
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(!canDeliver)

                Text(store.liveDeliveryEnabled
                     ? "真实下发已开启：确认页会向泵写入。"
                     : "干跑模式：只生成命令与日志，不写泵。")
                    .font(.system(size: 12))
                    .foregroundStyle(store.liveDeliveryEnabled ? Color.red : Color.secondary)

                if let active = store.activeExtendedBolus {
                    Text(String(format: "已有方波/双波在输注（约剩 %.0f 分钟），不能叠加新的大剂量。",
                                max(0, active.date.addingTimeInterval(Double(active.durationMinutes) * 60).timeIntervalSinceNow / 60)))
                        .font(.system(size: 12))
                        .foregroundStyle(.red)
                }

                if ble.bolusDeliveryState != .idle {
                    Text("状态：\(ble.bolusDeliveryState.title)")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private static func timeText(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: date)
    }
}
