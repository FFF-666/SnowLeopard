# 雪豹技术架构

本文说明 **雪豹 1.2** 如何把 SwiftUI 界面、Swift 业务层与 C 的 SCSI 引擎连接起来，以及这条链路实际能保证什么、不能保证什么。

> 先读：[README 的实测范围与已知边界](../README.md#实测范围与已知边界)。本文描述的是代码路径与设计约束，不是对所有光驱、盘片组合的兼容性承诺。特别是 **100 GB BD-R XL 的首簇超时修复尚未合入本版**。

<p align="center"><img src="images/diagram-02-architecture.png" width="100%" alt="雪豹模块分层：表现层、业务层、Swift/C 桥接、C 引擎与 macOS 系统框架。"></p>

## 1. 模块分层

| 文件 | 职责 |
| --- | --- |
| `Interface.swift`、`Theme.swift` | 五个 SwiftUI 工作台（刻录、制作镜像、盘片体检、更多、日志）、确认与「关于」窗口、深色主题和图形组件。 |
| `Model.swift` | `BurnerController` 状态机、`ImageFormat` 四种镜像预设、`ISOVolumeLabel` 原地卷标读写、`SHA256SUMS.txt` 与雪莲索引生成、可擦写操作编排、Swift 侧 SHA-256。 |
| `SCSIEngine.h` / `SCSIEngine.c` | 原生 C 引擎：IOKit 发现与独占、DiskArbitration 卸载、MMC-5 探测、写入、同步、封盘、校验、提取、擦除 / 格式化、防休眠。 |
| `Bridging.h` | Swift 与 C 的唯一桥接头文件。 |
| `Tests.swift` | 不依赖第三方测试框架的单元测试：镜像格式参数、4 种格式的卷标往返与挂载、UDF 1.50 上的 30/15 边界、解析函数与可选的非独占探测。 |
| `build.sh` / `test.sh` | 构建自签名应用 / 运行单元测试；都只使用 Xcode Command Line Tools 和系统框架。 |
| `make_icon.swift`、`SnowLeopard.png`、`LeopardMark.png` | 图标与盘面徽标资源。 |

Swift 代码控制 UI 与编排，C 代码只负责与光驱和系统设备层打交道。二者没有独立的 daemon 或辅助进程；全部逻辑在一个可执行文件内。

- **Swift 框架**：SwiftUI、AppKit、Foundation、AVFoundation、CryptoKit、UniformTypeIdentifiers。
- **C 框架**：IOKit、DiskArbitration、CoreFoundation、CommonCrypto。
- **运行期系统工具**：`/usr/bin/hdiutil`（镜像封装 / 测试挂载）、`/bin/cp -cR`（建立临时打包区）、`/usr/sbin/diskutil`（定位已挂载卷）、`/usr/sbin/system_profiler`（USB 连接提示）。
- **没有第三方包**：仓库没有 `Package.swift`、CocoaPods、Carthage 或预编译二进制依赖。
- **没有网络代码**：Swift 与 C 源码均没有 `URLSession`、socket、`CFNetwork` 或 HTTP 客户端。

## 2. 为什么绕开 DiscRecording

<p align="center"><img src="images/diagram-01-scsi-path.png" width="100%" alt="常规 DiscRecording 高层路径与雪豹直接使用 IOKit SCSITaskDeviceInterface 的路径对比。"></p>

雪豹不是驱动，也不替换 macOS 的光驱驱动。它仍然走系统的 IOKit SCSI 栈，只是不经过 `DiscRecording.framework` 这一层高层刻录封装，而是通过 `SCSITaskDeviceInterface` 直接提交 MMC-5 命令。

这让应用可以显式决定：

- 用什么速度与写入模式（蓝光可选 `WRITE(12)` + Streaming 位）；
- 写入后是否 `SYNCHRONIZE CACHE`、关轨、关会话或封盘；
- 是否执行 `VERIFY(10)` 硬件扫描和 `READ(10)` 回读；
- 用哪些计数器、哈希与时间戳判定本次结果。

代价是应用必须自己管理独占、超时、重试和错误收尾。`DiscRecording.framework` 仍是日常刻录的合理选择；雪豹面向的是需要更底层控制与可观察性的场景。完整对比见 README 的[「为什么要绕开 DiscRecording」](../README.md#为什么要绕开-discrecording)。

## 3. 设备发现、独占与探测

1. **查找设备**：`bd_open()` 按 `IOBDServices` → `IODVDServices` → `IOCompactDiscServices` 查找第一个匹配的光存储设备。当前没有多光驱选择器。
2. **非独占探测**：`sl_probe_drive()` 以非独占方式打开设备，读取 INQUIRY、TEST UNIT READY、GET CONFIGURATION、GET PERFORMANCE V2、READ DISC INFORMATION、READ TRACK INFORMATION 等；不会卸载 Finder 中已挂载的卷。
3. **独占路径**：真正开始写入、校验、提取、擦除或封盘时，`bd_open(&h, true, …)` 通过 DiskArbitration 卸载目标卷并调用 `ObtainExclusiveAccess()`；成功后再建立 SCSI 任务。
4. **写前状态复核**：独占后重新读取盘片信息与最后一条轨道，确认 `NWA_V`、`damage`、可写空间与所选 ISO 大小。**写入起点是当前 `nwa`**，不是强制从 LBA 0 开始。因此中断过的盘不应直接重试完整镜像（见 §8）。

设备探测只做读取，不写盘。`./test.sh` 默认不会调用物理探测；只有 `./test.sh --with-drive` 才会额外执行一次非独占探测。不要在刻录进行时运行它。

## 4. 写入流水线

<p align="center"><img src="images/diagram-03-burn-pipeline.png" width="100%" alt="一次刻录的目标流水线：探测、写入、同步、关轨封盘、VERIFY(10)、READ(10) 与 SHA-256 比对。"></p>

### 4.1 镜像从哪里来

- 用户拖入文件夹时，`Model.swift` 先调用 `hdiutil makehybrid` 生成临时 `.iso`，默认格式为纯 UDF 1.50；可以在「更多功能」或「制作镜像」改成 UDF 2.01、UDF + ISO9660 混合或 ISO9660 + Joliet。
- 用户拖入已有 `.iso / .cdr / .img` 时直接使用该文件。
- 若需要清理 Apple 隐藏文件或生成 `SHA256SUMS.txt` / `snowlotus-index.json`，会在临时打包区完成；在 APFS 上 `cp -cR` 通常以 clonefile 克隆，不会复制数据块；跨卷或非 APFS 时可能退化为普通复制，日志不会把它称作「零空间」以外的保证。

### 4.2 写入命令与分块

| 介质 | 写入命令 | 分块 | 当前单簇超时 |
| --- | --- | --- | --- |
| 蓝光（BD） | `WRITE(12)`（0xAA）；CDB byte 10 的 Streaming 位为 1 时是 Stream=1 | 32 扇区 = 64 KiB | **60,000 ms** |
| 非蓝光 | `WRITE(10)`（0x2A） | 16 扇区 = 32 KiB | **60,000 ms** |

- `SET STREAMING`（0xB6）在写入前尝试；失败只打印警告，继续按光驱默认策略写入。
- 蓝光只有 `useStreamW12 == true` 时才使用 `WRITE(12)` + Streaming 位；DVD / CD 始终走 `WRITE(10)`。界面里的「流式直写」主要针对蓝光。
- 每个 CDB 只接受 `is_drive_busy_sense`（`2/04/01, 04, 07, 08`）时的重试，最多 600 次、间隔 50 ms；**当前不含 `UNIT ATTENTION` 重试**。
- 写入端用 CommonCrypto 的 `CC_SHA256_Update` 边读 ISO 边累加 SHA-256；哈希只覆盖 ISO 文件的实际字节，不包含最后的补零区。
- 当前单簇 60 秒超时、失败路径的日志字段和缓存同步等加固**尚未合入**；它们是 100 GB 已知问题的一部分，详见 §8 与 README。

### 4.3 收尾与封盘

1. `SYNCHRONIZE CACHE`（0x35）刷出光驱缓存。
2. 按配置执行 `CLOSE TRACK/SESSION`（0x5B）：
   - 关闭当前轨道：func `0x01`；
   - 只关闭会话（保留可追加）：func `0x02`；
   - 永久封盘：依次尝试 func `0x06` / `0x05` / `0x02`。
3. 关闭轨道 / 会话成功后，`TEST UNIT READY` 等待光驱就绪；失败时按状态判断。

每一步的尝试与耗时都写入日志；封盘成功后，当前介质通常变为只读。**永久封盘不可逆。**

## 5. 校验与通过判定

校验由「刻后双重校验」开关控制，默认开启，可在界面关闭。

1. **硬件扫描**：`VERIFY(10)`（0x2F）按 **2048 扇区（4 MiB）** 分块，连续覆盖按 32 / 16 扇区对齐后的全部写入扇区（包括尾部补零）。累计 `verifyErrors >= 5` 停止。
2. **全量回读**：`READ(10)`（0x28）按写入簇大小读回镜像有效扇区；首块、末块和每 64 块设置 FUA。回读端同样用 `CC_SHA256_Update` 计算哈希，并逐字节与原 ISO 比对（`memcmp`）。累计 `readErrors >= 5` 停止。
3. **比对**：读取端 SHA-256 与写入端 SHA-256 相等，且 `verifyErrors == readErrors == dataErrors == 0`，才表示本次校验通过。

**哈希覆盖范围**：两端的 SHA-256 都只覆盖 ISO 的有效字节；尾部补零不纳入哈希但参与硬件 `VERIFY(10)`。所以本文与 README 使用「镜像有效字节一致」这一表述，而不是「每个物理扇区都被哈希」。

**结果语义**（1.2 已修订）：

- 只有 `verifyAfter == true` 且本次校验通过，界面才显示「刻录校验通过」；
- 关闭校验时，即使写入成功，也只显示「刻录完成（未校验）」，不附「校验通过」或「0 错误」的结论；
- 校验失败 / 取消会进入各自的失败 / 中止结果，不会显示通过。

回归状态：2026-12-24 在 Apple Silicon / macOS 27.0 上，`./test.sh` 与 `./build.sh -O` 通过；`./test.sh` 现在默认不访问物理光驱。自动测试覆盖 4 种镜像格式的卷标改写、挂载与大小，并在 UDF 1.50 上覆盖 30 / 15 边界；**不覆盖真实光驱写入 / 擦除 / 100 GB**。见 [TESTING.md](TESTING.md)。

## 6. 原地改写卷标

<p align="center"><img src="images/diagram-04-volume-label.png" width="100%" alt="UDF 与 ISO9660/Joliet 卷标描述符原地改写示意：只改头部描述符，数据区不动。"></p>

`ISOVolumeLabel` 只对镜像中描述卷标的扇区执行 `seek + write`，不重新封装，也不搬移文件数据。

### 6.1 读取

- 先尝试 UDF：LBA 256 的 `AVDP`（Tag 2）给出 `MVDS` / `RVDS`；在 `MVDS` 中优先读取 `LVD`（Tag 6，`LogicalVolumeIdentifier`，偏移 `84..<212`），否则退回 `PVD`（Tag 1，`VolumeIdentifier`，偏移 `24..<56`）。
- 再退到 ISO9660：LBA 17 的 Joliet SVD（若 escape sequence 匹配 `0x25 0x2F 0x40/43/45`）或 LBA 16 的 ISO9660 PVD。
- 读不到可识别的 UDF / ISO 描述符时，界面禁用卷标改写。

### 6.2 写入对象与偏移

| 对象 | 位置 | 字段 |
| --- | --- | --- |
| AVDP（Tag 2） | LBA 256 | 读取 MVDS / RVDS 的 extent 位置与长度；最多各扫描 64 扇区 |
| UDF PVD（Tag 1） | MVDS + RVDS | `VolumeIdentifier` @24（32 B）；`VolumeSetIdentifier` @72（128 B） |
| IUVD（Tag 4） | MVDS + RVDS | `LogicalVolumeIdentifier` @116（128 B） |
| LVD（Tag 6） | MVDS + RVDS | `LogicalVolumeIdentifier` @84（128 B） |
| PD（Tag 5） | MVDS + RVDS | 从 @188 读取 `partitionStart` |
| FSD（Tag 256） | `partitionStart` 后前 8 个扇区中查找 | `LogicalVolumeIdentifier` @112（128 B）；`FileSetIdentifier` @304（32 B） |
| ISO9660 PVD | LBA 16 | `VolumeIdentifier` @40（32 B，ASCII；非 ASCII → `_`） |
| Joliet SVD | LBA 17 | `VolumeIdentifier` @40（32 B，UTF-16BE） |

- UDF `dstring`：Latin-1 / ASCII 用 `compId 0x08`，最多 30 字节；含非 Latin-1 字符用 `compId 0x10` + UTF-16BE，最多 15 个 UTF-16 码元。最后 1 字节记录长度，首字节是 compId，因此 32 B 字段的可用 payload 为 30 B。
- UDF 的 `CRC-16/XMODEM`（多项式 `0x1021`，初值 0）与 Tag Checksum 会在写入前验证、写入后重算。当前只验证**本次触及的** UDF 描述符 / AVDP，不是遍历全部描述符。
- 文件大小不变的断言在 `Tests.swift` 中，对 4 种格式分别执行。
- 该实现是对常见 `hdiutil` 布局的逆向兼容，不解析 UDF 修订号；Metadata Partition、非标准 FSD 位置、带会话边界或其它工具生成的布局尚未验证，日文未单独测试。
- **原地改写没有事务性、没有自动备份或回滚**：会直接修改用户选中的 `.iso`，改完旧 `.sha256` 即失效。请先保留副本。

## 7. 睡眠断言、取消与错误收尾

`SCSIEngine.c` 的 6 个 C 入口会在任务期间持有 `kIOPMAssertionTypePreventUserIdleSystemSleep`（`IOPMAssertionCreateWithName`）并在成功 / 错误 / 取消路径成对释放：

| 入口 | 任务 |
| --- | --- |
| `sl_burn_iso` | 刻录与刻后校验 |
| `sl_write_test` | 不封盘写入压测 |
| `sl_verify_sectors` | 轨道扫描 |
| `sl_rip_to_iso` | 原盘提取 |
| `sl_blank_rewritable` | 擦除 / 格式化 |
| `sl_close_disc` | 关会话 / 封盘 |

它只阻止 **空闲系统睡眠**（idle system sleep），不阻止手动睡眠、合盖或断电；`IOPMAssertionCreateWithName` 的返回值当前未检查。**Swift 层**的镜像封装、逐文件 SHA-256、挂载卷清单核验没有这个断言。

取消与错误路径会：取消标记 → 在安全点停止 → 尝试 `SYNCHRONIZE CACHE`（视路径）→ 关闭句柄 → 释放断言。已知缺口：当前 `WRITE` 失败（`res->code == -10`）分支直接进入 `cleanup`，没有补 `SYNCHRONIZE CACHE`；`UNIT ATTENTION` 也未纳入写入重试。这些属于 100 GB 修复清单，未包含在 1.2 中。

## 8. 100 GB BD-R XL 已知问题与「未合入」的含义

本版源码仍保留 60,000 ms 的单簇写入超时与旧的重试 / 收尾路径。

在一次 100 GB 三层 BD-R XL 首次写入中，曾在 `LBA 0x180`（0.8 MiB）遇到约 60 秒的单簇超时。事件后使用了**仓库之外的临时恢复程序**（240 秒超时、扩展重试、失败同步缓存、从 `LBA 384` 续刻）继续写盘；它没有作为功能进入本仓库，也不构成一次完整的 100 GB 验收。

需要注意两点：

- 写入从当前 `ti.nwa` 开始，未校验已有前缀（例如 `LBA 0..383`）是否与新 ISO 对应。**中断后直接在应用里重试完整镜像可能得到内容不一致的盘。**
- 因此 100 GB 三层 BD-R XL 目前应视为实验性介质；不要作为唯一归档载体。详细说明与安全建议见 README 的[已知边界](../README.md#实测范围与已知边界)。

## 9. 雪莲索引

「雪莲无损音乐盘」预设会额外生成根目录 `snowlotus-index.json`（默认关闭，手动勾选或选预设才开启）。字段沿用 `Model.swift` 中的 `SLMusicIndex`：

```json
{
  "version": 1,
  "generatedAt": "2026-12-24T12:00:00Z",
  "volumeName": "SNOWLOTUS_2026",
  "albumCount": 12,
  "trackCount": 168,
  "albums": [
    {
      "id": "…",
      "title": "…",
      "artist": "…",
      "folder": "…",
      "cover": "…",
      "tracks": [
        { "path": "…", "filename": "…", "title": "…",
          "sampleRate": 44100, "channels": 2, "bitDepth": 16,
          "duration": 245.1, "sha256": "…" }
      ]
    }
  ]
}
```

- 该结构按**私有开发中的雪莲 v1.2** `DataDiscIndex` 的可解码字段设计；公开的雪莲 v1.1 只支持音乐 CD，不读取该索引。
- 索引是可选附加文件：没有雪莲时，它仍是一张普通 UDF 1.50 数据盘。
- 索引生成逻辑与雪莲读取端的兼容性只做过静态字段核对，没有在公开雪莲上做端到端验证；请以雪莲仓库当前发布说明为准。

## 10. 测试、工具与已知技术债

- **测试范围**见 [TESTING.md](TESTING.md)。核心是 4 种 `hdiutil` 镜像格式的卷标改写 / 挂载往返，以及 UDF 1.50 上的 30 / 15 边界；真实刻录、擦除、100 GB、断电 / 取消 / 异常重试不在自动测试范围内。
- **可以复现的日常检查**：`./test.sh`（不访问光驱）、`./build.sh -O`、`codesign --verify --deep --strict build/雪豹.app`。
- **已知技术债**：
  1. 100 GB 首簇超时 / 错误日志 / `SYNCHRONIZE CACHE` / `UNIT ATTENTION` / `wait_ready` 的修复与 `NWA` 前缀保护尚未合入。
  2. Swift 层封装、哈希与挂载清单核验没有防休眠断言。
  3. 卷标原地写入不是事务性的；未验证更多 UDF 布局与 100 GB 镜像。
  4. 真实光驱/介质兼容矩阵仍然很窄；当前只有 `LG BP55EB40 rev 1.01` 的实机记录。
  5. 未启用 App Sandbox、未公证；首次启动会被 Gatekeeper 拦截。
