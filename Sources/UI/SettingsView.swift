import SwiftUI
import UIKit

struct SettingsView: View {
    @EnvironmentObject private var ble: EquilBLEManager
    @EnvironmentObject private var bolus: BolusStore

    @State private var password = ""
    @State private var passwordMessage: String?
    @State private var showPairWizard = false

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                connectionCard
                passwordCard
                profileCard
                deliveryCard
                recordsCard
                toolsCard

                Text("版本 \(AppVersion.display) · 包名 com.zhihuidu.weitai.pump")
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
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("设置")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            password = PairingStore.shared.password ?? ""
        }
        .sheet(isPresented: $showPairWizard) {
            PairWizardView()
                .environmentObject(ble)
        }
    }

    // MARK: - 连接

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

    // MARK: - 密码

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

    // MARK: - 个人参数

    private var profileCard: some View {
        AapsCard {
            VStack(alignment: .leading, spacing: 12) {
                CardTitle(title: "大剂量参数", caption: "计算器与手动输入共用；修改后立即生效。")

                ProfileNumberRow(title: "碳水比 ICR", unit: "g/U", value: $bolus.profile.icr)
                Divider().opacity(0.5)
                ProfileNumberRow(title: "敏感系数 ISF", unit: "mmol/L/U", value: $bolus.profile.isf)
                Divider().opacity(0.5)
                ProfileNumberRow(title: "目标血糖", unit: "mmol/L", value: $bolus.profile.target)
                Divider().opacity(0.5)
                ProfileNumberRow(title: "最大大剂量", unit: "U", value: $bolus.profile.maxBolus)
                Divider().opacity(0.5)
                ProfileNumberRow(title: "基础率基准", unit: "U/h", value: $bolus.profile.basalRate)
                Divider().opacity(0.5)
                ProfileNumberRow(title: "作用时间 DIA", unit: "h", value: $bolus.profile.dia)

                Divider()

                HStack {
                    Text("大剂量速度")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Picker("大剂量速度", selection: $bolus.profile.speed) {
                        ForEach(BolusSpeed.allCases) { speed in
                            Text(speed.title).tag(speed)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 180)
                }

                Text(bolus.profile.speed.detail)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
    }

    // MARK: - 下发开关

    private var deliveryCard: some View {
        AapsCard {
            VStack(alignment: .leading, spacing: 12) {
                CardTitle(title: "大剂量下发", caption: "大剂量与临时基础率共用；默认干跑，只生成命令与日志，不写泵。")

                Toggle(isOn: $bolus.liveDeliveryEnabled) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("允许真实下发")
                            .font(.subheadline.weight(.medium))
                        Text(bolus.liveDeliveryEnabled ? "已开启：确认页会向泵写入" : "已关闭：确认页只做干跑")
                            .font(.caption2)
                            .foregroundStyle(bolus.liveDeliveryEnabled ? Color.red : Color.secondary)
                    }
                }
                .tint(bolus.liveDeliveryEnabled ? .red : .green)

                Callout(text: EquilDeliveryCommand.caveat,
                        tone: bolus.liveDeliveryEnabled ? .critical : .warning)
            }
        }
    }

    // MARK: - 记录

    private var recordsCard: some View {
        AapsCard {
            VStack(alignment: .leading, spacing: 10) {
                CardTitle(title: "输注记录", caption: "只保存在本机，不上传。")

                InfoRow(label: "大剂量记录", value: "\(bolus.records.count) 条")
                InfoRow(label: "今日大剂量", value: String(format: "%.2f U", bolus.todayTotal))
                InfoRow(label: "临时基础率记录", value: "\(bolus.tempRecords.count) 条")

                if !bolus.records.isEmpty || !bolus.tempRecords.isEmpty {
                    HStack(spacing: 10) {
                        if !bolus.records.isEmpty {
                            Button {
                                bolus.clearRecords()
                            } label: {
                                Text("清空大剂量")
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(.red)
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 38)
                                    .background(Color.red.opacity(0.10))
                                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }

                        if !bolus.tempRecords.isEmpty {
                            Button {
                                bolus.clearTempRecords()
                            } label: {
                                Text("清空临时基础率")
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(.red)
                                    .frame(maxWidth: .infinity)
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
    }

    // MARK: - 工具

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

private struct ProfileNumberRow: View {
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
                .frame(width: 86)
            Text(unit)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 72, alignment: .leading)
        }
    }
}

struct LogView: View {
    @EnvironmentObject private var ble: EquilBLEManager
    @State private var copiedHint = false

    var body: some View {
        List {
            if ble.log.isEmpty {
                Text("暂无通信日志").foregroundStyle(.secondary)
            }
            ForEach(ble.log, id: \.self) { line in
                Text(line)
                    .font(.caption.monospaced())
                    .textSelection(.enabled)
                    .contextMenu {
                        Button {
                            UIPasteboard.general.string = line
                            showCopied()
                        } label: {
                            Label("复制此行", systemImage: "doc.on.doc")
                        }
                    }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("通信日志")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button {
                    UIPasteboard.general.string = ble.log.joined(separator: "\n")
                    showCopied()
                } label: {
                    Text(copiedHint ? "已复制" : "复制全部")
                }
                .disabled(ble.log.isEmpty)
            }
            ToolbarItem(placement: .navigationBarTrailing) {
                Button("清空") { ble.clearLog() }
                    .foregroundStyle(.red)
            }
        }
        .overlay(alignment: .bottom) {
            if copiedHint {
                Text("已复制到剪贴板")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(Color.black.opacity(0.75))
                    .clipShape(Capsule())
                    .padding(.bottom, 24)
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: copiedHint)
    }

    private func showCopied() {
        copiedHint = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            copiedHint = false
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
                        Text("iOS 独立客户端 · v\(AppVersion.display)")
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
                        aboutBullet("大剂量：计算器、手动输入、双波、方波、确认与本地记录")
                        aboutBullet("临时基础率：百分比 / 绝对值、时长、取消与本地记录")
                        aboutBullet(EquilProtocolStatus.transport)
                        aboutBullet(EquilProtocolStatus.frame)
                        aboutBullet(EquilProtocolStatus.commands)
                    }
                }

                AapsCard {
                    VStack(alignment: .leading, spacing: 8) {
                        CardTitle(title: "安全边界")
                        Text("大剂量与临时基础率下发默认处于「干跑」：只生成命令并写入通信日志，不向泵写入。需要在设置里手动打开「允许真实下发」才会发送。")
                        Text("大剂量命令的 op/param/字段布局仍需首次真机联调核对；本应用仅用于科研与工程验证，不构成医疗器械，不用于临床诊疗或患者自我管理。")
                        Text("接入真实泵前请先在台架环境验证帧层、校验和与命令语义，并保留泵端物理急停手段。")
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
