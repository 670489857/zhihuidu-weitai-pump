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

    /// 界面预估用的固定速率；真正的泵端速率设置尚未接入。
    var unitsPerMinute: Double {
        switch self {
        case .slow: return 1
        case .normal: return 2
        case .fast: return 3
        }
    }

    var detail: String {
        String(format: "1 U 约 %.0f 秒", 60 / unitsPerMinute)
    }

    var rateText: String {
        String(format: "%.0f U/min", unitsPerMinute)
    }
}

struct BolusProfile: Equatable {
    var icr: Double
    var isf: Double
    var target: Double
    var maxBolus: Double
    var dia: Double
    var speed: BolusSpeed
    var basalRate: Double
    var maxBasalLimit: Double
    var bolusRate: Double
    var singleBolusLimit: Double
    var hourlyBolusLimit: Double
    var minIntervalSeconds: Double
    var reserveLowerLimit: Double

    init(icr: Double = 10.0,
         isf: Double = 2.5,
         target: Double = 6.0,
         maxBolus: Double = 10.0,
         dia: Double = 4.0,
         speed: BolusSpeed = .normal,
         basalRate: Double = 0.85,
         maxBasalLimit: Double = 5.0,
         bolusRate: Double = 3.0,
         singleBolusLimit: Double = 10.0,
         hourlyBolusLimit: Double = 30.0,
         minIntervalSeconds: Double = 10.0,
         reserveLowerLimit: Double = 10.0) {
        self.icr = icr
        self.isf = isf
        self.target = target
        self.maxBolus = maxBolus
        self.dia = dia
        self.speed = speed
        self.basalRate = basalRate
        self.maxBasalLimit = maxBasalLimit
        self.bolusRate = bolusRate
        self.singleBolusLimit = singleBolusLimit
        self.hourlyBolusLimit = hourlyBolusLimit
        self.minIntervalSeconds = minIntervalSeconds
        self.reserveLowerLimit = reserveLowerLimit
    }

    static let standard = BolusProfile()

    /// 单次大剂量的可调硬上限，范围 1–25 U，由设置页维护。
    var safeMaxBolus: Double { min(max(maxBolus, 1.0), 25.0) }

    /// 临时基础率的基准值；上限由设置页维护，范围 0.5–15 U/h。
    var safeBasalRate: Double {
        min(max(0.05, basalRate), safeMaxBasalRate)
    }

    /// 用户可调的临时基础率上限。
    var safeMaxBasalRate: Double { min(max(maxBasalLimit, 0.5), 15.0) }

    /// App 侧单次上限，与「允许的最大大剂量」取小。
    var effectiveSingleLimit: Double {
        min(safeMaxBolus, min(max(singleBolusLimit, 0.5), 25.0))
    }

    var safeHourlyLimit: Double { min(max(hourlyBolusLimit, 0.0), 100.0) }
    var safeMinInterval: Double { min(max(minIntervalSeconds, 10.0), 300.0) }
    var safeReserveLowerLimit: Double { min(max(reserveLowerLimit, 0.0), 50.0) }

    var bolusRateText: String {
        let value = min(max(bolusRate, 0.05), 12.0)
        if abs(value.rounded() - value) < 0.01 {
            return String(format: "%.0f U/min", value)
        }
        return String(format: "%.1f U/min", value)
    }

    var secondsPerUnit: Double { 60.0 / min(max(bolusRate, 0.05), 12.0) }
}

