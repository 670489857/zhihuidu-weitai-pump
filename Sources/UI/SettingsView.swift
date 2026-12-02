import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var state: AppState
    @EnvironmentObject private var ble: EquilBLEManager
    @State private var activeSheet: ActiveSheet?
    @State private var showResetAlert = false

    private enum ActiveSheet: Identifiable {
        case scanner
        case password

        var id: Int {
            switch self {
            case .scanner: return 0
            case .password: return 1
            }
        }
    }

    private var version: String {
        let short = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.2.0"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
        return "\(short) (\(build))"
    }

    var body: some View {
        NavigationStack {
            Form {
                personalSection
                pumpSection
                toolsSection
                dataSection
            }
            .scrollContentBackground(.hidden)
            .background(AppTheme.background)
            .navigationTitle("设置")
            .sheet(item: $activeSheet) { sheet in
                sheetContent(for: sheet)
            }
            .alert("恢复演示数据？", isPresented: $showResetAlert) {
                Button("取消", role: .cancel) {}
                Button("恢复", role: .destructive) {
                    state.resetLocalData()
                }
            } message: {
                Text("基础率、个人参数与泵信息将恢复为演示值。")
            }
        }
    }

    @ViewBuilder
    private func sheetContent(for sheet: ActiveSheet) -> some View {
        switch sheet {
        case .scanner:
            ScanView().environmentObject(ble)
        case .password:
            PairingSheet(deviceName: ble.connectedName ?? "微泰泵") { password in
                ble.updateStoredPassword(password)
            }
        }
    }

    private var personalSection: some View {
        Section {
            numberRow("碳水比 ICR", unit: "g/U", keyPath: \.icr)
            numberRow("敏感系数 ISF", unit: "mmol/L/U", keyPath: \.isf)
            numberRow("目标血糖", unit: "mmol/L", keyPath: \.target)
            numberRow("单次上限", unit: "U", keyPath: \.maxBolus)
            numberRow("基础率上限", unit: "U/h", keyPath: \.maxBasal)
            numberRow("胰岛素作用时间", unit: "h", keyPath: \.dia)
        } header: {
            Text("个人参数")
        } footer: {
            Text("仅本地计算使用，v0.2 不会同步到泵。")
        }
    }

    private var pumpSection: some View {
        Section {
            statusRow("蓝牙", value: ble.bluetoothStateText)
            statusRow("链路", value: ble.linkState.rawValue,
                      color: ble.linkState == .connected ? .green : .gray)
            if let name = ble.connectedName {
                statusRow("设备", value: name)
            }
            statusRow("配对状态", value: ble.pairingState.rawValue,
                      color: ble.pairingState == .paired ? .green : .secondary)
            statusRow("配对密码", value: ble.hasStoredPassword ? "已设置（6 位）" : "未设置",
                      color: ble.hasStoredPassword ? AppTheme.accent : .secondary)

            Button {
                activeSheet = .password
            } label: {
                Label(ble.hasStoredPassword ? "修改配对密码" : "设置配对密码", systemImage: "key")
            }

            if ble.hasStoredPassword {
                Button(role: .destructive) {
                    ble.clearStoredPassword()
                } label: {
                    Text("清除本机配对密码")
                }
            }

            Button {
                activeSheet = .scanner
            } label: {
                Label("扫描并连接", systemImage: "dot.radiowaves.left.and.right")
            }

            if ble.linkState == .connected {
                Button(role: .destructive) {
                    ble.disconnect()
                } label: {
                    Text("断开连接")
                }
            }
        } header: {
            Text("泵与连接")
        } footer: {
            Text("配对密码为 6 位数字，不能是 000000。配对时会写入泵并回读校验；清除只影响本机保存。")
        }
    }

    private var toolsSection: some View {
        Section("科研工具") {
            NavigationLink {
                LogView().environmentObject(ble)
            } label: {
                HStack {
                    Label("通信日志", systemImage: "terminal")
                    Spacer()
                    Text("\(ble.log.count)").foregroundStyle(.secondary)
                }
            }
            NavigationLink {
                AboutView()
            } label: {
                Label("关于与免责声明", systemImage: "info.circle")
            }
        }
    }

    private var dataSection: some View {
        Section {
            Button(role: .destructive) {
                showResetAlert = true
            } label: {
                Text("恢复演示数据")
            }
        } header: {
            Text("数据")
        } footer: {
            Text("版本 \(version) · 包名 com.zhihuidu.weitai.pump")
        }
    }

    private func statusRow(_ title: String, value: String, color: Color = .secondary) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(value).foregroundStyle(color)
        }
    }

    private func numberRow(_ title: String, unit: String, keyPath: WritableKeyPath<PumpSettings, Double>) -> some View {
        HStack {
            Text(title)
            Spacer()
            TextField("0", value: binding(keyPath), format: .number)
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
                .frame(width: 76)
            Text(unit)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 66, alignment: .leading)
        }
    }

    private func binding(_ keyPath: WritableKeyPath<PumpSettings, Double>) -> Binding<Double> {
        Binding(
            get: { state.settings[keyPath: keyPath] },
            set: { state.settings[keyPath: keyPath] = $0 }
        )
    }
}

struct LogView: View {
    @EnvironmentObject private var ble: EquilBLEManager

    var body: some View {
        List {
            if ble.log.isEmpty {
                Text("暂无通信日志").foregroundStyle(.secondary)
            }
            ForEach(ble.log, id: \.self) { line in
                Text(line)
                    .font(.caption.monospaced())
            }
        }
        .scrollContentBackground(.hidden)
        .background(AppTheme.background)
        .navigationTitle("通信日志")
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button("清空") { ble.clearLog() }
            }
        }
    }
}

struct AboutView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Card {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("微泰科研泵")
                            .font(.title3.bold())
                        Text("iOS 独立客户端 · v0.2")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        Text("面向微泰贴敷式胰岛素泵（科研版）的移动端研究工具。")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }

                Card {
                    SectionTitle(text: "当前实现")
                    VStack(alignment: .leading, spacing: 10) {
                        bullet("BLE 扫描（设备名含 Equil）、连接、GATT 发现与通知订阅")
                        bullet("6 位配对密码录入、校验、Keychain 保存与 BLE 写入/回读确认")
                        bullet(EquilProtocolStatus.transport)
                        bullet(EquilProtocolStatus.frame)
                        bullet(EquilProtocolStatus.commands)
                    }
                    .padding(.top, 10)
                }

                Card {
                    SectionTitle(text: "安全边界")
                    VStack(alignment: .leading, spacing: 8) {
                        Text("v0.2 仅发送查询与配对命令，不发送基础率、大剂量、临时基础率、排气、回退等任何输注指令。")
                        Text("本应用仅用于科研与工程验证，不构成医疗器械，不用于临床诊疗或患者自我管理。")
                        Text("如接入真实泵，请先在台架环境验证帧层、校验和与命令语义，并保留泵端物理急停手段。")
                    }
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.top, 10)
                }

                Text("© 2026 微泰科研泵 · 仅供研究使用")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity, alignment: .center)
            }
            .padding(16)
        }
        .background(AppTheme.background.ignoresSafeArea())
        .navigationTitle("关于")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func bullet(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Circle()
                .fill(AppTheme.accent)
                .frame(width: 5, height: 5)
                .padding(.top, 6)
            Text(text)
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }
}
