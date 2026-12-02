import SwiftUI
import Charts

struct BasalView: View {
    @EnvironmentObject private var state: AppState

    private var averageRate: Double {
        guard !state.basal.isEmpty else { return 0 }
        return state.totalDailyBasal / Double(state.basal.count)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    summaryCard
                    chartCard
                    editorCard
                    Text("当前为基础率本地编辑，v0.1 不会向泵下发。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .padding(16)
            }
            .background(AppTheme.background.ignoresSafeArea())
            .navigationTitle("基础率")
        }
    }

    private var summaryCard: some View {
        Card {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("每日基础总量")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(String(format: "%.2f", state.totalDailyBasal))
                            .font(.system(size: 34, weight: .bold, design: .rounded))
                            .foregroundStyle(AppTheme.accent)
                            .monospacedDigit()
                        Text("U")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 6) {
                    Text("\(state.basal.count) 段")
                        .font(.subheadline.weight(.medium))
                    Text("均值 \(String(format: "%.2f", averageRate)) U/h")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var chartCard: some View {
        Card {
            SectionTitle(text: "24 小时曲线")
            Chart {
                ForEach(state.basal) { segment in
                    BarMark(
                        x: .value("时段", segment.timeLabel),
                        y: .value("基础率", segment.rate)
                    )
                    .foregroundStyle(AppTheme.accent.gradient)
                    .cornerRadius(2)
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading)
            }
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 6))
            }
            .frame(height: 170)
            .padding(.top, 12)
        }
    }

    private var editorCard: some View {
        Card {
            SectionTitle(text: "分段编辑")
            VStack(spacing: 6) {
                ForEach($state.basal) { $segment in
                    HStack {
                        Text(segment.timeLabel)
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(width: 52, alignment: .leading)
                        Stepper(value: $segment.rate, in: 0...10, step: 0.05) {
                            Text(String(format: "%.2f U/h", segment.rate))
                                .font(.subheadline.monospacedDigit())
                        }
                    }
                    if segment.startHour != state.basal.last?.startHour {
                        Divider().opacity(0.4)
                    }
                }
            }
            .padding(.top, 8)
        }
    }
}
