import Foundation
import Security

/// 配对密码存储：6 位数字，写入 Keychain。
/// 规则对齐 Android 端：6 位、仅数字、不能是 000000；
/// 首次配对由 App 写入泵，之后必须与泵内保存值一致。
final class PairingStore {
    static let shared = PairingStore()

    private let service = "com.zhihuidu.weitai.pump"
    private let account = "equil-pairing-password"

    private init() {}

    var password: String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess,
              let data = item as? Data,
              let value = String(data: data, encoding: .utf8) else {
            return nil
        }
        return value
    }

    var hasPassword: Bool {
        password != nil
    }

    /// 更新而不是“先删再写”：SecItemUpdate 失败时旧密码仍然保留。
    @discardableResult
    func save(_ password: String) -> Bool {
        guard PairingStore.isValid(password) else { return false }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let updates: [String: Any] = [
            kSecValueData as String: Data(password.utf8)
        ]

        let updateStatus = SecItemUpdate(query as CFDictionary, updates as CFDictionary)
        if updateStatus == errSecSuccess {
            return true
        }
        guard updateStatus == errSecItemNotFound else {
            // 不用 Delete 兜底；删掉旧值再 Add 失败会让用户彻底失去正确密码。
            return false
        }

        var attributes = query
        attributes[kSecValueData as String] = Data(password.utf8)
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(attributes as CFDictionary, nil) == errSecSuccess
    }

    func clear() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
    }

    static func isValid(_ password: String) -> Bool {
        guard password.count == 6 else { return false }
        guard password.allSatisfy({ "0123456789".contains($0) }) else { return false }
        return password != "000000"
    }

    /// Android 端 PwdUtils.decode：每位的十六进制值依次左移 4 位拼成 int。
    static func encodedValue(_ password: String) -> Int {
        var value = 0
        for character in password {
            value = (value << 4) | (Int(String(character)) ?? 0)
        }
        return value
    }
}