extension BolusProfile: Codable {
    enum CodingKeys: String, CodingKey {
        case icr, isf, target, maxBolus, dia, speed, basalRate, maxBasalLimit,
             bolusRate, singleBolusLimit, hourlyBolusLimit, minIntervalSeconds, reserveLowerLimit
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let fallback = BolusProfile()
        icr = try container.decodeIfPresent(Double.self, forKey: .icr) ?? fallback.icr
        isf = try container.decodeIfPresent(Double.self, forKey: .isf) ?? fallback.isf
        target = try container.decodeIfPresent(Double.self, forKey: .target) ?? fallback.target
        maxBolus = try container.decodeIfPresent(Double.self, forKey: .maxBolus) ?? fallback.maxBolus
        dia = try container.decodeIfPresent(Double.self, forKey: .dia) ?? fallback.dia
        speed = try container.decodeIfPresent(BolusSpeed.self, forKey: .speed) ?? fallback.speed
        basalRate = try container.decodeIfPresent(Double.self, forKey: .basalRate) ?? fallback.basalRate
        maxBasalLimit = try container.decodeIfPresent(Double.self, forKey: .maxBasalLimit) ?? fallback.maxBasalLimit
        bolusRate = try container.decodeIfPresent(Double.self, forKey: .bolusRate) ?? fallback.bolusRate
        singleBolusLimit = try container.decodeIfPresent(Double.self, forKey: .singleBolusLimit) ?? fallback.singleBolusLimit
        hourlyBolusLimit = try container.decodeIfPresent(Double.self, forKey: .hourlyBolusLimit) ?? fallback.hourlyBolusLimit
        minIntervalSeconds = try container.decodeIfPresent(Double.self, forKey: .minIntervalSeconds) ?? fallback.minIntervalSeconds
        reserveLowerLimit = try container.decodeIfPresent(Double.self, forKey: .reserveLowerLimit) ?? fallback.reserveLowerLimit
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(icr, forKey: .icr)
        try container.encode(isf, forKey: .isf)
        try container.encode(target, forKey: .target)
        try container.encode(maxBolus, forKey: .maxBolus)
        try container.encode(dia, forKey: .dia)
        try container.encode(speed, forKey: .speed)
        try container.encode(basalRate, forKey: .basalRate)
        try container.encode(maxBasalLimit, forKey: .maxBasalLimit)
        try container.encode(bolusRate, forKey: .bolusRate)
        try container.encode(singleBolusLimit, forKey: .singleBolusLimit)
        try container.encode(hourlyBolusLimit, forKey: .hourlyBolusLimit)
        try container.encode(minIntervalSeconds, forKey: .minIntervalSeconds)
        try container.encode(reserveLowerLimit, forKey: .reserveLowerLimit)
    }
}

// MARK: - 大剂量输入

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

/// 大剂量波形：
/// - normal：普通大剂量，全部立即
/// - dual：双波，立即 + 扩展
/// - square：方波，全部按持续时间输注
enum BolusWave: String, Codable, CaseIterable, Identifiable {
    case normal
    case dual
    case square

    /// 界面只暴露普通与方波；dual 保留用于兼容旧记录。
    static var selectable: [BolusWave] { [.normal, .square] }

    var id: String { rawValue }

    var title: String {
        switch self {
        case .normal: return "普通"
        case .dual: return "双波"
        case .square: return "方波"
        }
    }

    var caption: String {
        switch self {
        case .normal: return "全部立即输注"
        case .dual: return "按比例拆成立即 + 扩展两段"
        case .square: return "全部按设定时长持续输注"
        }
    }
}

struct BolusDraft {
    var mode: BolusInputMode = .manual

    var carbs: Double = 0
    var glucose: Double = 6.0
    var iob: Double = 0

    var manualUnits: Double = 0

    var wave: BolusWave = .normal
    var immediatePercent: Double = 50   // 0...100，双波时的立即占比
    var extendedHours: Double = 2       // 0.5...8
}

