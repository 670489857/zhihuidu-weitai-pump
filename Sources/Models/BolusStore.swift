import Foundation
import Combine

enum AlarmStyle: String, CaseIterable, Identifiable, Codable {
    case silent
    case sound
    case vibrate

    var id: String { rawValue }

    var title: String {
        switch self {
        case .silent: return "静音"
        case .sound: return "声音"
        case .vibrate: return "震动"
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

        alarmStyle = AlarmStyle(rawValue: UserDefaults.standard.string(forKey: Keys.alarmStyle) ?? "") ?? .silent
        let threshold = UserDefaults.standard.double(forKey: Keys.lowReservoirThreshold)
        lowReservoirThreshold = threshold > 0 ? threshold : 10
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
