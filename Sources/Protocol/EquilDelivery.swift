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

/// 大剂量速率到泵端 `bolusRatio`（param 10）的映射。
/// 科研版 SDK 以 0.05 U/s 为基准，ratio=2 时约 1.5 U/min，ratio=1 时约 3 U/min。
enum EquilBolusRate {
    static let fastUnitsPerMinute = 3.0
    static let slowUnitsPerMinute = 1.5

    static func ratio(forUnitsPerMinute rate: Double) -> Int32 {
        rate <= (fastUnitsPerMinute + slowUnitsPerMinute) / 2 ? 2 : 1
    }

    static func unitsPerMinute(forRatio ratio: Int32) -> Double {
        fastUnitsPerMinute / Double(max(1, min(Int(ratio), 6)))
    }

    static func text(forRatio ratio: Int32) -> String {
        let rate = unitsPerMinute(forRatio: ratio)
        if abs(rate.rounded() - rate) < 0.01 {
            return String(format: "%.0f U/min", rate)
        }
        return String(format: "%.1f U/min", rate)
    }
}

/// 输注命令编码。
///
/// 依据科研版 APK 的 `com.microtechmd.library`：
/// - 大剂量：`PresenterDelivery.setBolusProfile` → `ProfileBolus` 16 字节
/// - 临时基础率：`PresenterDelivery.setTemporaryProfile` → `ProfileTemporary` 8 字节
/// - 停止大剂量：16 字节全 0，op=1/param=3
/// - 取消临时基础率：8 字节全 0，op=1/param=4
///
/// 连接与 6 位配对逻辑不在这里，仍由原有配对路径负责。
enum EquilDeliveryCommand {
    /// Delivery 参数：3=大剂量（ProfileBolus），4=临时基础率（ProfileTemporary）。
    static let bolusParameter: UInt8 = 3
    static let tempBasalParameter: UInt8 = 4

    /// 大剂量命令：op=1(SET)，param=3，16 字节 `ProfileBolus`。
    /// 字段：amount0 raw / interval0 秒 / amount1 raw / interval1 秒，小端 int32。
    /// interval0 按泵端速率折算：1.5 U/min → 40 秒/U，3 U/min → 20 秒/U。
    static func bolus(_ plan: BolusPlan, bolusRate: Double) -> EquilCommand {
        let parts = bolusAmounts(plan)
        let intervalExtended = max(0, plan.durationMinutes) * 60

        var interval0 = (parts.immediateAmount + 49) / 50
        if interval0 > 1 {
            interval0 *= Int(EquilBolusRate.ratio(forUnitsPerMinute: bolusRate))
            if (parts.immediateStep * 360000) / (interval0 * 25) <= 11200 {
                interval0 -= 1
            }
        }

        let data = int32LE(rawAmount(parts.immediateAmount))
            + int32LE(Int32(interval0))
            + int32LE(rawAmount(parts.extendedAmount))
            + int32LE(Int32(intervalExtended))

        return EquilCommand(operation: 1, parameter: bolusParameter, data: data, sourcePort: 4, targetPort: 4)
    }

    /// 按 `ProfileBolus` 的 raw 字段还原泵端实际会接收的总量。
    /// raw 单位是 0.00625 U（25/4 mU），与 0.025 U 的 4 个 raw 步进一致。
    static func actualBolusUnits(_ plan: BolusPlan) -> Double {
        let parts = bolusAmounts(plan)
        return Double(Int(rawAmount(parts.immediateAmount)) + Int(rawAmount(parts.extendedAmount))) * 0.00625
    }

    private static func bolusAmounts(_ plan: BolusPlan) -> (immediateAmount: Int, immediateStep: Int, extendedAmount: Int) {
        let total = Int(milliUnits(plan.total))
        let extended = Int(milliUnits(plan.extended))

        // 与 SDK 的 setBolusProfile 相同：总量先向上取整到 25（0.025 U）。
        let roundedTotal = ((max(0, total) + 24) / 25) * 25
        let immediateBase = max(0, roundedTotal - max(0, extended))
        let immediateStep = (immediateBase + 24) / 25
        let immediateAmount = immediateStep * 25
        let extendedAmount = max(0, roundedTotal - immediateAmount)
        return (immediateAmount, immediateStep, extendedAmount)
    }

