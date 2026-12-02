import SwiftUI

struct HistoryView: View {
    @EnvironmentObject private var store: BolusStore

    @State private var scope: Scope = .bolus
    @State private var filter: Filter = .all

    private enum Scope: String, CaseIterable, Identifiable {
        case bolus
        case tempBasal

        var id: String { rawValue }

        var title: String {
            switch self {
            case .bolus: return "大剂量"
            case .tempBasal: return "临时基础率"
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
            Section {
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
            } else {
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
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("记录")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                if !store.records.isEmpty || !store.tempRecords.isEmpty {
                    Button("清空") {
                        switch scope {
                        case .bolus: store.clearRecords()
                        case .tempBasal: store.clearTempRecords()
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
        if scope == .bolus {
            HStack(spacing: 0) {
                summaryMetric(title: "今日总量", value: String(format: "%.2f U", store.todayTotal))
                Divider().frame(height: 34)
                summaryMetric(title: "今日次数", value: "\(store.todayCount)")
                Divider().frame(height: 34)
                summaryMetric(title: "记录总数", value: "\(store.records.count)")
            }
            .padding(.vertical, 4)
        } else {
            HStack(spacing: 0) {
                summaryMetric(title: "今日次数", value: "\(todayTempCount)")
                Divider().frame(height: 34)
                summaryMetric(title: "记录总数", value: "\(store.tempRecords.count)")
                Divider().frame(height: 34)
                summaryMetric(title: "最近速率",
                              value: store.lastTempRecord.map { String(format: "%.2f U/h", $0.rate) } ?? "—")
            }
            .padding(.vertical, 4)
        }
    }

    private var todayTempCount: Int {
        let calendar = Calendar.current
        return store.tempRecords.filter {
            calendar.isDateInToday($0.date) && $0.status != .failed && $0.status != .cancelled
        }.count
    }

    private func summaryMetric(title: String, value: String) -> some View {
        VStack(spacing: 4) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 17, weight: .semibold, design: .rounded))
                .monospacedDigit()
        }
        .frame(maxWidth: .infinity)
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
