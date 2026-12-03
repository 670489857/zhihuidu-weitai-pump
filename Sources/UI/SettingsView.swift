import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var ble: EquilBLEManager
    @EnvironmentObject private var bolus: BolusStore

    @State private var password = ""
    @State private var passwordMessage: String?
    @State private var showPairWizard = false

    @State private var quickBolusText = "0.05"
    @State private var tempRateText = "0.5"
    @State private var tempMinutesText = "30"
    @State private var squareUnitsText = "1"
    @State private var squareMinutesText = "60"
    @State private var maxBolusText = "10"
    @State private var maxBasalText = "5"
    @State private var lowReservoirText = "10"

    @State private var pendingBolusPlan: BolusPlan?
    @State private var pendingTempPlan: TempBasalPlan?
    @State private var showBolusConfirm = false
    @State private var showTempConfirm = false
    @State private var activeAlert: ActiveAlert?

    private enum ActiveAlert: Identifiable {
        case cancelTemp
        case cancelBolus
        case liveDelivery
        case result(String)

        var id: String {
            switch self {
            case .cancelTemp: return "cancelTemp"
            case .cancelBolus: return "cancelBolus"
            case .liveDelivery: return "liveDelivery"
            case .result(let message): return "result-\(message)"
            }
        }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                bolusCard
                tempBasalCard
                squareBolusCard
                alarmCard
                maxBolusCard
                speedCard
                maxBasalCard
                lowReservoirCard
                pumpStatusCard
                safetyLimitsCard
                pumpSettingsStatusCard
                deliveryCard
                connectionCard
                passwordCard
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
        .navigationTitle("参数设置")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button("写入") { writePumpSettingsToPump() }
                    .disabled(!canWritePumpSettings)
            }
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("完成") { hideKeyboard() }
            }
        }
        .onAppear {
            password = PairingStore.shared.password ?? ""
            maxBolusText = String(format: "%.2f", bolus.profile.safeMaxBolus)
            maxBasalText = String(format: "%.2f", bolus.profile.safeMaxBasalRate)
            lowReservoirText = String(format: "%.0f", bolus.lowReservoirThreshold)
            if ble.linkState == .connected, ble.pairingState == .paired,
               !ble.isReadingPumpSettings {
                ble.readAllPumpParameters()
            }
        }
        .sheet(isPresented: $showPairWizard) {
            PairWizardView()
                .environmentObject(ble)
        }
        .sheet(isPresented: $showBolusConfirm) {
            if let plan = pendingBolusPlan {
                BolusConfirmView(plan: plan)
                    .environmentObject(ble)
                    .environmentObject(bolus)
            }
        }
        .sheet(isPresented: $showTempConfirm) {
            if let plan = pendingTempPlan {
                TempBasalConfirmView(plan: plan)
                    .environmentObject(ble)
                    .environmentObject(bolus)
            }
        }
        .alert(item: $activeAlert) { item in
            switch item {
            case .cancelTemp:
                return Alert(
                    title: Text("取消临时基础率？"),
                    message: Text(bolus.liveDeliveryEnabled
                                  ? "将向已配对泵发送取消临时基础率命令。"
                                  : "当前是干跑：只记录日志，不会向泵写入。"),
                    primaryButton: .destructive(Text("取消临时基础率")) { cancelTempBasal() },
                    secondaryButton: .cancel(Text("保留"))
                )
            case .cancelBolus:
                return Alert(
                    title: Text("取消大剂量？"),
                    message: Text(bolus.liveDeliveryEnabled
                                  ? "将向已配对泵发送停止大剂量命令。"
                                  : "当前是干跑：只记录日志，不会向泵写入。"),
                    primaryButton: .destructive(Text("停止输注")) { cancelBolus() },
                    secondaryButton: .cancel(Text("保留"))
                )
            case .liveDelivery:
                return Alert(
                    title: Text("开启真实下发？"),
                    message: Text("开启后确认页会向泵写入。请先完成台架/真机验证，并保留泵端物理急停手段。"),
                    primaryButton: .destructive(Text("开启真实下发")) { bolus.liveDeliveryEnabled = true },
                    secondaryButton: .cancel(Text("取消"))
                )
            case .result(let message):
                return Alert(
                    title: Text("操作结果"),
                    message: Text(message),
                    dismissButton: .default(Text("好"))
                )
            }
        }
    }

    // MARK: - 大剂量

    private var quickBolusUnits: Double? {
        let value = Double(quickBolusText.replacingOccurrences(of: ",", with: "."))
        guard let value = value, value > 0 else { return nil }
        return value
    }

    private var bolusCard: some View {
        AapsCard {
            VStack(alignment: .leading, spacing: 12) {
                CardTitle(title: "大剂量")

                HStack(spacing: 10) {
                    FieldShell {
                        TextField("0.05", text: $quickBolusText)
                            .keyboardType(.decimalPad)
                            .monospacedDigit()
                    }
                    Text("U")
                        .font(.system(size: 14))
                        .foregroundStyle(.secondary)
                }

                actionPill("输注", tint: AppTheme.accent, enabled: canDeliverBolus) {
                    sendQuickBolus()
                }

                Text(String(format: "普通波形 · 步长 0.10 U · %@ · 预计 %.0f 秒（仅预估）",
                            bolus.profile.bolusRateText,
                            max(1, (quickBolusUnits ?? 0) * bolus.profile.secondsPerUnit)))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)

                if let active = bolus.activeExtendedBolus {
                    Text(String(format: "方波/双波输注中（约剩 %.0f 分钟），暂不能再开一针。",
                                max(0, active.date.addingTimeInterval(Double(active.durationMinutes) * 60).timeIntervalSinceNow / 60)))
                        .font(.system(size: 12))
                        .foregroundStyle(.red)
                } else if let last = bolus.lastRecord {
                    Text(String(format: "最近一次 %.2f U（%@）", last.total, Self.timeText(last.date)))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    // MARK: - 临时基础率

    private var tempRate: Double? {
        let value = Double(tempRateText.replacingOccurrences(of: ",", with: "."))
        guard let value = value, value > 0 else { return nil }
        return value
    }

    private var tempMinutes: Int? {
        guard let value = Int(tempMinutesText.trimmingCharacters(in: .whitespaces)),
              (30...1440).contains(value) else { return nil }
        return value
    }

    private var tempBasalCard: some View {
        AapsCard {
            VStack(alignment: .leading, spacing: 12) {
                CardTitle(title: "临时基础率")

                HStack(spacing: 10) {
                    FieldShell {
                        TextField("0.5", text: $tempRateText)
                            .keyboardType(.decimalPad)
                            .monospacedDigit()
                    }
                    Text("U/h")
                        .font(.system(size: 14))
                        .foregroundStyle(.secondary)
                }

                HStack(spacing: 10) {
                    FieldShell {
                        TextField("30", text: $tempMinutesText)
                            .keyboardType(.numberPad)
                            .monospacedDigit()
                    }
                    Text("分钟")
                        .font(.system(size: 14))
                        .foregroundStyle(.secondary)
                }

                HStack(spacing: 10) {
                    actionPill("设置", tint: AppTheme.accent, enabled: canDeliver && tempRate != nil && tempMinutes != nil) {
                        sendTempBasal()
                    }
                    actionPill("取消", tint: .red, enabled: canDeliver) {
                        activeAlert = .cancelTemp
                    }
                }

                Text(tempBasalStatusText)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)

                Text("绝对值下发，30…1440 分钟（泵端最小 30 分钟）；到达时长后泵应自动恢复基础率。")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - 方波大剂量

    private var squareUnits: Double? {
        let value = Double(squareUnitsText.replacingOccurrences(of: ",", with: "."))
        guard let value = value, value > 0 else { return nil }
        return value
    }

    private var squareMinutes: Int? {
        guard let value = Int(squareMinutesText.trimmingCharacters(in: .whitespaces)),
              (1...480).contains(value) else { return nil }
        return value
    }

    private var squareBolusCard: some View {
        AapsCard {
            VStack(alignment: .leading, spacing: 12) {
                CardTitle(title: "方波大剂量")

                HStack(spacing: 10) {
                    FieldShell {
                        TextField("1", text: $squareUnitsText)
                            .keyboardType(.decimalPad)
                            .monospacedDigit()
                    }
                    Text("U")
                        .font(.system(size: 14))
                        .foregroundStyle(.secondary)
                }

                HStack(spacing: 10) {
                    FieldShell {
                        TextField("60", text: $squareMinutesText)
                            .keyboardType(.numberPad)
                            .monospacedDigit()
                    }
                    Text("分钟")
                        .font(.system(size: 14))
                        .foregroundStyle(.secondary)
                }

                HStack(spacing: 10) {
                    actionPill("设置", tint: AppTheme.accent,
                               enabled: canDeliverBolus && squareUnits != nil && squareMinutes != nil) {
                        sendSquareBolus()
                    }
                    actionPill("取消", tint: .red, enabled: canDeliver) {
                        activeAlert = .cancelBolus
                    }
                }

                Text(squareStatusText)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)

                Text("总剂量在时长内匀速推完，不是一次打完。时长 1…480 分钟。")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var canDeliver: Bool {
        ble.linkState == .connected && ble.pairingState == .paired
    }

    /// 有方波/双波扩展段时，禁止再开一针，但临时基础率和“取消”仍可用。
    private var canDeliverBolus: Bool {
        canDeliver && bolus.activeExtendedBolus == nil
    }

    private var tempBasalStatusText: String {
        if let active = bolus.activeTempRecord {
            return String(format: "当前：%.2f U/h · 剩余约 %.0f 分钟（%@）",
                          active.rate,
                          max(0, active.date.addingTimeInterval(Double(active.durationMinutes) * 60).timeIntervalSinceNow / 60),
                          Self.timeText(active.date))
        }
        if let last = bolus.lastTempRecord {
            return String(format: "当前：无 · 上次 %.2f U/h / %.0f 分钟（%@）",
                          last.rate, Double(last.durationMinutes), Self.timeText(last.date))
        }
        return "当前：无"
    }

    private var squareStatusText: String {
        if let active = bolus.activeExtendedBolus {
            return String(format: "进行中：约剩 %.0f 分钟（%@）",
                          max(0, active.date.addingTimeInterval(Double(active.durationMinutes) * 60).timeIntervalSinceNow / 60),
                          Self.timeText(active.date))
        }
        guard let last = bolus.records.first(where: { $0.wave == .square }) else { return "当前：无" }
        return String(format: "最近方波：%.2f U（%@）", last.total, Self.timeText(last.date))
    }

    private func actionPill(_ title: String, tint: Color, enabled: Bool = true,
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

    private func sendQuickBolus() {
        guard let units = quickBolusUnits else { return }
        var draft = BolusDraft()
        draft.mode = .manual
        draft.manualUnits = units
        draft.wave = .normal
        pendingBolusPlan = BolusCalculator.plan(draft: draft, profile: bolus.profile)
        showBolusConfirm = true
    }

    private func sendSquareBolus() {
        guard let units = squareUnits, let minutes = squareMinutes else { return }
        var draft = BolusDraft()
        draft.mode = .manual
        draft.manualUnits = units
        draft.wave = .square
        draft.extendedHours = Double(minutes) / 60
        pendingBolusPlan = BolusCalculator.plan(draft: draft, profile: bolus.profile)
        showBolusConfirm = true
    }

    private func sendTempBasal() {
        guard let rate = tempRate, let minutes = tempMinutes else { return }
        var draft = TempBasalDraft()
        draft.mode = .absolute
        draft.absoluteRate = rate
        draft.hours = Double(minutes) / 60
        pendingTempPlan = TempBasalCalculator.plan(draft: draft, profile: bolus.profile)
        showTempConfirm = true
    }

    private func cancelTempBasal() {
        let dryRun = !bolus.liveDeliveryEnabled
        ble.cancelTempBasal(dryRun: dryRun) { result in
            switch result {
            case .success:
                if dryRun {
                    let record = TempBasalRecord(mode: .absolute,
                                                 percent: 0,
                                                 rate: bolus.activeTempRecord?.rate ?? 0,
                                                 durationMinutes: 0,
                                                 status: .dryRun,
                                                 note: "干跑：取消临时基础率")
                    bolus.insertTemp(record)
                }
                showResult(dryRun ? "干跑完成：取消命令只写日志。" : "泵已回执，取消临时基础率命令已下发。")
            case .failure(let error):
                showResult("取消临时基础率失败：\(error.message)")
            }
        }
    }

    private func cancelBolus() {
        let dryRun = !bolus.liveDeliveryEnabled
        ble.stopBolus(dryRun: dryRun) { result in
            switch result {
            case .success:
                if !dryRun {
                    bolus.cancelActiveExtendedBolus(note: "泵已回执，用户停止方波/双波")
                }
                showResult(dryRun ? "干跑完成：停止命令只写日志。" : "泵已回执，停止大剂量命令已下发。")
            case .failure(let error):
                showResult("停止大剂量失败：\(error.message)")
            }
        }
    }

    private func showResult(_ message: String) {
        // 让当前 alert 先完成消失，再弹结果，避免同一个 alert(item:) 被吞掉。
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            activeAlert = .result(message)
        }
    }

    private static func timeText(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "MM/dd HH:mm"
        return formatter.string(from: date)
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
                        Text(ble.hasStoredPassword ? "验证并更换" : "验证并保存")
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

                Text("不会先保存再配对：输入后只是候选密码，泵确认配对成功后才写入 Keychain；输错不会覆盖原来的正确密码。")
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
        // 不在这里保存 Keychain。先作为候选密码去配对，泵确认成功后才落盘；
        // 输错密码不会覆盖原来的正确密码。
        if ble.beginPasswordChange(password) {
            passwordMessage = ble.linkState == .connected
                ? "已用新密码重试配对；配对成功后才保存。"
                : "已记录本次候选密码；连接并配对成功后才保存。"
        } else {
            passwordMessage = "密码格式不正确"
        }
    }

    // MARK: - 报警与速度

    private var alarmCard: some View {
        AapsCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("报警方式")
                        .font(.system(size: 17, weight: .semibold))
                    Spacer()
                    Menu {
                        ForEach(AlarmStyle.allCases) { style in
                            Button(style.title) { bolus.alarmStyle = style }
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Text(bolus.alarmStyle.title)
                                .font(.system(size: 15, weight: .medium))
                            Image(systemName: "chevron.down")
                                .font(.system(size: 12, weight: .semibold))
                        }
                        .foregroundStyle(AppTheme.accent)
                        .padding(.horizontal, 12)
                        .frame(height: 34)
                        .background(AppTheme.accent.opacity(0.12))
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                }

                Text("已接入泵端提示音设置（param 11）；点右上角「写入」下发，默认干跑。")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var speedCard: some View {
        AapsCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .center, spacing: 10) {
                    Text("大剂量输注速率 [U/min]")
                        .font(.system(size: 17, weight: .semibold))
                    Spacer(minLength: 8)
                    Menu {
                        Button("1.5 U/min · 40 秒/U") { bolus.profile.bolusRate = 1.5 }
                        Button("3 U/min · 20 秒/U") { bolus.profile.bolusRate = 3.0 }
                    } label: {
                        HStack(spacing: 6) {
                            Text(bolus.profile.bolusRateText)
                                .font(.system(size: 15, weight: .medium))
                            Image(systemName: "chevron.down")
                                .font(.system(size: 12, weight: .semibold))
                        }
                        .foregroundStyle(AppTheme.accent)
                        .padding(.horizontal, 12)
                        .frame(height: 34)
                        .background(AppTheme.accent.opacity(0.12))
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                }

                Text("已接入泵端 param 10，并计入 ProfileBolus 的 interval0；点右上角「写入」下发，默认干跑。")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)

                Text(String(format: "按当前速率：1 U 约 %.0f 秒，0.05 U 约 %.0f 秒。", bolus.profile.secondsPerUnit, max(1, 0.05 * bolus.profile.secondsPerUnit)))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - 安全上限

    private var maxBolusCard: some View {
        AapsCard {
            VStack(alignment: .leading, spacing: 12) {
                CardTitle(title: "允许的最大大剂量值 [U]", caption: "1 - 25 U，超过会被截断")

                FieldShell {
                    TextField("10", text: $maxBolusText)
                        .keyboardType(.decimalPad)
                        .monospacedDigit()
                        .onChange(of: maxBolusText) { applyMaxBolus($0) }
                }

                Text(String(format: "当前上限：%.2f U", bolus.profile.safeMaxBolus))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)

                Text("已接入泵端 Setting（param 5，索引 8）；写入时其余字段沿用回读值。")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var maxBasalCard: some View {
        AapsCard {
            VStack(alignment: .leading, spacing: 12) {
                CardTitle(title: "最大基础率 [U/H]", caption: "0.5 - 15.0 U/H，App 侧上限")

                FieldShell {
                    TextField("5", text: $maxBasalText)
                        .keyboardType(.decimalPad)
                        .monospacedDigit()
                        .onChange(of: maxBasalText) { applyMaxBasal($0) }
                }

                Text(String(format: "当前上限：%.2f U/h · 临时基础率不会超过此值", bolus.profile.safeMaxBasalRate))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)

                Text("已接入泵端 Setting（param 5，索引 7）；App 侧同时作为临时基础率上限。")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func applyMaxBolus(_ text: String) {
        guard let value = Double(text.replacingOccurrences(of: ",", with: ".")),
              (1...25).contains(value) else { return }
        bolus.profile.maxBolus = (value * 100).rounded() / 100
    }

    private func applyMaxBasal(_ text: String) {
        guard let value = Double(text.replacingOccurrences(of: ",", with: ".")),
              (0.5...15).contains(value) else { return }
        bolus.profile.maxBasalLimit = (value * 100).rounded() / 100
    }

    private var lowReservoirCard: some View {
        AapsCard {
            VStack(alignment: .leading, spacing: 12) {
                CardTitle(title: "低药量报警阈值 [U]", caption: "10 - 50 U")

                FieldShell {
                    TextField("10", text: $lowReservoirText)
                        .keyboardType(.numberPad)
                        .monospacedDigit()
                        .onChange(of: lowReservoirText) { applyLowReservoir($0) }
                }

                Text(String(format: "当前阈值：%.0f U", bolus.lowReservoirThreshold))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)

                Text("已接入泵端 Setting（param 5，索引 3）；点右上角「写入」下发。")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func applyLowReservoir(_ text: String) {
        guard let value = Double(text.replacingOccurrences(of: ",", with: ".")),
              (10...50).contains(value) else { return }
        bolus.lowReservoirThreshold = (value * 10).rounded() / 10
    }

    // MARK: - 泵状态

    private var pumpStatusCard: some View {
        AapsCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("泵端状态")
                        .font(.system(size: 17, weight: .semibold))
                    Spacer()
                    Button {
                        ble.queryPumpStatus()
                    } label: {
                        Text(ble.isQueryingPumpStatus ? "查询中…" : "刷新")
                            .font(.caption)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(AppTheme.accent)
                    .disabled(ble.linkState != .connected || ble.pairingState != .paired || ble.isQueryingPumpStatus)
                    if let monitor = ble.pumpMonitor {
                        Text("更新 \(Self.timeText(monitor.receivedAt))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                if let monitor = ble.pumpMonitor {
                    InfoRow(label: "电池", value: monitor.batteryText)
                    Divider()
                    InfoRow(label: "储药器余量", value: monitor.reservoirText)
                    Divider()
                    InfoRow(label: "泵端基础速率", value: String(format: "%.3f U/h", monitor.basalUnitsPerHour))
                    Divider()
                    InfoRow(label: "泵端大剂量速率", value: String(format: "%.3f U/h", monitor.bolusUnitsPerHour))
                    if let event = bolus.pumpEvents.first {
                        Divider()
                        Text("最近事件：\(event.detailText)")
                            .font(.system(size: 12))
                            .foregroundStyle(event.isAlarm ? Color.red : Color.secondary)
                    }
                } else {
                    Text(ble.pumpMonitorStatus)
                        .font(.system(size: 12))
                        .foregroundStyle(.orange)
                }
            }
        }
    }

    private var safetyLimitsCard: some View {
        AapsCard {
            VStack(alignment: .leading, spacing: 18) {
                sliderRow("单次上限",
                          value: $bolus.profile.singleBolusLimit,
                          range: 0.5...25,
                          step: 0.5,
                          display: String(format: "%.2f U", bolus.profile.singleBolusLimit))
                sliderRow("每小时累计上限",
                          value: $bolus.profile.hourlyBolusLimit,
                          range: 0...100,
                          step: 1,
                          display: String(format: "%.1f U", bolus.profile.hourlyBolusLimit))
                sliderRow("最短间隔",
                          value: $bolus.profile.minIntervalSeconds,
                          range: 10...300,
                          step: 10,
                          display: String(format: "%.0f 秒", bolus.profile.safeMinInterval))
                sliderRow("余量保留下限",
                          value: $bolus.profile.reserveLowerLimit,
                          range: 0...50,
                          step: 1,
                          display: String(format: "%.0f U", bolus.profile.reserveLowerLimit))

                Text("单次、每小时累计、最短间隔、余量保留下限都会在下发前拦截；真实下发前必须已读到泵端储药器余量，读不到会直接拒绝。安全台账独立保存，清空输注记录不会清空它。")
                    .font(.system(size: 12))
                    .foregroundStyle(.orange)
            }
        }
    }

    private func sliderRow(_ title: String,
                           value: Binding<Double>,
                           range: ClosedRange<Double>,
                           step: Double,
                           display: String) -> some View {
        VStack(spacing: 6) {
            HStack {
                Text(title)
                    .font(.system(size: 17))
                Spacer()
                Text(display)
                    .font(.system(size: 15))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            Slider(value: value, in: range, step: step)
                .tint(AppTheme.accent)
        }
    }

    private var canWritePumpSettings: Bool {
        ble.linkState == .connected
            && ble.pairingState == .paired
            && ble.pumpSettings != nil
            && !ble.isWritingPumpSettings
            && !ble.isReadingPumpSettings
    }

    private func writePumpSettingsToPump() {
        _ = ble.writePumpSettings(lowReservoirUnits: bolus.lowReservoirThreshold,
                                  maxBolusUnits: bolus.profile.safeMaxBolus,
                                  maxBasalUnits: bolus.profile.safeMaxBasalRate,
                                  bolusRateUnitsPerMinute: bolus.profile.bolusRate,
                                  alarmRaw: bolus.alarmStyle.pumpValue,
                                  dryRun: !bolus.liveDeliveryEnabled)
    }

    private var pumpSettingsStatusCard: some View {
        AapsCard {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("泵端参数")
                        .font(.system(size: 17, weight: .semibold))
                    Spacer()
                    Text(ble.pumpSettingsStatus)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.trailing)
                }

                if let snapshot = ble.pumpSettings {
                    Text(String(format: "泵上：低药量 %.0f U · 最大大剂量 %.2f U · 最大基础率 %.2f U/h",
                                snapshot.reservoirLowUnits,
                                snapshot.bolusLimitUnits,
                                snapshot.basalLimitUnits))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                } else {
                    Text("还没读到泵参数。连上并配对后点「读取泵参数」，读到之前「写入」是禁用的。")
                        .font(.system(size: 12))
                        .foregroundStyle(.orange)
                }

                if ble.pumpSettings != nil {
                    Text("泵上大剂量速率：\(EquilBolusRate.text(forRatio: ble.pumpBolusRatioRaw))（ratio \(ble.pumpBolusRatioRaw)）")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }

                HStack {
                    Button("读取泵参数") {
                        ble.readAllPumpParameters()
                    }
                    .font(.system(size: 13, weight: .medium))
                    .buttonStyle(.plain)
                    .foregroundStyle(AppTheme.accent)
                    .disabled(ble.linkState != .connected || ble.pairingState != .paired || ble.isReadingPumpSettings || ble.isWritingPumpSettings)

                    Spacer()

                    if let alarm = ble.pumpAlarmRaw {
                        Text("提示音回读：\(alarm)")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                }

                Text("写入会改低药量阈值、最大大剂量、最大基础率、大剂量速率和提示音；其余字段沿用刚回读的值，不会整体覆盖。默认干跑，打开真实下发后才会写泵。")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - 下发开关

    private var deliveryCard: some View {
        AapsCard {
            VStack(alignment: .leading, spacing: 12) {
                CardTitle(title: "大剂量下发", caption: "大剂量与临时基础率共用；默认干跑，只生成命令与日志，不写泵。")

                Toggle(isOn: liveDeliveryBinding) {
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

    private var liveDeliveryBinding: Binding<Bool> {
        Binding(
            get: { bolus.liveDeliveryEnabled },
            set: { newValue in
                if newValue {
                    activeAlert = .liveDelivery
                } else {
                    bolus.liveDeliveryEnabled = false
                }
            }
        )
    }

    // MARK: - 记录

    private var recordsCard: some View {
        AapsCard {
            VStack(alignment: .leading, spacing: 10) {
                CardTitle(title: "输注记录", caption: "只保存在本机，不上传。")

                InfoRow(label: "大剂量记录", value: "\(bolus.records.count) 条")
                InfoRow(label: "今日已确认大剂量", value: String(format: "%.2f U", bolus.todayTotal))
                InfoRow(label: "临时基础率记录", value: "\(bolus.tempRecords.count) 条")
                Divider()
                InfoRow(label: "安全台账", value: "\(bolus.safetyLedger.count) 条")
                InfoRow(label: "近 1 小时实际下发", value: String(format: "%.2f U", bolus.safetyHourTotal))
                if let last = bolus.safetyLastBolusAt {
                    InfoRow(label: "最近一次实际下发", value: Self.timeText(last))
                }
                Text("安全台账独立保存；清空下面的输注记录不会清空它，也不能用它重置最短间隔或每小时累计。")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)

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
                    BolusView()
                        .environmentObject(ble)
                        .environmentObject(bolus)
                } label: {
                    HStack {
                        Label("大剂量页面", systemImage: "syringe")
                            .font(.subheadline)
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                    .padding(.vertical, 12)
                }
                .buttonStyle(.plain)

                Divider()

                NavigationLink {
                    BasalView()
                        .environmentObject(ble)
                        .environmentObject(bolus)
                } label: {
                    HStack {
                        Label("临时基础率页面", systemImage: "drop")
                            .font(.subheadline)
                        Spacer()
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
                        aboutBullet("大剂量：总量输入、普通 / 方波、速度、确认与本地记录")
                        aboutBullet("临时基础率：绝对值、时长、取消与本地记录")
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
