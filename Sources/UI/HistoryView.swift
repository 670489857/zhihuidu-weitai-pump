import SwiftUI

struct HistoryView: View {
    @EnvironmentObject private var store: BolusStore
    @EnvironmentObject private var ble: EquilBLEManager

    @State private var scope: Scope = .bolus
    @State private var filter: Filter = .all

    private enum Scope: String, CaseIterable, Identifiable {
        case bolus
        case tempBasal
        case pumpEvents

        var id: String { rawValue }

        var title: String {
            switch self {
            case .bolus: return "大剂量"
            case .tempBasal: return "临时基础率"
            case .pumpEvents: return "泵事件"
            }
        }
    }

    private enum Filter: String, CaseIterable, Identifiable {
        case all
        case sent
        case dryRun
        case failed

        var id: String { rawValue }

        var title: String {
            switch self {
            case .all: return "全部"
            case .sent: return "已下发"
            case .dryRun: return "干跑"
            case .failed: return "失败"
            }
        }

        func matches(_ status: BolusRecord.Status) -> Bool {
            switch self {
            case .all: return true
            case .sent: return status == .sent
            case .dryRun: return status == .dryRun
            case .failed: return status == .failed || status == .cancelled
            }
        }
    }

    private var bolusRecords: [BolusRecord] {
        store.records.filter { filter.matches($0.status) }
    }

    private var tempRecords: [TempBasalRecord] {
        store.tempRecords.filter { filter.matches($0.status) }
    }

    var body: some View {
        List {
            Section("概览") {
                summaryRow
            }

            Section {
                Picker("类型", selection: $scope) {
                    ForEach(Scope.allCases) { item in
                        Text(item.title).tag(item)
                    }
                }
                .pickerStyle(.segmented)

                Picker("筛选", selection: $filter) {
                    ForEach(Filter.allCases) { item in
                        Text(item.title).tag(item)
                    }
                }
                .pickerStyle(.segmented)
                .opacity(scope == .pumpEvents ? 0.35 : 1)
                .disabled(scope == .pumpEvents)

                .listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
                .listRowBackground(Color.clear)
            }

            if scope == .bolus {
                if bolusRecords.isEmpty {
                    emptyRow("暂无大剂量记录")
                } else {
                    Section("大剂量") {
                        ForEach(bolusRecords) { record in
                            HistoryRow(record: record)
                                .swipeActions(edge: .trailing) {
                                    Button(role: .destructive) {
                                        store.delete(id: record.id)
                                    } label: {
                                        Label("删除", systemImage: "trash")
                                    }
                                }
                        }
                    }
                }
            } else if scope == .tempBasal {
                if tempRecords.isEmpty {
                    emptyRow("暂无临时基础率记录")
                } else {
                    Section("临时基础率") {
                        ForEach(tempRecords) { record in
                            TempBasalHistoryRow(record: record)
                                .swipeActions(edge: .trailing) {
                                    Button(role: .destructive) {
                                        store.deleteTemp(id: record.id)
                                    } label: {
                                        Label("删除", systemImage: "trash")
                                    }
                                }
                        }
                    }
                }
            } else {
                if store.pumpEvents.isEmpty {
                    emptyRow("暂无泵事件；可在设置页点「刷新」主动读取泵端最新 EntityHistory")
                } else {
                    Section("泵事件") {
                        ForEach(store.pumpEvents) { event in
                            PumpEventRow(event: event)
                        }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("历史")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                if scope == .pumpEvents {
                    Button {
                        ble.queryPumpHistory(count: 5)
                    } label: {
                        Label("同步", systemImage: "arrow.clockwise")
                    }
                    .disabled(ble.linkState != .connected || ble.pairingState != .paired || ble.isQueryingPumpStatus)
                }
            }
            ToolbarItem(placement: .navigationBarTrailing) {
                if let exportURL = store.makeHistoryExportFile() {
                    ShareLink(item: exportURL) {
                        Label("导出", systemImage: "square.and.arrow.up")
                    }
                }
            }
            ToolbarItem(placement: .navigationBarTrailing) {
                if !store.records.isEmpty || !store.tempRecords.isEmpty || !store.pumpEvents.isEmpty {
                    Button("清空") {
                        switch scope {
                        case .bolus: store.clearRecords()
                        case .tempBasal: store.clearTempRecords()
                        case .pumpEvents: store.clearPumpEvents()
                        }
                    }
                    .foregroundStyle(.red)
                }
            }
        }
    }

    private func emptyRow(_ text: String) -> some View {
        Section {
            Text(text)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.vertical, 24)
        }
    }

    @ViewBuilder
    private var summaryRow: some View {
        VStack(alignment: .leading, spacing: 10) {
            switch scope {
            case .bolus:
                InfoRow(label: "今日已确认总量", value: String(format: "%.2f U", store.todayTotal))
                InfoRow(label: "今日次数", value: "\(store.todayCount)")
                InfoRow(label: "记录总数", value: "\(store.records.count)")
            case .tempBasal:
                InfoRow(label: "今日次数", value: "\(todayTempCount)")
                InfoRow(label: "记录总数", value: "\(store.tempRecords.count)")
                if let active = store.activeTempRecord {
                    InfoRow(label: "当前临时基础率",
                            value: String(format: "%.2f U/h · 剩余 %.0f 分钟",
                                          active.rate,
                                          max(0, active.date.addingTimeInterval(Double(active.durationMinutes) * 60).timeIntervalSinceNow / 60)))
                } else {
                    InfoRow(label: "当前临时基础率", value: "无")
                }
            case .pumpEvents:
                InfoRow(label: "事件总数", value: "\(store.pumpEvents.count)")
                InfoRow(label: "报警数", value: "\(store.pumpEvents.filter { $0.isAlarm }.count)")
                InfoRow(label: "最近事件", value: store.pumpEvents.first?.detailText ?? "—")
                InfoRow(label: "泵查询状态", value: ble.pumpMonitorStatus)
            }
        }
        .padding(.vertical, 2)
    }

    private var todayTempCount: Int {
        let calendar = Calendar.current
        return store.tempRecords.filter {
            calendar.isDateInToday($0.date) && $0.status == .sent
        }.count
    }
}

private struct HistoryRow: View {
    let record: BolusRecord

