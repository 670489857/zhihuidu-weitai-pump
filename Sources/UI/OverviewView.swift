import SwiftUI

struct OverviewView: View {
    @EnvironmentObject private var state: AppState
    @EnvironmentObject private var ble: EquilBLEManager
    @State private var showScanner = false

    private var statusColor: Color {
        switch ble.linkState {
        case .connected: return .green
        case .connecting, .scanning: return AppTheme.warning
        case .failed: return .red
        case .idle: return .gray
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    linkCard
                    if ble.linkState == .connected {
                        pairingCard
                    }
                    pumpCard
                    metricGrid
                    eventCard
                    disclaimer
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .background(AppTheme.background.ignoresSafeArea())
            .navigationTitle("概览")
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        showScanner = true
                    } label: {
                        Image(systemName: "dot.radiowaves.left.and.right")
                    }
                }
            }
            .sheet(isPresented: $showScanner) {
                ScanView()
                    .environmentObject(ble)
            }
        }
    }

    private var linkCard: some View {
        Card {
            HStack(spacing: 12) {
                ZStack {
                    Circle()
                        .fill(statusColor.opacity(0.16))
                        .frame(width: 44, height: 44)
                    Circle()
                        .fill(statusColor)
                        .frame(width: 10, height: 10)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("微泰贴泵 · 科研版")
                        .font(.headline)
                    Text(ble.linkState == .connected ? ble.pairingState.rawValue : ble.linkState.rawValue)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button(ble.linkState == .connected ? "断开" : "连接") {
                    if ble.linkState == .connected {
                        ble.disconnect()
                    } else {
                        showScanner = true
                    }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
            if ble.linkState == .connected {
                Divider().padding(.vertical, 10)
                InfoRow(label: "设备", value: ble.connectedName ?? "—")
                InfoRow(label: "通知订阅", value: ble.notifyReady ? "已订阅" : "等待中",
                        valueColor: ble.notifyReady ? .green : AppTheme.warning)
            }
        }
    }

    private var pairingCard: some View {
        Card {
            HStack {
                SectionTitle(text: "配对流程")
                Spacer()
                Text(ble.pairingState.rawValue)
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(
                        Capsule().fill((ble.pairingState == .paired ? Color.green : AppTheme.warning).opacity(0.15))
                    )
                    .foregroundStyle(ble.pairingState == .paired ? .green : AppTheme.warning)
            }

            VStack(spacing: 12) {
                ForEach(ble.pairingSteps) { step in
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: icon(for: step.status))
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(color(for: step.status))
                            .frame(width: 20)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(step.title)
                                .font(.subheadline.weight(.medium))
                            Text(step.detail)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                    }
                }
            }
            .padding(.top, 12)

            if ble.pairingState == .awaitingPump {
                Text("密码已保存，但写入泵的鉴权命令尚未接通。本版本不会假装配对成功。")
                    .font(.caption)
                    .foregroundStyle(AppTheme.warning)
                    .padding(.top, 12)
            }
        }
    }

    private func icon(for status: PairingStep.Status) -> String {
        switch status {
        case .done: return "checkmark.circle.fill"
        case .doing: return "clock.fill"
        case .blocked: return "exclamationmark.triangle.fill"
        case .todo: return "circle"
        }
    }

    private func color(for status: PairingStep.Status) -> Color {
        switch status {
        case .done: return AppTheme.accent
        case .doing: return AppTheme.warning
        case .blocked: return AppTheme.warning
        case .todo: return .gray
        }
    }

    private var pumpCard: some View {
        Card {
            HStack {
                SectionTitle(text: "泵信息")
                Spacer()
                Text(ble.linkState == .connected ? "实时" : "演示")
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(
                        Capsule().fill((ble.linkState == .connected ? Color.green : AppTheme.accent).opacity(0.15))
                    )
                    .foregroundStyle(ble.linkState == .connected ? .green : AppTheme.accent)
            }
            VStack(spacing: 10) {
                InfoRow(label: "型号", value: state.info.model)
                InfoRow(label: "序列号", value: state.info.serial)
                InfoRow(label: "固件", value: state.info.firmware)
                InfoRow(label: "运行模式", value: state.info.mode)
                InfoRow(label: "最后同步", value: state.info.lastSync.formatted(date: .abbreviated, time: .shortened))
            }
            .padding(.top, 12)
        }
    }

    private var metricGrid: some View {
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
            MetricTile(title: "电量", value: "\(state.info.batteryPercent)", unit: "%", icon: "battery.75", tint: state.info.batteryPercent > 20 ? AppTheme.accent : AppTheme.warning)
            MetricTile(title: "储药器", value: String(format: "%.1f", state.info.reservoirUnits), unit: "U", icon: "drop.fill")
            MetricTile(title: "当前基础率", value: String(format: "%.2f", state.info.basalRate), unit: "U/h", icon: "chart.bar.fill")
            MetricTile(title: "每日基础量", value: String(format: "%.2f", state.totalDailyBasal), unit: "U", icon: "sum")
        }
    }

    private var eventCard: some View {
        Card {
            SectionTitle(text: "通信事件")
            if ble.log.isEmpty {
                Text("暂无事件。点击右上角扫描并连接泵。")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .padding(.top, 10)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(ble.log.prefix(4), id: \.self) { line in
                        Text(line)
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .padding(.top, 10)
            }
        }
    }

    private var disclaimer: some View {
        Text("科研用途 · v0.2 只读：不发送基础率、大剂量或临时基础率指令。请勿用于临床诊疗。")
            .font(.footnote)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 4)
            .padding(.top, 4)
    }
}
