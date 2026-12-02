import Foundation
import Combine
import CoreBluetooth

enum PumpLinkState: String {
    case idle = "未连接"
    case scanning = "扫描中"
    case connecting = "连接中"
    case connected = "已连接"
    case failed = "连接失败"
}

enum PairingState: String {
    case unpaired = "未配对"
    case linkReady = "链路已建立"
    case awaitingPump = "等待泵鉴权"
    case querying = "读取泵信息"
    case writing = "写入配对密码"
    case paired = "已配对"
    case failed = "配对失败"
}

enum BolusDeliveryState: Equatable {
    case idle
    case dryRun
    case sending
    case accepted
    case failed(String)

    var title: String {
        switch self {
        case .idle: return "未下发"
        case .dryRun: return "干跑完成（未写入泵）"
        case .sending: return "已发送，等待泵回执"
        case .accepted: return "泵已回执"
        case .failed(let reason): return reason
        }
    }

    var isBusy: Bool {
        if case .sending = self { return true }
        return false
    }
}

struct PairingStep: Identifiable {
    enum Status {
        case todo
        case doing
        case done
        case blocked
    }

    var id: String { title }
    let title: String
    let detail: String
    let status: Status
}

struct DiscoveredDevice: Identifiable, Equatable {
    let id: UUID
    var name: String
    var rssi: Int
    var lastSeen: Date
}

final class EquilBLEManager: NSObject, ObservableObject {
    static let serviceUUIDs = [
        CBUUID(string: "0000F000-0000-1000-8000-00805F9B34FB"),
        CBUUID(string: "0000FFE0-0000-1000-8000-00805F9B34FB")
    ]
    static let characteristicUUIDs = [
        CBUUID(string: "0000F001-0000-1000-8000-00805F9B34FB"),
        CBUUID(string: "0000FFE1-0000-1000-8000-00805F9B34FB")
    ]

    @Published var devices: [DiscoveredDevice] = []
    @Published var linkState: PumpLinkState = .idle
    @Published var isScanning = false
    @Published var bluetoothStateText = "初始化"
    @Published var connectedName: String?
    @Published var notifyReady = false
    @Published var pairingState: PairingState = .unpaired
    @Published var pairingDetail = "尚未开始配对"
    @Published var hasStoredPassword = PairingStore.shared.hasPassword
    @Published var lastConnectedAt: Date?
    @Published var log: [String] = []

    private(set) var activePassword: String?
    @Published private(set) var deviceInfo: EquilDeviceInfo?
    @Published private(set) var pumpSettings: EquilPumpSettingSnapshot?
    @Published private(set) var pumpAlarmRaw: Int32?
    @Published private(set) var pumpBolusRatioRaw: Int32 = 1
    @Published private(set) var pumpSettingsStatus = "尚未读取泵参数"
    @Published private(set) var isWritingPumpSettings = false

    @Published private(set) var bolusDeliveryState: BolusDeliveryState = .idle
    @Published private(set) var lastBolusAt: Date?
    @Published private(set) var tempBasalDeliveryState: BolusDeliveryState = .idle
    @Published private(set) var lastTempBasalAt: Date?

    var pairingSteps: [PairingStep] {
        let hasPassword = activePassword != nil || hasStoredPassword
        return [
            PairingStep(title: "蓝牙连接",
                        detail: linkState == .connected ? "已连接 \(connectedName ?? "泵")" : "等待连接",
                        status: linkState == .connected ? .done : .todo),
            PairingStep(title: "数据通道",
                        detail: notifyReady ? "通知已订阅" : "等待订阅",
                        status: notifyReady ? .done : .todo),
            PairingStep(title: "读取泵信息",
                        detail: deviceInfo.map { "固件 \($0.version)" } ?? "等待泵返回",
                        status: deviceInfo != nil ? .done : (notifyReady ? .doing : .todo)),
            PairingStep(title: "配对鉴权",
                        detail: pairingDetail,
                        status: {
                            switch pairingState {
                            case .paired: return .done
                            case .failed: return .blocked
                            case .awaitingPump, .querying, .writing: return .doing
                            case .unpaired, .linkReady: return hasPassword ? .todo : .blocked
                            }
                        }())
        ]
    }

    private var central: CBCentralManager!
    private var peripherals: [UUID: CBPeripheral] = [:]
    private var activePeripheral: CBPeripheral?
    private var writeCharacteristic: CBCharacteristic?
    private var includeAllDevices = false

    private var frameEnabled = true
    private var prefersFFE0 = false
    private var rxUnpacker = EquilFrameCodec.Unpacker()
    private var rawBuffer: [UInt8] = []

