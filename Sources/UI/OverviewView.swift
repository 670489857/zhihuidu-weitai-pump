import SwiftUI

struct OverviewView: View {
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
                    deviceCard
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

            if ble.pairingState == .failed {
                Text(ble.pairingDetail)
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

    private var deviceCard: some View {
        Card {
            HStack {
                SectionTitle(text: "泵信息")
                Spacer()
                Text(ble.deviceInfo == nil ? "未读取" : "已读取")
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(
                        Capsule().fill((ble.deviceInfo == nil ? Color.gray : Color.green).opacity(0.15))
                    )
                    .foregroundStyle(ble.deviceInfo == nil ? Color.secondary : Color.green)
            }

            if let info = ble.deviceInfo {
                VStack(spacing: 10) {
                    InfoRow(label: "设备 ID", value: hexID(info.id))
                    InfoRow(label: "固件版本", value: "\(info.version)")
                    InfoRow(label: "容量", value: "\(info.capacity)")
                    InfoRow(label: "泵端密码", value: info.model == 0 ? "未设置" : "已设置",
                            valueColor: info.model == 0 ? AppTheme.warning : .green)
                }
                .padding(.top, 12)
            } else {
                Text(ble.linkState == .connected ? "等待泵返回设备信息…" : "连接并配对后显示泵返回的设备信息。")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .padding(.top, 10)
            }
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
        Text("科研用途 · v0.2 仅配对：不发送基础率、大剂量或临时基础率指令。请勿用于临床诊疗。")
            .font(.footnote)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 4)
            .padding(.top, 4)
    }

    private func hexID(_ bytes: [UInt8]) -> String {
        bytes.map { String(format: "%02X", $0) }.joined()
    }
}
