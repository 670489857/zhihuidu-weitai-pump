import SwiftUI

struct HistoryView: View {
    @EnvironmentObject private var state: AppState
    @State private var filter: Filter = .all

    enum Filter: String, CaseIterable, Identifiable {
        case all = "全部"
        case bolus = "大剂量"
        case basal = "基础率"
        case alert = "报警"

        var id: String { rawValue }
    }

    private var records: [HistoryRecord] {
        switch filter {
        case .all:
            return state.history
        case .bolus:
            return state.history.filter { $0.kind == .bolus }
        case .basal:
            return state.history.filter { $0.kind == .basal || $0.kind == .tempBasal }
        case .alert:
            return state.history.filter { $0.kind == .alert }
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    Picker("筛选", selection: $filter) {
                        ForEach(Filter.allCases) { item in
                            Text(item.rawValue).tag(item)
                        }
                    }
                    .pickerStyle(.segmented)

                    if records.isEmpty {
                        Card {
                            Text("暂无记录")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .center)
                                .padding(.vertical, 20)
                        }
                    } else {
                        ForEach(records) { record in
                            recordRow(record)
                        }
                    }

                    Text("记录为本地演示 / 手动数据；泵历史同步将在协议层校准后开放。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .padding(16)
            }
            .background(AppTheme.background.ignoresSafeArea())
            .navigationTitle("记录")
        }
    }

    private func recordRow(_ record: HistoryRecord) -> some View {
        Card {
            HStack(alignment: .top, spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(color(for: record.kind).opacity(0.14))
                        .frame(width: 40, height: 40)
                    Image(systemName: record.kind.icon)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(color(for: record.kind))
                }
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(record.title)
                            .font(.subheadline.weight(.semibold))
                        Spacer()
                        Text(record.date.formatted(date: .omitted, time: .shortened))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    Text(record.detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(record.date.formatted(date: .abbreviated, time: .omitted))
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }
        }
    }

    private func color(for kind: HistoryRecord.Kind) -> Color {
        switch kind {
        case .bolus: return AppTheme.accent
        case .basal: return .blue
        case .tempBasal: return .indigo
        case .alert: return AppTheme.warning
        case .glucose: return .green
        case .dressing: return .purple
        case .system: return .gray
        }
    }
}
