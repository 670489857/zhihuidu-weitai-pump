# 协议逆向记录（Android 参考包）

参考包：`微泰贴泵科研版_AAPS_3.4.2.6.apk`
- 包名 `info.nightscout.androidaps`，versionName `3.4.2.6.智慧度`，versionCode 1501
- 8 个 dex、42,696 个类；未加固；v1/v2/v3 签名（AOSP 测试证书）
- `minSdk 27 / targetSdk 27`

## 1. SDK 组成

`com.microtechmd.library`（66 个类 / 34 个顶层文件）：
- `entity`：EntityBundle、EntityDevice、EntityHistory、EntityMessage、EntityRecord、ProfileBasal/Bolus/Temporary 等
- `jni`：JNIInterface（5 个 native 方法）
- `parameter`：Comm / Delivery / Global / Monitor / System 常量
- `presenter`：Base / Delivery / Monitor / System
- `service`：ServiceBase、ServiceRemote、peripheral（BLE / Bluetooth / Device）、task

Native 层：`libjni_interface.so`（arm64-v8a / armeabi-v7a / armeabi / x86 / x86_64），导出：
`query`、`receive`、`send`、`switchFrame`、`switchLink`，与 Java native 方法一一对应。

## 2. BLE 链路

- 扫描名包含 `Equil`
- 服务：`0000F000-...` / `0000FFE0-...`
- 特征：`0000F001-...` / `0000FFE1-...`
- `PeripheralBLE` 对特征做 notify 订阅与写入，`PeripheralDevice` 在收到数据后交给 JNI `receive(address, bytes)`

## 3. JNI 发送语义（静态分析）

Java：

```java
send(int address, int sourcePort, int targetPort, int mode, int operation, int parameter, byte[] data)
```

`Java_..._send` 将参数整理为：

```
struct {
    uint8 operation;
    uint8 parameter;
    void *data;
    uint8 length;
}
```

随后调用 `TaskComm_Send(address, sourcePort, targetPort, &struct, mode)`。

`TaskComm_Send` 的可见逻辑：
1. `address` 限制 0–7，并与设备表匹配；
2. 组装 6 字节头：`sourcePort, targetPort, mode, operation, parameter, length`；
3. 头与正文分别入队，由 `DevComm_Send` 做分片发送。

## 4. 帧层（LibFrame_Pack）

`LibFrame_Pack` 的指令显示：
- 首两个字节均为长度字节；
- 正文中若出现与长度字节相同的值，前置一个转义码，转义码从 `2` 开始，每转义一次 +1；
- 帧尾再次写入两个长度字节。

当前 Swift 侧仅实现该草稿用于日志解帧，未用于发送。

## 5. 尚未完成

- `DevComm_Send` 的分片规则（单片上限约 `0xFA`，含序号与校验）；
- 每片校验算法（`LibChecksum_GetChecksum8Bit / 16Bit` 的具体组合）；
- ACK / 重传 / 超时状态机；
- `EntityBundle` 的大端/小端字段编码与 Presenter 命令语义；
- 真机抓包校准。

在这些完成之前，iOS 端所有输注写入默认关闭（干跑），仅配对流程会写入 model。

## 配对语义（从 APK 反编译确认）

Android 端没有对 Equil 做系统 BLE 绑定（全 dex 只有 DanaRS 调用 removeBond）。配对密码是应用层命令：

- 密码为 6 位十进制数字，不能是 `000000`。
- `PwdUtils.decode`：逐位按十六进制左移 4 位拼成 int，`123456` → `0x123456`。
- `EquilPump.bind(device, pwd, isClearPwd)`：
  - `clearPwd == true` → `controller.setPassword(device, 0)`，即解绑；
  - 泵 `EntityDevice.model == 0`（新泵/未设密码）→ `setPassword(device, pwd)` 写入；
  - 否则要求 `model == pwd`，不一致报「绑定过程中：密码有误」。
- `PresenterSystem.setModel` → `device.setModel(model)` + `EntityMessage(9, address, 0, 0, 0, 1, 0, device.toByteArray())`。
- `PresenterSystem.queryDevice` 先 `EntityMessage(9, address, 0, 0, 0, 2, 0, EntityNumber(0,0).toByteArray())`，收到 `sourcePort == 0 && parameter == 0` 的通知后回传 `EVENT_ON_QUERY_SUCCESS`。

iOS v0.2 已实现密码录入、校验与 Keychain 保存；**尚未实现把密码写入泵**，因为 `LibFrame_Pack` + `DevComm_Send` 的 10 字节头、分片、序号与校验仍未完全还原。当前连接后状态为「等待泵鉴权」，不会显示已配对。

## v0.2 配对写入流程（按厂商 midware 源码实现）

