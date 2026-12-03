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

    /// 报警方式：已接入泵端提示音设置。
    @Published var alarmStyle: AlarmStyle {
        didSet { defaults.set(alarmStyle.rawValue, forKey: Keys.alarmStyle) }
    }

    /// 低药量报警阈值：已接入泵端 Setting；实际余量显示来自泵状态。
    @Published var lowReservoirThreshold: Double {
        didSet { defaults.set(lowReservoirThreshold, forKey: Keys.lowReservoirThreshold) }
    }

    /// 独立安全台账：不会随“清空输注记录”一起删除。
    @Published private(set) var safetyLedger: [SafetyLedgerEntry] = [] {
        didSet { saveSafetyLedger() }
    }

    /// 泵端事件（来自 EntityHistory）。只保留最近 200 条。
    @Published private(set) var pumpEvents: [PumpEvent] = [] {
        didSet { savePumpEvents() }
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
        static let safetyLedger = "safety.ledger"
        static let safetyLedgerMigrated = "safety.ledgerMigrated"
        static let pumpEvents = "pump.events"
    }

    private init() {
        if let data = UserDefaults.standard.data(forKey: Keys.profile),
           let decoded = try? JSONDecoder().decode(BolusProfile.self, from: data) {
            profile = decoded
        } else {
            profile = .standard
        }

        var loadedRecords: [BolusRecord]
        if let data = UserDefaults.standard.data(forKey: Keys.records),
           let decoded = try? JSONDecoder().decode([BolusRecord].self, from: data) {
            loadedRecords = decoded
        } else {
            loadedRecords = []
        }

        // 上次 App 在等待回执时被杀，记录会永久停在 sending；启动时标成失败，避免它被当成“今日已输注”。
        var didCleanSending = false
        let now = Date()
        for index in loadedRecords.indices where loadedRecords[index].status == .sending {
            if now.timeIntervalSince(loadedRecords[index].date) > 60 {
                loadedRecords[index].status = .failed
                loadedRecords[index].note = "应用重启，未确认泵回执；请核对泵"
                didCleanSending = true
            }
        }
        records = loadedRecords

        if let data = UserDefaults.standard.data(forKey: Keys.tempRecords),
           let decoded = try? JSONDecoder().decode([TempBasalRecord].self, from: data) {
            tempRecords = decoded
        } else {
            tempRecords = []
        }

        if let data = UserDefaults.standard.data(forKey: Keys.safetyLedger),
           let decoded = try? JSONDecoder().decode([SafetyLedgerEntry].self, from: data) {
            safetyLedger = decoded
        } else {
            safetyLedger = []
        }

        if let data = UserDefaults.standard.data(forKey: Keys.pumpEvents),
           let decoded = try? JSONDecoder().decode([PumpEvent].self, from: data) {
            pumpEvents = decoded
        } else {
            pumpEvents = []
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

        if didCleanSending {
            saveRecords()
        }

        // 把旧版本里已经确认发送的大剂量导入独立台账；只导入一次。
        if !defaults.bool(forKey: Keys.safetyLedgerMigrated) {
            if safetyLedger.isEmpty {
                safetyLedger = records
                    .filter { $0.status == .sent }
                    .map {
                        SafetyLedgerEntry(date: $0.date,
                                          kind: .bolus,
                                          units: $0.actualTotal ?? $0.total,
                                          status: .confirmed,
                                          recordID: $0.id,
                                          pumpName: nil,
                                          note: "从旧输注记录迁移")
                    }
                saveSafetyLedger()
            }
            defaults.set(true, forKey: Keys.safetyLedgerMigrated)
        }
    }

    // MARK: - 统计

    var lastRecord: BolusRecord? {
        records.first
    }

    var lastTempRecord: TempBasalRecord? {
        tempRecords.first
    }

    /// 当前仍在进行的方波/双波扩展段。
    /// 泵回 ACK 后记录是 `.sent`，但扩展段还可能持续几小时；这段时间不能再叠加一针。
    var activeExtendedBolus: BolusRecord? {
        let now = Date()
        return records.first { record in
            guard record.status == .sent,
                  record.extended > 0.0001,
                  record.durationMinutes > 0 else { return false }
            let end = record.date.addingTimeInterval(Double(record.durationMinutes) * 60)
            return end > now
        }
    }

    /// 当前仍在计时、且已经确认发送的临时基础率。
    var activeTempRecord: TempBasalRecord? {
        guard let record = tempRecords.first,
              record.status == .sent,
              record.durationMinutes > 0 else { return nil }
        let end = record.date.addingTimeInterval(Double(record.durationMinutes) * 60)
        return end > Date() ? record : nil
    }

    var todayTotal: Double {
        let calendar = Calendar.current
        return records
            .filter { calendar.isDateInToday($0.date) && $0.status == .sent }
            .reduce(0) { $0 + ($1.actualTotal ?? $1.total) }
    }

    var todayCount: Int {
        let calendar = Calendar.current
        return records.filter { calendar.isDateInToday($0.date) && $0.status == .sent }.count
    }

    // MARK: - 安全校核

    /// 返回拦截原因；nil 表示可以下发。安全限制只统计独立台账，不受历史清理影响。
    /// - reservoirUnits: 泵端储药器余量（U）；nil 表示本次尚未收到泵状态。
    /// - requireReservoir: 真实下发时传 true；余量未知直接拦截，避免“不知道还剩多少还继续打”。
    func safetyViolation(for units: Double,
                         reservoirUnits: Double? = nil,
                         kind: SafetyLedgerEntry.Kind = .bolus,
                         requireReservoir: Bool = false) -> String? {
        let now = Date()

        if kind == .bolus, units > profile.effectiveSingleLimit + 0.001 {
            return String(format: "超过单次上限 %.2f U，已拒绝。", profile.effectiveSingleLimit)
        }

        let counted = safetyLedger.filter { $0.isCounted }
        if kind == .bolus {
            let hourTotal = counted
                .filter { $0.kind == .bolus && $0.date > now.addingTimeInterval(-3600) }
                .reduce(0.0) { $0 + $1.units }
            if hourTotal + units > profile.safeHourlyLimit + 0.001 {
                return String(format: "近 1 小时实际下发 %.2f U，再发 %.2f U 会超过每小时上限 %.1f U。",
                              hourTotal, units, profile.safeHourlyLimit)
            }

            if let last = counted
                .filter({ $0.kind == .bolus })
                .max(by: { $0.date < $1.date }) {
                let elapsed = now.timeIntervalSince(last.date)
                if elapsed < profile.safeMinInterval {
                    return String(format: "距上次大剂量仅 %.0f 秒，最短间隔 %.0f 秒。",
                                  max(0, elapsed), profile.safeMinInterval)
                }
            }
        }

        if requireReservoir, reservoirUnits == nil {
            return "尚未读取泵端储药器余量；真实下发已拦截。请先点「刷新」读取泵状态，确认余量后再试。"
        }

        if let reservoirUnits = reservoirUnits {
            let remaining = reservoirUnits - units
            if remaining < profile.safeReserveLowerLimit + 0.001 {
                return String(format: "泵余量 %.0f U，扣除本次 %.2f U 后为 %.0f U，低于保留下限 %.0f U。",
                              reservoirUnits, units, max(0, remaining), profile.safeReserveLowerLimit)
            }
        }

        return nil
    }

    var safetyHourTotal: Double {
        let now = Date()
        return safetyLedger
            .filter { $0.kind == .bolus && $0.isCounted && $0.date > now.addingTimeInterval(-3600) }
            .reduce(0.0) { $0 + $1.units }
    }

    var safetyLastBolusAt: Date? {
        safetyLedger
            .filter { $0.kind == .bolus && $0.isCounted }
            .max(by: { $0.date < $1.date })?
            .date
    }

    // MARK: - 安全台账维护

    @discardableResult
    func beginSafetyAttempt(kind: SafetyLedgerEntry.Kind,
                            units: Double,
                            recordID: UUID?,
                            pumpName: String?) -> UUID {
        let entry = SafetyLedgerEntry(kind: kind,
                                      units: units,
                                      status: .pending,
                                      recordID: recordID,
                                      pumpName: pumpName,
                                      note: nil)
        safetyLedger.insert(entry, at: 0)
        trimSafetyLedger()
        return entry.id
    }

    func confirmSafetyAttempt(id: UUID, actualUnits: Double, note: String? = nil) {
        guard let index = safetyLedger.firstIndex(where: { $0.id == id }) else { return }
        safetyLedger[index].units = actualUnits
        safetyLedger[index].status = .confirmed
        if let note = note { safetyLedger[index].note = note }
    }

    func failSafetyAttempt(id: UUID, note: String? = nil) {
        guard let index = safetyLedger.firstIndex(where: { $0.id == id }) else { return }
        safetyLedger[index].status = .failed
        if let note = note { safetyLedger[index].note = note }
    }

    private func trimSafetyLedger() {
        if safetyLedger.count > 2000 {
            safetyLedger.removeLast(safetyLedger.count - 2000)
        }
    }

    // MARK: - 泵事件

    @discardableResult
    func recordPumpEvent(_ event: PumpEvent) -> Bool {
        // 事件序号是泵端唯一序号；用序号+类型+端口+值去重，
        // 避免每次主动查询同一条旧事件都追加一条重复记录。
        let duplicate = pumpEvents.contains {
            $0.eventIndex == event.eventIndex
                && $0.eventType == event.eventType
                && $0.eventPort == event.eventPort
                && $0.value == event.value
        }
        guard !duplicate else { return false }
        pumpEvents.insert(event, at: 0)
        if pumpEvents.count > 200 {
            pumpEvents.removeLast(pumpEvents.count - 200)
        }
        return true
    }

    func clearPumpEvents() {
        pumpEvents.removeAll()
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

    /// 泵确认停止方波/双波后，把仍在计时的记录标成取消，解除 App 侧的重复下发拦截。
    func cancelActiveExtendedBolus(note: String) {
        guard let active = activeExtendedBolus else { return }
        update(id: active.id, status: .cancelled, note: note)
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

    // MARK: - 导出

    func makeHistoryExportFile() -> URL? {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let filename = "微泰科研泵历史-\(formatter.string(from: Date())).csv"
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(filename)
        do {
            try historyCSV().write(to: url, atomically: true, encoding: .utf8)
            return url
        } catch {
            return nil
        }
    }

    func historyCSV() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"

        var rows: [String] = [
            "类型,时间,状态,计划总量U,实际总量U,速率U/h,时长min,波形,来源,事件类型,事件等级,备注"
        ]

        for record in records {
            rows.append([
                "大剂量",
                formatter.string(from: record.date),
                record.status.title,
                String(format: "%.3f", record.total),
                record.actualTotal.map { String(format: "%.3f", $0) } ?? "",
                "",
                "\(record.durationMinutes)",
                record.wave?.title ?? "普通",
                record.source == .calculator ? "计算器" : "手动",
                "",
                "",
                record.note ?? ""
            ].map(Self.csvField).joined(separator: ","))
        }

        for record in tempRecords {
            rows.append([
                "临时基础率",
                formatter.string(from: record.date),
                record.status.title,
                "",
                record.actualTotal.map { String(format: "%.3f", $0) } ?? "",
                String(format: "%.3f", record.rate),
                "\(record.durationMinutes)",
                "",
                record.mode.title,
                "",
                "",
                record.note ?? ""
            ].map(Self.csvField).joined(separator: ","))
        }

        for event in pumpEvents {
            rows.append([
                "泵事件",
                formatter.string(from: event.date),
                "",
                "",
                "",
                "",
                "",
                "",
                "",
                event.typeTitle,
                event.levelTitle,
                event.detailText
            ].map(Self.csvField).joined(separator: ","))
        }

        for entry in safetyLedger {
            rows.append([
                "安全台账",
                formatter.string(from: entry.date),
                entry.status.title,
                "",
                String(format: "%.3f", entry.units),
                "",
                "",
                "",
                entry.kind.title,
                "",
                "",
                entry.note ?? ""
            ].map(Self.csvField).joined(separator: ","))
        }

        return rows.joined(separator: "\n")
    }

    private static func csvField(_ value: String) -> String {
        if value.contains(",") || value.contains("\"") || value.contains("\n") {
            return "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        return value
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

    private func saveSafetyLedger() {
        guard let data = try? JSONEncoder().encode(safetyLedger) else { return }
        defaults.set(data, forKey: Keys.safetyLedger)
    }

    private func savePumpEvents() {
        guard let data = try? JSONEncoder().encode(pumpEvents) else { return }
        defaults.set(data, forKey: Keys.pumpEvents)
    }
}
