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
    @Published private(set) var isReadingPumpSettings = false
    @Published private(set) var pumpMonitor: EquilPumpMonitor?
    @Published private(set) var pumpMonitorStatus = "尚未读取泵状态"
    @Published private(set) var isQueryingPumpStatus = false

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
    private var rxSourceAddress: UInt8 = 0
    private var rxTargetPort: UInt8 = 0
    private var rxChecksum: UInt16 = 0
    private var rxChecksumBytes: [UInt8] = [0, 0]
    private var lastAckBytes: [UInt8] = [0, 0]

    private var commandIdentity: UInt8 = 0
    private var isPairingBusy = false
    private enum DeviceQueryPurpose: Equatable {
        case pairing
        case refresh
    }
    private var deviceQueryPurpose: DeviceQueryPurpose?
    private var confirmWorkItem: DispatchWorkItem?
    private var timeoutWorkItem: DispatchWorkItem?
    private var pairingStartWorkItem: DispatchWorkItem?
    private var refreshTimeoutWorkItem: DispatchWorkItem?
    private var pumpStatusTimeoutWorkItem: DispatchWorkItem?
    private var pumpHistoryQueue: [Int16] = []
    private var pumpHistoryRequestedCount = 1
    private var pumpHistoryReceivedCount = 0
    private var pendingPumpMonitorIndex: Int16?
    private var settingsReadTimeoutWorkItem: DispatchWorkItem?
    private var settingsWriteTimeoutWorkItem: DispatchWorkItem?
    private var settingsWriteQueue: [(parameter: UInt8, data: [UInt8], label: String)] = []
    private var settingsWriteIndex = 0
    private var receivedSettingParams: Set<UInt8> = []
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
            if let peripheral = activePeripheral {
                switch peripheral.state {
                case .connected: linkState = .connected
                case .connecting: linkState = .connecting
                default: linkState = .idle
                }
            } else {
                linkState = .idle
            }
        }
        appendLog("停止扫描")
    }

    func connect(_ device: DiscoveredDevice, password: String? = nil) {
        guard let peripheral = peripherals[device.id] else { return }

        // 切换到另一台泵/重新建链时，旧链路上等待回执的命令不能继续挂着；
        // 否则新泵的 ACK 可能被当成旧命令的成功回执。
        if activePeripheral?.identifier != device.id {
            abandonPendingDeliveriesForReconnect()
        }

        if let password = password {
            guard PairingStore.isValid(password) else {
                appendLog("配对密码格式不合法：必须为 6 位数字且不能是 000000")
                return
            }
            // 关键：这里只作为本次候选密码，不能先写 Keychain。
            // 泵确认配对成功后才保存，输错密码不会覆盖原来的正确密码。
            activePassword = password
            hasStoredPassword = PairingStore.shared.hasPassword
            appendLog("使用本次输入密码；配对成功后才保存")
        } else if let candidate = activePassword, PairingStore.isValid(candidate) {
            hasStoredPassword = PairingStore.shared.hasPassword
            appendLog("使用本次候选密码；配对成功后才保存")
        } else if let stored = PairingStore.shared.password {
            activePassword = stored
            hasStoredPassword = true
            appendLog("使用已保存的配对密码")
        } else {
            activePassword = nil
            hasStoredPassword = false
        }

        if activePeripheral?.identifier == device.id, activePeripheral?.state == .connected {
            central.stopScan()
            isScanning = false
            linkState = .connected
            appendLog("已连接，重新发起配对")
            retryPairing()
            return
        }

        // 旧链路先取消，旧外设的延迟回调由 delegate 里的 identifier 守卫忽略。
        if let old = activePeripheral, old.identifier != device.id, old.state != .disconnected {
            central.cancelPeripheralConnection(old)
        }

        central.stopScan()
        isScanning = false
        activePeripheral = peripheral
        peripheral.delegate = self
        linkState = .connecting
        pairingState = .unpaired
        notifyReady = false
        writeCharacteristic = nil
        frameEnabled = true
        prefersFFE0 = false
        pumpSettings = nil
        pumpAlarmRaw = nil
        pumpBolusRatioRaw = 1
        pumpSettingsStatus = "连接中…"
        isWritingPumpSettings = false
        isReadingPumpSettings = false
        receivedSettingParams.removeAll()
        settingsWriteQueue.removeAll()
        settingsWriteIndex = 0
        pumpMonitor = nil
        deviceQueryPurpose = nil
        refreshTimeoutWorkItem?.cancel()
        settingsReadTimeoutWorkItem?.cancel()
        settingsWriteTimeoutWorkItem?.cancel()
        deviceInfo = nil
        isPairingBusy = false
        rxUnpacker.reset()
        rawBuffer.removeAll()
        appendLog("连接 \(device.name) …")
        central.connect(peripheral, options: nil)
    }

    /// 用新密码重新走配对流程，但不在配对成功前保存。
    /// 这样用户在设置页输错密码时，Keychain 里的旧密码仍然保留。
    @discardableResult
    func beginPasswordChange(_ password: String) -> Bool {
        guard PairingStore.isValid(password) else { return false }
        activePassword = password
        hasStoredPassword = PairingStore.shared.hasPassword
        deviceInfo = nil
        isPairingBusy = false
        pairingDetail = "使用新密码重试；配对成功后才保存"
        if notifyReady {
            pairingState = .linkReady
            schedulePairingStart()
        } else {
            pairingState = .unpaired
        }
        appendLog("配对密码只作为候选，等待泵确认后再保存")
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

    /// 只回读设备信息，绝不写密码。
    func refreshDeviceInfo() {
        guard linkState == .connected, notifyReady, !isPairingBusy else {
            appendLog("刷新设备信息取消：链路未就绪或正在配对")
            return
        }
        guard let password = PairingStore.shared.password else {
            appendLog("刷新设备信息取消：尚未保存配对密码")
            return
        }
        activePassword = password
        hasStoredPassword = true
        deviceQueryPurpose = .refresh
        pumpSettingsStatus = "读取设备信息…"
        queryDevice(purpose: .refresh)
        scheduleRefreshTimeout()
    }

    /// 主动查询科研版 `PresenterMonitor` 的最新一条 EntityHistory（事件序号 0）。
    /// 这是电池、储药器余量和最近泵事件的主动来源，不依赖泵主动推送。
    func queryPumpStatus() {
        guard !isQueryingPumpStatus else { return }
        pumpHistoryRequestedCount = 1
        pumpHistoryReceivedCount = 0
        startPumpMonitorQuery(status: "读取泵状态…")
    }

    /// 主动读取最近 `count` 条泵事件：先查 0 拿到最新序号，再按 1...2000 的顺序
    /// 往前查有限条；不盲查不存在的旧序号，也不把整本历史一次拉完。
    func queryPumpHistory(count: Int = 5) {
        guard !isQueryingPumpStatus else { return }
        let safeCount = max(1, min(count, 10))
        pumpHistoryRequestedCount = safeCount
        pumpHistoryReceivedCount = 0
        pumpHistoryQueue.removeAll()
        startPumpMonitorQuery(status: "读取最近 \(safeCount) 条泵事件…")
    }

    private func startPumpMonitorQuery(status: String) {
        guard linkState == .connected, notifyReady, pairingState == .paired else {
            pumpMonitorStatus = "链路或配对未就绪，无法读取泵状态"
            appendLog("MONITOR 查询取消：链路或配对未就绪")
            return
        }
        guard !isQueryingPumpStatus else { return }
        isQueryingPumpStatus = true
        sendPumpMonitorQuery(index: 0, status: status)
    }

    /// 发送一条 EntityHistory 查询；调用前必须已把 isQueryingPumpStatus 置 true。
    private func sendPumpMonitorQuery(index: Int16, status: String) {
        pendingPumpMonitorIndex = index
        pumpMonitorStatus = status
        pumpStatusTimeoutWorkItem?.cancel()

        let timeout = DispatchWorkItem { [weak self] in
            guard let self = self, self.isQueryingPumpStatus else { return }
            self.finishPumpMonitorQuery(status: "读取泵状态超时；可重试")
            self.appendLog("MONITOR 查询超时：未收到 EntityHistory index=\(index)")
        }
        pumpStatusTimeoutWorkItem = timeout
        DispatchQueue.main.asyncAfter(deadline: .now() + 4, execute: timeout)

        let data = EquilPumpMonitorRequest.historyData(eventIndex: index)
        guard sendCommand(operation: 2,
                          parameter: EquilPumpMonitorRequest.parameter,
                          data: data,
                          sourcePort: EquilPumpMonitorRequest.sourcePort,
                          targetPort: EquilPumpMonitorRequest.targetPort,
                          mode: 0,
                          sourceAddress: EquilPumpMonitorRequest.sourceAddress,
                          targetAddress: EquilPumpMonitorRequest.targetAddress) else {
            finishPumpMonitorQuery(status: "读取失败：数据通道未就绪")
            return
        }
        appendLog("MONITOR 查询 op=2 param=1 index=\(index) addr=9->0")
    }

    private func finishPumpMonitorQuery(status: String) {
        pumpStatusTimeoutWorkItem?.cancel()
        isQueryingPumpStatus = false
        pendingPumpMonitorIndex = nil
        pumpHistoryQueue.removeAll()
        pumpMonitorStatus = status
    }

    /// 以最新事件序号为基准，往前取有限条。序号按 1...2000 循环；
    /// 最新序号很小时只取实际存在的 1...latest-1，不盲目回绕到 2000。
    private func previousPumpEventIndices(before index: Int16, count: Int) -> [Int16] {
        guard count > 0, index > 1 else { return [] }
        let latest = Int(index)
        let lower = max(1, latest - count)
        guard lower < latest else { return [] }
        return (lower..<latest).map { Int16($0) }
    }

    private func scheduleRefreshTimeout() {
        refreshTimeoutWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self = self, self.deviceQueryPurpose == .refresh else { return }
            self.deviceQueryPurpose = nil
            self.pumpSettingsStatus = "读取设备信息超时；刷新不会写密码"
            if self.pairingState == .paired {
                self.pairingDetail = "设备信息刷新超时"
            } else {
                self.failPairing("读取设备信息超时")
            }
            self.appendLog("设备信息刷新超时")
        }
        refreshTimeoutWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 4, execute: work)
    }

    // MARK: - 泵端参数（来自科研版 SDK 的 Setting / ParameterDelivery）

    /// 依次读取 Setting（param=5）、大剂量速率（param=10）、提示音（param=11）。
    /// 三条读命令之间留间隔，避免复用上一包的 ack 字段。
    func readAllPumpParameters() {
        guard linkState == .connected, notifyReady, pairingState == .paired else { return }
        guard !isReadingPumpSettings, !isWritingPumpSettings else { return }
        isReadingPumpSettings = true
        receivedSettingParams.removeAll()
        pumpSettingsStatus = "读取泵参数…"

        settingsReadTimeoutWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self = self, self.isReadingPumpSettings else { return }
            self.isReadingPumpSettings = false
            self.pumpSettingsStatus = "读取泵参数超时，请重新读取"
            self.appendLog("SETTING 读取超时：未集齐 param 5/10/11")
        }
        settingsReadTimeoutWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 5, execute: work)

        if !sendCommand(operation: 2, parameter: EquilSettingParameter.setting, data: [],
                        sourcePort: 4, targetPort: 4, mode: 0) {
            isReadingPumpSettings = false
            pumpSettingsStatus = "读取失败：数据通道未就绪"
            return
        }
        appendLog("SETTING 读取请求 op=2 param=5")

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            guard let self = self, self.linkState == .connected, self.notifyReady, self.pairingState == .paired else { return }
            self.sendCommand(operation: 2, parameter: EquilSettingParameter.bolusRatio, data: [],
                             sourcePort: 4, targetPort: 4, mode: 0)
            self.appendLog("BOLUS RATIO 读取请求 op=2 param=10")
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.70) { [weak self] in
            guard let self = self, self.linkState == .connected, self.notifyReady, self.pairingState == .paired else { return }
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

        return beginSettingsWriteSequence([
            (parameter: EquilSettingParameter.setting, data: settingData, label: "Setting"),
            (parameter: EquilSettingParameter.bolusRatio, data: ratioData, label: "大剂量速率"),
            (parameter: EquilSettingParameter.alarm, data: alarmData, label: "提示音")
        ])
    }

    /// 逐条写入：每条必须收到 op=6 / data[0]=1 的 ACK，才发下一条。
    /// 任何一条失败就中止，不再继续写后面两条。
    private func beginSettingsWriteSequence(_ items: [(parameter: UInt8, data: [UInt8], label: String)]) -> Bool {
        settingsWriteQueue = items
        settingsWriteIndex = 0
        isWritingPumpSettings = true
        receivedSettingParams.removeAll()
        pumpSettingsStatus = "写入泵参数…"
        settingsWriteTimeoutWorkItem?.cancel()

        let timeout = DispatchWorkItem { [weak self] in
            guard let self = self, self.isWritingPumpSettings else { return }
            self.failSettingsWriteSequence("等待泵回执超时（6 秒）")
        }
        settingsWriteTimeoutWorkItem = timeout
        DispatchQueue.main.asyncAfter(deadline: .now() + 6, execute: timeout)

        guard sendNextSettingWrite() else { return false }
        return true
    }

    private func sendNextSettingWrite() -> Bool {
        guard isWritingPumpSettings else { return false }
        guard settingsWriteIndex < settingsWriteQueue.count else {
            completeSettingsWriteSequence()
            return true
        }

        let item = settingsWriteQueue[settingsWriteIndex]
        guard sendCommand(operation: 1, parameter: item.parameter, data: item.data,
                          sourcePort: 4, targetPort: 4, mode: 0) else {
            failSettingsWriteSequence("数据通道未就绪")
            return false
        }
        appendLog("SETTING 写入 \(item.label) 已发送，等待 ack")
        return true
    }

    private func handleSettingWriteACK(parameter: UInt8, data: [UInt8]) {
        guard isWritingPumpSettings,
              settingsWriteIndex < settingsWriteQueue.count,
              settingsWriteQueue[settingsWriteIndex].parameter == parameter else { return }
        let ack = data.first ?? 0xFF
        guard ack == 1 else {
            failSettingsWriteSequence(Self.ackFailureText(ack))
            return
        }
        settingsWriteIndex += 1
        if settingsWriteIndex >= settingsWriteQueue.count {
            completeSettingsWriteSequence()
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                _ = self?.sendNextSettingWrite()
            }
        }
    }

    private func completeSettingsWriteSequence() {
        guard isWritingPumpSettings else { return }
        settingsWriteTimeoutWorkItem?.cancel()
        isWritingPumpSettings = false
        settingsWriteQueue.removeAll()
        settingsWriteIndex = 0
        pumpSettingsStatus = "参数已确认，等待回读"
        appendLog("SETTING 三条写入均收到 ack=1")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.30) { [weak self] in
            self?.readAllPumpParameters()
        }
    }

    private func failSettingsWriteSequence(_ reason: String) {
        settingsWriteTimeoutWorkItem?.cancel()
        isWritingPumpSettings = false
        settingsWriteQueue.removeAll()
        settingsWriteIndex = 0
        pumpSettingsStatus = "写入失败：\(reason)"
        appendLog("SETTING 写入失败：\(reason)")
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
        deviceQueryPurpose = nil
        refreshTimeoutWorkItem?.cancel()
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
        guard dryRun || BolusStore.shared.activeExtendedBolus == nil else {
            completion(.failure("已有方波/双波扩展段仍在输注，不能叠加新的大剂量"))
            return
        }
        guard dryRun || pumpMonitor != nil else {
            completion(.failure("尚未读取泵端储药器余量；真实下发已拦截，请先刷新泵状态"))
            return
        }
        if !dryRun, let monitor = pumpMonitor {
            let remaining = monitor.reservoirUnits - EquilDeliveryCommand.actualBolusUnits(plan)
            if remaining < BolusStore.shared.profile.safeReserveLowerLimit + 0.001 {
                completion(.failure(BolusDeliveryError(message: String(format: "泵余量 %.0f U，扣除本次后只剩 %.0f U，低于保留下限 %.0f U。",
                                                                   monitor.reservoirUnits,
                                                                   max(0, remaining),
                                                                   BolusStore.shared.profile.safeReserveLowerLimit))))
                return
            }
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
        guard notifyReady, writeCharacteristic != nil else {
            failPendingBolus("数据通道未就绪")
            return
        }
        guard sendCommand(operation: command.operation,
                          parameter: command.parameter,
                          data: command.data,
                          sourcePort: command.sourcePort,
                          targetPort: command.targetPort,
                          mode: command.mode) else {
            failPendingBolus("写入 BLE 失败")
            return
        }
        scheduleBolusTimeout()
    }

    /// 停止大剂量 / 取消扩展段。同样遵循干跑开关。
    func stopBolus(dryRun: Bool, completion: @escaping (Result<Void, BolusDeliveryError>) -> Void) {
        guard linkState == .connected, pairingState == .paired else {
            completion(.failure("泵未连接或未配对"))
            return
        }
        guard bolusCompletion == nil else {
            completion(.failure("上一条大剂量命令仍在等待回执，未覆盖"))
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
        guard sendCommand(operation: command.operation,
                          parameter: command.parameter,
                          data: command.data,
                          sourcePort: command.sourcePort,
                          targetPort: command.targetPort,
                          mode: command.mode) else {
            failPendingBolus("写入 BLE 失败")
            return
        }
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
        // 科研版 SDK 的确认帧是 EntityMessage.OPERATION_ACKNOWLEDGE = 6；
        // data[0] 才是 FUNCTION_OK / FUNCTION_FAIL。旧代码误把 SET 的 op=1 当回执，
        // 真机 ACK 会被忽略并最终超时。这里同时接受 6 和 1，兼容个别固件回显。
        guard operation == 6 || operation == 1, let completion = bolusCompletion else { return }
        let ack = data.first ?? 0xFF
        guard ack == 1 else {
            failPendingBolus(Self.ackFailureText(ack))
            return
        }
        bolusTimeoutWorkItem?.cancel()
        bolusCompletion = nil
        bolusDeliveryState = .accepted
        lastBolusAt = Date()
        appendLog("BOLUS 泵回执 ack=\(ack)，确认成功")
        completion(.success(()))
    }

    private func failPendingBolus(_ reason: String) {
        guard let completion = bolusCompletion else { return }
        bolusTimeoutWorkItem?.cancel()
        bolusCompletion = nil
        bolusDeliveryState = .failed(reason)
        appendLog("BOLUS 失败：\(reason)")
        completion(.failure(BolusDeliveryError(message: reason)))
    }

    private static func ackFailureText(_ ack: UInt8) -> String {
        switch ack {
        case 0: return "泵未确认命令（ack=0）"
        case 2: return "泵拒绝命令（ack=2）"
        case 3: return "泵忙或参数错误（ack=3）"
        default: return "泵返回未确认状态（ack=\(ack)）"
        }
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
        guard dryRun || pumpMonitor != nil else {
            completion(.failure("尚未读取泵端储药器余量；真实下发已拦截，请先刷新泵状态"))
            return
        }
        if !dryRun, let monitor = pumpMonitor {
            let remaining = monitor.reservoirUnits - EquilDeliveryCommand.actualTempBasalUnits(plan)
            if remaining < BolusStore.shared.profile.safeReserveLowerLimit + 0.001 {
                completion(.failure(BolusDeliveryError(message: String(format: "泵余量 %.0f U，扣除本次后只剩 %.0f U，低于保留下限 %.0f U。",
                                                                   monitor.reservoirUnits,
                                                                   max(0, remaining),
                                                                   BolusStore.shared.profile.safeReserveLowerLimit))))
                return
            }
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
        guard notifyReady, writeCharacteristic != nil else {
            failPendingTempBasal("数据通道未就绪")
            return
        }
        guard sendCommand(operation: command.operation,
                          parameter: command.parameter,
                          data: command.data,
                          sourcePort: command.sourcePort,
                          targetPort: command.targetPort,
                          mode: command.mode) else {
            failPendingTempBasal("写入 BLE 失败")
            return
        }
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
        guard notifyReady, writeCharacteristic != nil else {
            failPendingTempBasal("数据通道未就绪")
            return
        }
        guard sendCommand(operation: command.operation,
                          parameter: command.parameter,
                          data: command.data,
                          sourcePort: command.sourcePort,
                          targetPort: command.targetPort,
                          mode: command.mode) else {
            failPendingTempBasal("写入 BLE 失败")
            return
        }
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
        guard operation == 6 || operation == 1, let completion = tempBasalCompletion else { return }
        let ack = data.first ?? 0xFF
        guard ack == 1 else {
            failPendingTempBasal(Self.ackFailureText(ack))
            return
        }
        tempBasalTimeoutWorkItem?.cancel()
        tempBasalCompletion = nil
        tempBasalDeliveryState = .accepted
        lastTempBasalAt = Date()
        appendLog("TEMP 泵回执 ack=\(ack)，确认成功")
        completion(.success(()))
    }

    private func failPendingTempBasal(_ reason: String) {
        guard let completion = tempBasalCompletion else { return }
        tempBasalTimeoutWorkItem?.cancel()
        tempBasalCompletion = nil
        tempBasalDeliveryState = .failed(reason)
        appendLog("TEMP 失败：\(reason)")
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

        queryDevice(purpose: .pairing)
        scheduleTimeout(seconds: 4, message: "泵未响应查询，请确认已靠近并处于广播状态")
    }

    private func queryDevice(purpose: DeviceQueryPurpose) {
        deviceQueryPurpose = purpose
        sendCommand(operation: 2, parameter: 0, data: [0, 0, 0, 0],
                    sourcePort: 0, targetPort: 0, mode: 0)
        switch purpose {
        case .pairing:
            pairingState = .querying
            pairingDetail = "已发送查询，等待泵返回设备信息"
        case .refresh:
            pumpSettingsStatus = "读取设备信息…"
        }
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
            self.queryDevice(purpose: .pairing)
        }
        confirmWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: work)
        scheduleTimeout(seconds: 4, message: "泵未确认配对密码")
    }

    private func handleDeviceInfo(_ info: EquilDeviceInfo) {
        deviceInfo = info
        appendLog("配对：泵信息 id=\(hex(info.id)) 密码=\(info.model == 0 ? "未设置" : "已设置") version=\(info.version) capacity=\(info.capacity)")

        // 只有“配对流程”才允许写密码；刷新设备信息永远只读。
        guard let purpose = deviceQueryPurpose else {
            appendLog("收到设备信息（非配对/刷新请求），只更新显示，不写密码")
            return
        }
        deviceQueryPurpose = nil
        refreshTimeoutWorkItem?.cancel()

        guard let password = activePassword ?? PairingStore.shared.password else {
            failPairing("尚未设置配对密码")
            return
        }
        activePassword = password
        let expected = Int32(PairingStore.encodedValue(password))

        if purpose == .refresh {
            if info.model == expected {
                pairingState = .paired
                pairingDetail = "设备信息已刷新（未写密码）"
                appendLog("设备信息刷新完成：密码一致，未写入")
                queryPumpStatus()
            } else if info.model == 0 {
                failPairing("泵端未设置密码；刷新不会写入，请重新配对")
            } else {
                failPairing("泵端密码与已保存密码不一致，请重新配对")
            }
            return
        }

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

        failPairing("泵已设置过其它密码，请向原配对端确认密码")
    }

    private func completePairing() {
        isPairingBusy = false
        confirmWorkItem?.cancel()
        timeoutWorkItem?.cancel()
        deviceQueryPurpose = nil
        refreshTimeoutWorkItem?.cancel()
        pairingState = .paired

        // 只有泵确认配对成功后才保存密码；输错密码不会覆盖旧密码。
        let saved = activePassword.map { PairingStore.shared.save($0) } ?? false
        if saved {
            hasStoredPassword = true
            pairingDetail = "配对成功，密码已保存"
            appendLog("配对成功：密码已保存到 Keychain")
        } else {
            hasStoredPassword = PairingStore.shared.hasPassword
            pairingDetail = "配对成功，但新密码未保存；本机仍保留旧密码，请重试保存或重新配对"
            appendLog("配对成功，但密码保存失败；旧密码保持不变")
        }
        appendLog("配对成功：密码与泵一致")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
            self?.readAllPumpParameters()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { [weak self] in
            self?.queryPumpStatus()
        }
    }

    private func failPairing(_ message: String) {
        isPairingBusy = false
        confirmWorkItem?.cancel()
        timeoutWorkItem?.cancel()
        deviceQueryPurpose = nil
        refreshTimeoutWorkItem?.cancel()
        pairingState = .failed
        pairingDetail = message

        // 失败时不要继续用错误候选密码；恢复到 Keychain 里的旧值（如果有）。
        if let stored = PairingStore.shared.password {
            activePassword = stored
            hasStoredPassword = true
        } else {
            activePassword = nil
            hasStoredPassword = false
        }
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

    @discardableResult
    private func sendCommand(operation: UInt8, parameter: UInt8, data: [UInt8],
                             sourcePort: UInt8, targetPort: UInt8, mode: UInt8,
                             sourceAddress: UInt8 = 0, targetAddress: UInt8 = 0) -> Bool {
        guard linkState == .connected, notifyReady,
              let peripheral = activePeripheral,
              let characteristic = writeCharacteristic,
              peripheral.state == .connected else {
            appendLog("发送失败：数据通道未就绪")
            return false
        }

        let payload: [UInt8] = [operation, parameter] + data
        let packets = EquilDevComm.makePackets(payload: payload,
                                               sourcePort: sourcePort,
                                               targetPort: targetPort,
                                               acknowledgement: lastAckBytes,
                                               mode: mode,
                                               identity: commandIdentity,
                                               sourceAddress: sourceAddress,
                                               targetAddress: targetAddress)
        commandIdentity = (commandIdentity + 1) & 0x3F

        var wroteAny = false
        for packet in packets {
            let framed = frameEnabled ? EquilFrameCodec.pack(packet) : packet
            let type: CBCharacteristicWriteType =
                characteristic.properties.contains(.write) ? .withResponse : .withoutResponse
            peripheral.writeValue(Data(framed), for: characteristic, type: type)
            // 不打印完整帧：配对密码编码值就在 TX 帧里。
            appendLog("TX \(framed.count)B op=\(operation) param=\(parameter) data=\(data.count)B")
            wroteAny = true
        }
        return wroteAny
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
            appendLog("RX 非法包 \(packetBytes.count)B")
            return
        }

        appendLog("RX \(packetBytes.count)B")

        if packet.offset == 0 {
            rxPayload = packet.data
            rxOffset = Int(packet.offset)
            rxLength = Int(packet.length)
            rxSourcePort = packet.sourcePort ?? 0
            rxTargetPort = packet.targetPort ?? 0
            rxSourceAddress = packet.sourceAddress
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

        // 参数写入的 ACK 也是 op=6，data[0]=1；必须先消耗掉，不能当成回读快照。
        if operation == 6, rxSourcePort == 4, data.count <= 2,
           (parameter == EquilSettingParameter.setting
            || parameter == EquilSettingParameter.bolusRatio
            || parameter == EquilSettingParameter.alarm) {
            handleSettingWriteACK(parameter: parameter, data: data)
        }

        if parameter == EquilSettingParameter.setting,
           let snapshot = EquilPumpSettingSnapshot(data: data) {
            pumpSettings = snapshot
            receivedSettingParams.insert(parameter)
            pumpSettingsStatus = "泵参数已读取"
            appendLog("SETTING 回读：低药量 \(String(format: "%.2f", snapshot.reservoirLowUnits))U"
                      + " 最大大剂量 \(String(format: "%.2f", snapshot.bolusLimitUnits))U"
                      + " 最大基础率 \(String(format: "%.2f", snapshot.basalLimitUnits))U/h")
            markSettingReadIfComplete()
        }

        if parameter == EquilSettingParameter.bolusRatio, data.count >= 4 {
            let raw = Int32(bitPattern: UInt32(data[0])
                | (UInt32(data[1]) << 8)
                | (UInt32(data[2]) << 16)
                | (UInt32(data[3]) << 24))
            if raw > 0 {
                pumpBolusRatioRaw = raw
            }
            receivedSettingParams.insert(parameter)
            pumpSettingsStatus = "泵参数已读取（大剂量速率）"
            appendLog("BOLUS RATIO 回读：ratio=\(raw) → \(EquilBolusRate.text(forRatio: raw))")
            markSettingReadIfComplete()
        }

        if parameter == EquilSettingParameter.alarm, data.count >= 4 {
            let raw = Int32(bitPattern: UInt32(data[0])
                | (UInt32(data[1]) << 8)
                | (UInt32(data[2]) << 16)
                | (UInt32(data[3]) << 24))
            pumpAlarmRaw = raw
            receivedSettingParams.insert(parameter)
            pumpSettingsStatus = "泵参数已读取（提示音）"
            appendLog("ALARM 回读：\(raw)")
            markSettingReadIfComplete()
        }

        if parameter == EquilPumpMonitorRequest.parameter, rxSourcePort == 5,
           let monitor = EquilPumpHistoryParser.parse(data) {
            let wasQuerying = isQueryingPumpStatus
            let queriedIndex = pendingPumpMonitorIndex
            let isLatest = queriedIndex == 0

            // 查询返回的旧事件只记事件，不用它覆盖当前电池/余量；最新一条才更新状态卡。
            if !wasQuerying || isLatest {
                pumpMonitor = monitor
            }
            let addedEvent = BolusStore.shared.recordPumpEvent(monitor.event)
            if addedEvent, monitor.event.isRecentAlarm, !wasQuerying || isLatest {
                PumpAlarmNotifier.play(style: BolusStore.shared.alarmStyle)
            }

            if wasQuerying {
                pumpStatusTimeoutWorkItem?.cancel()
                pumpHistoryReceivedCount += 1
                if pumpHistoryRequestedCount > 1 {
                    if isLatest {
                        pumpHistoryQueue = previousPumpEventIndices(before: monitor.eventIndex,
                                                                     count: pumpHistoryRequestedCount - 1)
                    }
                    if let next = pumpHistoryQueue.first {
                        pumpHistoryQueue.removeFirst()
                        sendPumpMonitorQuery(index: next, status: "读取泵历史 \(next)…")
                        appendLog("PUMP 历史 电池=\(monitor.batteryText) 余量=\(monitor.reservoirText) "
                                  + "事件=\(monitor.event.typeTitle) 序号=\(monitor.eventIndex)")
                        return
                    }
                    finishPumpMonitorQuery(status: "已读取 \(pumpHistoryReceivedCount) 条泵事件")
                } else {
                    finishPumpMonitorQuery(status: "泵状态已更新（主动查询）")
                }
            } else {
                pumpMonitorStatus = "泵状态已更新（泵主动上报）"
            }

            appendLog("PUMP 状态 电池=\(monitor.batteryText) 余量=\(monitor.reservoirText) "
                      + "事件=\(monitor.event.typeTitle) 等级=\(monitor.event.levelTitle) "
                      + "源地址=\(rxSourceAddress)")
        }

        if rxSourcePort == 0, parameter == 0, let info = EquilDeviceInfo.parse(data) {
            handleDeviceInfo(info)
        }
    }

    private func markSettingReadIfComplete() {
        guard receivedSettingParams.isSuperset(of: [
            EquilSettingParameter.setting,
            EquilSettingParameter.bolusRatio,
            EquilSettingParameter.alarm
        ]) else { return }
        settingsReadTimeoutWorkItem?.cancel()
        settingsWriteTimeoutWorkItem?.cancel()
        isReadingPumpSettings = false
        isWritingPumpSettings = false
        pumpSettingsStatus = "泵参数已读取"
    }

    private func resetReceiveBuffer() {
        rxPayload.removeAll()
        rxOffset = -1
        rxLength = 0
        rxChecksum = 0
        rxChecksumBytes = [0, 0]
        rxSourcePort = 0
        rxTargetPort = 0
        rxSourceAddress = 0
    }

    private func abandonPendingDeliveriesForReconnect() {
        if bolusCompletion != nil {
            failPendingBolus("切换连接，旧大剂量命令未确认")
        }
        if tempBasalCompletion != nil {
            failPendingTempBasal("切换连接，旧临时基础率命令未确认")
        }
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
        pumpBolusRatioRaw = 1
        pumpMonitor = nil
        pumpMonitorStatus = "连接已断开"
        isQueryingPumpStatus = false
        pumpHistoryQueue.removeAll()
        pumpHistoryRequestedCount = 1
        pumpHistoryReceivedCount = 0
        pendingPumpMonitorIndex = nil
        pumpSettingsStatus = "连接已断开"
        isWritingPumpSettings = false
        isReadingPumpSettings = false
        receivedSettingParams.removeAll()
        settingsWriteQueue.removeAll()
        settingsWriteIndex = 0
        deviceQueryPurpose = nil
        activePassword = PairingStore.shared.password
        hasStoredPassword = PairingStore.shared.hasPassword
        rxUnpacker.reset()
        rawBuffer.removeAll()
        resetReceiveBuffer()
        lastAckBytes = [0, 0]
        confirmWorkItem?.cancel()
        timeoutWorkItem?.cancel()
        pairingStartWorkItem?.cancel()
        refreshTimeoutWorkItem?.cancel()
        settingsReadTimeoutWorkItem?.cancel()
        settingsWriteTimeoutWorkItem?.cancel()
        pumpStatusTimeoutWorkItem?.cancel()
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
        if central.state != .poweredOn {
            isScanning = false
            if linkState != .idle {
                resetLink()
            }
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
        guard activePeripheral?.identifier == peripheral.identifier else {
            appendLog("忽略旧外设连接回调：\(peripheral.name ?? "设备")")
            central.cancelPeripheralConnection(peripheral)
            return
        }
        linkState = .connected
        connectedName = peripheral.name
        lastConnectedAt = Date()
        pairingState = .linkReady
        pairingDetail = activePassword == nil ? "尚未设置配对密码" : "正在建立数据通道…"
        appendLog("已连接 \(peripheral.name ?? "设备")，开始发现服务")
        peripheral.discoverServices(nil)
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        guard activePeripheral?.identifier == peripheral.identifier else { return }
        linkState = .failed
        pairingState = .failed
        pairingDetail = error?.localizedDescription ?? "连接失败"
        appendLog("连接失败：\(pairingDetail)")
    }

    func centralManager(_ central: CBCentralManager,
                        didDisconnectPeripheral peripheral: CBPeripheral,
                        error: Error?) {
        guard activePeripheral?.identifier == peripheral.identifier else {
            appendLog("忽略旧外设断开回调：\(peripheral.name ?? "设备")")
            return
        }
        appendLog("已断开 \(peripheral.name ?? "设备")\(error.map { "：\($0.localizedDescription)" } ?? "")")
        resetLink()
    }
}

extension EquilBLEManager: CBPeripheralDelegate {
    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard activePeripheral?.identifier == peripheral.identifier else { return }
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
        guard activePeripheral?.identifier == peripheral.identifier else { return }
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
        guard activePeripheral?.identifier == peripheral.identifier else { return }
        if let error = error {
            appendLog("订阅失败：\(error.localizedDescription)")
            return
        }
        guard characteristic.isNotifying else {
            appendLog("订阅未生效：\(characteristic.uuid.uuidString)")
            return
        }
        notifyReady = true
        appendLog("已订阅 \(characteristic.uuid.uuidString)")
        schedulePairingStart()
    }

    func peripheral(_ peripheral: CBPeripheral,
                    didUpdateValueFor characteristic: CBCharacteristic,
                    error: Error?) {
        guard activePeripheral?.identifier == peripheral.identifier else { return }
        if let error = error {
            appendLog("接收失败：\(error.localizedDescription)")
            return
        }
        guard let data = characteristic.value, !data.isEmpty else { return }
        handleNotification([UInt8](data))
    }

    func peripheral(_ peripheral: CBPeripheral,
                    didWriteValueFor characteristic: CBCharacteristic,
                    error: Error?) {
        guard activePeripheral?.identifier == peripheral.identifier else { return }
        if let error = error {
            appendLog("写入失败：\(error.localizedDescription)")
            if isWritingPumpSettings {
                isWritingPumpSettings = false
                pumpSettingsStatus = "写入失败：\(error.localizedDescription)"
            }
        }
    }

    func peripheral(_ peripheral: CBPeripheral,
                    didReadRSSI RSSI: NSNumber,
                    error: Error?) {
        guard error == nil else { return }
        appendLog("RSSI \(RSSI.intValue) dBm")
    }
}
