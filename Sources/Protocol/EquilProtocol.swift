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

/// 厂商 midware 的 `LibFrame` 帧格式：
/// - 帧头 2 字节 `0x2D 0x2D`
/// - 正文中等于 `0x2D` 或 `0x2F` 的字节前插入 `0x2F`
/// - 帧尾 2 字节 `0x2D 0x2D`
///
/// 对应 `library/library/source/lib_frame.c` 与 UART 驱动的
/// `FRAME_HEADER '-' / FRAME_ESCAPE '/'`。
enum EquilFrameCodec {
    static let header: UInt8 = 0x2D
    static let escape: UInt8 = 0x2F

    static func pack(_ body: [UInt8]) -> [UInt8] {
        var output: [UInt8] = [header, header]
        for byte in body {
            if byte == header || byte == escape {
                output.append(escape)
            }
            output.append(byte)
        }
        output.append(header)
        output.append(header)
        return output
    }

    /// 流式解帧：一次通知可能包含 0 个、1 个或多个帧，也可能只到一半。
    struct Unpacker {
        private var buffer: [UInt8] = []

        mutating func feed(_ data: [UInt8]) -> [[UInt8]] {
            buffer.append(contentsOf: data)
            var frames: [[UInt8]] = []

            while true {
                // 找连续两个帧头
                var start: Int?
                var index = 0
                while index + 1 < buffer.count {
                    if buffer[index] == header, buffer[index + 1] == header {
                        start = index
                        break
                    }
                    index += 1
                }

                guard let begin = start else {
                    // 保留末尾可能是半个帧头的字节
                    if buffer.last == header {
                        buffer = [header]
                    } else {
                        buffer.removeAll()
                    }
                    break
                }

                if begin > 0 {
                    buffer.removeFirst(begin)
                }

                // 从正文起点之后找帧尾
                var end: Int?
                var cursor = 2
                while cursor + 1 < buffer.count {
                    if buffer[cursor] == header, buffer[cursor + 1] == header {
                        end = cursor
                        break
                    }
                    cursor += 1
                }

                guard let tail = end else { break }

                let body = Array(buffer[2..<tail])
                buffer.removeFirst(tail + 2)

                var decoded: [UInt8] = []
                var i = 0
                while i < body.count {
                    if body[i] == escape, i + 1 < body.count {
                        decoded.append(body[i + 1])
                        i += 2
                    } else {
                        decoded.append(body[i])
                        i += 1
                    }
                }
                frames.append(decoded)
            }

            if buffer.count > 4096 {
                buffer.removeAll()
            }
            return frames
        }

        mutating func reset() {
            buffer.removeAll()
        }
    }
}

/// CRC 算法见厂商 `devcomm.c`：
/// - CRC8 Maxim：poly 0x8C，初值 0x00
/// - CRC16：poly 0xA001，初值 0xFFFF
enum EquilCRC {
    static func crc8(_ bytes: [UInt8]) -> UInt8 {
        var crc: UInt8 = 0
        for byte in bytes {
            crc ^= byte
            for _ in 0..<8 {
                if (crc & 0x01) != 0 {
                    crc = (crc >> 1) ^ 0x8C
                } else {
                    crc >>= 1
                }
            }
        }
        return crc
    }

    static func crc16(_ bytes: [UInt8], initial: UInt16 = 0xFFFF) -> UInt16 {
        var crc = initial
        for byte in bytes {
            crc ^= UInt16(byte)
            for _ in 0..<8 {
                if (crc & 0x0001) != 0 {
                    crc = (crc >> 1) ^ 0xA001
                } else {
                    crc >>= 1
                }
            }
        }
        return crc
    }
}

/// DevComm 16 字节包。
/// 结构（`devcomm.c`）：
/// 0 sourceAddress, 1 targetAddress, 2 length, 3 offset, 4 control, 5 crc8,
/// 6 sourcePort, 7 targetPort, 8-9 acknowledgement, 10-11 checksum, 12... data
enum EquilDevComm {
    static let packetLength = 16
    static let firstHeaderLength = 12
    static let nextHeaderLength = 6
    static let firstDataLength = 4
    static let nextDataLength = 10

