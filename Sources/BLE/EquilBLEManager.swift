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
    @Published var log: [String] = []

    private var central: CBCentralManager!
    private var peripherals: [UUID: CBPeripheral] = [:]
    private var activePeripheral: CBPeripheral?
    private var writeCharacteristic: CBCharacteristic?
    private var includeAllDevices = false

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
        appendLog("开始扫描（设备名包含 “Equil”）")
    }

    func stopScan() {
        central.stopScan()
        isScanning = false
        if linkState == .scanning {
            linkState = activePeripheral == nil ? .idle : .connected
        }
        appendLog("停止扫描")
    }

    func connect(_ device: DiscoveredDevice) {
        guard let peripheral = peripherals[device.id] else { return }
        central.stopScan()
        isScanning = false
        activePeripheral = peripheral
        peripheral.delegate = self
        linkState = .connecting
        appendLog("连接 \(device.name) …")
        central.connect(peripheral, options: nil)
    }

    func disconnect() {
        guard let peripheral = activePeripheral else {
            resetLink()
            return
        }
        central.cancelPeripheralConnection(peripheral)
        appendLog("请求断开连接")
    }

    func clearLog() {
        log.removeAll()
    }

    private func resetLink() {
        linkState = .idle
        connectedName = nil
        notifyReady = false
        writeCharacteristic = nil
        activePeripheral = nil
    }

    private func appendLog(_ text: String) {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        let line = "\(formatter.string(from: Date()))  \(text)"
        log.insert(line, at: 0)
        if log.count > 200 {
            log.removeLast(log.count - 200)
        }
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

    private func hexString(_ data: Data) -> String {
        data.map { String(format: "%02X", $0) }.joined(separator: " ")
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
        guard includeAllDevices || name.localizedCaseInsensitiveContains("Equil") else { return }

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
        appendLog("已连接 \(peripheral.name ?? "设备")，开始发现服务")
        peripheral.discoverServices(nil)
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        linkState = .failed
        appendLog("连接失败：\(error?.localizedDescription ?? "未知错误")")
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
        for characteristic in characteristics {
            guard EquilBLEManager.characteristicUUIDs.contains(characteristic.uuid) else { continue }
            appendLog("发现特征 \(characteristic.uuid.uuidString)")
            if characteristic.properties.contains(.notify) || characteristic.properties.contains(.indicate) {
                peripheral.setNotifyValue(true, for: characteristic)
                notifyReady = true
            }
            if characteristic.properties.contains(.write) || characteristic.properties.contains(.writeWithoutResponse) {
                writeCharacteristic = characteristic
            }
        }
    }

    func peripheral(_ peripheral: CBPeripheral,
                    didUpdateNotificationStateFor characteristic: CBCharacteristic,
                    error: Error?) {
        if let error = error {
            appendLog("订阅失败：\(error.localizedDescription)")
            return
        }
        appendLog("已订阅 \(characteristic.uuid.uuidString)")
    }

    func peripheral(_ peripheral: CBPeripheral,
                    didUpdateValueFor characteristic: CBCharacteristic,
                    error: Error?) {
        if let error = error {
            appendLog("接收失败：\(error.localizedDescription)")
            return
        }
        guard let data = characteristic.value, !data.isEmpty else { return }
        var note = "收到 \(data.count) 字节：\(hexString(data))"
        if let body = EquilFrameCodec.unpack(frame: Array(data)), body.count <= 32 {
            note += "（解帧 \(body.count) 字节）"
        }
        appendLog(note)
    }

    func peripheral(_ peripheral: CBPeripheral,
                    didReadRSSI RSSI: NSNumber,
                    error: Error?) {
        guard error == nil else { return }
        appendLog("RSSI \(RSSI.intValue) dBm")
    }
}