    private var rxPayload: [UInt8] = []
    private var rxOffset: Int = -1
    private var rxLength: Int = 0
    private var rxSourcePort: UInt8 = 0
    private var rxTargetPort: UInt8 = 0
    private var rxChecksum: UInt16 = 0
    private var rxChecksumBytes: [UInt8] = [0, 0]
    private var lastAckBytes: [UInt8] = [0, 0]

    private var commandIdentity: UInt8 = 0
    private var isPairingBusy = false
    private var confirmWorkItem: DispatchWorkItem?
    private var timeoutWorkItem: DispatchWorkItem?
    private var pairingStartWorkItem: DispatchWorkItem?
    private var bolusCompletion: ((Result<Void, BolusDeliveryError>) -> Void)?
    private var bolusTimeoutWorkItem: DispatchWorkItem?
    private var tempBasalCompletion: ((Result<Void, BolusDeliveryError>) -> Void)?
    private var tempBasalTimeoutWorkItem: DispatchWorkItem?

    override init() {
        super.init()
        central = CBCentralManager(delegate: self, queue: .main)
    }

    func startScan(includeAll: Bool = false) {
        includeAllDevices = includeAll
        guard central.state == .poweredOn else {
            appendLog("蓝牙不可用：\(stateText(central.state))")
            return
        }
        devices.removeAll()
        isScanning = true
        linkState = .scanning
        central.scanForPeripherals(withServices: nil,
                                   options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
        appendLog(includeAllDevices ? "开始扫描（全部蓝牙设备）" : "开始扫描（Equil 名称或服务）")
    }

    func stopScan() {
        central.stopScan()
        isScanning = false
        if linkState == .scanning {
            linkState = activePeripheral == nil ? .idle : .connected
        }
        appendLog("停止扫描")
    }

    func connect(_ device: DiscoveredDevice, password: String? = nil) {
        guard let peripheral = peripherals[device.id] else { return }

        if let password = password {
            if PairingStore.shared.save(password) {
                activePassword = password
                hasStoredPassword = true
                appendLog("配对密码已保存（6 位）")
            } else {
                appendLog("配对密码保存失败：格式不合法")
            }
        } else if let stored = PairingStore.shared.password {
            activePassword = stored
            hasStoredPassword = true
            appendLog("使用已保存的配对密码")
        }

        if activePeripheral?.identifier == device.id, activePeripheral?.state == .connected {
            central.stopScan()
            isScanning = false
            linkState = .connected
            appendLog("已连接，重新发起配对")
            retryPairing()
            return
        }

        central.stopScan()
        isScanning = false
        activePeripheral = peripheral
        peripheral.delegate = self
        linkState = .connecting
        pairingState = .unpaired
        deviceInfo = nil
        isPairingBusy = false
        rxUnpacker.reset()
        rawBuffer.removeAll()
        appendLog("连接 \(device.name) …")
        central.connect(peripheral, options: nil)
    }

    func updateStoredPassword(_ password: String) -> Bool {
        guard PairingStore.shared.save(password) else { return false }
        activePassword = password
        hasStoredPassword = true
        appendLog("配对密码已更新（6 位）")
        if notifyReady {
            pairingState = .linkReady
            pairingDetail = "密码已更新，准备重新配对"
            isPairingBusy = false
            deviceInfo = nil
            schedulePairingStart()
        }
        return true
    }

    func clearStoredPassword() {
        PairingStore.shared.clear()
        activePassword = nil
        hasStoredPassword = false
        if notifyReady {
            pairingState = .linkReady
            pairingDetail = "尚未设置配对密码"
        }
        appendLog("已清除本机保存的配对密码")
    }

    func disconnect() {
        guard let peripheral = activePeripheral else {
            resetLink()
            return
        }
        central.cancelPeripheralConnection(peripheral)
        appendLog("请求断开连接")
    }

    /// 只回读设备信息，不写密码。
    func refreshDeviceInfo() {
        guard linkState == .connected, notifyReady, activePassword != nil else { return }
        isPairingBusy = false
        deviceInfo = nil
        queryDevice()
    }

    // MARK: - 泵端参数（来自科研版 SDK 的 Setting / ParameterDelivery）

    /// 依次读取 Setting（param=5）、大剂量速率（param=10）、提示音（param=11）。
    /// 三条读命令之间留间隔，避免复用上一包的 ack 字段。
    func readAllPumpParameters() {
        guard linkState == .connected, notifyReady, pairingState == .paired else { return }
        pumpSettingsStatus = "读取泵参数…"
        sendCommand(operation: 2, parameter: EquilSettingParameter.setting, data: [],
                    sourcePort: 4, targetPort: 4, mode: 0)
        appendLog("SETTING 读取请求 op=2 param=5")

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            guard let self, self.linkState == .connected, self.notifyReady, self.pairingState == .paired else { return }
            self.sendCommand(operation: 2, parameter: EquilSettingParameter.bolusRatio, data: [],
                             sourcePort: 4, targetPort: 4, mode: 0)
            self.appendLog("BOLUS RATIO 读取请求 op=2 param=10")
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.70) { [weak self] in
            guard let self, self.linkState == .connected, self.notifyReady, self.pairingState == .paired else { return }
            self.sendCommand(operation: 2, parameter: EquilSettingParameter.alarm, data: [],
                             sourcePort: 4, targetPort: 4, mode: 0)
            self.appendLog("ALARM 读取请求 op=2 param=11")
        }
    }

