import Foundation

enum EquilGATT {
    static let nameHint = "Equil"
    static let services = [
        "0000F000-0000-1000-8000-00805F9B34FB",
        "0000FFE0-0000-1000-8000-00805F9B34FB"
    ]
    static let characteristics = [
        "0000F001-0000-1000-8000-00805F9B34FB",
        "0000FFE1-0000-1000-8000-00805F9B34FB"
    ]
}

/// 帧编解码的静态分析草稿。
///
/// 依据 `libjni_interface.so` 中 `LibFrame_Pack` 的指令：
/// - 帧首两个字节均为长度字节；
/// - 帧尾两个字节均为长度字节；
/// - 正文中与长度字节相同的字节前插入转义码，转义码从 2 开始递增。
///
/// 该实现尚未在真泵上校准，仅用于通信日志的可读化展示，不参与任何发送逻辑。
enum EquilFrameCodec {
    static func pack(body: [UInt8]) -> [UInt8] {
        guard body.count < 256 else { return [] }
        let length = UInt8(body.count)
        var output: [UInt8] = [length, length]
        var escape: UInt8 = 2
        for byte in body {
            if byte == length {
                output.append(escape)
                escape = escape == 255 ? 2 : escape + 1
            }
            output.append(byte)
        }
        output.append(length)
        output.append(length)
        return output
    }

    static func unpack(frame: [UInt8]) -> [UInt8]? {
        guard frame.count >= 4 else { return nil }
        let length = frame[0]
        guard frame[1] == length,
              frame[frame.count - 1] == length,
              frame[frame.count - 2] == length else { return nil }

        var output: [UInt8] = []
        var index = 2
        var escape: UInt8 = 2
        let end = frame.count - 2
        while index < end {
            let byte = frame[index]
            if byte == escape {
                index += 1
                guard index < end else { return nil }
                output.append(frame[index])
                escape = escape == 255 ? 2 : escape + 1
            } else {
                output.append(byte)
            }
            index += 1
        }
        guard output.count == Int(length) else { return nil }
        return output
    }

    static func checksum8(_ bytes: [UInt8]) -> UInt8 {
        bytes.reduce(UInt8(0)) { $0 &+ $1 }
    }

    static func checksum16(_ bytes: [UInt8]) -> UInt16 {
        bytes.reduce(UInt16(0)) { $0 &+ UInt16($1) }
    }
}

/// 通信层状态说明，用于「关于」页展示当前实现边界。
enum EquilProtocolStatus {
    static let summary = "BLE 扫描 / 连接 / 通知订阅与配对密码录入已实现；帧层尚未真机校准，v0.2 不发送任何输注指令。"
    static let transport = "传输：CoreBluetooth，服务 F000/FFE0，特征 F001/FFE1"
    static let frame = "帧层：LibFrame_Pack 逆向草稿（长度重复 + 递增转义）"
    static let commands = "命令层：待移植 Android SDK 的 EntityMessage / Presenter 语义；配对写入尚未接通"
}
