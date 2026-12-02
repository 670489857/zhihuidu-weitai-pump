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
