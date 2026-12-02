import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var ble: EquilBLEManager
    @Environment(\.dismiss) private var dismiss

    @State private var password = ""
    @State private var passwordMessage: String?
    @State private var showPairWizard = false

    private var version: String {
        let short = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.2.0"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
        return "\(short) (\(build))"
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    connectionCard
                    passwordCard
                    toolsCard

                    Text("版本 \(version) · 包名 com.zhihuidu.weitai.pump")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 8)
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 32)
            }
            .background(AppTheme.background)
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("关闭") { dismiss() }
                }
            }
            .onAppear {
                password = PairingStore.shared.password ?? ""
            }
            .sheet(isPresented: $showPairWizard) {
                PairWizardView()
                    .environmentObject(ble)
            }
        }
    }

    private var connectionCard: some View {
        AapsCard {
            VStack(alignment: .leading, spacing: 12) {
                CardTitle(title: "连接", caption: "只显示 Equil 泵；配对会独占 BLE 连接。")

                InfoRow(label: "蓝牙", value: ble.bluetoothStateText)
                Divider()
                InfoRow(label: "链路", value: ble.linkState.rawValue,
                        valueColor: ble.linkState == .connected ? Color.green : Color.secondary)
                if let name = ble.connectedName {
                    Divider()
                    InfoRow(label: "设备", value: name)
                }
                Divider()
                InfoRow(label: "配对状态", value: ble.pairingState.rawValue,
                        valueColor: ble.pairingState == .paired ? Color.green : Color.secondary)

                HStack(spacing: 10) {
                    Button {
                        showPairWizard = true
                    } label: {
                        Text("扫描并配对")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(AppTheme.accent)
                            .padding(.horizontal, 14)
                            .frame(height: 38)
                            .background(AppTheme.accent.opacity(0.12))
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                    .buttonStyle(.plain)

                    if ble.linkState == .connected {
                        Button {
                            ble.disconnect()
                        } label: {
                            Text("断开连接")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(.red)
                                .padding(.horizontal, 14)
                                .frame(height: 38)
                                .background(Color.red.opacity(0.10))
                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private var passwordCard: some View {
        AapsCard {
            VStack(alignment: .leading, spacing: 12) {
                CardTitle(title: "配对密码", caption: "6 位数字，不能是 000000。")

                HStack(spacing: 6) {
                    Text("当前状态")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Spacer()
                    ValuePill(text: ble.hasStoredPassword ? "已设置" : "未设置",
                              tint: ble.hasStoredPassword ? Color.green : Color.secondary)
                }

                FieldShell {
                    TextField("6 位数字", text: $password)
                        .keyboardType(.numberPad)
                        .font(.system(.body, design: .monospaced))
                        .onChange(of: password) { newValue in
                            let filtered = String(newValue.filter { "0123456789".contains($0) }.prefix(6))
                            if filtered != newValue {
                                password = filtered
                            }
                            passwordMessage = nil
                        }
                }

                HStack(spacing: 10) {
                    Button {
                        savePassword()
                    } label: {
                        Text(ble.hasStoredPassword ? "更新密码" : "保存密码")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 16)
                            .frame(height: 38)
                            .background(PairingStore.isValid(password) ? AppTheme.accent : Color.gray.opacity(0.45))
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(!PairingStore.isValid(password))

                    if ble.hasStoredPassword {
                        Button {
                            ble.clearStoredPassword()
                            password = ""
                            passwordMessage = "已清除本机密码"
                        } label: {
                            Text("清除")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(.red)
                                .padding(.horizontal, 16)
                                .frame(height: 38)
                                .background(Color.red.opacity(0.10))
                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }

                if let passwordMessage = passwordMessage {
                    Text(passwordMessage)
                        .font(.caption)
                        .foregroundStyle(passwordMessage.contains("失败") ? Color.red : Color.secondary)
                }

                Text("保存后会立即用新密码重试配对；已配对时修改密码可能被泵拒绝。")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func savePassword() {
        guard PairingStore.isValid(password) else {
            passwordMessage = "密码格式不正确"
            return
        }
        if ble.updateStoredPassword(password) {
            passwordMessage = "密码已保存"
            if ble.linkState == .connected {
                ble.retryPairing()
            }
        } else {
            passwordMessage = "保存失败"
        }
    }

    private var toolsCard: some View {
        AapsCard {
            VStack(alignment: .leading, spacing: 0) {
                CardTitle(title: "工具")

                NavigationLink {
                    LogView().environmentObject(ble)
                } label: {
                    HStack {
                        Label("通信日志", systemImage: "terminal")
                            .font(.subheadline)
                        Spacer()
                        Text("\(ble.log.count)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Image(systemName: "chevron.right")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                    .padding(.vertical, 12)
                }
                .buttonStyle(.plain)

                Divider()

                NavigationLink {
                    AboutView()
                } label: {
                    HStack {
                        Label("关于与免责声明", systemImage: "info.circle")
                            .font(.subheadline)
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                    .padding(.vertical, 12)
                }
                .buttonStyle(.plain)
            }
        }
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
        .listStyle(.insetGrouped)
        .navigationTitle("通信日志")
        .navigationBarTitleDisplayMode(.inline)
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
            VStack(alignment: .leading, spacing: 12) {
                AapsCard {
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

                AapsCard {
                    VStack(alignment: .leading, spacing: 10) {
                        CardTitle(title: "当前实现")
                        aboutBullet("BLE 扫描、连接、GATT 发现与通知订阅")
                        aboutBullet("6 位配对密码录入、校验、Keychain 保存与 BLE 写入/回读确认")
                        aboutBullet(EquilProtocolStatus.transport)
                        aboutBullet(EquilProtocolStatus.frame)
                        aboutBullet(EquilProtocolStatus.commands)
                    }
                }

                AapsCard {
                    VStack(alignment: .leading, spacing: 8) {
                        CardTitle(title: "安全边界")
                        Text("v0.2 仅发送查询与配对命令，不发送基础率、大剂量、临时基础率、排气、回退等任何输注指令。")
                        Text("本应用仅用于科研与工程验证，不构成医疗器械，不用于临床诊疗或患者自我管理。")
                        Text("如接入真实泵，请先在台架环境验证帧层、校验和与命令语义，并保留泵端物理急停手段。")
                    }
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                }

                Text("© 2026 微泰科研泵 · 仅供研究使用")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.top, 8)
            }
            .padding(16)
        }
        .background(AppTheme.background)
        .navigationTitle("关于")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func aboutBullet(_ text: String) -> some View {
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