传输层来自 `jingfanli/source` 的 `lib_frame.c`、`devcomm.c`、`task_comm.c`，与 APK 的 `libjni_interface.so` 对应：

1. 连接 FFE0/FFE1 时启用 LibFrame：帧头 `2D 2D`，正文中的 `2D`/`2F` 前插 `2F`，帧尾 `2D 2D`；FFE0/FFE1 写入使用 no-response。F000/F001 为裸 DevComm 包，不开帧。
2. 每条逻辑设备对应一个 DevComm 链路，链路地址固定 0；包长 16 字节。
3. 首包 12 字节头 + 4 字节数据；后续包 6 字节头 + 10 字节数据。control 低 6 位 identity、bit6 为 ACK 模式、bit7 为结束位；offset 依次 0/10/20。
4. CRC8 Maxim（poly 0x8C，init 0）覆盖包头前 5 字节；CRC16（poly 0xA001，init 0xFFFF）覆盖 `[sourcePort, targetPort, ackLo, ackHi]` + 整条消息 payload，只放在首包。
5. 命令 payload = `[operation, parameter] + data`。查询：`op=2, param=0, data=[0,0,0,0]`；设置密码：`op=1, param=0, data=EntityDevice 20 字节`。
6. `EntityDevice`：6 字节 ID + 1 字节 endian + 1 字节 type + 3 个 int32（model/version/capacity）。model 为 6 位密码按十六进制拼成的整数（`123456` → `0x123456`）。

App 状态机：

- 连接并订阅通知后，延时 2 秒等待服务发现完成（优先 FFE0）。
- 发送查询；收到 `sourcePort==0 && parameter==0` 的 20 字节响应后解析 `EntityDevice`。
- `model==0`：把 model 改为密码值后发送设置命令，0.8 秒后再次查询确认。
- `model==密码值`：配对成功。
- `model` 为其它非 0 值：判定泵已被其它端设过密码，提示输入原密码。
- 查询/写入 4 秒无响应则失败，不假装成功。

尚未验证：真实泵的 FFE0 帧开关、逻辑设备地址、ACK 回包、EntityDevice 的 endian 与型号字段。首次真机测试应只做查询/配对，不同时进行输注。

## v0.3 大剂量命令（历史仓库约定，已被 v0.3.11 取代）

仓库内的 SDK 层此前只接入 `PresenterSystem` 的查询与写 model 两条命令，
没有附带厂商 `PresenterDelivery` 的参数常量与 `EntityRecord` 字段表。
v0.3 的大剂量命令按 `EntityMessage` 的通用结构扩展：

```
payload = [operation, parameter] + data
operation = 1 (SET)
parameter = 3 (大剂量)
data = 12 字节，int32 小端：
  立即量（0.001 U） | 扩展量（0.001 U） | 扩展时长（分钟）
```

停止大剂量：同一 op/param，三个字段全 0。

风险与联调要求：

1. `parameter = 3` 是按 Delivery 参数顺序（0=模式、2=基础率、3=大剂量、4=临时基础率）取的仓库约定，必须与厂商 SDK 的 `parameter.Delivery` 常量表核对。
2. 立即/扩展字段是否为 0.001 U、是否需要 `EntityRecord` 包裹，均需真机抓包确认。
3. App 默认干跑：`BolusStore.liveDeliveryEnabled == false` 时只在通信日志打印 payload；确认页与设置页都显示该状态。
4. 首次真机联调步骤：保持干跑 → 记录 payload → 用 Android 端同剂量下发的 `Write frame` 日志逐字节比对 → 一致后再打开真实下发，并在台架泵上先做 0.1 U 验证。

## v0.3.1 波形与临时基础率（历史仓库约定，已被 v0.3.11 取代）

大剂量波形沿用上面的 12 字节结构，不改 op/param：

| 波形 | 立即量 | 扩展量 | 时长 |
|---|---|---|---|
| 普通 | 总量 | 0 | 0 |
| 双波 | 总量 × 立即比例 | 总量 − 立即量 | 用户设置 |
| 方波 | 0 | 总量 | 用户设置 |

> 界面只暴露普通与方波；双波保留在协议层用于兼容旧记录。

临时基础率使用 `parameter = 4`：

```
payload = [operation, parameter] + data
operation = 1 (SET)
parameter = 4 (临时基础率)
data = 12 字节，int32 小端：
  模式（0=百分比，1=绝对值） | 数值（百分比×10 或 0.001 U/h） | 时长（分钟）
```

取消临时基础率：同一 op/param，三个字段全 0。

待核对项：

1. `parameter = 4` 与模式枚举是否与厂商 `parameter.Delivery` 一致；
2. 百分比是否以 0.1% 为单位、绝对值是否以 0.001 U/h 为单位；
3. 泵端是否要求先查询当前基础率再下发；
4. 取消命令是「全 0」还是独立的 operation。

