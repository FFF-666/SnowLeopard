<p align="center"><img src="SnowLeopard.png" width="144" alt="雪豹 SnowLeopard 图标"></p>
<h1 align="center">雪豹 · Snow Leopard</h1>
<p align="center"><strong>把光驱，交还给 SCSI。</strong><br>macOS 原生蓝光 / DVD 刻录、镜像制作与盘片校验工具</p>

<p align="center"><strong><a href="https://github.com/FFF-666/SnowLeopard/releases/tag/v1.2.1">下载 macOS 1.2.1 (.zip)</a></strong>　｜　<strong><a href="https://github.com/FFF-666/SnowLeopard/releases/tag/v1.2.1">下载 Windows 1.2.1 (.exe / .zip)</a></strong>　｜　<a href="#安装与版本选择">安装命令</a>　｜　<a href="docs/ARCHITECTURE.md">技术架构</a>　｜　<a href="docs/CHANGELOG.md">更新日志</a></p>

<p align="center"><a href="#长话短说">长话短说</a> · <a href="#五个工作台">五个工作台</a> · <a href="#一张盘要经过什么">刻录流水线</a> · <a href="#原地改卷标">卷标改写</a> · <a href="#实测范围与已知边界">已知边界</a> · <a href="#安装">安装</a> · <a href="#许可">许可</a></p>

