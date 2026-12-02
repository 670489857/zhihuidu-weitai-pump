import Foundation
import Combine

final class BolusStore: ObservableObject {
    static let shared = BolusStore()

    @Published var profile: BolusProfile {
        didSet { saveProfile() }
    }

    @Published var records: [BolusRecord] {
        didSet { saveRecords() }
    }

    /// 真实下发开关。默认关闭，只做干跑；在设置里手动打开后才会向泵写入。
    @Published var liveDeliveryEnabled: Bool {
        didSet { defaults.set(liveDeliveryEnabled, forKey: Keys.liveDelivery) }
    }

    private let defaults = UserDefaults.standard

    private enum Keys {
        static let profile = "bolus.profile"
        static let records = "bolus.records"
        static let liveDelivery = "bolus.liveDelivery"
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

        liveDeliveryEnabled = UserDefaults.standard.bool(forKey: Keys.liveDelivery)
    }

    // MARK: - 统计

    var lastRecord: BolusRecord? {
        records.first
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
}
