import SwiftUI

struct BolusView: View {
    @EnvironmentObject private var state: AppState
    @State private var carbs: Double = 0
    @State private var glucose: Double = 6.0
    @State private var extendedEnabled = false
    @State private var extendedHours: Double = 2

    private var carbDose: Double {
        max(0, carbs) / max(state.settings.icr, 0.1)
    }

    private var correctionDose: Double {
        (glucose - state.settings.target) / max(state.settings.isf, 0.1)
    }

    private var recommended: Double {
        max(0, min(state.settings.maxBolus, carbDose + correctionDose))
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    inputCard
                    resultCard
                    parametersCard
                    safetyCard
                }
                .padding(16)
            }
            .background(AppTheme.background.ignoresSafeArea())
            .navigationTitle("大剂量")
        }
    }

    private var inputCard: some View {
        Card {
            SectionTitle(text: "计算器")
            VStack(spacing: 14) {
                HStack {
                    Text("碳水")
                        .foregroundStyle(.secondary)
                    Spacer()
                    TextField("0", value: $carbs, format: .number)
                        .keyboardType(.decimalPad)
                        .multilineTextAlignment(.trailing)
                        .frame(width: 90)
                    Text("g")
                        .foregroundStyle(.secondary)
                }
                Divider().opacity(0.5)
                HStack {
                    Text("当前血糖")
                        .foregroundStyle(.secondary)
                    Spacer()
                    TextField("6.0", value: $glucose, format: .number)
                        .keyboardType(.decimalPad)
                        .multilineTextAlignment(.trailing)
                        .frame(width: 90)
                    Text("mmol/L")
                        .foregroundStyle(.secondary)
                }
                Divider().opacity(0.5)
                Toggle("扩展大剂量", isOn: $extendedEnabled)
                if extendedEnabled {
                    HStack {
                        Text("持续时长")
                            .foregroundStyle(.secondary)
                        Spacer()
                        Stepper(String(format: "%.0f 小时", extendedHours), value: $extendedHours, in: 1...8, step: 0.5)
                    }
                }
            }
            .padding(.top, 12)
        }
    }

    private var resultCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                Text("建议大剂量")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(String(format: "%.2f", recommended))
                        .font(.system(size: 40, weight: .bold, design: .rounded))
                        .foregroundStyle(AppTheme.accent)
                        .monospacedDigit()
                    Text("U")
                        .font(.headline)
                        .foregroundStyle(.secondary)
                }
                Divider().opacity(0.5)
                InfoRow(label: "碳水覆盖", value: String(format: "%.2f U", carbDose))
                InfoRow(label: "血糖校正", value: String(format: "%+.2f U", correctionDose))
                InfoRow(label: "上限", value: String(format: "%.1f U", state.settings.maxBolus))
            }
        }
    }

    private var parametersCard: some View {
        Card {
            SectionTitle(text: "使用中的参数")
            VStack(spacing: 10) {
                InfoRow(label: "碳水比（ICR）", value: String(format: "1 : %.1f g/U", state.settings.icr))
                InfoRow(label: "敏感系数（ISF）", value: String(format: "%.2f mmol/L/U", state.settings.isf))
                InfoRow(label: "目标血糖", value: String(format: "%.1f mmol/L", state.settings.target))
                if extendedEnabled {
                    InfoRow(label: "扩展方式", value: String(format: "%.0f%% / %.1f 小时", 50.0, extendedHours))
                }
            }
            .padding(.top, 10)
        }
    }

    private var safetyCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.shield.fill")
                    .foregroundStyle(AppTheme.warning)
                Text("v0.1 不下发输注指令")
                    .font(.subheadline.weight(.semibold))
            }
            Text("计算结果仅用于科研对照与本地记录。泵协议层尚未校准，应用不会向泵发送大剂量、基础率或临时基础率。")
                .font(.footnote)
                .foregroundStyle(.secondary)
            Button {
                // 只读版本：不发送
            } label: {
                Text("发送大剂量（未开放）")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .disabled(true)
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(AppTheme.warning.opacity(0.08))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(AppTheme.warning.opacity(0.25), lineWidth: 1)
        )
    }
}
