# 微泰科研泵（iOS）

面向 **微泰贴敷式胰岛素泵（科研版，Equil）** 的 iOS 独立客户端。

> 说明：GitHub 仓库名只接受 ASCII 字符，因此仓库 slug 使用 `zhihuidu-weitai-pump`；App 显示名为「微泰科研泵」。

## 当前状态（v0.3.12）

- ✅ iOS 16+，SwiftUI，暗色医疗风界面；单页概览 + 动作方格，历史为下钻页，设置 / 通信日志为弹出页
- ✅ 概览：状态横幅、两列信息表（序列号 / 固件 / 运行模式 / 最后连接 / 电池 / 储药器 / 基础速率 / 临时基础速率 / 最后一次注射 / 今日总量）、泵体示意图、3×2 动作方格
- ✅ 设置（参数设置）：顶部三张参数卡 —— 大剂量、临时基础率、方波大剂量，输入框 + 单位 + 操作按钮 + 当前值，版式与 Equil 参数页一致
- ✅ 安全上限：允许的最大大剂量值（1–25 U，默认 10）、最大基础率（0.5–15 U/h，默认 5），App 侧截断；右上角「写入」可把泵端 Setting 同步到泵
- ✅ 报警方式、低药量阈值、最大大剂量、最大基础率：按科研版 SDK 的 `ParameterDelivery` 接入泵端读取/写入（Setting param=5，提示音 param=11）；写入前先回读，只改目标字段
- ✅ 大剂量输注速率：1.5 / 3 U/min 会写入泵端 `bolusRatio`（param=10），并计入 `ProfileBolus` 的 `interval0`
- ✅ 大剂量/临时基础率协议已迁移：大剂量 `ProfileBolus` 16 字节，临时基础率 `ProfileTemporary` 8 字节，端口改为 source/target=4
- ✅ 大剂量安全滑块：单次上限（默认 10 U）、每小时累计上限（默认 30 U）、最短间隔（默认 10 秒）会在确认页拦截；余量保留下限仅保存设定，待接入储药器余量
- ✅ BLE 扫描（Equil 名称或 F000/FFE0 服务）、连接、GATT 服务/特征发现、通知订阅、RSSI 与通信日志；扫描页带「显示全部蓝牙设备（诊断过滤）」开关
- ✅ 配对流程：6 位配对密码录入、格式校验（非全 0）、Keychain 保存、配对写入与回读确认
- ✅ 大剂量：设置页卡片输入（U）、普通波形、按住确认、本地记录与统计
- ✅ 方波大剂量：设置页卡片输入（U + 分钟）、按住确认、本地记录
- ✅ 临时基础率：设置页卡片输入（U/h + 分钟）、设置 / 取消、按住确认、本地记录
- ✅ 通信日志：复制全部、长按复制单行、文本可选择
- ⚠️ 大剂量与临时基础率下发**默认干跑**：只生成命令与通信日志，不写泵；在「设置 → 大剂量下发」里手动打开「允许真实下发」才会发送
- ⚠️ `ProfileBolus` / `ProfileTemporary` 已按科研版 SDK 的字段布局重实现并做字节自检，**尚未真机回执核对**；首次联调请保持干跑，先比对 Android 端同剂量 TX 日志
- ⚠️ 帧层与配对命令尚未在真实泵上验证，首次连接请保留泵端物理急停/断开手段

## 功能

| 模块 | 内容 |
|---|---|
| 概览 | 状态横幅、两列信息表、泵体示意图、动作方格（设置 / 历史 / 刷新 / 配对 / 通信日志 / 断开） |
| 参数设置 | 大剂量（U）、临时基础率（U/h + 分钟）、方波大剂量（U + 分钟）、报警方式、输注速率、最大大剂量、最大基础率、低药量阈值、单次/每小时/最短间隔安全滑块、泵端参数读取/写入、真实下发开关、配对密码、连接、记录清理、通信日志、关于 |
| 历史 | 大剂量与临时基础率记录、类型与状态筛选、今日统计、滑动删除 |
| 配对向导 | 装配 → 扫描选泵（含诊断过滤）→ 密码 → 确认，步骤进度条 + 底部按钮 |

## 输注命令

`EquilDeliveryCommand` 生成 `EntityMessage`：

```
payload = [operation, parameter] + data
operation = 1 (SET)

大剂量  parameter = 3
data (16 字节, int32 小端, ProfileBolus):
  [0..3]   立即量 raw（0.00625 U/step）
  [4..7]   立即段间隔秒
  [8..11]  扩展量 raw
  [12..15] 扩展时长秒

临时基础率  parameter = 4
data (8 字节, int32 小端, ProfileTemporary):
  [0..3]   绝对值 raw，或 Int32.min + 百分比
  [4..7]   时长秒
```

停止大剂量、取消临时基础率为同一 op/param、字段全 0。首次真机联调前请勿打开真实下发。

v0.3.17：首页标题改为「EQUIL 科研泵」。

v0.3.16 额外接入：泵报警按本地报警方式播放声音/震动；历史页可主动同步最近 5 条 `EntityHistory`（先查 0 再按 1..2000 往前取，不盲查旧序号）；安全校核在确认页和 BLE 入口双重执行。

v0.3.15 额外接入：真实下发前若未读到泵端储药器余量则直接拒绝；设置页/首页可主动查询最新 `EntityHistory`（source 9→0、port 5→5、op=2、param=1、事件序号 0）；

v0.3.14 额外接入：泵回执为 `EntityMessage.OPERATION_ACKNOWLEDGE=6`，且 `data[0] == 1` 才判定成功；独立安全台账；`EntityHistory` 电池/储药器/事件；刷新设备信息只读；配对密码在泵确认成功后才写入 Keychain；方波/双波扩展段存活期间禁止叠加新的大剂量；参数写入逐条等待 ACK。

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
  Models/     大剂量与临时基础率模型、记录与本地存储
  Protocol/   LibFrame / DevComm / CRC / EntityDevice / 大剂量命令
  Pairing/    配对密码校验与 Keychain 存储
  UI/         概览、大剂量、确认、记录、设置、配对
Docs/ProtocolNotes.md   Android 包与传输层逆向记录
.github/workflows/      macOS 构建 IPA
```

## 免责声明

本项目仅用于科研与工程验证，不构成医疗器械，不用于临床诊疗、患者自我管理或任何人体输注决策。接入真实泵前必须在台架环境完成帧层、校验和、命令语义与失效安全验证，并保留泵端物理急停手段。
