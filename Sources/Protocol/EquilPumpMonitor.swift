import Foundation

/// 科研版 `PresenterMonitor.queryHistory` 的请求参数：
/// `EntityMessage(9, 0, 5, 5, 2, 1, EntityNumber(1, eventIndex))`。
enum EquilPumpMonitorRequest {
    static let sourceAddress: UInt8 = 9
    static let targetAddress: UInt8 = 0
    static let sourcePort: UInt8 = 5
    static let targetPort: UInt8 = 5
    static let parameter: UInt8 = 1

    /// 2 字节小端事件序号；0 表示“最新一条”。
    static func historyData(eventIndex: Int16) -> [UInt8] {
        let value = UInt16(bitPattern: eventIndex)
        return [UInt8(value & 0xFF), UInt8((value >> 8) & 0xFF)]
    }
}


/// 泵端状态/历史事件（科研版 SDK `EntityHistory`，18 字节）。
/// 字段顺序与 `EntityHistory.fromByteArray` 一致：
/// 6 字节设备时间 + 1 字节电池 + 1 字节储药器余量 +
/// 2 字节基础速率 raw + 2 字节大剂量速率 raw +
/// 2 字节事件序号 + 1 字节端口 + 1 字节事件类型 + 1 字节等级 + 1 字节事件值。
struct EquilPumpMonitor: Equatable {
    var deviceDate: Date
    var receivedAt: Date
    var batteryRaw: UInt8
    var reservoirRaw: UInt8
    var basalSpeedRaw: Int16
    var bolusSpeedRaw: Int16
    var eventIndex: Int16
    var eventPort: UInt8
    var eventType: UInt8
    var eventLevel: UInt8
    var eventData: UInt8

    var batteryText: String {
        if batteryRaw <= 100 {
            return "\(batteryRaw)%"
        }
        return "\(batteryRaw)（原始）"
    }

    /// AAPS 的 Equil 驱动把 `status.byteValue2` 直接作为储药器余量；
    /// SDK `decodeReservoir` 只做 0xFF 掩码，因此这里按泵端原始单位显示。
    var reservoirUnits: Double { Double(reservoirRaw) }

    var reservoirText: String { String(format: "%.0f U", reservoirUnits) }

    var basalUnitsPerHour: Double { Double(basalSpeedRaw) * 0.00625 }
    var bolusUnitsPerHour: Double { Double(bolusSpeedRaw) * 0.00625 }

    var event: PumpEvent {
        PumpEvent(date: deviceDate,
                 eventIndex: eventIndex,
                 eventPort: eventPort,
                 eventType: eventType,
                 level: eventLevel,
                 value: eventData)
    }
}

struct PumpEvent: Identifiable, Codable, Equatable {
    var id = UUID()
    var date: Date
    var eventIndex: Int16
    var eventPort: UInt8
    var eventType: UInt8
    var level: UInt8
    var value: UInt8

    var typeTitle: String {
        switch eventType {
        case 0: return "基础率更新"
        case 1: return "储药器"
        case 2: return "堵管"
        case 3: return "编码器"
        case 4: return "到期"
        case 5: return "暂停"
        case 6: return "自动关机"
        case 7: return "排气"
        case 8: return "回退"
        case 9: return "快速大剂量"
        default: return "事件 \(eventType)"
        }
    }

    var levelTitle: String {
        switch level {
        case 0: return "提示"
        case 1: return "注意"
        case 2: return "报警"
        case 3: return "严重"
        default: return "等级 \(level)"
        }
    }

    var isAlarm: Bool { level >= 2 }

    /// 只把最近 10 分钟内的报警当作“当前报警”，避免刷新到一条旧报警时一直弹横幅。
    var isRecentAlarm: Bool { isAlarm && abs(date.timeIntervalSinceNow) <= 600 }

    var detailText: String {
        "\(typeTitle) · \(levelTitle) · 值 \(value)"
    }
}

enum EquilPumpHistoryParser {
    static func parse(_ data: [UInt8], receivedAt: Date = Date()) -> EquilPumpMonitor? {
        guard data.count >= 18 else { return nil }

        let deviceDate = parseDeviceDate(Array(data[0..<6]), fallback: receivedAt)
        let battery = data[6]
        let reservoir = data[7]
        let basal = int16LE(data, 8)
        let bolus = int16LE(data, 10)
        let eventIndex = int16LE(data, 12)

        return EquilPumpMonitor(deviceDate: deviceDate,
                                receivedAt: receivedAt,
                                batteryRaw: battery,
                                reservoirRaw: reservoir,
                                basalSpeedRaw: basal,
                                bolusSpeedRaw: bolus,
                                eventIndex: eventIndex,
                                eventPort: data[14],
                                eventType: data[15],
                                eventLevel: data[16],
                                eventData: data[17])
    }

    /// `EntityDateTime` 里的 6 个字节按十进制保存：
    /// 年（相对 2000）、月、日、时、分、秒。不是 BCD 十六进制。
    private static func parseDeviceDate(_ bytes: [UInt8], fallback: Date) -> Date {
        guard bytes.count == 6 else { return fallback }
        var components = DateComponents()
        components.year = 2000 + Int(bytes[0])
        components.month = Int(bytes[1])
        components.day = Int(bytes[2])
        components.hour = Int(bytes[3])
        components.minute = Int(bytes[4])
        components.second = Int(bytes[5])

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone.current
        guard components.isValidDate(in: calendar),
              let date = calendar.date(from: components) else {
            return fallback
        }
        return date
    }

    private static func int16LE(_ data: [UInt8], _ offset: Int) -> Int16 {
        Int16(bitPattern: UInt16(data[offset]) | (UInt16(data[offset + 1]) << 8))
    }
}