    /// 写入低药量阈值、最大大剂量、最大基础率、大剂量速率与报警方式。
    /// 其余 Setting 字段沿用刚读取的快照，避免覆盖泵上的其它配置。
    /// - dryRun 为 true 时只打印 payload，不写 BLE。
    func writePumpSettings(lowReservoirUnits: Double,
                           maxBolusUnits: Double,
                           maxBasalUnits: Double,
                           bolusRateUnitsPerMinute: Double,
                           alarmRaw: Int,
                           dryRun: Bool) -> Bool {
        guard var snapshot = pumpSettings else {
            pumpSettingsStatus = "请先读取泵参数，再写入"
            appendLog("SETTING 写入取消：尚未读取泵参数")
            return false
        }

        snapshot.reservoirLowRaw = EquilPumpSettingSnapshot.raw(fromUnits: lowReservoirUnits)
        snapshot.bolusLimitRaw = EquilPumpSettingSnapshot.raw(fromUnits: maxBolusUnits)
        snapshot.basalLimitRaw = EquilPumpSettingSnapshot.raw(fromUnits: maxBasalUnits)
        let settingData = snapshot.encoded()
        let ratio = EquilBolusRate.ratio(forUnitsPerMinute: bolusRateUnitsPerMinute)
        let ratioData = Self.le32(ratio)
        let alarmData = Self.le32(Int32(clamping: alarmRaw))

        appendLog("SETTING payload \(settingData.count)B \(hex(settingData))")
        appendLog("BOLUS RATIO payload \(ratioData.count)B \(hex(ratioData))（\(EquilBolusRate.text(forRatio: ratio))）")
        appendLog("ALARM payload \(alarmData.count)B \(hex(alarmData))")

        guard !dryRun else {
            pumpSettingsStatus = "干跑：参数只写入日志，未发送到泵"
            appendLog("SETTING 干跑：未写入泵")
            return true
        }

        isWritingPumpSettings = true
        pumpSettingsStatus = "写入泵参数…"
        sendCommand(operation: 1, parameter: EquilSettingParameter.setting, data: settingData,
                    sourcePort: 4, targetPort: 4, mode: 0)

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.40) { [weak self] in
            guard let self else { return }
            self.sendCommand(operation: 1, parameter: EquilSettingParameter.bolusRatio, data: ratioData,
                             sourcePort: 4, targetPort: 4, mode: 0)

            DispatchQueue.main.asyncAfter(deadline: .now() + 0.40) { [weak self] in
                guard let self else { return }
                self.sendCommand(operation: 1, parameter: EquilSettingParameter.alarm, data: alarmData,
                                 sourcePort: 4, targetPort: 4, mode: 0)

                DispatchQueue.main.asyncAfter(deadline: .now() + 0.90) { [weak self] in
                    guard let self else { return }
                    self.isWritingPumpSettings = false
                    self.pumpSettingsStatus = "已发送，等待回读"
                    self.readAllPumpParameters()
                }
            }
        }
        return true
    }

    private static func le32(_ value: Int32) -> [UInt8] {
        let v = UInt32(bitPattern: value)
        return [UInt8(v & 0xFF), UInt8((v >> 8) & 0xFF), UInt8((v >> 16) & 0xFF), UInt8((v >> 24) & 0xFF)]
    }

    /// 已连接状态下重新走一遍查询/写入/回读，用于改密码后重试或刷新设备信息。
    func retryPairing() {
        guard linkState == .connected, notifyReady else {
            appendLog("重试配对失败：数据通道未就绪")
            return
        }
        isPairingBusy = false
        deviceInfo = nil
        pairingState = .linkReady
        pairingDetail = "准备重新配对"
        startPairingIfPossible()
    }

    func clearLog() {
        log.removeAll()
    }

    // MARK: - 大剂量

    /// 下发大剂量。
    /// - dryRun 为 true 时只在通信日志里打印完整 payload，不写 BLE。
    /// - 实际下发依赖 `EquilDeliveryCommand` 的 op/param/字段布局，
    ///   首次真机联调请先干跑核对。
    func submitBolus(_ plan: BolusPlan,
                     bolusRate: Double,
                     dryRun: Bool,
                     completion: @escaping (Result<Void, BolusDeliveryError>) -> Void) {
        guard linkState == .connected else {
            completion(.failure("蓝牙未连接"))
            return
        }
        guard pairingState == .paired else {
            completion(.failure("泵尚未完成配对"))
            return
        }
        guard plan.total > 0 else {
            completion(.failure("大剂量总量为 0"))
            return
        }
        guard bolusCompletion == nil else {
            completion(.failure("上一条大剂量尚未结束"))
            return
        }

        let command = EquilDeliveryCommand.bolus(plan, bolusRate: bolusRate)
        appendLog("BOLUS \(String(format: "%.2f", plan.total))U "
                  + "立即 \(String(format: "%.2f", plan.immediate))U "
                  + "扩展 \(String(format: "%.2f", plan.extended))U/\(plan.durationMinutes)min "
                  + "速率 \(String(format: "%.1f", bolusRate))U/min")
        appendLog("BOLUS payload \(command.payloadHex)")

        guard !dryRun else {
            bolusDeliveryState = .dryRun
            appendLog("BOLUS 干跑：未写入泵")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                completion(.success(()))
            }
            return
        }

        bolusCompletion = completion
        bolusDeliveryState = .sending
        sendCommand(operation: command.operation,
                    parameter: command.parameter,
                    data: command.data,
                    sourcePort: command.sourcePort,
                    targetPort: command.targetPort,
                    mode: command.mode)
        scheduleBolusTimeout()
    }

    /// 停止大剂量 / 取消扩展段。同样遵循干跑开关。
    func stopBolus(dryRun: Bool, completion: @escaping (Result<Void, BolusDeliveryError>) -> Void) {
        guard linkState == .connected, pairingState == .paired else {
            completion(.failure("泵未连接或未配对"))
            return
        }
        let command = EquilDeliveryCommand.stopBolus()
        appendLog("BOLUS STOP payload \(command.payloadHex)")
        guard !dryRun else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                completion(.success(()))
            }
            return
        }
        bolusCompletion = completion
        bolusDeliveryState = .sending
        sendCommand(operation: command.operation,
                    parameter: command.parameter,
                    data: command.data,
                    sourcePort: command.sourcePort,
                    targetPort: command.targetPort,
                    mode: command.mode)
        scheduleBolusTimeout()
    }

    private func scheduleBolusTimeout() {
        bolusTimeoutWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self = self, let completion = self.bolusCompletion else { return }
            self.bolusCompletion = nil
            self.bolusDeliveryState = .failed("泵未回执大剂量命令（6 秒）")
            self.appendLog("BOLUS 超时：泵未回执")
            completion(.failure("泵未回执大剂量命令（6 秒）"))
        }
        bolusTimeoutWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 6, execute: work)
    }

    private func handleBolusResponse(operation: UInt8, data: [UInt8]) {
        guard let completion = bolusCompletion else { return }
        bolusTimeoutWorkItem?.cancel()
        bolusCompletion = nil
        bolusDeliveryState = .accepted
        lastBolusAt = Date()
        appendLog("BOLUS 泵回执 op=\(operation) data=\(data.count)B \(hex(data))")
        completion(.success(()))
    }

    private func failPendingBolus(_ reason: String) {
        guard let completion = bolusCompletion else { return }
        bolusTimeoutWorkItem?.cancel()
        bolusCompletion = nil
        bolusDeliveryState = .failed(reason)
        completion(.failure(BolusDeliveryError(message: reason)))
    }

    // MARK: - 临时基础率

    func submitTempBasal(_ plan: TempBasalPlan,
                         dryRun: Bool,
                         completion: @escaping (Result<Void, BolusDeliveryError>) -> Void) {
        guard linkState == .connected else {
            completion(.failure("蓝牙未连接"))
            return
        }
        guard pairingState == .paired else {
            completion(.failure("泵尚未完成配对"))
            return
        }
        guard plan.durationMinutes > 0 else {
            completion(.failure("临时基础率时长为 0"))
            return
        }
        guard tempBasalCompletion == nil else {
            completion(.failure("上一条临时基础率尚未结束"))
            return
        }

        let command = EquilDeliveryCommand.tempBasal(plan)
        appendLog("TEMP \(plan.deliveryText) payload \(command.payloadHex)")

        guard !dryRun else {
            tempBasalDeliveryState = .dryRun
            appendLog("TEMP 干跑：未写入泵")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                completion(.success(()))
            }
            return
        }

        tempBasalCompletion = completion
        tempBasalDeliveryState = .sending
        sendCommand(operation: command.operation,
                    parameter: command.parameter,
                    data: command.data,
                    sourcePort: command.sourcePort,
                    targetPort: command.targetPort,
                    mode: command.mode)
        scheduleTempBasalTimeout()
    }

    func cancelTempBasal(dryRun: Bool,
                         completion: @escaping (Result<Void, BolusDeliveryError>) -> Void) {
        guard linkState == .connected, pairingState == .paired else {
            completion(.failure("泵未连接或未配对"))
            return
        }
        guard tempBasalCompletion == nil else {
            completion(.failure("上一条临时基础率尚未结束"))
            return
        }

        let command = EquilDeliveryCommand.cancelTempBasal()
        appendLog("TEMP CANCEL payload \(command.payloadHex)")

        guard !dryRun else {
            tempBasalDeliveryState = .dryRun
            appendLog("TEMP 干跑：未写入泵")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                completion(.success(()))
            }
            return
        }

        tempBasalCompletion = completion
        tempBasalDeliveryState = .sending
        sendCommand(operation: command.operation,
                    parameter: command.parameter,
                    data: command.data,
                    sourcePort: command.sourcePort,
                    targetPort: command.targetPort,
                    mode: command.mode)
        scheduleTempBasalTimeout()
    }

    private func scheduleTempBasalTimeout() {
        tempBasalTimeoutWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self = self, let completion = self.tempBasalCompletion else { return }
            self.tempBasalCompletion = nil
            self.tempBasalDeliveryState = .failed("泵未回执临时基础率命令（6 秒）")
            self.appendLog("TEMP 超时：泵未回执")
            completion(.failure("泵未回执临时基础率命令（6 秒）"))
        }
        tempBasalTimeoutWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 6, execute: work)
    }

    private func handleTempBasalResponse(operation: UInt8, data: [UInt8]) {
        guard let completion = tempBasalCompletion else { return }
        tempBasalTimeoutWorkItem?.cancel()
        tempBasalCompletion = nil
        tempBasalDeliveryState = .accepted
        lastTempBasalAt = Date()
        appendLog("TEMP 泵回执 op=\(operation) data=\(data.count)B \(hex(data))")
        completion(.success(()))
    }

    private func failPendingTempBasal(_ reason: String) {
        guard let completion = tempBasalCompletion else { return }
        tempBasalTimeoutWorkItem?.cancel()
        tempBasalCompletion = nil
        tempBasalDeliveryState = .failed(reason)
        completion(.failure(BolusDeliveryError(message: reason)))
    }

    // MARK: - Pairing

    private func schedulePairingStart() {
        pairingStartWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.startPairingIfPossible()
        }
        pairingStartWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0, execute: work)
    }

    private func startPairingIfPossible() {
        guard linkState == .connected, notifyReady else { return }
        guard let password = activePassword ?? PairingStore.shared.password else {
            pairingState = .linkReady
            pairingDetail = "尚未设置配对密码"
            return
        }
        guard !isPairingBusy else { return }

        activePassword = password
        isPairingBusy = true
        pairingState = .awaitingPump
        pairingDetail = "正在读取泵信息…"
        appendLog("配对：开始读取泵信息")

        queryDevice()
        scheduleTimeout(seconds: 4, message: "泵未响应查询，请确认已靠近并处于广播状态")
    }

    private func queryDevice() {
        sendCommand(operation: 2, parameter: 0, data: [0, 0, 0, 0],
                    sourcePort: 0, targetPort: 0, mode: 0)
        pairingState = .querying
        pairingDetail = "已发送查询，等待泵返回设备信息"
    }

    private func writePassword(_ info: EquilDeviceInfo) {
        guard let password = activePassword else { return }
        var updated = info
        updated.model = Int32(PairingStore.encodedValue(password))

        appendLog("配对：写入 6 位密码（编码值不写入日志）")
        sendCommand(operation: 1, parameter: 0, data: updated.bytes(),
                    sourcePort: 0, targetPort: 0, mode: 0)

        pairingState = .writing
        pairingDetail = "已发送配对密码，等待泵确认…"

        confirmWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self = self, self.isPairingBusy else { return }
            self.appendLog("配对：密码已发送，回读确认")
            self.queryDevice()
        }
        confirmWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: work)
        scheduleTimeout(seconds: 4, message: "泵未确认配对密码")
    }

    private func handleDeviceInfo(_ info: EquilDeviceInfo) {
        deviceInfo = info
        appendLog("配对：泵信息 id=\(hex(info.id)) 密码=\(info.model == 0 ? "未设置" : "已设置") version=\(info.version) capacity=\(info.capacity)")

        guard let password = activePassword else { return }
        let expected = Int32(PairingStore.encodedValue(password))

        if info.model == expected {
            completePairing()
            return
        }

        if info.model == 0 {
            if pairingState == .writing {
                // 已经写过一次但泵仍返回 0，不再重复写，避免循环
                failPairing("泵返回的 model 仍为 0，写入未生效")
            } else {
                writePassword(info)
            }
            return
        }

        if info.model != expected {
            failPairing("泵已设置过其它密码（model=\(info.model)），请向原配对端确认密码")
        }
    }

    private func completePairing() {
        isPairingBusy = false
        confirmWorkItem?.cancel()
        timeoutWorkItem?.cancel()
        pairingState = .paired
        pairingDetail = "配对成功，密码与泵一致"
        appendLog("配对成功：密码与泵一致")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
            self?.readAllPumpParameters()
        }
    }

    private func failPairing(_ message: String) {
        isPairingBusy = false
        confirmWorkItem?.cancel()
        timeoutWorkItem?.cancel()
        pairingState = .failed
        pairingDetail = message
        appendLog("配对失败：\(message)")
    }

    private func scheduleTimeout(seconds: Double, message: String) {
        timeoutWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self = self, self.isPairingBusy else { return }
            self.failPairing(message)
        }
        timeoutWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    // MARK: - Send / receive

    private func sendCommand(operation: UInt8, parameter: UInt8, data: [UInt8],
                             sourcePort: UInt8, targetPort: UInt8, mode: UInt8) {
        guard let peripheral = activePeripheral, let characteristic = writeCharacteristic else {
            appendLog("发送失败：数据通道未就绪")
            return
        }

        let payload: [UInt8] = [operation, parameter] + data
        let packets = EquilDevComm.makePackets(payload: payload,
                                               sourcePort: sourcePort,
                                               targetPort: targetPort,
                                               acknowledgement: lastAckBytes,
                                               mode: mode,
                                               identity: commandIdentity)
        commandIdentity = (commandIdentity + 1) & 0x3F

        for packet in packets {
            let framed = frameEnabled ? EquilFrameCodec.pack(packet) : packet
            let type: CBCharacteristicWriteType =
                characteristic.properties.contains(.write) ? .withResponse : .withoutResponse
            peripheral.writeValue(Data(framed), for: characteristic, type: type)
            appendLog("TX \(framed.count)B \(hex(framed))")
        }
    }

    private func handleNotification(_ data: [UInt8]) {
        if frameEnabled {
            let frames = rxUnpacker.feed(data)
            for frame in frames {
                handlePacket(frame)
            }
        } else {
            rawBuffer.append(contentsOf: data)
            while rawBuffer.count >= 3 {
                let length = Int(rawBuffer[2])
                guard length >= 6, length <= 16 else {
                    rawBuffer.removeFirst()
                    continue
                }
                guard rawBuffer.count >= length else { break }
                let packet = Array(rawBuffer[0..<length])
                rawBuffer.removeFirst(length)
                handlePacket(packet)
            }
        }
    }

    private func handlePacket(_ packetBytes: [UInt8]) {
        guard let packet = EquilDevComm.parse(packetBytes) else {
            appendLog("RX 非法包 \(hex(packetBytes))")
            return
        }

        appendLog("RX \(packetBytes.count)B \(hex(packetBytes))")

        if packet.offset == 0 {
            rxPayload = packet.data
            rxOffset = Int(packet.offset)
            rxLength = Int(packet.length)
            rxSourcePort = packet.sourcePort ?? 0
            rxTargetPort = packet.targetPort ?? 0
            rxChecksum = packet.checksum ?? 0
            rxChecksumBytes = packet.checksumBytes ?? [0, 0]
        } else {
            let expected = rxOffset + rxLength - 6
            guard Int(packet.offset) == expected else {
                appendLog("RX 分片偏移不连续：期望 \(expected)，实际 \(packet.offset)")
                resetReceiveBuffer()
                return
            }
            rxPayload.append(contentsOf: packet.data)
            rxOffset = Int(packet.offset)
            rxLength = Int(packet.length)
        }

        guard packet.isEnding else { return }

        var checksumInput: [UInt8] = [rxSourcePort, rxTargetPort, 0, 0]
        checksumInput.append(contentsOf: rxPayload)
        let calculated = EquilCRC.crc16(checksumInput)
        if calculated != rxChecksum {
            appendLog("RX 校验失败：期望 \(rxChecksum)，计算 \(calculated)")
            resetReceiveBuffer()
            return
        }

        let payload = rxPayload
        lastAckBytes = rxChecksumBytes
        resetReceiveBuffer()

        guard payload.count >= 2 else { return }
        let operation = payload[0]
        let parameter = payload[1]
        let data = Array(payload[2...])
        appendLog("RX 解析 op=\(operation) param=\(parameter) data=\(data.count)B")

        if parameter == EquilDeliveryCommand.bolusParameter {
            handleBolusResponse(operation: operation, data: data)
        }

        if parameter == EquilDeliveryCommand.tempBasalParameter {
            handleTempBasalResponse(operation: operation, data: data)
        }

        if parameter == EquilSettingParameter.setting,
           let snapshot = EquilPumpSettingSnapshot(data: data) {
            pumpSettings = snapshot
            pumpSettingsStatus = "泵参数已读取"
            appendLog("SETTING 回读：低药量 \(String(format: "%.2f", snapshot.reservoirLowUnits))U"
                      + " 最大大剂量 \(String(format: "%.2f", snapshot.bolusLimitUnits))U"
                      + " 最大基础率 \(String(format: "%.2f", snapshot.basalLimitUnits))U/h")
        }

        if parameter == EquilSettingParameter.bolusRatio, data.count >= 4 {
            let raw = Int32(bitPattern: UInt32(data[0])
                | (UInt32(data[1]) << 8)
                | (UInt32(data[2]) << 16)
                | (UInt32(data[3]) << 24))
            if raw > 0 {
                pumpBolusRatioRaw = raw
            }
            pumpSettingsStatus = "泵参数已读取（大剂量速率）"
            appendLog("BOLUS RATIO 回读：ratio=\(raw) → \(EquilBolusRate.text(forRatio: raw))")
        }

        if parameter == EquilSettingParameter.alarm, data.count >= 4 {
            let raw = Int32(bitPattern: UInt32(data[0])
                | (UInt32(data[1]) << 8)
                | (UInt32(data[2]) << 16)
                | (UInt32(data[3]) << 24))
            pumpAlarmRaw = raw
            pumpSettingsStatus = "泵参数已读取（提示音）"
            appendLog("ALARM 回读：\(raw)")
        }

        if rxSourcePort == 0, parameter == 0, let info = EquilDeviceInfo.parse(data) {
            handleDeviceInfo(info)
        }
    }

    private func resetReceiveBuffer() {
        rxPayload.removeAll()
        rxOffset = -1
        rxLength = 0
        rxChecksum = 0
        rxChecksumBytes = [0, 0]
    }

    private func resetLink() {
        linkState = .idle
        connectedName = nil
        notifyReady = false
        writeCharacteristic = nil
        activePeripheral = nil
        pairingState = .unpaired
        pairingDetail = "连接已断开"
        isPairingBusy = false
        deviceInfo = nil
        pumpSettings = nil
        pumpAlarmRaw = nil
        pumpSettingsStatus = "连接已断开"
        isWritingPumpSettings = false
        rxUnpacker.reset()
        rawBuffer.removeAll()
        resetReceiveBuffer()
        lastAckBytes = [0, 0]
        confirmWorkItem?.cancel()
        timeoutWorkItem?.cancel()
        pairingStartWorkItem?.cancel()
        bolusTimeoutWorkItem?.cancel()
        if bolusCompletion != nil {
            failPendingBolus("连接已断开")
        }
        bolusCompletion = nil
        tempBasalTimeoutWorkItem?.cancel()
        if tempBasalCompletion != nil {
            failPendingTempBasal("连接已断开")
        }
        tempBasalCompletion = nil
    }

    private func appendLog(_ text: String) {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        let line = "\(formatter.string(from: Date()))  \(text)"
        log.insert(line, at: 0)
        if log.count > 300 {
            log.removeLast(log.count - 300)
        }
    }

    private func matches(_ uuid: CBUUID, short: String) -> Bool {
        let value = uuid.uuidString.uppercased()
        return value == short || value.hasPrefix("0000\(short)-") || value.hasPrefix(short + "-")
    }

    private func hex(_ bytes: [UInt8]) -> String {
        bytes.map { String(format: "%02X", $0) }.joined(separator: " ")
    }

    private func stateText(_ state: CBManagerState) -> String {
        switch state {
        case .poweredOn: return "已开启"
        case .poweredOff: return "已关闭"
        case .unauthorized: return "未授权"
        case .unsupported: return "不支持"
        case .resetting: return "重置中"
        case .unknown: return "未知"
        @unknown default: return "未知"
        }
    }
}

