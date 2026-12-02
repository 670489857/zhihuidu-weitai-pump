import Foundation
import Combine

enum AlarmStyle: String, CaseIterable, Identifiable, Codable {
    case silent
    case sound
    case vibrate
    case soundAndVibrate

    var id: String { rawValue }

    var title: String {
        switch self {
        case .silent: return "静音"
        case .sound: return "声音"
        case .vibrate: return "震动"
        case .soundAndVibrate: return "声音和震动"
        }
    }

    /// ParameterDelivery 的 ACKNOWLEDGEMENT_* 常量。
    var pumpValue: Int {
        switch self {
        case .silent: return 0
        case .sound: return 1
        case .vibrate: return 2
        case .soundAndVibrate: return 3
        }
    }
}

final class BolusStore: ObservableObject {
    static let shared = BolusStore()

    @Published var profile: BolusProfile {
        didSet { saveProfile() }
    }

    @Published var records: [BolusRecord] {
        didSet { saveRecords() }
    }

    @Published var tempRecords: [TempBasalRecord] {
        didSet { saveTempRecords() }
    }

    /// 真实下发开关。默认关闭，只做干跑；在设置里手动打开后才会向泵写入。
    @Published var liveDeliveryEnabled: Bool {
        didSet { defaults.set(liveDeliveryEnabled, forKey: Keys.liveDelivery) }
    }

    /// 报警方式：暂未接入泵端配置，仅保存 App 侧选择。
    @Published var alarmStyle: AlarmStyle {
        didSet { defaults.set(alarmStyle.rawValue, forKey: Keys.alarmStyle) }
    }

    /// 低药量报警阈值：暂未读取储药器余量，仅保存设定。
    @Published var lowReservoirThreshold: Double {
        didSet { defaults.set(lowReservoirThreshold, forKey: Keys.lowReservoirThreshold) }
    }

    private let defaults = UserDefaults.standard

    private enum Keys {
        static let profile = "bolus.profile"
        static let records = "bolus.records"
        static let tempRecords = "tempBasal.records"
        static let liveDelivery = "bolus.liveDelivery"
        static let alarmStyle = "bolus.alarmStyle"
        static let lowReservoirThreshold = "bolus.lowReservoirThreshold"
        static let minInterval10Migrated = "bolus.minInterval10Migrated"
        static let alarmDefaultMigrated = "bolus.alarmDefaultSoundVibrateMigrated"
    }

    private init() {
        if let data = UserDefaults.standard.data(forKey: Keys.profile),
           let decoded = try? JSONDecoder().decode(BolusProfile.self, from: data) {
            profile = decoded
        } else {
            profile = .standard
        }

        if let data = UserDefaults.standard.data(forKey: Keys.records),
           let decoded = try? JSONDecoder().decode([BolusRecord].self, from: data) {
            records = decoded
        } else {
            records = []
        }

        if let data = UserDefaults.standard.data(forKey: Keys.tempRecords),
           let decoded = try? JSONDecoder().decode([TempBasalRecord].self, from: data) {
            tempRecords = decoded
        } else {
            tempRecords = []
        }

        liveDeliveryEnabled = UserDefaults.standard.bool(forKey: Keys.liveDelivery)

        alarmStyle = AlarmStyle(rawValue: UserDefaults.standard.string(forKey: Keys.alarmStyle) ?? "") ?? .soundAndVibrate
        let threshold = UserDefaults.standard.double(forKey: Keys.lowReservoirThreshold)
        lowReservoirThreshold = threshold > 0 ? threshold : 10

        var needsProfileSave = false

        // 最短间隔的硬下限是 10 秒；老版本滑块允许过 0，这里统一抬到 10。
        if profile.minIntervalSeconds < 10 {
            profile.minIntervalSeconds = 10
            needsProfileSave = true
        }

        // v0.3.9：最短间隔默认从 60 秒改为 10 秒，老安装迁移一次。
        if !defaults.bool(forKey: Keys.minInterval10Migrated) {
            if profile.minIntervalSeconds == 60 {
                profile.minIntervalSeconds = 10
                needsProfileSave = true
            }
            defaults.set(true, forKey: Keys.minInterval10Migrated)
        }

        // v0.3.10：报警方式默认改为「声音和震动」，老安装迁移一次。
        if !defaults.bool(forKey: Keys.alarmDefaultMigrated) {
            alarmStyle = .soundAndVibrate
            defaults.set(alarmStyle.rawValue, forKey: Keys.alarmStyle)
            defaults.set(true, forKey: Keys.alarmDefaultMigrated)
        }

        if needsProfileSave {
            saveProfile()
        }
    }