    struct Packet {
        let sourceAddress: UInt8
        let targetAddress: UInt8
        let length: UInt8
        let offset: UInt8
        let control: UInt8
        let sourcePort: UInt8?
        let targetPort: UInt8?
        let acknowledgement: [UInt8]
        let checksum: UInt16?
        let checksumBytes: [UInt8]?
        let data: [UInt8]

        var isEnding: Bool { (control & 0x80) != 0 }
        var isAcknowledgementMode: Bool { (control & 0x40) != 0 }
        var nextOffset: Int { Int(offset) + Int(length) - 6 }
    }

    /// 首包 12 字节头（含 sourcePort/targetPort/ack/checksum）+ 4 字节数据；
    /// 后续包只有 6 字节头 + 10 字节数据。
    static func makePackets(payload: [UInt8],
                            sourcePort: UInt8,
                            targetPort: UInt8,
                            acknowledgement: [UInt8],
                            mode: UInt8,
                            identity: UInt8,
                            sourceAddress: UInt8 = 0,
                            targetAddress: UInt8 = 0) -> [[UInt8]] {
        guard !payload.isEmpty else { return [] }

        let count = max(1, (payload.count + 6 + nextDataLength - 1) / nextDataLength)

        var checksumInput: [UInt8] = [sourcePort, targetPort]
        checksumInput.append(contentsOf: acknowledgement)
        checksumInput.append(contentsOf: payload)
        let checksum = EquilCRC.crc16(checksumInput)

        var packets: [[UInt8]] = []
        var cursor = 0

        for index in 0..<count {
            let capacity = index == 0 ? firstDataLength : nextDataLength
            let dataLength = min(capacity, payload.count - cursor)
            let chunk = Array(payload[cursor..<(cursor + dataLength)])
            cursor += dataLength

            var control = identity & 0x3F
            if mode == 0 { control |= 0x40 }
            if index == count - 1 { control |= 0x80 }

            let offset = UInt8(index * nextDataLength)
            let length = UInt8((index == 0 ? firstHeaderLength : nextHeaderLength) + dataLength)

            var header: [UInt8] = [sourceAddress, targetAddress, length, offset, control, 0]
            if index == 0 {
                header.append(contentsOf: [sourcePort, targetPort,
                                           acknowledgement[0], acknowledgement[1],
                                           UInt8((checksum >> 8) & 0xFF), UInt8(checksum & 0xFF)])
            }
            header[5] = EquilCRC.crc8(Array(header[0..<5]))

            packets.append(header + chunk)
        }

        return packets
    }

    static func parse(_ packet: [UInt8]) -> Packet? {
        guard packet.count >= nextHeaderLength else { return nil }
        let length = Int(packet[2])
        guard length >= nextHeaderLength, length <= packet.count else { return nil }
        guard EquilCRC.crc8(Array(packet[0..<5])) == packet[5] else { return nil }

        let offset = packet[3]
        let isFirst = offset == 0
        guard length >= (isFirst ? firstHeaderLength : nextHeaderLength) else { return nil }

        var sourcePort: UInt8?
        var targetPort: UInt8?
        var acknowledgement: [UInt8] = [0, 0]
        var checksum: UInt16?
        var checksumBytes: [UInt8]?

        if isFirst {
            sourcePort = packet[6]
            targetPort = packet[7]
            acknowledgement = [packet[8], packet[9]]
            checksumBytes = [packet[10], packet[11]]
            checksum = (UInt16(packet[10]) << 8) | UInt16(packet[11])
        }

        let dataStart = isFirst ? firstHeaderLength : nextHeaderLength

        return Packet(
            sourceAddress: packet[0],
            targetAddress: packet[1],
            length: packet[2],
            offset: offset,
            control: packet[4],
            sourcePort: sourcePort,
            targetPort: targetPort,
            acknowledgement: acknowledgement,
            checksum: checksum,
            checksumBytes: checksumBytes,
            data: Array(packet[dataStart..<length])
        )
    }
}

