# 微泰科研泵（iOS）

面向 **微泰贴敷式胰岛素泵（科研版，Equil）** 的 iOS 独立客户端。

> 说明：GitHub 仓库名只接受 ASCII 字符，因此仓库 slug 使用 `zhihuidu-weitai-pump`；App 显示名为「微泰科研泵」。

## 当前状态（v0.3.1）

- ✅ iOS 16+，SwiftUI，暗色医疗风界面，五个页签：概览 / 大剂量 / 基础率 / 记录 / 设置
- ✅ BLE 扫描（广播名包含 `Equil`）、连接、GATT 服务/特征发现、通知订阅、RSSI 与通信日志
- ✅ 配对流程：6 位配对密码录入、格式校验（非全 0）、Keychain 保存、配对写入与回读确认
- ✅ 配对写入：按厂商 midware 源码实现 LibFrame 0x2D/0x2F 帧、DevComm 16 字节分包、CRC8/CRC16、EntityDevice 序列化
- ✅ 大剂量：计算器（碳水 / 血糖 / IOB、ICR / ISF / 目标 / 上限）、手动输入、普通 / 双波 / 方波、速度、按住确认、本地记录与统计
- ✅ 临时基础率：百分比 / 绝对值、0.5–24 小时、取消、按住确认、本地记录
- ✅ 通信日志：复制全部、长按复制单行、文本可选择
- ⚠️ 大剂量与临时基础率下发**默认干跑**：只生成命令与通信日志，不写泵；在「设置 → 大剂量下发」里手动打开「允许真实下发」才会发送
- ⚠️ 输注命令的 op/param/字段布局按 EntityMessage 约定扩展，**尚未真机核对**；首次联调请保持干跑，用日志逐帧比对
- ⚠️ 帧层与配对命令尚未在真实泵上验证，首次连接请保留泵端物理急停/断开手段

## 功能

| 模块 | 内容 |
|---|---|
| 概览 | 链路状态、配对流程、泵设备信息、基础速率、临时基础率、最后一次大剂量、今日总量、通信事件 |
| 大剂量 | 计算器、手动、普通 / 双波 / 方波、速度、摘要、按住确认、干跑/真实下发、状态回执 |
| 基础率 | 当前基础率、临时基础率（百分比 / 绝对值 + 时长）、取消、干跑/真实下发、最近记录 |
| 记录 | 大剂量与临时基础率历史、筛选（全部 / 已下发 / 干跑 / 失败）、今日统计、滑动删除 |
| 设置 | 蓝牙连接、配对密码、输注参数（ICR/ISF/目标/上限/基础率基准/DIA/速度）、真实下发开关、记录清理、通信日志、关于 |

## 输注命令

`EquilDeliveryCommand` 生成 `EntityMessage`：

```
payload = [operation, parameter] + data
operation = 1 (SET)

大剂量  parameter = 3
data (12 字节, int32 小端):
  [0..3]   立即量, 0.001 U
  [4..7]   扩展量, 0.001 U
  [8..11]  扩展时长, 分钟

临时基础率  parameter = 4
data (12 字节, int32 小端):
  [0..3]   模式: 0=百分比, 1=绝对值
  [4..7]   数值: 百分比 ×10 (0.1%), 绝对值 ×1000 (0.001 U/h)
  [8..11]  时长, 分钟
```

停止大剂量、取消临时基础率为同一 op/param、三字段全 0。首次真机联调前请勿打开真实下发。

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
  BLE/        CoreBluetooth 链路（F000/FFE0 + F001/FFE1）与大剂量下发状态机
  Models/     大剂量参数、计算器、记录与本地存储
  Protocol/   LibFrame / DevComm / CRC / EntityDevice / 大剂量命令
  Pairing/    配对密码校验与 Keychain 存储
  UI/         概览、大剂量、确认、记录、设置、配对
Docs/ProtocolNotes.md   Android 包与传输层逆向记录
.github/workflows/      macOS 构建 IPA
```

## 免责声明

本项目仅用于科研与工程验证，不构成医疗器械，不用于临床诊疗、患者自我管理或任何人体输注决策。接入真实泵前必须在台架环境完成帧层、校验和、命令语义与失效安全验证，并保留泵端物理急停手段。