extension EquilBLEManager: CBCentralManagerDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        bluetoothStateText = stateText(central.state)
        appendLog("蓝牙状态：\(bluetoothStateText)")
        if central.state != .poweredOn, isScanning {
            isScanning = false
            linkState = .idle
        }
    }

    func centralManager(_ central: CBCentralManager,
                        didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any],
                        rssi RSSI: NSNumber) {
        let name = (advertisementData[CBAdvertisementDataLocalNameKey] as? String)
            ?? peripheral.name
            ?? "未命名设备"
        let advertised = advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] ?? []
        let hasEquilService = advertised.contains { EquilBLEManager.serviceUUIDs.contains($0) }
        guard includeAllDevices
                || hasEquilService
                || name.localizedCaseInsensitiveContains("Equil") else { return }

        peripherals[peripheral.identifier] = peripheral
        let rssi = RSSI.intValue

        if let index = devices.firstIndex(where: { $0.id == peripheral.identifier }) {
            devices[index].rssi = rssi
            devices[index].lastSeen = Date()
            devices[index].name = name
        } else {
            devices.append(DiscoveredDevice(id: peripheral.identifier, name: name, rssi: rssi, lastSeen: Date()))
            appendLog("发现 \(name)（\(rssi) dBm）")
        }
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        linkState = .connected
        connectedName = peripheral.name
        lastConnectedAt = Date()
        pairingState = .linkReady
        pairingDetail = activePassword == nil ? "尚未设置配对密码" : "正在建立数据通道…"
        appendLog("已连接 \(peripheral.name ?? "设备")，开始发现服务")
        peripheral.discoverServices(nil)
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        linkState = .failed
        pairingState = .failed
        pairingDetail = error?.localizedDescription ?? "连接失败"
        appendLog("连接失败：\(pairingDetail)")
    }

    func centralManager(_ central: CBCentralManager,
                        didDisconnectPeripheral peripheral: CBPeripheral,
                        error: Error?) {
        appendLog("已断开 \(peripheral.name ?? "设备")\(error.map { "：\($0.localizedDescription)" } ?? "")")
        resetLink()
    }
}