/// EntityDevice 的 20 字节序列化（`EntityDevice.toByteArray`）。
struct EquilDeviceInfo: Equatable {
    var id: [UInt8]
    var endian: UInt8
    var type: UInt8
    var model: Int32
    var version: Int32
    var capacity: Int32

    static let zero = EquilDeviceInfo(
        id: [0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF],
        endian: 0,
        type: 2,
        model: 0,
        version: 0,
        capacity: 0
    )

    static func parse(_ data: [UInt8]) -> EquilDeviceInfo? {
        guard data.count >= 20 else { return nil }
        let id = Array(data[0..<6])
        let endian = data[6]
        let type = data[7]
        let model = readInt32(data, 8, endian: endian)
        let version = readInt32(data, 12, endian: endian)
        let capacity = readInt32(data, 16, endian: endian)
        return EquilDeviceInfo(id: id, endian: endian, type: type,
                               model: model, version: version, capacity: capacity)
    }

    func bytes() -> [UInt8] {
        var output: [UInt8] = id
        output.append(endian)
        output.append(type)
        output.append(contentsOf: Self.writeInt32(model, endian: endian))
        output.append(contentsOf: Self.writeInt32(version, endian: endian))
        output.append(contentsOf: Self.writeInt32(capacity, endian: endian))
        return output
    }

    /// 没有查询到设备信息时，用广播名里的数字生成 6 字节 ID。
    static func fallbackID(from name: String) -> [UInt8] {
        let digits = name.filter { "0123456789ABCDEFabcdef".contains($0) }
        let hex = String(digits.suffix(6)).uppercased()
        var bytes: [UInt8] = []
        var index = hex.startIndex
        while index < hex.endIndex, bytes.count < 6 {
            let next = hex.index(index, offsetBy: 2, limitedBy: hex.endIndex) ?? hex.endIndex
            let pair = String(hex[index..<next])
            bytes.append(UInt8(pair, radix: 16) ?? 0xFF)
            index = next
        }
        while bytes.count < 6 { bytes.append(0xFF) }
        return bytes
    }

    private static func readInt32(_ data: [UInt8], _ offset: Int, endian: UInt8) -> Int32 {
        let b0 = UInt32(data[offset])
        let b1 = UInt32(data[offset + 1])
        let b2 = UInt32(data[offset + 2])
        let b3 = UInt32(data[offset + 3])
        let value: UInt32 = endian == 1
            ? (b0 << 24) | (b1 << 16) | (b2 << 8) | b3
            : (b3 << 24) | (b2 << 16) | (b1 << 8) | b0
        return Int32(bitPattern: value)
    }

    private static func writeInt32(_ value: Int32, endian: UInt8) -> [UInt8] {
        let raw = UInt32(bitPattern: value)
        if endian == 1 {
            return [UInt8((raw >> 24) & 0xFF), UInt8((raw >> 16) & 0xFF),
                    UInt8((raw >> 8) & 0xFF), UInt8(raw & 0xFF)]
        }
        return [UInt8(raw & 0xFF), UInt8((raw >> 8) & 0xFF),
                UInt8((raw >> 16) & 0xFF), UInt8((raw >> 24) & 0xFF)]
    }
}

enum EquilProtocolStatus {
    static let summary = "v0.3.16：泵报警本地声音/震动；最近 N 条 EntityHistory 主动同步；安全校核下沉到 BLE 入口；其余同 v0.3.15。"
    static let transport = "传输：CoreBluetooth，服务 F000/FFE0，特征 F001/FFE1"
    static let frame = "帧层：LibFrame 0x2D 帧头 / 0x2F 转义（仍待与 native LibFrame_Pack 台架核对）"
    static let commands = "命令层：EntityMessage；已接入 queryDevice、setModel、Setting、bolus、temporary、stop/历史状态"
}