> [!IMPORTANT]
> **本项目是源码公开（source-available），不是 OSI 开源，也不是 MIT。**
> 许可是与雪莲一致的《雪豹非商业源码共享许可 1.0》：允许非商业使用、学习和修改；**禁止商业使用与收费分发**。分发原版或改版时，须免费公开对应完整源码并沿用同一许可。详见[许可](#许可)。

<p align="center"><img src="docs/images/hero.png" width="100%" alt="雪豹 1.2 主视觉：把光驱，交还给 SCSI。画面中的刻录界面为演示数据。"></p>

> [!NOTE]
> **关于页面里的图。** 下半页的界面图由 1.2 的 SwiftUI 视图与演示数据离屏渲染，只展示界面和状态，**不是实盘测试记录**；图中的盘片容量、速度、耗时与 SHA-256 都是演示值。真实结果以你的光驱、盘片和镜像为准。

## 长话短说

雪莲负责「把一张 CD 好好读出来」；雪豹负责另一半：**把重要的东西，好好写进一张盘**。

macOS 自带的 `DiscRecording.framework` 是一层面向常规刻录的高层封装。雪豹针对的是另一类场景：需要直接控制写入过程，并且想知道写进去的字节有没有被完整读回来。于是它绕开这层高层框架，通过系统自带的 `IOKit`（`SCSITaskDeviceInterface`）和 `DiskArbitration` 访问光驱，直接向设备发送 MMC-5 指令。

它不替换驱动，不刷固件，不安装内核扩展；不依赖第三方库，没有网络访问代码。核心流程只有一条：**写入 → 落盘 → 封盘 → 硬件扫描 → 回读并核对 SHA-256**。界面会把每一步的状态、速度和错误计数留在屏幕上，底层的 SCSI 日志也能导出。

当前版本 **1.2** 支持 4 种镜像格式、5 个中文工作台，并可在不重新打包镜像的情况下，就地改写 UDF 1.50 / 2.01 与 ISO9660 / Joliet 卷标。它面向 **Apple Silicon、macOS 14+**；实机记录与重要边界见[实测范围与已知边界](#实测范围与已知边界)。

## 五个工作台

### 01 · 刻录光盘：把文件夹或 ISO，变成一张有据可查的盘

<p align="center"><img src="docs/images/screen-burn-ready.png" width="100%" alt="刻录工作台：已载入文件夹，选中 2x、流式直写、封盘与刻后双重校验，底部显示预计耗时。"></p>
<p align="center"><sub>刻录工作台 · 待刻录（界面示意，演示数据）</sub></p>

把一个文件夹拖进来，或选择已有的 `.iso / .cdr / .img`。雪豹会先看盘片的剩余空间，给出容量占用与预计耗时；再按你选的策略写入。

- **两种来源**：文件夹会先封装为临时镜像；已有镜像直接进入刻录队列。若识别到 UDF / ISO9660 卷标描述符，可在开刻前原地改卷标。
- **写入参数**：2× / 4× / 6×、流式直写或标准兼容、是否封盘、是否刻后校验，都能在开刻前调整。默认是 2× + 流式直写 + 封盘 + 双重校验。
- **四套预设**：冷备份满盘、雪莲无损音乐盘、高速数据盘、多会话追加。预设只负责填参数，确认页仍会逐项列出将要执行的策略。
- **实时状态**：写入阶段显示倍速、实时速度曲线、已写字节、已用时间、错误与重试数。刻后校验有独立阶段，不与写入混在一起。

> [!WARNING]
> 一次性光盘写入不可擦除。请在开刻前确认盘片、数据线和供电；刻录期间不要拔线。**中断过的盘不要直接重新点「开始刻录」**，尤其是 100 GB BD-R XL——见[已知边界](#实测范围与已知边界)。

### 02 · 制作镜像：先把内容装进一个标准 `.iso`

<p align="center"><img src="docs/images/screen-make-iso.png" width="100%" alt="制作镜像工作台：选择 2026 年度资料归档，选中纯 UDF 1.50、剔除隐藏文件、生成 SHA256SUMS.txt。"></p>
<p align="center"><sub>制作镜像工作台 · 待封装（界面示意，演示数据）</sub></p>

- **文件夹 → 镜像**：使用系统自带的 `hdiutil makehybrid` 封装。四种预设：纯 UDF 1.50、纯 UDF 2.01、UDF + ISO9660 混合、ISO9660 + Joliet（单文件 4 GB 限制）。
- **先清理再封装**：默认尝试用 `cp -cR` 建立临时打包区（APFS 上使用零空间克隆），剔除 `.DS_Store`、`._*` 等 Apple 隐藏文件；不直接改动原始文件。
- **清单与索引**：可选在根目录生成 `SHA256SUMS.txt`，以及面向雪莲 v1.2 的 `snowlotus-index.json`。两者默认都保持为可选开关。
- **光盘 → 镜像**：只提取**第一个非空白数据轨**（从该轨起点到 LRA）。它是单轨镜像工具，不是多轨、多会话光盘的整盘备份。

> [!NOTE]
> `hdiutil` 的镜像封装是系统工具行为；雪豹的写入、校验与擦除逻辑不依赖 `DiscRecording.framework`，但这不代表所有文件系统布局或非标准 UDF 镜像都已验证。

### 03 · 盘片体检：读回来，再对一遍

<p align="center"><img src="docs/images/screen-inspect.png" width="100%" alt="盘片体检工作台：ARCHIVE_2026 的 238 项 SHA256SUMS 核验全部通过，显示首轨容量与不封盘写入压测入口。"></p>
<p align="center"><sub>盘片体检工作台 · 文件级核验通过（界面示意，演示数据）</sub></p>

- **文件级校验**：对已挂载的光盘卷，读取根目录 `SHA256SUMS.txt` 并逐文件重算 SHA-256；也可以选择任意含该清单的目录。
- **轨道 / 会话**：列出 MMC-5 轨道、会话、起点、容量与剩余空间；已写入轨道可发起 `VERIFY(10)` + `READ(10)` 健康扫描。
- **不封盘写入压测**：可选 128 MiB / 512 MiB / 1 GiB、2× / 6×、流式直写，按介质写簇写入一小段并读回，**不封盘**。适合先确认盘片或连接是否稳定。
- **注意**：文件级校验依赖你已有的 `SHA256SUMS.txt`；它证明的是「读出来的文件与当时记录的哈希一致」，不是对盘片寿命或未来可读性的保证。

### 04 · 更多功能：可擦写盘、封盘救援与预设

<p align="center"><img src="docs/images/screen-more.png" width="100%" alt="更多功能工作台：四个刻录预设、BD-RE 擦除与格式化、关闭会话与封盘、默认镜像格式设置。"></p>
<p align="center"><sub>更多功能工作台 · BD-RE 可擦写盘（界面示意，演示数据）</sub></p>

- **四套预设**：冷备份满盘、雪莲无损音乐盘、高速数据盘、多会话追加。
- **可擦写盘**：CD-RW / DVD-RW 使用 `BLANK (0xA1)`；BD-RE / DVD+RW 使用 `FORMAT UNIT (0x04)`。不同介质的 Format Type 含义不同，耗时也不同；界面不会把它统称为「快速擦除」。
- **关会话 / 永久封盘**：适合中断后未封盘的盘，或把可追加盘固定为只读。它们是「关闭 / 锁定」操作，不是数据恢复，也不是续刻。
- **默认格式**：在这里改默认镜像格式和隐藏文件清理选项，对「刻录光盘」和「制作镜像」同时生效。

### 05 · 底层日志：让排障有据可查

<p align="center"><img src="docs/images/screen-logs.png" width="100%" alt="底层日志工作台：显示锁定光驱、WRITE(12) Stream=1、写入耗时、VERIFY(10)、READ(10) 与 SHA-256 匹配等日志。"></p>
<p align="center"><sub>底层日志工作台 · 一次校验通过的演示日志（演示数据）</sub></p>

日志记录阶段、SCSI 错误（Sense）、写入/读取速度、耗时与 SHA-256。错误信息**只在错误路径出现**，并非每个正常 SCSI 命令都会打印；界面最多保留 600 条内存日志，关闭应用后不保留。需要留档时请用「导出日志…」。

> 分享日志前请先检查：日志可能包含文件夹名、卷标、镜像路径和哈希。请删除你不希望公开的内容。

## 一张盘要经过什么

<p align="center"><img src="docs/images/diagram-03-burn-pipeline.png" width="100%" alt="雪豹刻录流水线：探测、流式写入、缓存同步、关轨封盘、VERIFY(10)、READ(10) 回读与 SHA-256 比对。"></p>

上图是一条**目标流程**，不是 100 GB 实刻验收记录。对应到代码，按阶段读起来是这样的：

| 阶段 | 做了什么 |
| --- | --- |
| 准备 | 非独占探测光驱、介质、轨道与可写速度；开刻时通过 `DiskArbitration` 卸载卷并取得独占访问。 |
| 写入 | 蓝光默认 `WRITE(12)`，CDB 的 Streaming 位为 1；非蓝光走 `WRITE(10)`。蓝光每簇 64 KiB（32 扇区），其他介质 32 KiB（16 扇区）。写入端同步计算 SHA-256。 |
| 同步 | `SYNCHRONIZE CACHE` 把光驱缓存刷到介质；随后按配置关闭轨道 / 会话，或封盘为只读。 |
| 硬件扫描 | 开启校验时，先以 4 MiB 为单位发送 `VERIFY(10)`；累计 5 个错误即停止。 |
| 回读 | 再用 `READ(10)` 按簇读回（首块、末块和每 64 块用 FUA），逐字节比对原 ISO，同时计算读取端 SHA-256。 |
| 判定 | `verifyErrors = readErrors = dataErrors = 0` 且 `shaMatch = true` 才算本次校验通过；任一不满足都不会显示通过。 |

<p align="center"><img src="docs/images/screen-burn-progress.png" width="100%" alt="刻录进行中的界面：显示 64.1%、8.48 MB/s、1.98x、已用时与速度曲线。"></p>
<p align="center"><sub>刻录进行中 · 这里所有数值均为演示数据</sub></p>

写入端 SHA-256 覆盖的是 **ISO 文件的有效字节**；回读端也只哈希有效字节，不把尾部补零算入哈希（尾部补零会写入并参与硬件 `VERIFY(10)`）。因此页面写「镜像有效字节一致」，不把它说成「每个物理扇区都逐字节哈希」。

<p align="center"><img src="docs/images/screen-burn-verified.png" width="100%" alt="校验通过的界面：标题为刻录校验通过，显示写入与校验速度、耗时、零错误和 SHA-256。"></p>
<p align="center"><sub>本次校验通过 · 演示数据</sub></p>

关闭「刻后双重校验」时，界面会显示 **「刻录完成（未校验）」**，不会显示「校验通过」。校验是可关闭的默认选项，不是无法跳过的保证。

## 为什么要绕开 DiscRecording

<p align="center"><img src="docs/images/diagram-01-scsi-path.png" width="100%" alt="DiscRecording 高层路径与雪豹直接走 IOKit SCSITaskDeviceInterface 的路径对比。"></p>

**不是换驱动。** 两条路径最后都经过 macOS 原生的 IOKit SCSI 栈和同一台光驱；雪豹绕开的只是 `DiscRecording.framework` 这一层高层刻录封装，自己构造并发送 MMC-5 命令。项目不安装内核扩展（kext）、不刷固件、不接管系统驱动。

这样做的直接收益是：写入模式、封盘动作、`VERIFY(10)` 和 `READ(10)` 回读都能在应用里明确配置和观察；出问题时有 Sense 码、阶段与速度记录可查。代价是：**必须自己处理独占、超时、重试与错误收尾**，兼容范围也取决于光驱对 MMC-5 的实现。对日常刻录，系统自带的 `DiscRecording` 仍然是合理选择；雪豹面向的是需要底层可观察性与控制力的场景。

## 代码地图

<p align="center"><img src="docs/images/diagram-02-architecture.png" width="100%" alt="雪豹架构：SwiftUI 界面、Model 编排、Bridging，以及 C 编写的 SCSIEngine 与系统框架。"></p>

| 文件 | 职责 |
| --- | --- |
| `Interface.swift` / `Theme.swift` | 五个 SwiftUI 工作台、确认与「关于」窗口、深色主题与动效。 |
| `Model.swift` | `BurnerController`、四种镜像预设、`ISOVolumeLabel` 原地卷标改写、镜像封装与哈希、雪莲索引、可擦写操作编排。 |
| `SCSIEngine.h` / `SCSIEngine.c` | C 引擎：IOKit `SCSITaskDeviceInterface`、DiskArbitration、MMC-5 探测 / 写入 / 校验 / 提取 / 擦除 / 封盘 / 防休眠。 |
| `Bridging.h` | Swift 与 C 的唯一桥接。 |
| `Tests.swift` | 无第三方测试框架的单元测试；覆盖 4 种镜像格式的卷标改写、挂载，并在 UDF 1.50 上测试 30 / 15 边界。 |
| `build.sh` / `test.sh` | 编译自签名应用 / 运行测试；均只使用 Xcode Command Line Tools。 |
| `SnowLeopard.png` / `LeopardMark.png` | 应用图标与盘面徽标。 |

SnowLeopard 不使用 Swift Package、CocoaPods 或第三方二进制；构建只链接 macOS 系统框架。运行期会调用系统自带的 `hdiutil`、`diskutil`、`system_profiler` 与 `/bin/cp`。完整数据流、锁顺序与错误处理见 [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md)。

## 原地改卷标

<p align="center"><img src="docs/images/diagram-04-volume-label.png" width="100%" alt="原地改写卷标：只修改头部描述符扇区，数据区不动，重新计算 CRC-16 与 Tag Checksum。"></p>

把已经封装好的 `.iso` 拖进雪豹，如果识别到 UDF 1.50 / 2.01 或 ISO9660 / Joliet 描述符，可以直接改卷标，**不用重新打包整张镜像**。

- **只写描述符扇区**：UDF 走 `AVDP`（LBA 256）→ `MVDS / RVDS` → `PVD / IUVD / LVD`，并查找分区起点的 `FSD`；ISO9660 同步改 LBA 16 的 PVD（ASCII）与 LBA 17 的 Joliet SVD（UTF-16BE）。
- **校验与长度**：UDF 字段的 CRC-16/XMODEM（多项式 `0x1021`）与 Tag Checksum 会重算；Latin-1 上限 30 字符，含中文/日文等非 Latin-1 字符时按 15 个 UTF-16 码元计。
- **自动测试**：4 种镜像格式都做了英文 / 中文改写、改写前后文件大小断言、真实 `hdiutil attach` 挂载、挂载盘名与文件内容校验；UDF 1.50 上另测 30 字符 / 15 UTF-16 码元的接受与 31 / 16 的拒绝。
- **边界**：ISO9660 PVD 是 ASCII，非 ASCII 字符会变成 `_`，Unicode 由 Joliet / UDF 承载；日文与其他工具生成的非标准 UDF 布局未单独验证；**100 GB 镜像未做卷标改写实测**。

> [!WARNING]
> 卷标改写是**原地修改你选中的 `.iso`**，不是事务性操作，也没有自动回滚。请先保留副本。改写后原镜像的 `.sha256` 会失效；请重新计算。写入前请确认镜像仍是完整、未损坏的。

## 雪豹与雪莲

<p align="center"><img src="docs/images/diagram-05-snowlotus-workflow.png" width="100%" alt="雪豹与雪莲的数据音乐盘工作流；标注雪莲 v1.2 为私有开发版，索引格式面向该版本。"></p>

雪豹和[雪莲](https://github.com/FFF-666/SnowLotus)是一对姊妹项目：雪莲在 macOS 上读音乐 CD、无损抓轨并管理专辑；雪豹则可以把音乐和资料写成标准 UDF 1.50 数据盘。

- 选用「雪莲无损音乐盘」预设（或手动打开开关）时，雪豹会在根目录生成 `snowlotus-index.json` 与 `SHA256SUMS.txt`。索引字段按雪莲 v1.2 的 `DataDiscIndex` 设计，包括专辑、曲目、音频参数与 SHA-256。
- **但请注意**：雪莲 v1.2 目前是私有开发版本，尚未公开发布；公开的雪莲 v1.1 只支持音乐 CD，**不读取**这个索引。请以雪莲仓库当前版本的说明为准，不要在 v1.1 上期待数据音乐盘功能。
- 即使不装雪莲，生成的 `.iso` 或光盘也仍是普通的 UDF 数据盘，可按标准 UDF 读取；索引只是一份可选的附加文件。

## 实测范围与已知边界

<p align="center"><img src="docs/images/diagram-06-media-matrix.png" width="100%" alt="雪豹的介质、镜像格式、擦除路径与实测边界矩阵，标明 100 GB BD-R XL 修复尚未合入。"></p>

这一节比功能清单更重要。雪豹直接向硬件发命令，能力与风险都来自这里。

### 本版实际覆盖到哪里

- **构建与自动测试**：2026-12-24 在 Apple Silicon、macOS 27.0（arm64；构建目标 macOS 14.0）运行 `./test.sh` 与 `./build.sh -O`，均通过。`./test.sh` 默认不访问光驱；`./test.sh --with-drive` 才会做一次非独占探测。详细范围见 [docs/TESTING.md](docs/TESTING.md)。
- **实机记录**：项目内可追溯的实机操作只涉及 `HL-DT-ST BD-RE BP55EB40`（固件 rev 1.01）。这不等于其它光驱、固件或盘片也被验证。
- **镜像格式**：UDF 1.50 / 2.01、UDF + ISO9660 混合、ISO9660 + Joliet 都由 `hdiutil` 生成，4 种格式的卷标改写与挂载已在自动测试中覆盖；30 / 15 边界只在 UDF 1.50 上测试。跨 macOS / Windows / Linux 的读取、4 GB 以上单文件、超长 Unicode 文件名**未逐项验收**。
- **介质的代码路径**：BD-R / BD-R DL / BD-RE、DVD±R / DVD±RW / DVD-R DL、CD-R / CD-RW 的数据写入与相应的擦除 / 格式化命令已实现；除下面列出的实机记录外，没有逐型号兼容矩阵。
- **不写入的功能**：`DiscRecording`、内核驱动、固件刷写、DVD-RAM、CD 音频轨写入、蓝光菜单 / 加密、多光驱选择、断点自动续刻，都**没有**实现。

### 100 GB BD-R XL：已知问题，暂不建议用于唯一归档

**v1.2.1 已合入超时、重试与收尾加固，但尚未完成新的 100 GB 实盘全流程重测。** 在此前的 v1.2 中，一次 100 GB 三层 BD-R XL 的首次写入曾在 `LBA 0x180`（0.8 MiB）遇到约 60 秒的单簇写入超时。`v1.2.1` 已将 `WRITE(12)` / `WRITE(10)` 单簇超时放宽至 `240,000 ms`、错误日志补充 `status`/`xfer`/`elapsed`、写入失败路径补齐 `SYNCHRONIZE CACHE`、重试覆盖 `UNIT ATTENTION (sk=0x06)`（上限 `1200`），并在独占打开后先 `excl_wait_ready`。但**断点续刻救援**与**新的 100 GB 全盘实测验收**尚未完成。

因此：

- 100 GB 三层 BD-R XL 目前应当视为**实验性介质**，不要作为唯一备份或不可替代数据的唯一载体，除非你先在可丢弃的盘上完整验证。
- **写入中断后，不要立刻在应用里重新点「开始刻录」**。当前代码从轨道当前 NWA 继续写，不校验之前已写前缀是否匹配新镜像；直接重试可能把同一份镜像写到 NWA 后面。请先保留现场并提交 issue。
- 同一问题也影响「不封盘写入压测」中的长超时场景。50 GB 及更大的介质目前没有独立验收记录。

### 其它已知限制

- **防休眠只覆盖 6 个 C 引擎入口**：刻录、写入测试、扇区校验、原盘提取、擦除 / 格式化、关会话 / 封盘。Swift 层的镜像封装、逐文件 SHA-256 与挂载卷清单核验**没有**防休眠断言；手动睡眠、合盖、断电也不受保护。长时间封装 / 哈希前请接电源并临时调整系统睡眠设置，或使用 `caffeinate`。
- **应用签名**：`build.sh` 只做 ad-hoc 本机签名，未使用 Developer ID，未经 Apple 公证，也没有 App Sandbox。首次打开可能被 Gatekeeper 拦截；请核对 Release 校验值后按 Apple 的支持文档放行，或自行从源码构建。
- **卷标改写**：只覆盖 UDF 1.50 / 2.01 与 ISO9660 / Joliet 的常见布局；100 GB 镜像未测；原地写入非事务性；请先备份原镜像。
- **异常收尾**：代码对取消和多数错误路径释放了睡眠断言并关闭句柄，但 **`WRITE` 失败路径的缓存同步**以及首簇超时后的重试策略仍是待加固项，详见[规划](#接下来)。
- **无通用兼容性保证**：基于 MMC-5 与 IOKit，不代表任意光驱、转接器、供电、盘片、固件组合都能成功；源码中的 `system_profiler` 拓扑判断只是连接提示，不是供电测量。

### 安全使用建议

1. 先用可丢弃的盘做小规模测试；首次使用某个光驱或盘片型号时尤其如此。
2. 开刻前关闭其它读盘 / 刻录程序；使用机身直连或独立供电的扩展坞，避免无源分线器。
3. 保持电源连接，避免写入过程中手动睡眠、合盖或拔线。
4. 100 GB 归档请等后续修复版本；重要资料至少保留另一份独立副本。
5. 改卷标前保留原 ISO；任何镜像写入前先核对 SHA-256。
6. 提交日志前清除文件夹名、卷标、路径等个人信息。

## 安装与版本选择

### 我该下载哪一个？

| 你的设备 / 系统 | 应该下载 | 底层刻录内核 |
|---|---|---|
| **Mac（Apple Silicon，macOS 14+）** | `SnowLeopard-1.2.1-macOS-arm64.zip` | 原生 `IOKit` `SCSITaskDeviceInterface`（绕开 `DiscRecording`） |
| **Mac（Intel x86_64）** | 暂不提供预编译包 | 仅在 Apple Silicon 上构建与验证 |
| **Windows 10 / 11（64 位）· 推荐安装版** | `SnowLeopard-1.2.1-windows-x64-setup.exe` | **ImgBurn 联动内核**（推荐）+ 内置 **IMAPI2 / IMAPI2FS** + `IOCTL_SCSI_PASS_THROUGH_DIRECT` 体检 |
| **Windows 10 / 11（64 位）· 便携版** | `SnowLeopard-1.2.1-windows-x64.zip` | 同上；解压即用 |

> [!TIP]
> **Windows 推荐配合纯净无广告版 ImgBurn 2.5.8.0**：为了不捆绑第三方二进制与广告，雪豹不内置分发 ImgBurn；用 7-Zip 从官方校验通过的安装包解包至 `X:\ImgBurn\ImgBurn.exe`（或 `Program Files (x86)\ImgBurn`）后，雪豹会自动识别并接管 `/MODE WRITE /VERIFY YES /START /LOG` 工作流、刻前电源/USB 节电体检与刻后 `SHA256SUMS.txt` 全量核验。

### 下载与校验命令

前往 [SnowLeopard Releases v1.2.1](https://github.com/FFF-666/SnowLeopard/releases/tag/v1.2.1) 下载对应文件：

**macOS（Apple Silicon）：**
```sh
curl -LO https://github.com/FFF-666/SnowLeopard/releases/download/v1.2.1/SnowLeopard-1.2.1-macOS-arm64.zip
shasum -a 256 SnowLeopard-1.2.1-macOS-arm64.zip   # 与 Release 的 SHA256SUMS.txt 核对
unzip SnowLeopard-1.2.1-macOS-arm64.zip
# 把「雪豹.app」拖入「应用程序」；未公证时右键「打开」或在「隐私与安全性」放行
```

**Windows 10 / 11（PowerShell）：**
```powershell
Invoke-WebRequest -Uri "https://github.com/FFF-666/SnowLeopard/releases/download/v1.2.1/SnowLeopard-1.2.1-windows-x64-setup.exe" -OutFile "SnowLeopard-1.2.1-windows-x64-setup.exe"
Get-FileHash -Algorithm SHA256 .\SnowLeopard-1.2.1-windows-x64-setup.exe
# 核对一致后双击安装（也可下载 .zip 便携版解压双击 SnowLeopard.exe）
```

> 若从源码编译 Windows 版：`cd windows && ./build.sh`（需 Go 1.23+ 与 NSIS，支持 macOS/Linux 交叉编译）。

### 第一次刻录前

- 接好盘，关闭其它可能占用光驱的程序；确认线缆是直连或独立供电的雷雳坞。
- 建议先用一张可丢弃的盘试一次；确认你的盘片类型和光驱支持所选速度。
- 不要选择「永久封盘」直到你确认镜像与卷标都没问题；封盘不可逆。
- 100 GB BD-R XL 请先读上文的[已知问题](#100-gb-bd-r-xl已知问题暂不建议用于唯一归档)。

## 从源码构建

需要 Command Line Tools（`clang` 与 `swiftc`），不需要 Xcode 图形界面，也没有第三方依赖：

```sh
xcode-select --install   # 如果没有安装过
git clone https://github.com/FFF-666/SnowLeopard.git
cd SnowLeopard

./test.sh                # 自动测试；默认不接触物理光驱
./build.sh -O            # 生成并 ad-hoc 签名 build/雪豹.app
open build/雪豹.app
```

- `./test.sh` 会在临时目录生成 4 种 `hdiutil` 镜像，执行卷标读取 / 改写、挂载、文件内容与大小校验，不需要光驱；它还验证 UDF 1.50 的 30 / 15 边界与 SHA256SUMS 解析等。`./test.sh --with-drive` 会额外调用一次**非独占**的探测桥，不要在正在刻录时运行。
- `./build.sh -O` 会生成 `build/雪豹.app` 并做本机 ad-hoc 签名；它不会安装驱动、不会申请管理员权限。
- 测试范围、环境与已知空档见 [docs/TESTING.md](docs/TESTING.md)。

## 隐私与校验范围

- **没有网络代码，没有遥测，没有自动更新。** 应用的源码中没有 `URLSession`、网络 socket、广告或统计 SDK。
- **本地处理。** 你选择的镜像和文件夹只在本机使用；`hdiutil` 用于封装 / 挂载临时镜像，`diskutil`、`system_profiler` 与 `/bin/cp` 也都是系统自带工具。`system_profiler` 的输出只用于判断 USB 连接链路的提示。
- **日志在内存里。** 日志最多保留 600 条，退出应用后清空；只有你主动「复制全部」或「导出日志…」才会离开内存。日志可能包含文件夹名、卷标、路径与哈希，分享前请脱敏。
- **权限范围。** 应用以当前用户身份运行，未启用 App Sandbox；它会访问你选择的光驱、文件夹和镜像，并在系统临时目录创建封装用的镜像。它不调用 `sudo` 或授权服务，但这也意味着你应对选择的输入负责。
- **校验覆盖范围。** 「SHA-256 一致」只表示这次回读的内容与写入端或清单中的内容一致；它不能保证盘片寿命、将来仍可读，或所有物理缺陷都已被发现。

## 参与开发

欢迎带着真实光驱的实测记录来提 [Issue](https://github.com/FFF-666/SnowLeopard/issues)。

- **报告问题**：请附 macOS 版本、Mac 型号、光驱型号与固件、介质类型 / 容量、连接方式、失败发生在哪一步，以及脱敏后的日志片段。可直接用仓库里的「问题反馈」与「光驱兼容性实测汇报」模板。
- **修代码**：先读 [CONTRIBUTING.md](CONTRIBUTING.md) 与 [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md)。提交前请运行 `./test.sh`；涉及磁盘写入、描述符原地改写或错误路径的改动，请附可复现的验证逻辑。
- **大改动前先开 Issue**，特别是会影响写入参数、超时、重试与卷标写回路径的改动——错误写入可能让一张盘不可用。
- **隐私**：不要在 issue 里附完整系统日志、个人路径、序列号或不想公开的文件名。请在提交前检查日志。

### 接下来

这些是 1.2 之后应当优先做的事，而不是本版已经具备的能力：

- 合入并实盘验证 100 GB BD-R XL 的超时、日志、缓存同步、UNIT ATTENTION 重试与 `wait_ready` 修复；为中断盘增加 NWA 前缀校验，或明确阻止不安全的「重按刻录」。
- 把防休眠覆盖扩展到 Swift 层的镜像封装、哈希与挂载卷清单核验。
- 扩大光驱 / 固件 / 盘片矩阵，补齐 4 GB+ 单文件与跨平台读取验证。
- 为更多 UDF 生成工具布局、异常退出与断电场景增加测试。

## 作者

<p align="center"><img src="docs/images/screen-about.png" width="280" alt="关于雪豹窗口：作者 FFF132（在刻录蓝光时）。"></p>
<p align="center">FFF132（在刻录蓝光时）</p>

雪豹与[雪莲 SnowLotus](https://github.com/FFF-666/SnowLotus)均由 FFF132 制作。源码公开，非商业使用；如果你也有一台在 Mac 上「不听话」的光驱，欢迎把实测结果带回来。

## 许可

**[雪豹非商业源码共享许可 1.0](LICENSE) · Noncommercial source-available**

- 允许出于**非商业目的**使用、学习、复制、修改本作品，并免费提供原版或改版；
- **禁止**商业使用、收费分发、广告变现、付费托管，以及把它整合进商业产品或商业服务；
- 向他人分发原版或改版时，须同时免费公开该版本完整的对应源码，附上本许可全文，保留原作者署名，并沿用相同许可；
- 只给自己使用而已修改、没有向他人提供的，不需要公开修改。

### 为什么不是 MIT？

因为 **MIT 许可允许商业使用、再许可与收费分发**，和本项目「禁止商业化」的目标正好相反；两者不能同时成立。雪豹沿用与雪莲一致的[《雪豹非商业源码共享许可 1.0》](LICENSE)，是一份**源码公开（source-available）**许可，**不是 OSI 批准的开源许可**，请不要把它称为 OSI 开源或 MIT。

如果你需要可商用的 OSI 开源许可，需要另行选择允许商用的许可并取得权利人同意；那不是本版本的授权。第三方内容、音乐、镜像数据不在此许可范围内；请只处理你有权使用的内容。完整条款以 [LICENSE](LICENSE) 为准。
