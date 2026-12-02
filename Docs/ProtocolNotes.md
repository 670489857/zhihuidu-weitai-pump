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

在这些完成之前，iOS 端不发送任何写入，避免对泵产生不可预期行为。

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

## v0.3 大剂量命令（仓库约定，待真机核对）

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
