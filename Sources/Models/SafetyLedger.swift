import Foundation

/// 独立安全台账：只记录真实下发尝试，不被“清空输注记录”影响。
/// `.pending` 表示命令已发出但尚未收到泵回执；按保守策略仍计入每小时累计和最短间隔。
struct SafetyLedgerEntry: Identifiable, Codable, Equatable {
    enum Kind: String, Codable {
        case bolus
        case tempBasal

        var title: String {
            switch self {
            case .bolus: return "大剂量"
            case .tempBasal: return "临时基础率"
            }
        }
    }

    enum Status: String, Codable {
        case pending
        case confirmed
        case failed

        var title: String {
            switch self {
            case .pending: return "等待回执"
            case .confirmed: return "已确认"
            case .failed: return "失败"
            }
        }
    }

    var id = UUID()
    var date = Date()
    var kind: Kind
    var units: Double
    var status: Status
    var recordID: UUID?
    var pumpName: String?
    var note: String?

    /// 失败的命令不计入剂量限制；pending 和 confirmed 都计入，避免 App 被杀后漏记。
    var isCounted: Bool { status != .failed }

    var unitsText: String { String(format: "%.3f U", units) }
}
