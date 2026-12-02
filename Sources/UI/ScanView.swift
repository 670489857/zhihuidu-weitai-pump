import SwiftUI

struct ScanView: View {
    @EnvironmentObject private var ble: EquilBLEManager
    @Environment(\.dismiss) private var dismiss
    @State private var includeAll = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack {
                        Image(systemName: "bluetooth")
                            .foregroundStyle(AppTheme.accent)
                        Text("蓝牙状态")
                        Spacer()
                        Text(ble.bluetoothStateText)
                            .foregroundStyle(.secondary)
                    }
                    Toggle("显示全部蓝牙设备", isOn: $includeAll)
                    Button {
                        ble.startScan(includeAll: includeAll)
                    } label: {
                        Label(ble.isScanning ? "重新扫描" : "开始扫描", systemImage: "arrow.clockwise")
                    }
                } header: {
                    Text("扫描设置")
                } footer: {
                    Text("微泰泵的广播名通常包含 “Equil”。连接后仅建立链路并记录通知，不会下发任何输注指令。")
                }

                Section("发现设备（\(ble.devices.count)）") {
                    if ble.devices.isEmpty {
                        Text(ble.isScanning ? "正在搜索…" : "暂无设备")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(ble.devices) { device in
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(device.name)
                                    .font(.subheadline.weight(.medium))
                                Text(device.id.uuidString)
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer()
                            Text("\(device.rssi) dBm")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                            Button("连接") {
                                ble.connect(device)
                                dismiss()
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }
                }

                Section("通信日志") {
                    if ble.log.isEmpty {
                        Text("暂无日志").foregroundStyle(.secondary)
                    }
                    ForEach(Array(ble.log.prefix(30)), id: \.self) { line in
                        Text(line)
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(AppTheme.background)
            .navigationTitle("连接泵")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(ble.isScanning ? "停止" : "扫描") {
                        if ble.isScanning {
                            ble.stopScan()
                        } else {
                            ble.startScan(includeAll: includeAll)
                        }
                    }
                }
            }
            .onChange(of: includeAll) { newValue in
                if ble.isScanning {
                    ble.startScan(includeAll: newValue)
                }
            }
        }
    }
}
