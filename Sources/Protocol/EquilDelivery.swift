import Foundation

/// 大剂量下发失败原因。支持字符串字面量，便于在状态机里直接写 `.failure("…")`。
struct BolusDeliveryError: Error, ExpressibleByStringLiteral, Equatable {
    let message: String

    init(message: String) {
        self.message = message
    }

    init(stringLiteral value: String) {
        self.message = value
    }
}

/// 一条待发送的 EntityMessage。
/// 与 `EquilBLEManager.sendCommand` 的参数一一对应：
/// payload = [operation, parameter] + data。
struct EquilCommand {
    var operation: UInt8
    var parameter: UInt8
    var data: [UInt8]
    var sourcePort: UInt8 = 0
    var targetPort: UInt8 = 0
    var mode: UInt8 = 0

    var payload: [UInt8] { [operation, parameter] + data }

    var payloadHex: String {
        payload.map { String(format: "%02X", $0) }.joined(separator: " ")
    }
}

/// 输注命令编码。
///
/// 本仓库的 SDK 层此前只接入过 `PresenterSystem` 的两条命令
/// （查询 device：op=2/param=0；写 model：op=1/param=0）。
/// 大剂量属于 `PresenterDelivery`，仓库内没有附带厂商 Delivery 常量表，
/// 因此下面这套 op/param/字段布局是**按 EntityMessage 约定扩展的仓库约定**，
/// 首次真机联调必须用通信日志逐帧核对，核对通过后才能打开「真实下发」。
enum EquilDeliveryCommand {
    /// Delivery 参数：0=模式，2=基础率，3=大剂量，4=临时基础率。
    /// 其中 3 为大剂量，需与厂商 `parameter.Delivery` 常量表核对。
    static let bolusParameter: UInt8 = 3

    /// Delivery 参数：4=临时基础率。
    static let tempBasalParameter: UInt8 = 4

    /// 大剂量命令：op=1(SET)，param=3。
    /// data（12 字节，int32 小端）：
    ///   0..3   立即输注量，单位 0.001 U
    ///   4..7   扩展输注量，单位 0.001 U
    ///   8..11  扩展时长，单位分钟
    static func bolus(_ plan: BolusPlan) -> EquilCommand {
        var data: [UInt8] = []
        data.append(contentsOf: int32LE(milliUnits(plan.immediate)))
        data.append(contentsOf: int32LE(milliUnits(plan.extended)))
        data.append(contentsOf: int32LE(Int32(max(0, plan.durationMinutes))))

        return EquilCommand(operation: 1, parameter: bolusParameter, data: data)
    }

    /// 停止大剂量 / 取消扩展段：op=1，param=3，data 全 0。
    static func stopBolus() -> EquilCommand {
        EquilCommand(operation: 1,
                     parameter: bolusParameter,
                     data: int32LE(0) + int32LE(0) + int32LE(0))
    }

    /// 大剂量状态查询：op=2，param=3，data=[0,0,0,0]。
    static func queryBolus() -> EquilCommand {
        EquilCommand(operation: 2, parameter: bolusParameter, data: [0, 0, 0, 0])
    }

    /// 临时基础率：op=1(SET)，param=4。
    /// data（12 字节，int32 小端）：
    ///   0..3   模式：0=百分比，1=绝对值
    ///   4..7   数值：百分比 ×10（0.1%）；绝对值 ×1000（0.001 U/h）
    ///   8..11  持续时长，单位分钟
    static func tempBasal(_ plan: TempBasalPlan) -> EquilCommand {
        let modeValue: Int32 = plan.mode == .percent ? 0 : 1
        let rawValue: Int32
        switch plan.mode {
        case .percent:
            rawValue = Int32((plan.percent * 10).rounded())
        case .absolute:
            rawValue = milliUnits(plan.rate)
        }

        let data = int32LE(modeValue)
            + int32LE(rawValue)
            + int32LE(Int32(max(0, plan.durationMinutes)))

        return EquilCommand(operation: 1, parameter: tempBasalParameter, data: data)
    }

    /// 取消临时基础率：op=1，param=4，data 全 0。
    static func cancelTempBasal() -> EquilCommand {
        EquilCommand(operation: 1,
                     parameter: tempBasalParameter,
                     data: int32LE(0) + int32LE(0) + int32LE(0))
    }

    /// 临时基础率状态查询：op=2，param=4。
    static func queryTempBasal() -> EquilCommand {
        EquilCommand(operation: 2, parameter: tempBasalParameter, data: [0, 0, 0, 0])
    }

    static func milliUnits(_ units: Double) -> Int32 {
        let value = (units * 1000).rounded()
        if value > Double(Int32.max) { return Int32.max }
        if value < Double(Int32.min) { return Int32.min }
        return Int32(value)
    }

    static func int32LE(_ value: Int32) -> [UInt8] {
        let raw = UInt32(bitPattern: value)
        return [UInt8(raw & 0xFF),
                UInt8((raw >> 8) & 0xFF),
                UInt8((raw >> 16) & 0xFF),
                UInt8((raw >> 24) & 0xFF)]
    }

    static let caveat = "大剂量：op=1 / param=3 / 12 字节 int32 小端。临时基础率：op=1 / param=4 / 12 字节 int32 小端（模式、数值、分钟）。首次真机联调请先在设置里保持「干跑」，用通信日志核对帧后再打开真实下发。"
}