    // MARK: - 统计

    var lastRecord: BolusRecord? {
        records.first
    }

    var lastTempRecord: TempBasalRecord? {
        tempRecords.first
    }

    var todayTotal: Double {
        let calendar = Calendar.current
        return records
            .filter { calendar.isDateInToday($0.date) && $0.status != .failed && $0.status != .cancelled }
            .reduce(0) { $0 + $1.total }
    }

    var todayCount: Int {
        let calendar = Calendar.current
        return records.filter { calendar.isDateInToday($0.date) && $0.status != .failed && $0.status != .cancelled }.count
    }

    // MARK: - 安全校核

    /// 返回拦截原因；nil 表示可以下发。只统计真实已下发（sent）的大剂量。
    func safetyViolation(for units: Double) -> String? {
        let now = Date()
        if units > profile.effectiveSingleLimit + 0.001 {
            return String(format: "超过单次上限 %.2f U，已拒绝。", profile.effectiveSingleLimit)
        }

        let sent = records.filter { $0.status == .sent }
        let hourTotal = sent
            .filter { $0.date > now.addingTimeInterval(-3600) }
            .reduce(0.0) { $0 + $1.total }
        if hourTotal + units > profile.safeHourlyLimit + 0.001 {
            return String(format: "近 1 小时已下发 %.2f U，再发 %.2f U 会超过每小时上限 %.1f U。",
                          hourTotal, units, profile.safeHourlyLimit)
        }

        if let last = sent.first {
            let elapsed = now.timeIntervalSince(last.date)
            if elapsed < profile.safeMinInterval {
                return String(format: "距上次大剂量仅 %.0f 秒，最短间隔 %.0f 秒。",
                              max(0, elapsed), profile.safeMinInterval)
            }
        }

        return nil
    }

    // MARK: - 记录维护

    @discardableResult
    func insert(_ record: BolusRecord) -> UUID {
        records.insert(record, at: 0)
        trimRecords()
        return record.id
    }

    func update(id: UUID, status: BolusRecord.Status, note: String? = nil) {
        guard let index = records.firstIndex(where: { $0.id == id }) else { return }
        records[index].status = status
        if let note = note {
            records[index].note = note
        }
    }

    func delete(id: UUID) {
        records.removeAll { $0.id == id }
    }

    func clearRecords() {
        records.removeAll()
    }

    // MARK: - 临时基础率记录

    @discardableResult
    func insertTemp(_ record: TempBasalRecord) -> UUID {
        tempRecords.insert(record, at: 0)
        if tempRecords.count > 500 {
            tempRecords.removeLast(tempRecords.count - 500)
        }
        return record.id
    }

    func updateTemp(id: UUID, status: BolusRecord.Status, note: String? = nil) {
        guard let index = tempRecords.firstIndex(where: { $0.id == id }) else { return }
        tempRecords[index].status = status
        if let note = note {
            tempRecords[index].note = note
        }
    }

    func deleteTemp(id: UUID) {
        tempRecords.removeAll { $0.id == id }
    }

    func clearTempRecords() {
        tempRecords.removeAll()
    }

    private func trimRecords() {
        if records.count > 500 {
            records.removeLast(records.count - 500)
        }
    }

    // MARK: - 持久化

    private func saveProfile() {
        guard let data = try? JSONEncoder().encode(profile) else { return }
        defaults.set(data, forKey: Keys.profile)
    }

    private func saveRecords() {
        guard let data = try? JSONEncoder().encode(records) else { return }
        defaults.set(data, forKey: Keys.records)
    }

    private func saveTempRecords() {
        guard let data = try? JSONEncoder().encode(tempRecords) else { return }
        defaults.set(data, forKey: Keys.tempRecords)
    }
}
