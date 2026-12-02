import Foundation

struct PumpInfo: Codable, Equatable {
    var model: String
    var serial: String
    var firmware: String
    var batteryPercent: Int
    var reservoirUnits: Double
    var reservoirCapacity: Double
    var basalRate: Double
    var mode: String
    var lastSync: Date

    static let demo = PumpInfo(
        model: "Equil 科研版（贴敷式）",
        serial: "EQ-DEMO-0001",
        firmware: "0.0.0-demo",
        batteryPercent: 86,
        reservoirUnits: 78.5,
        reservoirCapacity: 200,
        basalRate: 0.85,
        mode: "运行中",
        lastSync: Date()
    )
}

struct BasalSegment: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var startHour: Int
    var rate: Double

    var timeLabel: String { String(format: "%02d:00", startHour) }

    static let demoProfile: [BasalSegment] = (0..<24).map { hour in
        let rate: Double
        switch hour {
        case 0..<5: rate = 0.60
        case 5..<9: rate = 0.85
        case 9..<12: rate = 0.70
        case 12..<18: rate = 0.75
        case 18..<22: rate = 0.90
        default: rate = 0.65
        }
        return BasalSegment(startHour: hour, rate: rate)
    }
}

struct HistoryRecord: Identifiable, Codable {
    enum Kind: String, Codable {
        case bolus, basal, tempBasal, alert, glucose, dressing, system

        var title: String {
            switch self {
            case .bolus: return "大剂量"
            case .basal: return "基础率"
            case .tempBasal: return "临时基础率"
            case .alert: return "报警"
            case .glucose: return "血糖"
            case .dressing: return "敷贴"
            case .system: return "系统"
            }
        }

        var icon: String {
            switch self {
            case .bolus: return "drop.fill"
            case .basal: return "chart.bar.fill"
            case .tempBasal: return "timer"
            case .alert: return "exclamationmark.triangle.fill"
            case .glucose: return "waveform.path.ecg"
            case .dressing: return "bandage.fill"
            case .system: return "gearshape.fill"
            }
        }
    }

    var id: UUID = UUID()
    var date: Date
    var kind: Kind
    var title: String
    var detail: String
    var amount: Double?

    static let demoList: [HistoryRecord] = {
        let now = Date()
        return [
            HistoryRecord(date: now.addingTimeInterval(-35 * 60), kind: .bolus, title: "大剂量 3.20 U", detail: "碳水 32 g · 血糖 6.8 mmol/L", amount: 3.20),
            HistoryRecord(date: now.addingTimeInterval(-2 * 3600), kind: .glucose, title: "血糖 6.4 mmol/L", detail: "CGM · 趋势平稳", amount: 6.4),
            HistoryRecord(date: now.addingTimeInterval(-4 * 3600), kind: .tempBasal, title: "临时基础率 0.00 U/h", detail: "持续 30 分钟 · 已结束", amount: 0),
            HistoryRecord(date: now.addingTimeInterval(-7 * 3600), kind: .dressing, title: "更换敷贴", detail: "输注部位：腹部左侧", amount: nil),
            HistoryRecord(date: now.addingTimeInterval(-9 * 3600), kind: .alert, title: "储药器余量偏低", detail: "剩余 18 U，请及时更换", amount: nil),
            HistoryRecord(date: now.addingTimeInterval(-12 * 3600), kind: .basal, title: "基础率已同步", detail: "24 段 · 合计 17.65 U/日", amount: nil),
            HistoryRecord(date: now.addingTimeInterval(-20 * 3600), kind: .system, title: "设备连接", detail: "BLE 信号 -62 dBm", amount: nil)
        ]
    }()
}

struct PumpSettings: Codable {
    var icr: Double = 10.0          // g/U
    var isf: Double = 2.5           // mmol/L per U
    var target: Double = 6.0        // mmol/L
    var maxBolus: Double = 10.0     // U
    var maxBasal: Double = 3.0      // U/h
    var dia: Double = 4.0           // h
    var useDemoBanner: Bool = true

    static let standard = PumpSettings()
}