// MARK: - 大剂量结果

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
    var wave: BolusWave

    var isExtended: Bool { extended > 0.0001 }

    var immediatePercent: Double {
        guard total > 0 else { return 0 }
        return immediate / total * 100
    }

    var waveTitle: String {
        switch wave {
        case .normal: return "普通大剂量"
        case .dual: return "双波大剂量"
        case .square: return "方波大剂量"
        }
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

        let capped = min(max(0, rawTotal), profile.effectiveSingleLimit)
        let total = roundToHundredth(capped)

        var immediate = total
        var extended = 0.0
        var duration = 0

        if total > 0 {
            switch draft.wave {
            case .normal:
                break
            case .dual:
                let percent = min(max(draft.immediatePercent, 0), 100)
                immediate = roundToHundredth(total * percent / 100)
                extended = roundToHundredth(total - immediate)
                duration = Int((draft.extendedHours * 60).rounded())
            case .square:
                immediate = 0
                extended = total
                duration = Int((draft.extendedHours * 60).rounded())
            }
        }

        return BolusPlan(
            total: total,
            immediate: immediate,
            extended: extended,
            durationMinutes: duration,
            carbs: draft.mode == .calculator ? draft.carbs : nil,
            glucose: draft.mode == .calculator ? draft.glucose : nil,
            source: draft.mode == .calculator ? .calculator : .manual,
            wave: draft.wave
        )
    }

    static func roundToHundredth(_ value: Double) -> Double {
        (value * 100).rounded() / 100
    }
}

// MARK: - 临时基础率

enum TempBasalMode: String, Codable, CaseIterable, Identifiable {
    case absolute
    case percent

    var id: String { rawValue }

    var title: String {
        switch self {
        case .percent: return "百分比"
        case .absolute: return "绝对值"
        }
    }
}

struct TempBasalDraft {
    var mode: TempBasalMode = .absolute
    var percent: Double = 100
    var absoluteRate: Double = 0.85
    var hours: Double = 2
}

struct TempBasalPlan: Equatable {
    var mode: TempBasalMode
    var percent: Double
    var rate: Double
    var durationMinutes: Int
    var basalRate: Double

    var totalUnits: Double {
        rate * Double(durationMinutes) / 60
    }

    var deliveryText: String {
        let hours = Double(durationMinutes) / 60
        return String(format: "%.2f U/h · %.1f 小时 · 共 %.2f U", rate, hours, totalUnits)
    }
}

enum TempBasalCalculator {
    static func plan(draft: TempBasalDraft, profile: BolusProfile) -> TempBasalPlan {
        let percent = min(max(draft.percent, 0), 200)
        let basal = profile.safeBasalRate
        let rate: Double
        switch draft.mode {
        case .percent:
            rate = basal * percent / 100
        case .absolute:
            rate = min(max(draft.absoluteRate, 0), profile.safeMaxBasalRate)
        }

        let hours = min(max(draft.hours, 0.5), 24)
        let minutes = Int((hours * 60).rounded())

        return TempBasalPlan(
            mode: draft.mode,
            percent: draft.mode == .percent ? percent : 0,
            rate: (rate * 1000).rounded() / 1000,
            durationMinutes: minutes,
            basalRate: basal
        )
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
    /// 泵端按 0.025 U 取整后的实际总量；旧记录没有这个字段时为 nil。
    var actualTotal: Double? = nil
    var immediate: Double
    var extended: Double
    var durationMinutes: Int
    var carbs: Double?
    var glucose: Double?
    var source: BolusSource
    var wave: BolusWave? = nil
    var status: Status
    var note: String?

    var splitText: String {
        if extended > 0.0001 {
            let hours = Double(durationMinutes) / 60
            if immediate <= 0.0001 {
                return String(format: "方波 %.2f U / %.1f h", extended, hours)
            }
            return String(format: "双波：立即 %.2f U + 扩展 %.2f U / %.1f h",
                          immediate, extended, hours)
        }
        return "全部立即"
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

struct TempBasalRecord: Identifiable, Codable, Equatable {
    var id = UUID()
    var date = Date()
    var mode: TempBasalMode
    var percent: Double
    var rate: Double
    var durationMinutes: Int
    var status: BolusRecord.Status
    var note: String?
    /// 泵端按 0.025 U 取整后的实际总量；百分比模式或旧记录可能为 nil。
    var actualTotal: Double? = nil

    var actualOrTotal: Double { actualTotal ?? Double(rate) * Double(durationMinutes) / 60 }

    var detailText: String {
        let hours = Double(durationMinutes) / 60
        if mode == .percent {
            return String(format: "%.0f%% · %.2f U/h · %.1f h", percent, rate, hours)
        }
        return String(format: "%.2f U/h · %.1f h", rate, hours)
    }
}
