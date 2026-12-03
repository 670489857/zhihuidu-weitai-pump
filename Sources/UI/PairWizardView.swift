import SwiftUI

struct PairWizardView: View {
    @EnvironmentObject private var ble: EquilBLEManager
    @Environment(\.dismiss) private var dismiss

    @State private var step = 0
    @State private var selected: DiscoveredDevice?
    @State private var password = ""
    @State private var showExitConfirm = false
    @State private var includeAllDevices = false
    @FocusState private var passwordFocused: Bool

    private let totalSteps = 4

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                StepProgressIndicator(current: step + 1, total: totalSteps)

                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        Text(stepTitle)
                            .font(.title3.weight(.semibold))
                            .frame(maxWidth: .infinity, alignment: .leading)

                        stepBody
                    }
                    .padding(20)
                }

                bottomBar
            }
            .background(Color(uiColor: .systemBackground))
            .navigationTitle("配对")
            .navigationBarTitleDisplayMode(.inline)
            .navigationBarBackButtonHidden(true)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button {
                        if step == 3, ble.pairingState == .paired {
                            dismiss()
                        } else {
                            showExitConfirm = true
                        }
                    } label: {
                        Image(systemName: "chevron.left")
                    }
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("完成") { hideKeyboard() }
                }
            }
            .alert("退出配对？", isPresented: $showExitConfirm) {
                Button("继续配对", role: .cancel) {}
                Button("退出", role: .destructive) {
                    ble.stopScan()
                    if ble.linkState == .connected || ble.linkState == .connecting {
                        ble.disconnect()
                    }
                    dismiss()
                }
            } message: {
                Text("中途退出可能导致泵停留在未完成状态。")
            }
            .onChange(of: step) { newValue in
                if newValue == 1 {
                    selected = nil
                    ble.startScan(includeAll: includeAllDevices)
                } else {
                    ble.stopScan()
                }
            }
            .onChange(of: ble.pairingState) { newValue in
                if newValue == .paired, step == 2 {
                    passwordFocused = false
                    step = 3
                }
            }
            .onDisappear {
                ble.stopScan()
                if ble.pairingState != .paired,
                   ble.linkState == .connected || ble.linkState == .connecting {
                    ble.disconnect()
                }
            }
        }
        .interactiveDismissDisabled(isPairingRunning || step == 2)
    }

    private var stepTitle: String {
        switch step {
        case 0: return "装配"
        case 1: return "找到你的泵"
        case 2: return "输入配对密码"
        default: return "确认"
        }
    }

    @ViewBuilder
    private var stepBody: some View {
        switch step {
        case 0:
            VStack(alignment: .leading, spacing: 12) {
                BulletLine("准备好储药器与电池，泵体暂不贴到身上。")
                BulletLine("确认手机蓝牙已开启，泵在 1 米范围内。")
                BulletLine("配对会改写泵的绑定关系，请确认这台泵没有连接原厂控制器。")
                Callout(text: "配对只发送查询和密码命令，不会启动输注。", tone: .normal)
            }

        case 1:
            scanBody

        case 2:
            passwordBody

        default:
            confirmBody
        }
    }

    // MARK: - 扫描

    private var scanBody: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                if ble.isScanning {
                    ProgressView().controlSize(.small)
                    Text("正在扫描蓝牙广播…").font(.footnote).foregroundStyle(.secondary)
                } else {
                    Image(systemName: "antenna.radiowaves.left.and.right")
                        .foregroundStyle(.secondary)
                    Text("扫描已停止").font(.footnote).foregroundStyle(.secondary)
                }
                Spacer()
                Button(ble.isScanning ? "停止" : "重新扫描") {
                    if ble.isScanning {
                        ble.stopScan()
                    } else {
                        ble.startScan(includeAll: includeAllDevices)
                    }
                }
                .font(.footnote)
                .buttonStyle(.plain)
                .foregroundStyle(AppTheme.accent)
            }

            Toggle("显示全部蓝牙设备（诊断过滤）", isOn: $includeAllDevices)
                .font(.subheadline)
                .tint(AppTheme.accent)
                .onChange(of: includeAllDevices) { includeAll in
                    selected = nil
                    if ble.isScanning {
                        ble.startScan(includeAll: includeAll)
                    }
                }

            if ble.devices.isEmpty {
                Callout(text: ble.isScanning
                        ? "还没有收到任何 Equil 泵的广播。把泵靠近手机、确认已装电池并开机。"
                        : "没有发现泵。点「重新扫描」再试一次。",
                        tone: .warning)
            } else {
                VStack(spacing: 0) {
                    ForEach(ble.devices) { device in
                        Button {
                            selected = device
                        } label: {
                            deviceRow(device)
                        }
                        .buttonStyle(.plain)
                        if device.id != ble.devices.last?.id {
                            Divider().padding(.leading, 34)
                        }
                    }
                }
            }

            if let selected = selected {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    Text("已选：\(selected.name)")
                        .font(.caption)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
        }
    }

    private func deviceRow(_ device: DiscoveredDevice) -> some View {
        let isSelected = selected?.id == device.id
        return HStack(spacing: 12) {
            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 20))
                .foregroundStyle(isSelected ? AppTheme.accent : Color.secondary)
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 3) {
                Text(device.name)
                    .font(.system(size: 17, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text("SN \(serial(from: device.name))")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Text("\(device.rssi) dBm")
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
        .contentShape(Rectangle())
        .padding(.vertical, 12)
    }

    private func serial(from name: String) -> String {
        let parts = name.split(separator: "-").map { $0.trimmingCharacters(in: .whitespaces) }
        return parts.last ?? "—"
    }

    // MARK: - 密码

    private var passwordBody: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let selected = selected {
                VStack(spacing: 0) {
                    InfoRow(label: "设备", value: selected.name)
                    Divider().padding(.vertical, 8)
                    InfoRow(label: "序列号", value: serial(from: selected.name))
                }
                .padding(12)
                .background(AppTheme.card)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("配对密码（6 位数字）")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("\(password.count)/6")
                        .font(.caption2)
                        .monospacedDigit()
                        .foregroundStyle(PairingStore.isValid(password) ? Color.green : Color.secondary)
                }
                FieldShell {
                    TextField("6 位数字", text: $password)
                        .keyboardType(.numberPad)
                        .focused($passwordFocused)
                        .font(.system(.body, design: .monospaced))
                        .onChange(of: password) { newValue in
                            let filtered = String(newValue.filter { "0123456789".contains($0) }.prefix(6))
                            if filtered != newValue {
                                password = filtered
                            }
                        }
                }
            }

            Text("首次配对可自定义 6 位数字；已经配对过则必须输入泵里保存的原密码。不能使用 000000。")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            switch ble.pairingState {
            case .paired:
                Callout(text: "配对成功。", tone: .success)
            case .failed:
                Callout(text: "配对失败：\(ble.pairingDetail)", tone: .critical)
            case .querying, .writing, .awaitingPump:
                HStack(spacing: 10) {
                    ProgressView()
                    Text(ble.pairingDetail).font(.footnote.weight(.medium))
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(AppTheme.card)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            default:
                EmptyView()
            }

            Callout(text: "配对成功后，原厂控制器将无法再控制这台泵。密码请另行备份。", tone: .warning)
        }
        .onAppear {
            if password.isEmpty, let stored = PairingStore.shared.password {
                password = stored
            }
            passwordFocused = true
        }
    }

    // MARK: - 确认

    private var confirmBody: some View {
        VStack(alignment: .leading, spacing: 12) {
            InfoRow(label: "设备", value: selected?.name ?? ble.connectedName ?? "—")
            InfoRow(label: "序列号", value: serialText)
            InfoRow(label: "固件版本", value: ble.deviceInfo.map { "\($0.version)" } ?? "—")
            InfoRow(label: "容量", value: ble.deviceInfo.map { "\($0.capacity)" } ?? "—")
            InfoRow(label: "配对状态", value: ble.pairingState.rawValue,
                    valueColor: ble.pairingState == .paired ? Color.green : Color.secondary)
        }
    }

    private var serialText: String {
        if let info = ble.deviceInfo {
            return info.id.map { String(format: "%02X", $0) }.joined()
        }
        if let name = selected?.name ?? ble.connectedName {
            return serial(from: name)
        }
        return "—"
    }

    // MARK: - 底部

    private var bottomBar: some View {
        HStack(spacing: 10) {
            if step > 0, step < 3 {
                Button("上一步") {
                    passwordFocused = false
                    step = max(0, step - 1)
                }
                .buttonStyle(.bordered)
                .frame(maxWidth: .infinity)
                .disabled(isPairingRunning)
            }

            Button(primaryLabel) {
                advance()
            }
            .buttonStyle(.borderedProminent)
            .tint(step == 3 ? AppTheme.accent : .accentColor)
            .frame(maxWidth: .infinity)
            .disabled(!primaryEnabled)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.bar)
    }

    private var isPairingRunning: Bool {
        switch ble.pairingState {
        case .querying, .writing, .awaitingPump: return true
        default: return false
        }
    }

    private var primaryLabel: String {
        switch step {
        case 0: return "下一步"
        case 1: return "下一步"
        case 2: return isPairingRunning ? "配对中…" : (ble.pairingState == .failed ? "重试配对" : "开始配对")
        default: return "完成"
        }
    }

    private var primaryEnabled: Bool {
        switch step {
        case 1: return selected != nil
        case 2: return selected != nil && PairingStore.isValid(password) && !isPairingRunning
        default: return true
        }
    }

    private func advance() {
        switch step {
        case 1:
            ble.stopScan()
            step = 2
        case 2:
            guard let selected = selected else { return }
            ble.connect(selected, password: password)
        case 3:
            dismiss()
        default:
            step = min(totalSteps - 1, step + 1)
        }
    }
}