    /// 停止大剂量 / 取消扩展段：op=1，param=3，16 字节全 0。
    static func stopBolus() -> EquilCommand {
        EquilCommand(operation: 1, parameter: bolusParameter, data: [UInt8](repeating: 0, count: 16), sourcePort: 4, targetPort: 4)
    }

    /// 大剂量状态查询：op=2，param=3，data 为空。
    static func queryBolus() -> EquilCommand {
        EquilCommand(operation: 2, parameter: bolusParameter, data: [], sourcePort: 4, targetPort: 4)
    }

    /// 临时基础率：op=1(SET)，param=4，8 字节 `ProfileTemporary`。
    /// 字段：amount raw / interval 秒，小端 int32。
    /// 绝对值会先按 rate × 秒 / 3600 折算成总量；百分比用 `Int32.min + percent` 标记。
    static func tempBasal(_ plan: TempBasalPlan) -> EquilCommand {
        let parts = tempBasalParts(plan)
        let data = int32LE(parts.raw) + int32LE(Int32(parts.interval))
        return EquilCommand(operation: 1, parameter: tempBasalParameter, data: data, sourcePort: 4, targetPort: 4)
    }

    /// 绝对值临时基础率按 raw 还原泵端实际总量；百分比模式只能按目标速率估算。
    static func actualTempBasalUnits(_ plan: TempBasalPlan) -> Double {
        guard plan.mode == .absolute else { return plan.totalUnits }
        let parts = tempBasalParts(plan)
        return Double(parts.raw) * 0.00625
    }

    private static func tempBasalParts(_ plan: TempBasalPlan) -> (raw: Int32, interval: Int) {
        let interval = max(0, plan.durationMinutes) * 60
        let amount: Int32

        switch plan.mode {
        case .percent:
            let percent = max(0, Int32((plan.percent).rounded()))
            amount = percent > 0 ? Int32.min + percent : 0
        case .absolute:
            let rateMilli = max(0, Int((plan.rate * 1000).rounded()))
            let roundedRate = ((rateMilli + 24) / 25) * 25
            amount = Int32((roundedRate * interval) / 3600)
        }

        // ProfileTemporary.setAmount：正数转 raw 时向上取整，负数（百分比标记）原样写入。
        let raw: Int32
        if amount >= 0 {
            raw = Int32((Int(amount) * 4 + 24) / 25)
        } else {
            raw = amount
        }
        return (raw, interval)
    }

    /// 取消临时基础率：op=1，param=4，8 字节全 0。
    static func cancelTempBasal() -> EquilCommand {
        EquilCommand(operation: 1, parameter: tempBasalParameter, data: [UInt8](repeating: 0, count: 8), sourcePort: 4, targetPort: 4)
    }

    /// 临时基础率状态查询：op=2，param=4，data 为空。
    static func queryTempBasal() -> EquilCommand {
        EquilCommand(operation: 2, parameter: tempBasalParameter, data: [], sourcePort: 4, targetPort: 4)
    }

    static func milliUnits(_ units: Double) -> Int32 {
        let value = (units * 1000).rounded()
        if value > Double(Int32.max) { return Int32.max }
        if value < Double(Int32.min) { return Int32.min }
        return Int32(value)
    }

    /// ProfileBolus / ProfileTemporary 的 raw 换算：raw = value × 4 / 25。
    static func rawAmount(_ value: Int) -> Int32 {
        let raw = (value * 4) / 25
        if raw > Int(Int32.max) { return Int32.max }
        if raw < Int(Int32.min) { return Int32.min }
        return Int32(raw)
    }

    static func int32LE(_ value: Int32) -> [UInt8] {
        let raw = UInt32(bitPattern: value)
        return [UInt8(raw & 0xFF),
                UInt8((raw >> 8) & 0xFF),
                UInt8((raw >> 16) & 0xFF),
                UInt8((raw >> 24) & 0xFF)]
    }

    static let caveat = "大剂量：op=1 / param=3 / ProfileBolus 16 字节（amount0 raw、interval0 秒、amount1 raw、interval1 秒）。临时基础率：op=1 / param=4 / ProfileTemporary 8 字节（amount raw、interval 秒）。首次真机联调请先在设置里保持「干跑」，用通信日志核对帧后再打开真实下发。"
}
