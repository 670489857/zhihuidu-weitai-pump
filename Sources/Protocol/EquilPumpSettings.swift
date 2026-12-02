import Foundation

/// 泵端参数快照（来自科研版 SDK 的 Setting / ParameterDelivery 定义）。
/// 这里只保存原始 short，避免来回换算丢精度；写入时按 SDK 的 20 字节布局打包。
struct EquilPumpSettingSnapshot: Equatable {
    var expirationTime: Int32
    var autoOffTime: Int32
    var reservoirLowRaw: Int16
    var quickBolusRaw: Int16
    var occlusionRaw: Int16
    var unitAmountRaw: Int16
    var basalLimitRaw: Int16
    var bolusLimitRaw: Int16

    init(expirationTime: Int32 = 0,
         autoOffTime: Int32 = 0,
         reservoirLowRaw: Int16 = 1600,
         quickBolusRaw: Int16 = 160,
         occlusionRaw: Int16 = 0,
         unitAmountRaw: Int16 = 0,
         basalLimitRaw: Int16 = 800,
         bolusLimitRaw: Int16 = 1600) {
        self.expirationTime = expirationTime
        self.autoOffTime = autoOffTime
        self.reservoirLowRaw = reservoirLowRaw
        self.quickBolusRaw = quickBolusRaw
        self.occlusionRaw = occlusionRaw
        self.unitAmountRaw = unitAmountRaw
        self.basalLimitRaw = basalLimitRaw
        self.bolusLimitRaw = bolusLimitRaw
    }

    init?(data: [UInt8]) {
        guard data.count >= 20 else { return nil }
        expirationTime = Self.int32(data, 0)
        autoOffTime = Self.int32(data, 4)
        reservoirLowRaw = Self.int16(data, 8)
        quickBolusRaw = Self.int16(data, 10)
        occlusionRaw = Self.int16(data, 12)
        unitAmountRaw = Self.int16(data, 14)
        basalLimitRaw = Self.int16(data, 16)
        bolusLimitRaw = Self.int16(data, 18)
    }

    /// SDK Setting.toByteArray(0)：int32 ×2 + int16 ×6，小端，共 20 字节。
    func encoded() -> [UInt8] {
        var out: [UInt8] = []
        out.append(contentsOf: Self.le32(expirationTime))
        out.append(contentsOf: Self.le32(autoOffTime))
        out.append(contentsOf: Self.le16(reservoirLowRaw))
        out.append(contentsOf: Self.le16(quickBolusRaw))
        out.append(contentsOf: Self.le16(occlusionRaw))
        out.append(contentsOf: Self.le16(unitAmountRaw))
        out.append(contentsOf: Self.le16(basalLimitRaw))
        out.append(contentsOf: Self.le16(bolusLimitRaw))
        return out
    }

    var reservoirLowUnits: Double { Self.units(reservoirLowRaw) }
    var basalLimitUnits: Double { Self.units(basalLimitRaw) }
    var bolusLimitUnits: Double { Self.units(bolusLimitRaw) }

    /// SDK 设定值单位是 0.001 U；raw short = value × 4 / 25。
    static func raw(fromUnits units: Double) -> Int16 {
        let value = Int((units * 1000).rounded())
        return Int16(clamping: (value * 4) / 25)
    }

    static func units(_ raw: Int16) -> Double {
        Double((Int(raw) * 25) / 4) / 1000.0
    }

    private static func int16(_ data: [UInt8], _ offset: Int) -> Int16 {
        Int16(bitPattern: UInt16(data[offset]) | (UInt16(data[offset + 1]) << 8))
    }

    private static func int32(_ data: [UInt8], _ offset: Int) -> Int32 {
        Int32(bitPattern: UInt32(data[offset])
            | (UInt32(data[offset + 1]) << 8)
            | (UInt32(data[offset + 2]) << 16)
            | (UInt32(data[offset + 3]) << 24))
    }

    private static func le16(_ value: Int16) -> [UInt8] {
        let v = UInt16(bitPattern: value)
        return [UInt8(v & 0xFF), UInt8((v >> 8) & 0xFF)]
    }

    private static func le32(_ value: Int32) -> [UInt8] {
        let v = UInt32(bitPattern: value)
        return [UInt8(v & 0xFF), UInt8((v >> 8) & 0xFF), UInt8((v >> 16) & 0xFF), UInt8((v >> 24) & 0xFF)]
    }
}

enum EquilSettingParameter {
    static let setting: UInt8 = 5
    static let alarm: UInt8 = 11
    static let bolusRatio: UInt8 = 10
}
