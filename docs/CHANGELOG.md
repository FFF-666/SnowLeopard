# 更新日志

本文件只记录公开版本的里程碑。更细的日常开发记录留在私有开发库中，不随公开库发布。

## [v1.2.1] — 2026-12-25

### 修复
- **100 GB BD-R XL 写入超时与异常收尾加固**：
  - 将 `sl_burn_iso` 与 `sl_write_test` 中 `WRITE(12)` / `WRITE(10)` 单簇超时从 `60,000 ms` 放宽至 `240,000 ms`，避免 100 GB 三层 BD-R XL 首簇 OPC 及换层校准期间误报超时。
  - 所有写入与 `SYNCHRONIZE CACHE` 错误日志补充 `status=0x%02x xfer=%llu elapsed=%.1fs`（以及 `kr=0x%08x`），方便区分任务超时与真实介质错误。
  - `-10` 写入失败路径在退出前补齐 `excl_sync_cache(&h, NULL)`，避免光驱遗留在 `Sense 2/04/08`（`LONG WRITE IN PROGRESS`）状态。
  - 写入与缓存同步重试逻辑补齐 `UNIT ATTENTION (sk=0x06)`，单簇重试上限从 `600` 提升至 `1200`。
  - 在 `bd_open` 独占打开后先调用 `excl_wait_ready(&h, 60.0, NULL)`，`excl_read_disc_info` / `excl_read_track_info` 增加瞬态 busy / `UNIT ATTENTION` 重试。
- **注意**：`v1.2.1` 尚未在新的 100 GB 三层 BD-R XL 实盘上完成全流程重测，且暂未内置 NWA 前缀自动校验续刻功能；中断盘请勿直接点「开始刻录」。

## [v1.2] — 2026-12-24

首个公开源码版本。

### 新增

- **原地改写镜像卷标**：载入 `.iso` / `.cdr` / `.img` 后，可读取并改写 UDF 1.50 / 2.01 与 ISO9660 / Joliet 卷标，不重新打包数据区。自动测试覆盖 4 种镜像格式的英文 / 中文往返、挂载、文件内容与大小；UDF 1.50 上另测 30/15 边界（31/16 拒绝）。**会原地修改所选 ISO，请先保留副本。**
- **6 个 C 引擎入口的防休眠断言**：刻录、写入压测、轨道扫描、原盘提取、擦除 / 格式化、关会话 / 封盘会在任务期间阻止空闲系统睡眠，并在正常 / 错误 / 取消路径释放。
- **更诚实的验收语义**：默认开启「刻后双重校验」；关闭校验时显示「刻录完成（未校验）」，不再显示「校验通过」。只有实际执行并通过 `VERIFY(10)` + `READ(10)` SHA-256 比对，才显示本次校验通过。
- **测试与文档**：自动测试覆盖 4 种镜像格式的卷标往返、挂载与解析函数；UDF 1.50 上另测 30 / 15 边界。补充架构说明、测试范围、可复现构建与发行说明。测试默认不再访问物理光驱（`--with-drive` 才做非独占探测）。
- **可擦写介质的说明修正**：CD-RW / DVD-RW 使用 MMC `BLANK`；BD-RE / DVD+RW 使用 `FORMAT UNIT`，按介质使用各自的 Format Type。不再把不同介质的格式化都称作「快速擦除」。
- **界面文案校正**：原盘提取只面向首个非空白数据轨；USB 连接提示不再把 `system_profiler` 的推断写成「已实测稳定」；APFS 克隆说明、100 GB 的说明与测试范围保持与实现一致。
- **关于窗口**：补充作者与 GitHub 链接；版本统一为 1.2。

### 已知问题 / 尚未完成

- **100 GB BD-R XL**：首次写入 60 秒单簇超时的问题尚未修复（`SCSIEngine.c` 仍为 60,000 ms；错误日志、失败路径 `SYNCHRONIZE CACHE`、`UNIT ATTENTION` 重试、`wait_ready` 与续刻保护均未合入）。该介质目前应视为实验性，不建议用于唯一归档；中断后不要直接重试。
- Swift 层的镜像封装、逐文件 SHA-256 与挂载卷清单核验尚无防休眠断言；当前断言只覆盖 6 个 C 入口，且只阻止空闲系统睡眠。
- 卷标原地改写不是事务性的；未验证 100 GB 镜像、日文与其它 UDF 工具布局。
- 实机验证仅涉及 `HL-DT-ST BD-RE BP55EB40` rev 1.01；没有完整的介质 / 光驱矩阵。
- 应用仅 ad-hoc 签名、未公证；仅 arm64、macOS 14+。

### 文件与发行

- 应用：`SnowLeopard-1.2-macOS-arm64.zip`
- 图标：`SnowLeopard.png`、`SnowLeopard.icns`
- 许可：`LICENSE.txt`（与仓库根目录 `LICENSE` 相同）
- 校验：`SHA256SUMS.txt`

## [v1.1] — 2026-12-23

首个完整的私有开发版本，后续作为 1.2 的基础：

- 五个全中文工作台：刻录光盘、制作镜像、盘片体检、更多功能、底层日志。
- 使用 IOKit `SCSITaskDeviceInterface` 的底层 SCSI 路径：`WRITE(12)` / `WRITE(10)`、`SYNCHRONIZE CACHE`、`CLOSE TRACK/SESSION`、`VERIFY(10)`、`READ(10)`、`BLANK`、`FORMAT UNIT`。
- 四种镜像格式；可擦写盘擦除 / 格式化；关闭会话与封盘救援；SHA256SUMS 生成 / 核验；原盘单轨提取；不封盘写入压测。
- 为雪莲 v1.2 准备的 `snowlotus-index.json` 生成逻辑（当时雪莲 v1.2 未发布）。
