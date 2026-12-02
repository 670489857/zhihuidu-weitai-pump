import Foundation

// MARK: - 个人参数

enum BolusSpeed: String, Codable, CaseIterable, Identifiable {
    case slow
    case normal
    case fast

    var id: String { rawValue }

    var title: String {
        switch self {
        case .slow: return "慢"
        case .normal: return "标准"
        case .fast: return "快"
        }
    }

    var detail: String {
        switch self {
        case .slow: return "约 60 秒内完成"
        case .normal: return "约 30 秒内完成"
        case .fast: return "约 10 秒内完成"
        }
    }
}

struct BolusProfile: Codable, Equatable {
    var icr: Double = 10.0          // g/U
    var isf: Double = 2.5           // mmol/L per U
    var target: Double = 6.0        // mmol/L
    var maxBolus: Double = 10.0     // U
    var dia: Double = 4.0           // h
    var speed: BolusSpeed = .normal

    static let standard = BolusProfile()

    /// 计算器与手动输入的硬上限，避免误填。
    var safeMaxBolus: Double { max(0.5, maxBolus) }
}

// MARK: - 输入

enum BolusInputMode: String, CaseIterable, Identifiable {
    case calculator
    case manual

    var id: String { rawValue }

    var title: String {
        switch self {
        case .calculator: return "计算器"
        case .manual: return "手动"
        }
    }
}

struct BolusDraft {
    var mode: BolusInputMode = .calculator

    var carbs: Double = 0
    var glucose: Double = 6.0
    var iob: Double = 0

    var manualUnits: Double = 0

    var extendedEnabled = false
    var immediatePercent: Double = 50   // 0...100，立即输注占比
    var extendedHours: Double = 2       // 0.5...8
}

// MARK: - 结果

enum BolusSource: String, Codable {
    case calculator
    case manual
}

struct BolusPlan: Equatable {
    var total: Double
    var immediate: Double
    var extended: Double
    var durationMinutes: Int
    var carbs: Double?
    var glucose: Double?
    var source: BolusSource

    var isExtended: Bool { extended > 0.0001 }

    var immediatePercent: Double {
        guard total > 0 else { return 0 }
        return immediate / total * 100
    }
}

enum BolusCalculator {
    static func carbDose(carbs: Double, profile: BolusProfile) -> Double {
        max(0, carbs) / max(profile.icr, 0.1)
    }

    static func correctionDose(glucose: Double, profile: BolusProfile) -> Double {
        (glucose - profile.target) / max(profile.isf, 0.1)
    }

    static func recommended(draft: BolusDraft, profile: BolusProfile) -> Double {
        let carb = carbDose(carbs: draft.carbs, profile: profile)
        let correction = correctionDose(glucose: draft.glucose, profile: profile)
        let raw = carb + correction - max(0, draft.iob)
        return min(max(0, raw), profile.safeMaxBolus)
    }

    static func plan(draft: BolusDraft, profile: BolusProfile) -> BolusPlan {
        let rawTotal: Double
        switch draft.mode {
        case .calculator:
            rawTotal = recommended(draft: draft, profile: profile)
        case .manual:
            rawTotal = draft.manualUnits
        }

        let capped = min(max(0, rawTotal), profile.safeMaxBolus)
        let total = roundToHundredth(capped)

        var immediate = total
        var extended = 0.0
        var duration = 0

        if draft.extendedEnabled, total > 0 {
            let percent = min(max(draft.immediatePercent, 0), 100)
            immediate = roundToHundredth(total * percent / 100)
            extended = roundToHundredth(total - immediate)
            duration = Int((draft.extendedHours * 60).rounded())
        }

        return BolusPlan(
            total: total,
            immediate: immediate,
            extended: extended,
            durationMinutes: duration,
            carbs: draft.mode == .calculator ? draft.carbs : nil,
            glucose: draft.mode == .calculator ? draft.glucose : nil,
            source: draft.mode == .calculator ? .calculator : .manual
        )
    }

    static func roundToHundredth(_ value: Double) -> Double {
        (value * 100).rounded() / 100
    }
}

// MARK: - 记录

struct BolusRecord: Identifiable, Codable, Equatable {
    enum Status: String, Codable {
        case sending
        case sent
        case dryRun
        case failed
        case cancelled

        var title: String {
            switch self {
            case .sending: return "下发中"
            case .sent: return "已下发"
            case .dryRun: return "干跑"
            case .failed: return "失败"
            case .cancelled: return "已取消"
            }
        }
    }

    var id = UUID()
    var date = Date()
    var total: Double
    var immediate: Double
    var extended: Double
    var durationMinutes: Int
    var carbs: Double?
    var glucose: Double?
    var source: BolusSource
    var status: Status
    var note: String?

    var splitText: String {
        guard extended > 0.0001 else { return "全部立即" }
        let hours = Double(durationMinutes) / 60
        return String(format: "立即 %.2f U · 扩展 %.2f U / %.1f h", immediate, extended, hours)
    }

    var detailText: String {
        var parts: [String] = []
        if let carbs = carbs, carbs > 0 {
            parts.append(String(format: "碳水 %.0f g", carbs))
        }
        if let glucose = glucose, glucose > 0 {
            parts.append(String(format: "血糖 %.1f mmol/L", glucose))
        }
        parts.append(source == .calculator ? "计算器" : "手动")
        return parts.joined(separator: " · ")
    }
}
