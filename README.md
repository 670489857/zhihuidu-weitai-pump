# 微泰科研泵（iOS）

面向 **微泰贴敷式胰岛素泵（科研版，Equil）** 的 iOS 独立客户端。

> 说明：GitHub 仓库名只接受 ASCII 字符，因此仓库 slug 使用 `zhihuidu-weitai-pump`；App 显示名为「微泰科研泵」。

## 当前状态（v0.2）

- ✅ iOS 16+，SwiftUI，暗色医疗风界面
- ✅ BLE 扫描（广播名包含 `Equil`）、连接、GATT 服务/特征发现、通知订阅、RSSI 与通信日志
- ✅ 配对流程：6 位配对密码录入、格式校验（非全 0）、Keychain 保存、配对进度清单
- ✅ 配对写入：按厂商 midware 源码实现 LibFrame 0x2D/0x2F 帧、DevComm 16 字节分包、CRC8/CRC16、EntityDevice 序列化；连接后自动「查询泵信息 → 写入密码 → 回读确认」
- ⚠️ 上述帧层与配对命令**尚未在真实泵上验证**，首次连接请保留泵端物理急停/断开手段，并以通信日志为准
- ✅ 仅保留「概览 / 设置」两个页签，无演示数据、无个人参数、无基础率/大剂量/记录页
- ✅ 概览只显示真实连接状态、配对流程、泵返回的设备信息与通信日志
- ⚠️ **仅配对版本：除查询与配对命令外，不发送任何输注/执行指令**（基础率、大剂量、临时基础率、排气、回退均未开放）
- ⚠️ 帧层（DevComm/LibFrame/校验）已按源码实现，但尚未真机校准，详见 `Docs/ProtocolNotes.md`

## 功能

| 模块 | 内容 |
|---|---|
| 概览 | 链路状态、配对流程、泵设备信息、通信事件 |
| 设置 | 蓝牙连接、配对密码、通信日志、关于与免责声明 |

## 构建

### GitHub Actions（推荐，无需 Mac）

推送 `main` 或手动触发 `Build unsigned IPA` 工作流，产物为未签名 `ZhihuiduWeitaiPump-unsigned.ipa`（Artifact）。

### 本地 macOS

```bash
brew install xcodegen
xcodegen generate
open ZhihuiduWeitaiPump.xcodeproj
```

或命令行：

```bash
xcodebuild -project ZhihuiduWeitaiPump.xcodeproj \
  -scheme ZhihuiduWeitaiPump \
  -configuration Release \
  -sdk iphoneos \
  -derivedDataPath build \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO
```

未签名 IPA 需要 Sideloadly / AltStore / 自签工具重签后才能安装。

## 目录

```
Sources/
  App/        入口
  BLE/        CoreBluetooth 链路（F000/FFE0 + F001/FFE1）
  Protocol/   LibFrame / DevComm / CRC / EntityDevice 实现
  Pairing/    配对密码校验与 Keychain 存储
  UI/         概览、扫描、配对、设置
Docs/ProtocolNotes.md   Android 包与传输层逆向记录
.github/workflows/      macOS 构建 IPA
```

## 免责声明

本项目仅用于科研与工程验证，不构成医疗器械，不用于临床诊疗、患者自我管理或任何人体输注决策。接入真实泵前必须在台架环境完成帧层、校验和、命令语义与失效安全验证，并保留泵端物理急停手段。
