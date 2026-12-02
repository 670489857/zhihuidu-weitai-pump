import SwiftUI

struct HistoryView: View {
    @EnvironmentObject private var store: BolusStore

    @State private var filter: Filter = .all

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

        func matches(_ record: BolusRecord) -> Bool {
            switch self {
            case .all: return true
            case .sent: return record.status == .sent
            case .dryRun: return record.status == .dryRun
            case .failed: return record.status == .failed || record.status == .cancelled
            }
        }
    }

    private var records: [BolusRecord] {
        store.records.filter { filter.matches($0) }
    }

    var body: some View {
        List {
            Section {
                summaryRow
            }

            Section {
                Picker("筛选", selection: $filter) {
                    ForEach(Filter.allCases) { item in
                        Text(item.title).tag(item)
                    }
                }
                .pickerStyle(.segmented)
                .listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
                .listRowBackground(Color.clear)
            }

            if records.isEmpty {
                Section {
                    Text("暂无大剂量记录")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.vertical, 24)
                }
            } else {
                Section("记录") {
                    ForEach(records) { record in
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
        }
        .listStyle(.insetGrouped)
        .navigationTitle("记录")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                if !store.records.isEmpty {
                    Button("清空") {
                        store.clearRecords()
                    }
                    .foregroundStyle(.red)
                }
            }
        }
    }

    private var summaryRow: some View {
        HStack(spacing: 0) {
            summaryMetric(title: "今日总量", value: String(format: "%.2f U", store.todayTotal))
            Divider().frame(height: 34)
            summaryMetric(title: "今日次数", value: "\(store.todayCount)")
            Divider().frame(height: 34)
            summaryMetric(title: "记录总数", value: "\(store.records.count)")
        }
        .padding(.vertical, 4)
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
