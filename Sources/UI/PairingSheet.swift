import SwiftUI

/// 配对密码录入。规则与 Android 端一致：
/// 6 位数字、不能全 0；首次配对写入泵，之后需与泵内密码一致。
struct PairingSheet: View {
    let deviceName: String
    var onSave: (String) -> Bool

    @Environment(\.dismiss) private var dismiss
    @State private var password = ""
    @State private var errorText: String?
    @FocusState private var focused: Bool

    private var hint: String {
        if password.isEmpty { return "请输入泵的 6 位配对密码" }
        if password.count < 6 { return "还差 \(6 - password.count) 位" }
        if password == "000000" { return "不能使用 000000" }
        return "格式正确"
    }

    private var hintColor: Color {
        PairingStore.isValid(password) ? AppTheme.accent : .secondary
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(deviceName)
                            .font(.headline)
                        Text("输入泵的配对密码后建立绑定。密码只保存在本机钥匙串。")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }

                    Card {
                        VStack(spacing: 10) {
                            TextField("6 位数字", text: $password)
                                .keyboardType(.numberPad)
                                .focused($focused)
                                .font(.system(size: 30, weight: .semibold, design: .monospaced))
                                .multilineTextAlignment(.center)
                                .onChange(of: password) { newValue in
                                    let filtered = String(newValue.filter { "0123456789".contains($0) }.prefix(6))
                                    if filtered != newValue {
                                        password = filtered
                                    }
                                    errorText = nil
                                }

                            Text(hint)
                                .font(.caption)
                                .foregroundStyle(hintColor)
                        }
                    }

                    VStack(alignment: .leading, spacing: 10) {
                        Label("首次配对：自定义 6 位数字，App 会把它写入泵", systemImage: "1.circle")
                        Label("已经配对过：请输入当时设置的 6 位密码", systemImage: "2.circle")
                        Label("密码不能是 000000；清除密码属于解绑操作", systemImage: "3.circle")
                        if let errorText = errorText {
                            Text(errorText)
                                .font(.footnote)
                                .foregroundStyle(AppTheme.warning)
                        }
                    }
                    .font(.footnote)
                    .foregroundStyle(.secondary)

                    Text("配对会通过 BLE 向泵发送密码并回读校验。若泵已设置过其它密码，必须输入原密码；首次配对可自定义 6 位数字。")
                        .font(.caption)
                        .foregroundStyle(AppTheme.warning)
                }
                .padding(20)
            }
            .background(AppTheme.background.ignoresSafeArea())
            .navigationTitle("配对密码")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        if onSave(password) {
                            dismiss()
                        } else {
                            errorText = "保存失败，请重试"
                        }
                    }
                    .disabled(!PairingStore.isValid(password))
                }
            }
        }
        .onAppear {
            focused = true
        }
    }
}