    private static let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "MM/dd HH:mm"
        return formatter
    }()

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(String(format: "%.2f U", record.total))
                        .font(.system(size: 17, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                    StatusBadge(status: record.status)
                }

                Text(record.splitText)
                    .font(.caption)
                    .foregroundStyle(.secondary)

                if let actual = record.actualTotal,
                   abs(actual - record.total) > 0.0001 {
                    Text(String(format: "泵端实际 %.3f U（0.025 U 取整）", actual))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                Text(record.detailText)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)

                if let note = record.note, !note.isEmpty {
                    Text(note)
                        .font(.caption2)
                        .foregroundStyle(record.status == .failed ? Color.red : Color.secondary)
                }
            }

            Spacer(minLength: 8)

            Text(Self.formatter.string(from: record.date))
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }
}

private struct TempBasalHistoryRow: View {
    let record: TempBasalRecord

    private static let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "MM/dd HH:mm"
        return formatter
    }()

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(String(format: "%.2f U/h", record.rate))
                        .font(.system(size: 17, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                    StatusBadge(status: record.status)
                }

                Text(record.detailText)
                    .font(.caption)
                    .foregroundStyle(.secondary)

                if let actual = record.actualTotal,
                   abs(actual - record.rate * Double(record.durationMinutes) / 60) > 0.0001 {
                    Text(String(format: "泵端实际 %.3f U（0.025 U 取整）", actual))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                if let note = record.note, !note.isEmpty {
                    Text(note)
                        .font(.caption2)
                        .foregroundStyle(record.status == .failed ? Color.red : Color.secondary)
                }
            }

            Spacer(minLength: 8)

            Text(Self.formatter.string(from: record.date))
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }
}

private struct PumpEventRow: View {
    let event: PumpEvent

    private static let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "MM/dd HH:mm"
        return formatter
    }()

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(event.typeTitle)
                        .font(.system(size: 17, weight: .semibold))
                    PumpEventLevelBadge(level: event.level, title: event.levelTitle)
                }
                Text("事件序号 \(event.eventIndex) · 端口 \(event.eventPort) · 值 \(event.value)")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }

            Spacer(minLength: 8)

            Text(Self.formatter.string(from: event.date))
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }
}

private struct PumpEventLevelBadge: View {
    let level: UInt8
    let title: String

    private var color: Color {
        switch level {
        case 0: return .secondary
        case 1: return .orange
        case 2: return .red
        default: return .red
        }
    }

    var body: some View {
        Text(title)
            .font(.caption2.weight(.medium))
            .foregroundStyle(color)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(color.opacity(0.12))
            .clipShape(Capsule())
    }
}

private struct StatusBadge: View {
    let status: BolusRecord.Status

    private var color: Color {
        switch status {
        case .sent: return .green
        case .dryRun: return .orange
        case .failed, .cancelled: return .red
        case .sending: return AppTheme.accent
        }
    }

    var body: some View {
        Text(status.title)
            .font(.caption2.weight(.medium))
            .foregroundStyle(color)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(color.opacity(0.12))
            .clipShape(Capsule())
    }
}
