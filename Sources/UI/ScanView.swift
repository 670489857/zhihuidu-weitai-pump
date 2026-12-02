import SwiftUI

struct ScanView: View {
    @EnvironmentObject private var ble: EquilBLEManager
    @Environment(\.dismiss) private var dismiss
    @State private var includeAll = false
    @State private var pendingDevice: DiscoveredDevice?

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
                    HStack {
                        Label("配对密码", systemImage: "key")
                            .foregroundStyle(AppTheme.accent)
                        Spacer()
                        Text(ble.hasStoredPassword ? "已保存" : "未设置")
                            .foregroundStyle(ble.hasStoredPassword ? AppTheme.accent : .secondary)
                    }
                    Button {
                        ble.startScan(includeAll: includeAll)
                    } label: {
                        Label(ble.isScanning ? "重新扫描" : "开始扫描", systemImage: "arrow.clockwise")
                    }
                } header: {
                    Text("扫描设置")
                } footer: {
                    Text("微泰泵的广播名通常包含 “Equil”。首次连接需录入 6 位配对密码；本版本暂不下发输注指令。")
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
                                if PairingStore.shared.hasPassword {
                                    ble.connect(device)
                                    dismiss()
                                } else {
                                    pendingDevice = device
                                }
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
            .sheet(item: $pendingDevice) { device in
                PairingSheet(deviceName: device.name) { password in
                    ble.connect(device, password: password)
                    pendingDevice = nil
                    return true
                }
            }
        }
    }
}
