# 测试与验证范围

雪豹的测试分三层：**自动测试**（不需要光驱）、**构建与签名检查**（不需要光驱）、**实机验证**（需要光驱和盘片，当前版本只有有限记录）。

这份文档说明前两层实际覆盖到哪里，以及哪些结论**不能**从它们推出来。

## 自动测试

### 命令

```sh
./test.sh               # 默认：不访问物理光驱
./test.sh --with-drive  # 额外执行一次非独占的 C 探测桥（不要在刻录时运行）
```

`test.sh` 用 `clang` 编译 `SCSIEngine.o`，再用 `swiftc -DTESTING` 编译 `Model.swift`、`Tests.swift`，在临时目录里生成测试镜像。测试不使用第三方测试框架，也不依赖网络。

### 覆盖清单

| 项目 | 断言 |
| --- | --- |
| 卷标清洗 `sanitizeVolumeLabel` | 去除首尾空白、`/` 与 `:` 替换为 `_`、空值回退、31 字符截断。 |
| 四种镜像参数 `ImageFormat.hdiutilArgs` | 纯 UDF 1.50、纯 UDF 2.01、UDF + ISO9660、ISO9660 + Joliet 的参数分别包含正确的 `hdiutil` 标志。 |
| `parseSHA256SUMS` | 跳过注释、解析 64 位哈希、支持 `*` 前缀与 `./` 前缀、跳过无效行。 |
| 格式辅助函数 | `formatGiB(1 GiB)`、`formatDuration` 的时分秒格式。 |
| 4 种格式的卷标往返 | 分别用 `hdiutil makehybrid` 生成纯 UDF 1.50、纯 UDF 2.01、UDF + ISO9660 混合、ISO9660 + Joliet；读取初始卷标；改成英文 `MUSIC_BD_2026`；再改成中文 `音乐归档盘2026`；每次写后重新读回并断言。 |
| 改写后大小 | 上述 4 种格式在英文与中文改写后，镜像总字节数与原图一致。 |
| 真实挂载 | 4 种格式的中文卷标改写后，用 `hdiutil attach -readonly -nobrowse` 挂载；要求能取到 `mount-point`（取不到即失败），挂载卷名等于中文卷标，并读取两个文件断言内容未变。 |
| 卷标边界（UDF 1.50） | 30 个 Latin 字符被接受；15 个 UTF-16 码元（15 个汉字）被接受；31 个 Latin / 16 个汉字被拒绝。 |
| C 探测桥（可选） | `--with-drive` 时调用一次 `sl_probe_drive`，打印发现结果；默认跳过。 |

### 最近一次记录

2026-12-24，在 **Apple Silicon arm64、macOS 27.0** 上从公开快照运行：

```text
ISO label roundtrip OK: 纯 UDF 1.50 (1103872 B)
ISO label boundaries OK: 30 Latin accepted, 15 UTF-16 units accepted, 31/16 rejected
ISO label roundtrip OK: 纯 UDF 2.01 (1103872 B)
ISO label roundtrip OK: UDF + ISO9660 混合 (1103872 B)
ISO label roundtrip OK: ISO9660 + Joliet (921600 B)
Drive probe skipped (pass --with-drive to query the connected optical drive).
SnowLeopard v1.2 unit tests ALL OK
```

`hdiutil` 在 macOS 27 上会打印 `attach` / `detach` 的弃用提示，这属于系统工具的提示，不代表测试失败。

**注意**：这些是小型测试镜像（约 0.9–1.1 MB）；它证明的是实现能处理常见 `hdiutil` 布局，不代表 100 GB 镜像、所有 UDF 生成器或所有盘片都能以同样方式处理。

## 构建与签名检查

```sh
./build.sh -O
codesign --verify --deep --strict build/雪豹.app
/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' build/雪豹.app/Contents/Info.plist
```

本次记录：

- `./build.sh -O` 成功，生成 `build/雪豹.app`。
- 目标架构为 **arm64-apple-macosx14.0**（thin arm64，非 universal）；`LSMinimumSystemVersion` 为 `14.0`。
- 版本为 **1.2**（build 3）；`LICENSE.txt` 已随应用资源复制。
- 签名为 **ad-hoc**（`Signature=adhoc`，无 TeamIdentifier，无 entitlements）；**未经 Apple 公证**，`spctl` 评估会被拒绝。首次打开请核对 Release 校验值并参考 [Apple 的安全说明](https://support.apple.com/zh-cn/102445)。

## 实机验证与已知边界

自动测试**不发送任何写入 / 擦除命令**。仓库内能追溯的实机记录只有：

- 光驱：`HL-DT-ST BD-RE BP55EB40`，固件 `1.01`。
- 环境：Apple Silicon、macOS 27.0。
- 100 GB 三层 BD-R XL 的一次首次写入遇到首簇写入超时；后续用仓库之外的临时恢复程序续刻。**这不是完整的 100 GB 验收，也不是本仓库内置的续刻功能。**

以下项目没有自动测试覆盖，也没有完整的实机验收记录：

- 真实介质上的刻录、封盘、校验、擦除 / 格式化；
- 50 GB / 100 GB 大容量介质的完整写入与校验；
- 中断后重试、断电 / 拔线、失败路径、多会话；
- 非 `hdiutil` 生成的 UDF 布局、日文卷标、100 GB 镜像上的卷标改写；
- 其它光驱 / 固件 / 盘片型号；USB 转接器与供电组合；
- 4 GB 以上单文件、超长 Unicode 文件名、跨 macOS / Windows / Linux 读取；
- CD 音频轨写入、DVD-RAM、蓝光菜单 / 加密。

详细原因与使用限制见 [README 的实测范围与已知边界](../README.md#实测范围与已知边界)和 [ARCHITECTURE.md](ARCHITECTURE.md)。

## 手动实机验证建议

如果你愿意帮助扩充实机记录，建议从一个**可丢弃**的盘开始：

1. 退出其它可能占用光驱的程序；将光驱直接连接到电脑或独立供电的雷雳坞。
2. 先用「更多功能 → 不封盘写入压测」做一小段写入与读回；确认光驱、线缆和盘片稳定。
3. 选一个**小**文件夹或 `.iso`（例如 100–500 MiB），用 2×、流式直写、封盘、刻后双重校验，执行一次完整刻录。
4. 记录：macOS 与硬件型号、光驱型号 / 固件、介质类型 / 容量 / Media ID（若可读）、连接方式、写入速度、是否通过校验，以及任何重试 / 错误。
5. 用 `SHA256SUMS.txt` 或再次挂载核对文件。提交 issue 前，请删除日志中的个人路径、文件夹名、卷标与哈希。

**不要在其它刻录任务仍在运行时做这些测试。** 100 GB 介质请先等后续修复版本，或在完全可丢弃的盘上测试。