extension EquilBLEManager: CBPeripheralDelegate {
    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        if let error = error {
            appendLog("发现服务失败：\(error.localizedDescription)")
            return
        }
        guard let services = peripheral.services else { return }
        for service in services {
            peripheral.discoverCharacteristics(nil, for: service)
        }
    }

    func peripheral(_ peripheral: CBPeripheral,
                    didDiscoverCharacteristicsFor service: CBService,
                    error: Error?) {
        if let error = error {
            appendLog("发现特征失败：\(error.localizedDescription)")
            return
        }
        guard let characteristics = service.characteristics else { return }

        let isFFE0 = matches(service.uuid, short: "FFE0")
        let isF000 = matches(service.uuid, short: "F000")

        for characteristic in characteristics {
            guard EquilBLEManager.characteristicUUIDs.contains(characteristic.uuid) else { continue }
            let isFFE1 = matches(characteristic.uuid, short: "FFE1")
            let isF001 = matches(characteristic.uuid, short: "F001")

            guard (isFFE0 && isFFE1) || (isF000 && isF001) else { continue }

            // Android 端：FFE0/FFE1 使用 LibFrame 封装，F000/F001 使用裸 DevComm 包。
            // 两个服务都存在时优先 FFE0，与 Android 端最后一个匹配结果一致。
            if isFFE0 {
                prefersFFE0 = true
                frameEnabled = true
            } else if prefersFFE0 {
                continue
            } else {
                frameEnabled = false
            }
            appendLog("使用 \(service.uuid.uuidString) / \(characteristic.uuid.uuidString)，帧封装=\(frameEnabled ? "开" : "关")")

            if characteristic.properties.contains(.write) || characteristic.properties.contains(.writeWithoutResponse) {
                writeCharacteristic = characteristic
            }
            if characteristic.properties.contains(.notify) || characteristic.properties.contains(.indicate) {
                peripheral.setNotifyValue(true, for: characteristic)
            } else if let write = writeCharacteristic, write == characteristic {
                peripheral.setNotifyValue(true, for: characteristic)
            }

            schedulePairingStart()
        }
    }

    func peripheral(_ peripheral: CBPeripheral,
                    didUpdateNotificationStateFor characteristic: CBCharacteristic,
                    error: Error?) {
        if let error = error {
            appendLog("订阅失败：\(error.localizedDescription)")
            return
        }
        notifyReady = true
        appendLog("已订阅 \(characteristic.uuid.uuidString)")
        schedulePairingStart()
    }

    func peripheral(_ peripheral: CBPeripheral,
                    didUpdateValueFor characteristic: CBCharacteristic,
                    error: Error?) {
        if let error = error {
            appendLog("接收失败：\(error.localizedDescription)")
            return
        }
        guard let data = characteristic.value, !data.isEmpty else { return }
        handleNotification([UInt8](data))
    }

    func peripheral(_ peripheral: CBPeripheral,
                    didReadRSSI RSSI: NSNumber,
                    error: Error?) {
        guard error == nil else { return }
        appendLog("RSSI \(RSSI.intValue) dBm")
    }
}
