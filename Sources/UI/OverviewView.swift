import SwiftUI

struct OverviewView: View {
    @EnvironmentObject private var ble: EquilBLEManager
    @EnvironmentObject private var bolus: BolusStore
    @State private var showPairWizard = false
    @State private var showSettings = false
    @State private var showLog = false
    @State private var showAbout = false

    private var isPaired: Bool { ble.pairingState == .paired }

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                if let banner = bannerText {
                    bannerView(banner.text, tone: banner.tone)
                }

                infoTable

                PumpIllustration()

                actionTiles

                if !isPaired {
                    Text("请选择「配对 EQUIL」开始添加 Equil 泵。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 4)
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 4)
            .padding(.bottom, 18)
        }
        .background(AppTheme.background)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Text("v\(AppVersion.short)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .sheet(isPresented: $showPairWizard) {
            PairWizardView()
                .environmentObject(ble)
        }
        .sheet(isPresented: $showSettings) {
            NavigationStack {
                SettingsView()
                    .environmentObject(ble)
                    .environmentObject(bolus)
                    .toolbar {
                        ToolbarItem(placement: .navigationBarTrailing) {
                            Button("关闭") { showSettings = false }
                        }
                    }
            }
        }
        .sheet(isPresented: $showLog) {
            NavigationStack {
                LogView()
                    .environmentObject(ble)
                    .toolbar {
                        ToolbarItem(placement: .navigationBarTrailing) {
                            Button("关闭") { showLog = false }
                        }
                    }
            }
        }
        .sheet(isPresented: $showAbout) {
            NavigationStack {
                AboutView()
                    .toolbar {
                        ToolbarItem(placement: .navigationBarTrailing) {
                            Button("关闭") { showAbout = false }
                        }
                    }
            }
        }
    }

    // MARK: - 状态横幅

    private var bannerText: (text: String, tone: StatusTone)? {
        if ble.pairingState == .failed {
            return (ble.pairingDetail, .critical)
        }
        if !ble.hasStoredPassword {
            return ("还没设置配对密码。点下面「配对 EQUIL」，扫描附近的泵并选中，再输入 6 位配对密码。", .warning)
        }
        if ble.linkState != .connected {
            return ("还没连接泵。点下面「配对 EQUIL」，扫描附近的泵并选中。", .warning)
        }
        if !isPaired {
            return ("已连接 \(ble.connectedName ?? "泵")，等待配对完成。", .warning)
        }
        return nil
    }

    private func bannerView(_ text: String, tone: StatusTone) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: tone.symbol)
                .font(.footnote)
                .foregroundStyle(tone.foreground)
            Text(text)
                .font(.subheadline)
                .foregroundStyle(tone == .critical ? Color.red : (tone == .warning ? Color.orange : Color.primary))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tone.background)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    // MARK: - 信息表

    private struct Row {
        let label: String
        let value: String
        let color: Color
    }

    private var rows: [Row] {
        [
            Row(label: "序列号", value: serialText, color: .primary),
            Row(label: "固件版本", value: ble.deviceInfo.map { "\($0.version)" } ?? "—", color: .primary),
            Row(label: "运行模式", value: isPaired ? "已配对" : "—", color: isPaired ? .green : .primary),
            Row(label: "最后连接", value: lastConnectedText, color: .primary),
            Row(label: "电池", value: "—", color: .primary),
            Row(label: "胰岛素储药器", value: "—", color: .primary),
            Row(label: "基础速率", value: String(format: "%.2f U/h", bolus.profile.safeBasalRate), color: .primary),
            Row(label: "临时基础速率", value: lastTempBasalText, color: .primary),
            Row(label: "总输送量", value: "—", color: .primary),
            Row(label: "最后一次注射", value: lastBolusText, color: .primary),
            Row(label: "今日大剂量", value: String(format: "%.2f U", bolus.todayTotal), color: .primary),
            Row(label: "大剂量下发", value: bolus.liveDeliveryEnabled ? "真实" : "干跑",
                color: bolus.liveDeliveryEnabled ? .red : .orange)
        ]
    }

    private var infoTable: some View {
        let items = rows
        return GeometryReader { geo in
            let labelWidth = (geo.size.width * 0.40).rounded()
            VStack(spacing: 0) {
                ForEach(Array(items.enumerated()), id: \.offset) { index, row in
                    OverviewTableRow(label: row.label,
                                     value: row.value,
                                     valueColor: row.color,
                                     labelWidth: labelWidth,
                                     showsBottomLine: index < items.count - 1)
                }
            }
        }
        .frame(height: OverviewTableRow.height * CGFloat(items.count))
        .background(AppTheme.card)
        .clipShape(RoundedRectangle(cornerRadius: AppTheme.corner, style: .continuous))
    }

    private var serialText: String {
        if let info = ble.deviceInfo {
            return info.id.map { String(format: "%02X", $0) }.joined()
        }
        if let name = ble.connectedName {
            let parts = name.split(separator: "-").map { $0.trimmingCharacters(in: .whitespaces) }
            if let last = parts.last, !last.isEmpty {
                return last
            }
        }
        return "—"
    }

    private var lastConnectedText: String {
        guard let date = ble.lastConnectedAt else { return "—" }
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy/MM/dd HH:mm:ss"
        return formatter.string(from: date)
    }

    private var lastBolusText: String {
        guard let record = bolus.lastRecord else { return "—" }
        let formatter = DateFormatter()
        formatter.dateFormat = "MM/dd HH:mm"
        return String(format: "%.2f U · %@", record.total, formatter.string(from: record.date))
    }

    private var lastTempBasalText: String {
        guard let record = bolus.lastTempRecord else { return "—" }
        let formatter = DateFormatter()
        formatter.dateFormat = "MM/dd HH:mm"
        return String(format: "%.2f U/h · %@", record.rate, formatter.string(from: record.date))
    }

    // MARK: - 动作方格

    @ViewBuilder
    private var actionTiles: some View {
        if isPaired {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3),
                      spacing: 10) {
                TileAction(title: "重新配对", systemImage: "link", tint: .orange) {
                    showPairWizard = true
                }
                TileAction(title: "刷新", systemImage: "arrow.clockwise", tint: AppTheme.accent) {
                    ble.refreshDeviceInfo()
                }
                TileAction(title: "设置", systemImage: "gearshape", tint: AppTheme.accent) {
                    showSettings = true
                }
                TileAction(title: "通信日志", systemImage: "clock.arrow.circlepath", tint: AppTheme.accent) {
                    showLog = true
                }
                TileAction(title: "断开", systemImage: "xmark.circle", tint: .red) {
                    ble.disconnect()
                }
                TileAction(title: "关于", systemImage: "info.circle", tint: AppTheme.accent) {
                    showAbout = true
                }
            }
        } else {
            HStack(spacing: 10) {
                TileAction(title: "配对 EQUIL", systemImage: "link", tint: .orange) {
                    showPairWizard = true
                }
                TileAction(title: "设置", systemImage: "gearshape", tint: .green) {
                    showSettings = true
                }
            }
        }
    }
}
