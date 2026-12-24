# 雪豹 1.2 · 把光驱，交还给 SCSI

<p align="center"><img src="../SnowLeopard.png" width="132" alt="雪豹"></p>

**雪莲负责把一张 CD 好听地读出来；雪豹负责把重要的东西，好好地写进一张盘。**

雪豹（SnowLeopard）是一个 macOS 原生的蓝光 / DVD 刻录、镜像制作与盘片校验工具。它绕开 `DiscRecording.framework` 这层高层封装，通过 IOKit 的 `SCSITaskDeviceInterface` 直接向光驱发 MMC-5 指令：写入、同步缓存、关轨封盘、`VERIFY(10)` 硬件扫描、`READ(10)` 回读与 SHA-256 比对，都能在界面里看见。

不替换驱动，不刷固件，不需要 `sudo`，没有第三方库，也没有网络代码。

<p align="center"><img src="images/hero.png" width="100%" alt="雪豹 1.2 主视觉"></p>

## 版本内容

- **五个中文工作台**：刻录光盘、制作镜像、盘片体检、更多功能、底层日志。
- **四种镜像格式**：纯 UDF 1.50、纯 UDF 2.01、UDF + ISO9660 混合、ISO9660 + Joliet。
- **原地改写卷标**：拖入 `.iso` 后可改写 UDF 1.50 / 2.01 与 ISO9660 / Joliet 卷标，不重新封装数据区。自动测试覆盖 4 种格式的英文 / 中文往返与真实挂载；UDF 1.50 上另测 30 / 15 边界。
- **默认 2× 冷备份策略**：蓝光 `WRITE(12)` Stream=1、写入后封盘、`VERIFY(10)` 与 `READ(10)` 双重校验（校验可关闭）。
- **6 个 C 引擎入口防休眠**：刻录、写入压测、轨道扫描、原盘提取、擦除 / 格式化、关会话 / 封盘；Swift 层的封装 / 哈希尚未覆盖。
- **可擦写盘与封盘**：CD-RW / DVD-RW 的 `BLANK`；BD-RE / DVD+RW 的 `FORMAT UNIT`；关会话与永久封盘。
- **为雪莲 v1.2 准备的数据音乐盘索引**：`snowlotus-index.json`（可选生成；公开雪莲 1.1 尚不支持）。

## 下载

[下载雪豹 1.2 · Apple Silicon](https://github.com/FFF-666/SnowLeopard/releases/download/v1.2/SnowLeopard-1.2-macOS-arm64.zip) · [PNG 图标](https://github.com/FFF-666/SnowLeopard/releases/download/v1.2/SnowLeopard.png) · [ICNS 图标](https://github.com/FFF-666/SnowLeopard/releases/download/v1.2/SnowLeopard.icns) · [校验清单](https://github.com/FFF-666/SnowLeopard/releases/download/v1.2/SHA256SUMS.txt) · [完整源码](https://github.com/FFF-666/SnowLeopard/tree/v1.2)

需要 **Apple Silicon Mac** 与 **macOS 14+**。应用采用 ad-hoc 本机签名，**未经 Apple 公证**；第一次打开可能被 Gatekeeper 拦截。请先核对校验值，再参考 [Apple 的安全说明](https://support.apple.com/zh-cn/102445) 或[从源码构建](https://github.com/FFF-666/SnowLeopard/blob/v1.2/README.md#从源码构建)。

```sh
shasum -a 256 SnowLeopard-1.2-macOS-arm64.zip
shasum -a 256 -c SHA256SUMS.txt
```

（第一条用于只下载 zip 时与清单第一行比对；第二条需同目录有清单列出的全部 4 个文件。）

## 先读：100 GB BD-R XL 的已知问题

**v1.2 没有合入 100 GB BD-R XL 的首次写入超时修复。** 在一次 100 GB 三层 BD-R XL 的实测中，曾在 `LBA 0x180` 遇到约 60 秒单簇超时，之后用独立的临时恢复程序继续写入；这不是本仓库已交付的续刻功能，也不是完整的 100 GB 验收。

- 请把 100 GB 三层 BD-R XL 视为**实验性介质**，不要作为唯一备份。
- **写入中断后不要直接在应用里重试。** 当前写入会从轨道当前 `NWA` 开始，未校验已有前缀；可能产生不一致的盘。保留现场并反馈。
- 50 GB 与其它介质没有完整的独立验收记录；详见 [README 的实测范围与已知边界](https://github.com/FFF-666/SnowLeopard/blob/v1.2/README.md#实测范围与已知边界)。

## 许可

**[雪豹非商业源码共享许可 1.0](https://github.com/FFF-666/SnowLeopard/blob/v1.2/LICENSE) · Noncommercial source-available**

允许非商业使用、学习、修改与免费分发；**禁止商业使用与收费分发**。分发原版或改版须免费公开对应完整源码、附上本许可并保留署名。

本项目**不是 MIT**（MIT 允许商用），也**不是 OSI 认可的开源许可**；它是源码公开。第三方内容、音乐与镜像数据不在许可范围内。完整条款以 `LICENSE` 为准。

**作者** FFF132（在刻录蓝光时）

## 测试与发布检查

| 项目 | 方法 |
| --- | --- |
| 自动测试 | `./test.sh`（默认不访问光驱）；覆盖 4 种镜像格式卷标往返、挂载、大小，以及 UDF 1.50 的 30 / 15 边界和解析函数。 |
| 可选光驱探测 | `./test.sh --with-drive`（非独占；不要在刻录进行时运行）。 |
| 本地构建 | `./build.sh -O`，再执行 `codesign --verify --deep --strict build/雪豹.app`。 |
| 签名 / 平台 | ad-hoc 本机签名，未公证；arm64 thin，最低 macOS 14.0。 |
| 实机记录 | `HL-DT-ST BD-RE BP55EB40` rev 1.01；没有完整光驱 / 介质矩阵。 |

界面截图由 1.2 的 SwiftUI 视图与演示数据离屏渲染，不是实盘测试记录。测试范围说明见 [docs/TESTING.md](https://github.com/FFF-666/SnowLeopard/blob/v1.2/docs/TESTING.md)，技术细节见 [docs/ARCHITECTURE.md](https://github.com/FFF-666/SnowLeopard/blob/v1.2/docs/ARCHITECTURE.md)。
