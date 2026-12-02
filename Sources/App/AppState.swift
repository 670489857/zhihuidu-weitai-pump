import Foundation
import Combine

final class AppState: ObservableObject {
    @Published var info: PumpInfo = .demo {
        didSet { persist(info, key: "pump.info") }
    }

    @Published var basal: [BasalSegment] = BasalSegment.demoProfile {
        didSet { persist(basal, key: "pump.basal") }
    }

    @Published var history: [HistoryRecord] = HistoryRecord.demoList
    @Published var settings: PumpSettings = .standard {
        didSet { persist(settings, key: "pump.settings") }
    }

    init() {
        if let value: PumpInfo = load("pump.info") { info = value }
        if let value: [BasalSegment] = load("pump.basal") { basal = value }
        if let value: PumpSettings = load("pump.settings") { settings = value }
    }

    var totalDailyBasal: Double {
        basal.reduce(0) { $0 + $1.rate }
    }

    func recommendedBolus(carbs: Double, glucose: Double) -> Double {
        let carbPart = max(0, carbs) / max(settings.icr, 0.1)
        let correction = (glucose - settings.target) / max(settings.isf, 0.1)
        return max(0, min(settings.maxBolus, carbPart + correction))
    }

    func resetLocalData() {
        info = .demo
        basal = BasalSegment.demoProfile
        history = HistoryRecord.demoList
        settings = .standard
    }

    private func persist<T: Encodable>(_ value: T, key: String) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        UserDefaults.standard.set(data, forKey: key)
    }

    private func load<T: Decodable>(_ key: String) -> T? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }
}