App 与 v0.3 一致：默认干跑，设置里打开「允许真实下发」才会写泵；大剂量与临时基础率各自 6 秒回执超时，超时记为失败。

## v0.3.10 泵端参数（科研版 SDK 提取）

来源：`微泰贴泵科研版_AAPS_3.4.2.6.apk` 的 `com.microtechmd.library`，只提取常量与数据布局，用 Swift 重新实现；没有把 Java SDK 或 dex 文件放进仓库。连接/配对仍是原有 6 位密码逻辑，未改动。

- Presenter：`PresenterDelivery.setSetting(index, value)` / `getSetting`
- 端口：sourcePort=4、targetPort=4
- 读：`op=2, param=5`（data 为空）；写：`op=1, param=5`（data 为 Setting）
- `Setting` 数据 20 字节，小端：
  `int32 expirationTime | int32 autoOffTime | int16 reservoirLowLimit | int16 quickBolusStep | int16 occlusionLimit | int16 unitAmount | int16 basalRateLimit | int16 bolusAmountLimit`
- 金额字段换算：设定值单位 0.001 U；short raw = value × 4 / 25，回读 value = raw × 25 / 4
- 索引：1 expiration、2 autoOff、3 reservoirLowLimit、4 quickBolusStep、5 occlusion、6 unitAmount、7 basalRateLimit、8 bolusAmountLimit、9 bolusStep、10 bolusRatio、11 acknowledgement
- 提示音单独走 `op=1/2, param=11`，data 为 int32：0 静音、1 仅提示音、2 仅震动、3 提示音加震动
- App 写入策略：先读回 Setting，再只改索引 3/7/8 和 param 11，其余字段原样写回；默认干跑，打开真实下发后才会发送。
- v0.3.11 已迁移：大剂量改为 `ProfileBolus` 16 字节，临时基础率改为 `ProfileTemporary` 8 字节；详见下一节。

## v0.3.11 输注命令迁移（科研版 SDK 提取）

大剂量：`op=1, param=3`，`ProfileBolus` 16 字节，小端 int32：

```
amount0 raw | interval0 秒 | amount1 raw | interval1 秒
```

- `amount` 的 raw 换算：`raw = value × 4 / 25`，value 单位 0.001 U（1 U = 160 raw）。
- 普通大剂量：`amount0 = 总量`，`amount1 = 0`，`interval1 = 0`。
- 方波：`amount0 = 0`，`amount1 = 总量`，`interval1 = 时长分钟 × 60`。
- `interval0` 是立即段的**总秒数**，按 0.05 U/步折算：
  - 3 U/min → 20 秒/U（0.05 U 约 1 秒）
  - 1.5 U/min → 40 秒/U（0.05 U 约 2 秒；0.05 U 单步受 SDK 上限约束，仍为 1 秒）
- `bolusRatio`（param 10，int32）用于泵端速率设置：3 U/min = 1，1.5 U/min = 2。写入参数时一并下发，并回读。
- 停止大剂量：同 op/param，16 字节全 0。

临时基础率：`op=1, param=4`，`ProfileTemporary` 8 字节，小端 int32：

```
amount raw | interval 秒
```

- 绝对值：先按 `ceil(rate_milliU/h 到 25) × interval / 3600` 折算总量，再 `raw = (amount × 4 + 24) / 25`。
- 百分比：`amount = Int32.min + percent`（负值标记），`interval = 时长分钟 × 60`。
- 取消临时基础率：同 op/param，8 字节全 0。

端口：`sourcePort=4, targetPort=4`。大剂量与临时基础率的 16/8 字节编码已用 Swift 自检：
- 1 U @ 3 U/min → `01 03 A0 00 00 00 14 00 00 00 00 00 00 00 00 00 00 00`
- 1 U @ 1.5 U/min → interval 变为 `28`（40 秒）
- 0.85 U/h × 2 h → `01 04 10 01 00 00 20 1C 00 00`
- 150% × 1 h → `01 04 96 00 00 80 10 0E 00 00`

真机注意：
1. 上述字节是按 SDK 的 `setBolusProfile` / `setTemporaryProfile` 逻辑重实现，尚未在科研泵上实际回执验证。
2. 第一轮真机联调保持干跑，只比对 Android 端同剂量下发的 TX 日志；确认 `param=3` 回执和 `ProfileBolus` 长度后再打开真实下发。
3. `bolusRatio` 与 `interval0` 的关系已按 SDK 处理（由 App 算进 interval，同时把 ratio 写入泵端）；若真机出现速度翻倍/减半，优先核对泵端是否二次应用 ratio。
4. 连接与 6 位配对逻辑未改。
