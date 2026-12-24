// Interface.swift — SnowLeopard (雪豹) v1.2 ultra-clean pure-Chinese native macOS Blu-ray burner, ISO maker & toolkit
import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct LeftStage: View {
    @ObservedObject var c: BurnerController
    @Environment(\.openWindow) private var openWindow

    private var usedFrac: Double {
        guard c.drive.totalBlocks > 0 else { return 0 }
        return Double(c.drive.usedBlocks) / Double(c.drive.totalBlocks)
    }

    private var pendingFrac: Double {
        guard c.drive.totalBytes > 0, c.source != .none else { return 0 }
        return min(1.0 - usedFrac, Double(c.source.estimatedBytes) / Double(c.drive.totalBytes))
    }

    private var discStatusColor: Color {
        if !c.drive.found { return .coralErr }
        if !c.drive.hasMedia { return .steel }
        if c.drive.isRewritable { return .amberWarn }
        switch c.drive.discStatus {
        case 0: return .mintOk
        case 1: return .glacier
        case 2: return .laser
        default: return .steel
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            // Top brand bar
            HStack(spacing: 11) {
                Button { openWindow(id: "about") } label: {
                    Image(nsImage: appLogoImage)
                        .resizable()
                        .interpolation(.none)
                        .frame(width: 40, height: 40)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.glacier.opacity(0.25), lineWidth: 0.8))
                }
                .buttonStyle(.plain)
                .help("关于雪豹")

                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 7) {
                        Text("雪豹")
                            .font(.custom("Songti SC Bold", size: 23))
                            .tracking(2)
                            .foregroundStyle(Color.frost)
                        Text("1.2")
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                            .foregroundStyle(Color.glacier)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Color.glacier.opacity(0.14), in: Capsule())
                    }
                    Text("蓝光底层刻录与校验工作台")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(Color.steel.opacity(0.85))
                }

                Spacer()

                CyberIconButton(icon: "arrow.clockwise", hint: "刷新光驱与盘片状态（⌘R）") {
                    c.refreshAll()
                }
                .keyboardShortcut("r")
                .disabled(c.busy || c.scanning)

                CyberIconButton(icon: "eject.fill", hint: "推出光盘") {
                    c.ejectDisc()
                }
                .disabled(c.busy || c.scanning || !c.drive.found)
            }
            .padding(.horizontal, 22)
            .padding(.top, 16)

            Spacer(minLength: 10)

            // Centerpiece 405nm Blu-ray disc visualization
            BluRayDiscStage(
                active: c.busy,
                phase: c.phase,
                progress: c.progress,
                usedFraction: usedFrac,
                pendingFraction: pendingFrac,
                hasMedia: c.drive.hasMedia
            )
            .frame(maxWidth: 264, maxHeight: 264)
            .padding(.horizontal, 34)

            Spacer(minLength: 10)

            // Drive & media telemetry
            VStack(spacing: 8) {
                Text(c.drive.driveTitle)
                    .font(.system(size: 13.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(Color.frost)
                    .lineLimit(1)
                    .truncationMode(.middle)

                HStack(spacing: 7) {
                    PillBadge(
                        text: c.drive.profileName,
                        color: c.drive.hasMedia ? .glacier : .steel,
                        icon: "opticaldisc"
                    )
                    PillBadge(text: c.drive.statusText, color: discStatusColor)
                }

                HStack(spacing: 6) {
                    Circle()
                        .fill(c.topology.isHealthy ? Color.mintOk : Color.amberWarn)
                        .frame(width: 6, height: 6)
                    Text(c.topology.summary)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Color.steel)
                    if !c.topology.detail.isEmpty {
                        Text("· " + c.topology.detail)
                            .font(.system(size: 10.5))
                            .foregroundStyle(Color.steel.opacity(0.75))
                            .lineLimit(1)
                    }
                }
                .padding(.top, 1)
            }
            .padding(.horizontal, 20)

            // Bottom telemetry / live progress card
            GlassCard(padding: 13) {
                if c.busy {
                    VStack(alignment: .leading, spacing: 7) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(c.phaseLabel)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(Color.glacier)
                                .lineLimit(1)
                            Spacer()
                            Text(String(format: "%.1f%%", c.progress * 100))
                                .font(.system(size: 12, weight: .bold, design: .monospaced))
                                .foregroundStyle(Color.frost)
                        }

                        ProgressView(value: c.progress)
                            .tint(c.phase == "verify" || c.phase == "readback" ? Color.mintOk : Color.glacier)

                        HStack(alignment: .lastTextBaseline, spacing: 10) {
                            Text(String(format: "%.2f MB/s", c.curMBps > 0 ? c.curMBps : c.avgMBps))
                                .font(.system(size: 19, weight: .bold, design: .monospaced))
                                .foregroundStyle(Color.frost)
                            if c.curSpeedX > 0.05 {
                                Text(String(format: "%.2fx", c.curSpeedX))
                                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(Color.glacier)
                            }
                            Spacer()
                            Text("已用时 \(formatDuration(c.elapsedSec))")
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(Color.steel)
                        }

                        SpeedSparkline(
                            samples: c.speedSamples,
                            tint: (c.phase == "verify" || c.phase == "readback") ? .mintOk : .glacier
                        )

                        HStack {
                            Text("\(formatBytes(c.bytesDone)) / \(formatBytes(c.bytesTotal))")
                            Spacer()
                            Text("错误 \(c.errorCount) · 重试 \(c.lwipRetries)")
                                .foregroundStyle(c.errorCount > 0 ? Color.coralErr : Color.mintOk)
                        }
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(Color.steel)
                    }
                } else {
                    VStack(spacing: 9) {
                        HStack {
                            telemetryStat("盘片总容", c.drive.totalBytes > 0 ? formatGiB(c.drive.totalBytes) : "--")
                            Spacer()
                            telemetryStat("已写空间", c.drive.totalBytes > 0 ? formatGiB(c.drive.usedBytes) : "--")
                            Spacer()
                            telemetryStat("剩余可写", c.drive.canWrite ? formatGiB(c.drive.freeBytes) : "0.00 GiB",
                                          accent: c.drive.canWrite ? .mintOk : .steel)
                        }

                        // Sleek mini disc bar
                        GeometryReader { geo in
                            let w = geo.size.width
                            ZStack(alignment: .leading) {
                                Capsule().fill(Color.white.opacity(0.08))
                                Capsule()
                                    .fill(LinearGradient(colors: [.laser, .electricBlue], startPoint: .leading, endPoint: .trailing))
                                    .frame(width: max(0, w * usedFrac))
                                if pendingFrac > 0 {
                                    Capsule()
                                        .fill(Color.glacier)
                                        .frame(width: max(4, w * pendingFrac))
                                        .offset(x: w * usedFrac)
                                }
                            }
                        }
                        .frame(height: 5)

                        HStack(spacing: 6) {
                            Image(systemName: "bolt.shield.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(Color.glacier)
                            Text("原生底层直通 · 绕开系统刻录框架 · 当前方案「\(c.activePresetName)」")
                                .font(.system(size: 10.5))
                                .foregroundStyle(Color.steel)
                                .lineLimit(1)
                            Spacer()
                        }
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 14)
            .padding(.bottom, 20)
        }
        .background(AlpineBackdrop())
        .background(
            RadialGradient(
                colors: [Color(0x142544), Color(0x0A1222), Color.voidInk],
                center: UnitPoint(x: 0.48, y: 0.34),
                startRadius: 10,
                endRadius: 380
            )
        )
    }

    private func telemetryStat(_ label: String, _ value: String, accent: Color = .frost) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.system(size: 10))
                .foregroundStyle(Color.steel)
            Text(value)
                .font(.system(size: 13.5, weight: .semibold, design: .monospaced))
                .foregroundStyle(accent)
        }
    }
}

struct RightDeck: View {
    @ObservedObject var c: BurnerController
    @State private var dropTargeted = false
    @State private var isoDropTargeted = false

    var body: some View {
        VStack(spacing: 0) {
            // Sleek floating segmented navigation rail (5 pure-Chinese tabs)
            HStack(spacing: 6) {
                HStack(spacing: 4) {
                    ForEach(AppTab.allCases) { t in
                        let selected = c.tab == t
                        Button {
                            withAnimation(.easeOut(duration: 0.16)) { c.tab = t }
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: t.icon)
                                    .font(.system(size: 11.5, weight: .semibold))
                                Text(t.shortTitle)
                                    .font(.system(size: 12.5, weight: selected ? .semibold : .medium))
                                if t == .logs && !c.logs.isEmpty {
                                    Text("\(c.logs.count)")
                                        .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                                        .padding(.horizontal, 4.5)
                                        .padding(.vertical, 1)
                                        .background(
                                            selected ? Color.voidInk.opacity(0.22) : Color.white.opacity(0.09),
                                            in: Capsule()
                                        )
                                }
                            }
                            .foregroundStyle(selected ? Color.voidInk : Color.steel)
                            .padding(.horizontal, 11)
                            .frame(height: 31)
                            .background(
                                selected
                                    ? AnyShapeStyle(LinearGradient(colors: [.glacier, .electricBlue], startPoint: .leading, endPoint: .trailing))
                                    : AnyShapeStyle(Color.clear),
                                in: RoundedRectangle(cornerRadius: 8)
                            )
                            .shadow(color: selected ? Color.glacier.opacity(0.28) : .clear, radius: 6, y: 1)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(3)
                .background(Color.voidInk.opacity(0.72), in: RoundedRectangle(cornerRadius: 11))
                .overlay(RoundedRectangle(cornerRadius: 11).stroke(Color.hairline, lineWidth: 0.8))

                Spacer()
                if c.scanning {
                    ProgressView().controlSize(.small)
                }
            }
            .padding(.horizontal, 22)
            .padding(.top, 15)
            .padding(.bottom, 12)

            Divider().overlay(Color.hairline)

            switch c.tab {
            case .burn: burnTab
            case .makeISO: makeISOTab
            case .inspect: inspectTab
            case .more: moreTab
            case .logs: logsTab
            }
        }
        .background(
            LinearGradient(colors: [Color.deepPanel, Color(0x070C17)], startPoint: .top, endPoint: .bottom)
        )
    }

    // MARK: - Tab 1: 刻录光盘 (Zero-scroll refined layout!)

    var burnTab: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if let out = c.outcome {
                        outcomeBanner(out)
                    }

                    // 01 Source dropzone
                    VStack(alignment: .leading, spacing: 7) {
                        HStack {
                            sectionHeader("01", "选择刻录内容", "拖入文件夹自动封镜像，或直接拖入已有 .iso")
                            Spacer()
                            if c.source != .none {
                                Button("更多格式…") { c.tab = .more }
                                    .font(.system(size: 11))
                                    .foregroundStyle(Color.glacier)
                                    .buttonStyle(.plain)
                            }
                        }
                        sourceDropZone
                    }

                    // 02 Compact 2-column high-efficiency control grid
                    VStack(alignment: .leading, spacing: 7) {
                        HStack {
                            sectionHeader("02", "刻录与校验策略", "默认采用 2x · 流式直写 · 封盘 · 双重校验")
                            Spacer()
                            Menu {
                                Button("冷备份满盘（2x · 封盘 · 双重校验）") { c.applyPreset("冷备份满盘") }
                                Button("雪莲无损音乐盘（2x · 自动建索引与哈希）") { c.applyPreset("雪莲无损音乐盘") }
                                Button("高速数据盘（6x · 封盘 · 双重校验）") { c.applyPreset("高速数据盘") }
                                Button("多会话追加（2x · 不封盘 · 保留余量）") { c.applyPreset("多会话追加") }
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: "sparkles").font(.system(size: 10))
                                    Text("快捷方案：\(c.activePresetName)")
                                        .font(.system(size: 11, weight: .medium))
                                    Image(systemName: "chevron.down").font(.system(size: 9))
                                }
                                .foregroundStyle(Color.glacier)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .background(Color.glacier.opacity(0.11), in: Capsule())
                                .overlay(Capsule().stroke(Color.glacier.opacity(0.28), lineWidth: 0.7))
                            }
                            .menuStyle(.borderlessButton)
                            .fixedSize()
                        }

                        GlassCard(padding: 13) {
                            VStack(spacing: 11) {
                                // Row 1: Speed + Protocol
                                HStack(alignment: .center, spacing: 14) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("写入倍速")
                                            .font(.system(size: 12.5, weight: .semibold))
                                            .foregroundStyle(Color.frost)
                                        Text("归档冷备份强烈建议 2x")
                                            .font(.system(size: 10.5))
                                            .foregroundStyle(Color.steel)
                                    }
                                    Spacer()
                                    HStack(spacing: 6) {
                                        speedChip(2, tag: "推荐归档")
                                        speedChip(4, tag: "均衡")
                                        speedChip(6, tag: "全速")
                                    }
                                }

                                Divider().overlay(Color.hairline)

                                // Row 2: Write protocol
                                HStack(alignment: .center) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("写入模式")
                                            .font(.system(size: 12.5, weight: .semibold))
                                            .foregroundStyle(Color.frost)
                                        Text("流式直写关闭蓝光硬件缺陷管理，减少写入停顿")
                                            .font(.system(size: 10.5))
                                            .foregroundStyle(Color.steel)
                                    }
                                    Spacer()
                                    HStack(spacing: 4) {
                                        modePill("流式直写", active: c.useStreamW12) { c.useStreamW12 = true }
                                        modePill("标准兼容", active: !c.useStreamW12) { c.useStreamW12 = false }
                                    }
                                    .padding(2.5)
                                    .background(Color.voidInk.opacity(0.7), in: RoundedRectangle(cornerRadius: 8))
                                }

                                Divider().overlay(Color.hairline)

                                // Row 3: Finalize switch
                                switchRow(
                                    title: "刻录后封盘为只读光盘",
                                    subtitle: "正式满盘归档推荐开启；关闭则可保留剩余空间继续追加",
                                    isOn: $c.finalizeDisc,
                                    tint: .glacier
                                )

                                if !c.finalizeDisc {
                                    Toggle("仅关闭当前会话使系统可读（同时保留可追加状态）", isOn: $c.closeSessionOnly)
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(Color.steel)
                                        .toggleStyle(.checkbox)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }

                                // Row 4: Verify switch
                                switchRow(
                                    title: "刻后双重校验（硬件扫描 + 镜像回读核验）",
                                    subtitle: "先做硬件校验扫描，再回读镜像比对 SHA-256，发现静默读错",
                                    isOn: $c.verifyAfter,
                                    tint: .mintOk
                                )

                                if case .folder = c.source {
                                    Divider().overlay(Color.hairline)
                                    HStack(spacing: 14) {
                                        Toggle("自动生成 SHA256SUMS.txt", isOn: $c.generateSHA256)
                                        Toggle("生成雪莲音乐索引", isOn: $c.generateSnowLotusIndex)
                                        Toggle("保留临时镜像", isOn: $c.keepTempISO)
                                        Spacer()
                                    }
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(Color.frost.opacity(0.9))
                                    .toggleStyle(.checkbox)
                                }
                            }
                        }
                    }

                    // Helpful non-intrusive appendable disc tip
                    if c.drive.hasMedia && c.drive.discStatus == 1 && c.drive.activeNwa > 0 {
                        HStack(spacing: 8) {
                            Image(systemName: "info.circle.fill").foregroundStyle(Color.amberWarn)
                            Text("当前为可追加多会话盘（第 \(c.drive.activeTrackNo) 轨可追加 \(formatGiB(c.drive.freeBytes))）。正式满盘归档请换全新空白盘；若要对残盘压测可切到「盘片体检」。")
                                .font(.system(size: 11))
                                .foregroundStyle(Color.amberWarn.opacity(0.92))
                        }
                        .padding(10)
                        .background(Color.amberWarn.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.amberWarn.opacity(0.25), lineWidth: 0.7))
                    }
                }
                .padding(.horizontal, 22)
                .padding(.vertical, 16)
            }
            .disabled(c.busy)

            // Sticky bottom action bar
            Divider().overlay(Color.hairline)
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 3) {
                    if c.sourceExceedsDisc {
                        Text("容量超出光盘剩余空间")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(Color.coralErr)
                        Text("需要 \(formatGiB(c.source.estimatedBytes))，当前盘片仅剩 \(formatGiB(c.drive.freeBytes))")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(Color.steel)
                    } else if c.source != .none && c.drive.canWrite {
                        let estWriteSec = Double(c.source.estimatedBytes) / 1_048_576.0 / (Double(c.speedX) * 4.287)
                        let estTotal = c.verifyAfter ? estWriteSec * 1.65 : estWriteSec
                        Text("预计耗时约 \(formatDuration(max(20, estTotal))) · \(c.speedX)x\(c.verifyAfter ? " + 双重校验" : "")")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(Color.frost)
                        Text("格式 \(c.imageFormat.rawValue) · \(c.finalizeDisc ? "刻后永久封盘" : "刻后不封盘")")
                            .font(.system(size: 11))
                            .foregroundStyle(Color.steel)
                    } else {
                        Text(c.drive.canWrite ? "拖入文件夹或镜像文件即可开刻" : c.drive.statusText)
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(Color.steel)
                        Text("底层 SCSI 阶段自动防休眠 · 独立锁定光驱 · 脱离终端与 AI")
                            .font(.system(size: 11))
                            .foregroundStyle(Color.steel.opacity(0.72))
                    }
                }

                Spacer()

                if c.busy {
                    Button { c.cancelOperation() } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "stop.circle.fill")
                            Text("安全中止")
                        }
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 18)
                        .frame(height: 40)
                        .background(Color.coralErr, in: RoundedRectangle(cornerRadius: 10))
                    }
                    .buttonStyle(.plain)
                } else {
                    Button { c.showConfirmBurn = true } label: {
                        HStack(spacing: 7) {
                            Image(systemName: "flame.fill")
                            Text(c.verifyAfter ? "开始刻录并校验" : "开始刻录")
                        }
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(c.canStartBurn ? Color.voidInk : Color.steel)
                        .padding(.horizontal, 22)
                        .frame(height: 42)
                        .background(
                            c.canStartBurn
                                ? AnyShapeStyle(LinearGradient(colors: [.glacier, .electricBlue, .laser], startPoint: .leading, endPoint: .trailing))
                                : AnyShapeStyle(Color.white.opacity(0.075)),
                            in: RoundedRectangle(cornerRadius: 11)
                        )
                        .shadow(color: c.canStartBurn ? Color.glacier.opacity(0.35) : .clear, radius: 12, y: 3)
                    }
                    .buttonStyle(.plain)
                    .disabled(!c.canStartBurn)
                }
            }
            .padding(.horizontal, 22)
            .frame(height: 74)
            .background(Color.voidInk.opacity(0.55))
        }
    }

    // MARK: - Tab 2: 制作镜像 (Folder -> ISO + Disc -> ISO)

    var makeISOTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let out = c.outcome {
                    outcomeBanner(out)
                }

                // Part 1: Folder -> ISO
                sectionHeader("01", "文件夹打包为标准光盘镜像（.iso）", "不消耗光盘，可随时传给其他设备或留档复刻")
                GlassCard {
                    VStack(alignment: .leading, spacing: 12) {
                        if let dir = c.isoSourceFolder {
                            HStack(spacing: 11) {
                                ZStack {
                                    RoundedRectangle(cornerRadius: 9)
                                        .fill(Color.glacier.opacity(0.14))
                                        .frame(width: 40, height: 40)
                                    Image(systemName: "folder.fill")
                                        .font(.system(size: 18))
                                        .foregroundStyle(Color.glacier)
                                }
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(dir.lastPathComponent)
                                        .font(.system(size: 13.5, weight: .semibold))
                                        .foregroundStyle(Color.frost)
                                    Text("\(c.isoFolderFiles) 个文件 · 共 \(formatBytes(c.isoFolderBytes))")
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundStyle(Color.steel)
                                }
                                Spacer()
                                Button("更换文件夹…") { c.pickISOFolderSource() }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                            }
                        } else {
                            VStack(spacing: 8) {
                                Image(systemName: "folder.badge.plus")
                                    .font(.system(size: 24, weight: .light))
                                    .foregroundStyle(isoDropTargeted ? Color.glacier : Color.steel)
                                Text("将需要制作镜像的文件夹拖到这里")
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(Color.frost)
                                primarySmallButton("选择源文件夹…") { c.pickISOFolderSource() }
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(
                                RoundedRectangle(cornerRadius: 9)
                                    .strokeBorder(isoDropTargeted ? Color.glacier : Color.steel.opacity(0.30), style: StrokeStyle(lineWidth: 1.2, dash: [6, 5]))
                            )
                        }

                        Divider().overlay(Color.hairline)

                        // Format grid (4 clean cards)
                        VStack(alignment: .leading, spacing: 6) {
                            Text("镜像文件系统格式")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(Color.frost)
                            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                                ForEach(ImageFormat.allCases) { fmt in
                                    let active = c.imageFormat == fmt
                                    Button { c.imageFormat = fmt } label: {
                                        VStack(alignment: .leading, spacing: 3) {
                                            HStack {
                                                Text(fmt.rawValue)
                                                    .font(.system(size: 12, weight: .bold))
                                                    .foregroundStyle(active ? Color.glacier : Color.frost)
                                                Spacer()
                                                Text(fmt.shortTag)
                                                    .font(.system(size: 9.5, weight: .medium))
                                                    .foregroundStyle(active ? Color.voidInk : Color.steel)
                                                    .padding(.horizontal, 6)
                                                    .padding(.vertical, 1.5)
                                                    .background(active ? Color.glacier : Color.white.opacity(0.08), in: Capsule())
                                            }
                                            Text(fmt.subtitle)
                                                .font(.system(size: 10))
                                                .foregroundStyle(Color.steel)
                                                .lineLimit(2)
                                                .multilineTextAlignment(.leading)
                                        }
                                        .padding(9)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .background(active ? Color.glacier.opacity(0.11) : Color.voidInk.opacity(0.45), in: RoundedRectangle(cornerRadius: 9))
                                        .overlay(RoundedRectangle(cornerRadius: 9).stroke(active ? Color.glacier.opacity(0.55) : Color.hairline, lineWidth: 0.9))
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }

                        // Volume label + checkboxes
                        HStack(spacing: 8) {
                            Text("光盘卷标")
                                .font(.system(size: 12))
                                .foregroundStyle(Color.steel)
                            TextField("例如 BACKUP_D01", text: $c.isoVolumeLabel)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 12, design: .monospaced))
                        }

                        VStack(alignment: .leading, spacing: 6) {
                            Toggle("剔除 .DS_Store / ._* 等隐藏文件（APFS 上使用零空间克隆）", isOn: $c.stripAppleJunk)
                            Toggle("自动生成根目录 SHA256SUMS.txt 校验清单", isOn: $c.generateSHA256)
                            Toggle("生成雪莲 v1.2 数据音乐盘索引 snowlotus-index.json", isOn: $c.generateSnowLotusIndex)
                        }
                        .font(.system(size: 11.5))
                        .toggleStyle(.checkbox)

                        HStack {
                            Spacer()
                            Button { c.createStandaloneISO() } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: "doc.badge.gearshape.fill")
                                    Text("开始制作镜像并计算哈希…")
                                }
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(c.isoSourceFolder != nil && !c.busy ? Color.voidInk : Color.steel)
                                .padding(.horizontal, 18)
                                .frame(height: 36)
                                .background(
                                    c.isoSourceFolder != nil && !c.busy
                                        ? AnyShapeStyle(LinearGradient(colors: [.glacier, .electricBlue], startPoint: .leading, endPoint: .trailing))
                                        : AnyShapeStyle(Color.white.opacity(0.08)),
                                    in: RoundedRectangle(cornerRadius: 9)
                                )
                            }
                            .buttonStyle(.plain)
                            .disabled(c.isoSourceFolder == nil || c.busy)
                        }
                    }
                }
                .onDrop(of: [.fileURL], isTargeted: $isoDropTargeted) { providers in
                    guard let item = providers.first else { return false }
                    item.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { data, _ in
                        if let d = data as? Data, let u = URL(dataRepresentation: d, relativeTo: nil) {
                            DispatchQueue.main.async { c.loadISOFolder(u) }
                        }
                    }
                    return true
                }

                // Part 2: Disc -> ISO ripper
                sectionHeader("02", "从当前光盘提取为镜像（首个数据轨）", "原生逐扇区直读导出 .iso 并计算 SHA-256")
                GlassCard {
                    HStack(spacing: 12) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 9)
                                .fill(Color.laser.opacity(0.16))
                                .frame(width: 40, height: 40)
                            Image(systemName: "arrow.up.doc.on.clipboard")
                                .font(.system(size: 17))
                                .foregroundStyle(Color.laser)
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(c.drive.hasMedia ? "当前盘片：\(c.drive.profileName)（已写 \(formatGiB(c.drive.usedBytes))）" : "请先放入已有数据的光盘")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(Color.frost)
                            Text("按首个非空白数据轨逐扇区导出 .iso 并计算 SHA-256；多轨 / 多会话盘不是整盘备份")
                                .font(.system(size: 11))
                                .foregroundStyle(Color.steel)
                        }
                        Spacer()
                        Button("提取为 .iso…") { c.ripDiscToISO() }
                            .buttonStyle(.borderedProminent)
                            .tint(.laser)
                            .disabled(c.busy || !c.drive.hasMedia || c.drive.usedBlocks == 0)
                    }
                }
            }
            .padding(22)
        }
    }

    // MARK: - Tab 3: 盘片体检

    var inspectTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let out = c.outcome {
                    outcomeBanner(out)
                }

                // 1. Mounted Disc SHA256SUMS.txt Verifier
                sectionHeader("01", "光盘文件级 SHA-256 一键核验", "验证已刻录归档盘的根目录 SHA256SUMS.txt")
                GlassCard {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(c.mountedDiscURL.map { "已挂载光盘卷：\($0.lastPathComponent)" } ?? "未检测到已挂载光盘卷")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(Color.frost)
                                Text(c.mountedDiscURL?.path ?? "也可手动选择任意含 SHA256SUMS.txt 的目录")
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(Color.steel)
                            }
                            Spacer()
                            if let u = c.mountedDiscURL {
                                Button("一键核验") { c.verifyMountedSHA256Sums(at: u) }
                                    .buttonStyle(.borderedProminent)
                                    .tint(.mintOk)
                                    .disabled(c.busy)
                            }
                            Button("选择卷…") { c.verifyMountedSHA256Sums(at: nil) }
                                .buttonStyle(.bordered)
                                .disabled(c.busy)
                        }

                        if let rep = c.shaReport {
                            Divider().overlay(Color.hairline)
                            HStack {
                                Image(systemName: rep.failedFiles.isEmpty ? "checkmark.seal.fill" : "xmark.octagon.fill")
                                    .foregroundStyle(rep.failedFiles.isEmpty ? Color.mintOk : Color.coralErr)
                                Text("\(rep.volumeName)：\(rep.okCount) / \(rep.totalFiles) 项全部通过（耗时 \(formatDuration(rep.elapsedSec))）")
                                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(rep.failedFiles.isEmpty ? Color.mintOk : Color.coralErr)
                            }
                            if !rep.failedFiles.isEmpty {
                                ForEach(rep.failedFiles.prefix(8), id: \.self) { f in
                                    Text("• " + f)
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundStyle(Color.coralErr)
                                }
                            }
                        }
                    }
                }

                // 2. MMC Track & Session table (Pure Chinese badges)
                sectionHeader("02", "盘片轨道与会话结构", "可对任意已写轨道发起硬件光头纠错扫描与全量回读")
                GlassCard {
                    if c.drive.tracks.isEmpty {
                        Text(c.drive.hasMedia ? "未读取到轨道信息。" : "放入光盘后自动展示轨道与剩余扇区。")
                            .font(.system(size: 12))
                            .foregroundStyle(Color.steel)
                            .frame(maxWidth: .infinity, alignment: .center)
                            .padding(.vertical, 14)
                    } else {
                        VStack(spacing: 7) {
                            ForEach(c.drive.tracks) { t in
                                HStack(spacing: 10) {
                                    Text("轨\(t.trackNo)/会\(t.sessionNo)")
                                        .font(.system(size: 11.5, weight: .bold, design: .monospaced))
                                        .foregroundStyle(Color.glacier)
                                        .frame(width: 56, alignment: .leading)
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text("起点 0x\(String(t.startAddr, radix: 16).uppercased()) · 容量 \(String(format: "%.2f", t.sizeGiB)) GiB · 剩余 \(String(format: "%.2f", t.freeGiB)) GiB")
                                            .font(.system(size: 11, design: .monospaced))
                                            .foregroundStyle(Color.frost)
                                        HStack(spacing: 6) {
                                            if t.blank { PillBadge(text: "空白可写", color: .mintOk) }
                                            if t.nwaValid { PillBadge(text: "可追加 0x\(String(t.nwa, radix: 16).uppercased())", color: .glacier) }
                                            if t.damage { PillBadge(text: "轨道异常", color: .coralErr) }
                                            if !t.blank && !t.nwaValid { PillBadge(text: "已封轨", color: .laser) }
                                        }
                                    }
                                    Spacer()
                                    if !t.blank {
                                        Button("健康扫描") { c.startRawVerify(track: t) }
                                            .buttonStyle(.bordered)
                                            .controlSize(.small)
                                            .disabled(c.busy)
                                    }
                                }
                                .padding(9)
                                .background(Color.voidInk.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
                            }
                        }
                    }
                }

                // 3. Appendable disc stress test
                sectionHeader("03", "不封盘写入压测", "用一小段不封盘写入检验介质状态；按 64 KiB 蓝光簇写入")
                GlassCard {
                    HStack(spacing: 12) {
                        Picker("容量", selection: $c.testMiB) {
                            Text("128 MiB").tag(128)
                            Text("512 MiB").tag(512)
                            Text("1 GiB").tag(1024)
                        }
                        .frame(width: 135)

                        Picker("速度", selection: $c.testSpeedX) {
                            Text("2x").tag(2)
                            Text("6x").tag(6)
                        }
                        .frame(width: 100)

                        Toggle("流式直写", isOn: $c.testStreamW12)
                            .toggleStyle(.checkbox)

                        Spacer()

                        Button("开始压测") { c.startWriteTest() }
                            .buttonStyle(.borderedProminent)
                            .tint(.laser)
                            .disabled(c.busy || !c.drive.canWrite)
                    }
                    .font(.system(size: 12))
                }
            }
            .padding(22)
        }
    }

    // MARK: - Tab 4: 更多功能 (Presets, Rewritable Erase/Format, Manual Close/Finalize, Advanced Write Formats)

    var moreTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let out = c.outcome {
                    outcomeBanner(out)
                }

                // 1. One-click workflow presets
                sectionHeader("01", "一键刻录场景方案", "联动写入格式、速度、校验清单与雪莲索引")
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                    presetCard("冷备份满盘", icon: "snowflake", color: .glacier,
                               desc: "2x 低速 · 纯 UDF 1.50 · 封盘只读 · 双重校验，面向长期冷归档")
                    presetCard("雪莲无损音乐盘", icon: "music.note.list", color: .mintOk,
                               desc: "自动生成 snowlotus-index.json 与 SHA256SUMS.txt，供雪莲 v1.2 索引数据音乐盘")
                    presetCard("高速数据盘", icon: "bolt.fill", color: .electricBlue,
                               desc: "6x 全速直写 · 封盘只读 · 双重校验，适合快速中转与常规备份")
                    presetCard("多会话追加", icon: "square.stack.3d.up.fill", color: .laser,
                               desc: "写完仅关闭会话不封盘，保留剩余空间以便日后继续追加刻录")
                }

                // 2. Rewritable Media Erase & Format (CD-RW / DVD±RW / BD-RE)
                sectionHeader("02", "可擦写光盘擦除与格式化", "专用于 CD-RW / DVD-RW / DVD+RW / BD-RE 反复擦写复用")
                GlassCard {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 10) {
                            Image(systemName: c.drive.isRewritable ? "arrow.triangle.2.circlepath.circle.fill" : "lock.circle.fill")
                                .font(.system(size: 22))
                                .foregroundStyle(c.drive.isRewritable ? Color.amberWarn : Color.steel)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(c.drive.isRewritable
                                    ? "检测到可擦写光盘（\(c.drive.profileName)），支持擦除与重格式化"
                                    : "当前盘片（\(c.drive.profileName)）为一次性介质，不可擦除")
                                    .font(.system(size: 12.5, weight: .semibold))
                                    .foregroundStyle(c.drive.isRewritable ? Color.frost : Color.steel)
                                Text("CD-RW / DVD-RW 使用 MMC BLANK；BD-RE / DVD+RW 使用 FORMAT UNIT。格式化类型与耗时由介质和光驱决定。")
                                    .font(.system(size: 11))
                                    .foregroundStyle(Color.steel)
                            }
                            Spacer()
                        }
                        HStack(spacing: 10) {
                            Button { c.pendingDanger = .eraseQuick } label: {
                                Label("擦除 / 格式化", systemImage: "eraser.fill")
                                    .font(.system(size: 12, weight: .semibold))
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(.amberWarn)
                            .disabled(c.busy || !c.drive.hasMedia || !c.drive.isRewritable)

                            Button { c.pendingDanger = .eraseFull } label: {
                                Label("完整格式化", systemImage: "trash.circle.fill")
                                    .font(.system(size: 12, weight: .medium))
                            }
                            .buttonStyle(.bordered)
                            .disabled(c.busy || !c.drive.hasMedia || !c.drive.isRewritable)
                            Spacer()
                        }
                    }
                }

                // 3. Manual Close Session / Finalize Rescue
                sectionHeader("03", "光盘封盘与多会话救援", "拯救中断未封盘的「幽灵挂载」光盘，或手动把追加盘封为只读")
                GlassCard {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("当其他刻录软件中途退出导致轨道未关闭、或需要把多会话可追加盘锁定为通用只读盘时，可直接下发底层封轨与封盘指令。")
                            .font(.system(size: 11.5))
                            .foregroundStyle(Color.steel)
                        HStack(spacing: 10) {
                            Button { c.pendingDanger = .closeSession } label: {
                                Label("关闭当前会话（保留可追加）", systemImage: "checkmark.circle")
                                    .font(.system(size: 12, weight: .medium))
                            }
                            .buttonStyle(.bordered)
                            .disabled(c.busy || !c.drive.hasMedia || c.drive.discStatus == 2)

                            Button { c.pendingDanger = .finalizeDisc } label: {
                                Label("永久封盘为只读", systemImage: "lock.shield.fill")
                                    .font(.system(size: 12, weight: .semibold))
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(.coralErr)
                            .disabled(c.busy || !c.drive.hasMedia || c.drive.discStatus == 2)
                            Spacer()
                        }
                    }
                }

                // 4. Advanced Image Format selector
                sectionHeader("04", "高级镜像文件系统与清理设置", "对「刻录光盘」和「制作镜像」同时生效")
                GlassCard {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("默认封装格式")
                                .font(.system(size: 12.5, weight: .medium))
                            Spacer()
                            Picker("", selection: $c.imageFormat) {
                                ForEach(ImageFormat.allCases) { f in
                                    Text(f.rawValue).tag(f)
                                }
                            }
                            .frame(width: 210)
                        }
                        Text(c.imageFormat.subtitle)
                            .font(.system(size: 11))
                            .foregroundStyle(Color.steel)
                        Divider().overlay(Color.hairline)
                        switchRow(
                            title: "封装前自动剔除 .DS_Store / ._* 隐藏文件",
                            subtitle: "在 APFS 卷上优先使用零空间克隆；默认清理 .DS_Store / ._* 等隐藏文件",
                            isOn: $c.stripAppleJunk,
                            tint: .glacier
                        )
                    }
                }
            }
            .padding(22)
        }
    }

    // MARK: - Tab 5: 底层日志

    var logsTab: some View {
        VStack(spacing: 0) {
            HStack {
                Text("实时底层指令与校验日志")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.frost)
                Spacer()
                Button("复制全部") {
                    let s = c.logs.map { "[\($0.time)] \($0.text)" }.joined(separator: "\n")
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(s, forType: .string)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                Button("导出日志…") { c.exportLogs() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                Button("清空") { c.logs.removeAll() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 12)

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        ForEach(c.logs) { item in
                            HStack(alignment: .top, spacing: 8) {
                                Text(item.time)
                                    .foregroundStyle(Color.steel.opacity(0.65))
                                Text(item.text)
                                    .foregroundStyle(logColor(item.level))
                                    .textSelection(.enabled)
                            }
                            .font(.system(size: 11.5, design: .monospaced))
                            .id(item.id)
                        }
                    }
                    .padding(16)
                }
                .background(Color.voidInk.opacity(0.8))
                .onChange(of: c.logs.count) { _, _ in
                    if let last = c.logs.last { proxy.scrollTo(last.id, anchor: .bottom) }
                }
            }
        }
    }

    // MARK: - Reusable Polished Components

    private var sourceDropZone: some View {
        GlassCard(padding: 13) {
            if c.source == .none {
                VStack(spacing: 9) {
                    Image(systemName: "arrow.down.doc.fill")
                        .font(.system(size: 24, weight: .light))
                        .foregroundStyle(dropTargeted ? Color.glacier : Color.steel)
                    Text("将文件夹或 .iso 镜像拖放到此处")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(Color.frost)
                    HStack(spacing: 10) {
                        primarySmallButton("选择文件夹…") { c.pickFolder() }
                        secondarySmallButton("选择 ISO 镜像…") { c.pickISO() }
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .background(
                    RoundedRectangle(cornerRadius: 9)
                        .strokeBorder(
                            dropTargeted ? Color.glacier : Color.steel.opacity(0.30),
                            style: StrokeStyle(lineWidth: 1.25, dash: [6, 5])
                        )
                )
            } else {
                VStack(alignment: .leading, spacing: 9) {
                    HStack(spacing: 11) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 9)
                                .fill(Color.glacier.opacity(0.14))
                                .frame(width: 40, height: 40)
                            Image(systemName: {
                                if case .folder = c.source { return "folder.fill" }
                                return "opticaldisc.fill"
                            }())
                            .font(.system(size: 18))
                            .foregroundStyle(Color.glacier)
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(c.source.displayName)
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(Color.frost)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            switch c.source {
                            case let .folder(_, cnt, bytes, _):
                                Text("文件夹 · \(cnt) 个文件 · 数据 \(formatBytes(bytes))（\(c.imageFormat.rawValue) 预估 \(formatBytes(c.source.estimatedBytes))）")
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(Color.steel)
                            case let .iso(_, bytes, _):
                                Text("光盘镜像 · \(formatBytes(bytes))（\((bytes + 2047) / 2048) 扇区）")
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(Color.steel)
                            case .none:
                                EmptyView()
                            }
                        }
                        Spacer()
                        Menu("更换") {
                            Button("选择文件夹…") { c.pickFolder() }
                            Button("选择 ISO 镜像…") { c.pickISO() }
                            Divider()
                            Button("清除") { c.source = .none }
                        }
                        .fixedSize()
                    }

                    if case .folder = c.source {
                        HStack(spacing: 8) {
                            Text("光盘卷标")
                                .font(.system(size: 11.5))
                                .foregroundStyle(Color.steel)
                            TextField("例如 MY_ARCHIVE_D01", text: $c.volumeLabel)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 12, design: .monospaced))
                        }
                    } else if case .iso = c.source {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 8) {
                                Text("光盘卷标")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(Color.steel)
                                TextField("例如 MUSIC_ARCHIVE_2026", text: $c.volumeLabel)
                                    .textFieldStyle(.roundedBorder)
                                    .font(.system(size: 12, design: .monospaced))
                                    .disabled(!c.isoLabelSupported || c.busy)
                                Button("应用到 ISO") { c.applyVolumeLabelToISO() }
                                    .fixedSize()
                                    .disabled(!c.isoLabelDirty || c.busy)
                            }
                            Text(c.isoLabelSupported
                                 ? (c.isoLabelDirty
                                    ? "待写入新卷标（点击「应用到 ISO」或在开刻时自动生效）；会原地修改该 .iso，请先保留副本，原 .sha256 也会失效。拉丁字符限 30、含中文/日文限 15 个 UTF-16 码元"
                                    : "已读取镜像当前卷标（\(c.isoLoadedLabel)）；可直接修改后点击「应用到 ISO」")
                                 : "未识别到可改写的 UDF / ISO9660 卷标描述符")
                                .font(.system(size: 10))
                                .foregroundStyle(c.isoLabelDirty ? Color.glacier : Color.steel.opacity(0.85))
                        }
                    }

                    if c.drive.freeBytes > 0 {
                        let ratio = min(1.0, Double(c.source.estimatedBytes) / Double(c.drive.freeBytes))
                        VStack(alignment: .leading, spacing: 4) {
                            GeometryReader { geo in
                                ZStack(alignment: .leading) {
                                    Capsule().fill(Color.white.opacity(0.08))
                                    Capsule()
                                        .fill(c.sourceExceedsDisc ? Color.coralErr : Color.glacier)
                                        .frame(width: max(6, geo.size.width * ratio))
                                }
                            }
                            .frame(height: 5.5)
                            HStack {
                                Text("占用剩余空间 \(String(format: "%.1f%%", Double(c.source.estimatedBytes) / Double(c.drive.freeBytes) * 100))")
                                Spacer()
                                Text("\(formatGiB(c.source.estimatedBytes)) / \(formatGiB(c.drive.freeBytes))")
                            }
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(c.sourceExceedsDisc ? Color.coralErr : Color.steel)
                        }
                    }
                }
            }
        }
        .onDrop(of: [.fileURL], isTargeted: $dropTargeted) { providers in
            guard let item = providers.first else { return false }
            item.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { data, _ in
                if let d = data as? Data, let u = URL(dataRepresentation: d, relativeTo: nil) {
                    DispatchQueue.main.async { c.loadSource(u) }
                }
            }
            return true
        }
    }

    private func primarySmallButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(Color.voidInk)
                .padding(.horizontal, 14)
                .frame(height: 30)
                .background(
                    LinearGradient(colors: [.glacier, .electricBlue], startPoint: .leading, endPoint: .trailing),
                    in: RoundedRectangle(cornerRadius: 8)
                )
        }
        .buttonStyle(.plain)
    }

    private func secondarySmallButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(Color.frost)
                .padding(.horizontal, 14)
                .frame(height: 30)
                .background(Color.white.opacity(0.075), in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.hairline, lineWidth: 0.7))
        }
        .buttonStyle(.plain)
    }

    private func modePill(_ title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11.5, weight: active ? .semibold : .medium))
                .foregroundStyle(active ? Color.voidInk : Color.steel)
                .padding(.horizontal, 11)
                .frame(height: 26)
                .background(active ? Color.glacier : Color.clear, in: RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
    }

    private func switchRow(title: String, subtitle: String, isOn: Binding<Bool>, tint: Color) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 1.5) {
                Text(title)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(Color.frost)
                Text(subtitle)
                    .font(.system(size: 10.5))
                    .foregroundStyle(Color.steel)
            }
            Spacer()
            Toggle("", isOn: isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .tint(tint)
        }
    }

    private func speedChip(_ x: Int, tag: String) -> some View {
        let supported = c.drive.writeSpeedsX.isEmpty || c.drive.writeSpeedsX.contains(x)
        let selected = c.speedX == x
        return Button { c.speedX = x } label: {
            VStack(spacing: 1) {
                Text("\(x)x")
                    .font(.system(size: 12.5, weight: .bold, design: .monospaced))
                Text(supported ? tag : "未报告")
                    .font(.system(size: 9))
            }
            .foregroundStyle(selected ? Color.voidInk : (supported ? Color.frost : Color.steel.opacity(0.45)))
            .frame(width: 64, height: 36)
            .background(
                selected
                    ? AnyShapeStyle(LinearGradient(colors: [.glacier, .electricBlue], startPoint: .topLeading, endPoint: .bottomTrailing))
                    : AnyShapeStyle(Color.white.opacity(supported ? 0.06 : 0.02)),
                in: RoundedRectangle(cornerRadius: 8)
            )
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(selected ? Color.glacier : Color.hairline, lineWidth: 0.8))
        }
        .buttonStyle(.plain)
    }

    private func presetCard(_ name: String, icon: String, color: Color, desc: String) -> some View {
        let active = c.activePresetName == name
        return Button {
            c.applyPreset(name)
            c.tab = .burn
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Image(systemName: icon)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(color)
                    Text(name)
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(Color.frost)
                    Spacer()
                    if active {
                        Text("当前")
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundStyle(Color.voidInk)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(color, in: Capsule())
                    }
                }
                Text(desc)
                    .font(.system(size: 10.5))
                    .foregroundStyle(Color.steel)
                    .multilineTextAlignment(.leading)
                    .lineLimit(3)
            }
            .padding(12)
            .frame(maxWidth: .infinity, minHeight: 84, alignment: .topLeading)
            .background(
                active ? color.opacity(0.11) : Color.cardFill.opacity(0.92),
                in: RoundedRectangle(cornerRadius: 11)
            )
            .overlay(RoundedRectangle(cornerRadius: 11).stroke(active ? color.opacity(0.55) : Color.hairline, lineWidth: 0.9))
        }
        .buttonStyle(.plain)
    }

    private func logColor(_ lvl: LogEntry.Level) -> Color {
        switch lvl {
        case .info: return .frost.opacity(0.88)
        case .ok: return .mintOk
        case .warn: return .amberWarn
        case .error: return .coralErr
        }
    }

    private func sectionHeader(_ num: String, _ title: String, _ sub: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            Text(num)
                .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                .foregroundStyle(Color.glacier)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Color.glacier.opacity(0.14), in: RoundedRectangle(cornerRadius: 5))
            Text(title)
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(Color.frost)
            Text(sub)
                .font(.system(size: 11))
                .foregroundStyle(Color.steel)
                .lineLimit(1)
        }
    }

    private func outcomeBanner(_ out: OutcomeReport) -> some View {
        let tint: Color = out.passed ? .mintOk : .coralErr
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Image(systemName: out.passed ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                    .font(.system(size: 16))
                    .foregroundStyle(tint)
                Text(out.title)
                    .font(.system(size: 13.5, weight: .bold))
                    .foregroundStyle(tint)
                Spacer()
                Button { c.outcome = nil } label: {
                    Image(systemName: "xmark").font(.system(size: 11)).foregroundStyle(Color.steel)
                }
                .buttonStyle(.plain)
            }
            Text(out.subtitle)
                .font(.system(size: 12))
                .foregroundStyle(Color.frost)
            Text(out.summaryLine)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(Color.steel)
            if !out.readSha256.isEmpty {
                HStack(spacing: 6) {
                    Text("SHA-256:")
                        .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(Color.steel)
                    Text(out.readSha256)
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(Color.frost)
                        .textSelection(.enabled)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            if let isoURL = out.createdISO {
                HStack(spacing: 8) {
                    primarySmallButton("载入此镜像去刻录") {
                        c.loadSource(isoURL)
                        c.tab = .burn
                    }
                    secondarySmallButton("在访达中显示") {
                        NSWorkspace.shared.activateFileViewerSelecting([isoURL])
                    }
                }
                .padding(.top, 2)
            }
        }
        .padding(12)
        .background(tint.opacity(0.10), in: RoundedRectangle(cornerRadius: 11))
        .overlay(RoundedRectangle(cornerRadius: 11).stroke(tint.opacity(0.42), lineWidth: 1))
    }
}

struct BurnConfirmSheet: View {
    @ObservedObject var c: BurnerController
    @Environment(\.dismiss) var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "flame.fill")
                    .font(.system(size: 20))
                    .foregroundStyle(Color.glacier)
                Text("确认开始刻录光盘")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(Color.frost)
            }
            Divider().overlay(Color.hairline)

            VStack(alignment: .leading, spacing: 8) {
                row("刻录来源", c.source.displayName)
                row("预计容量", formatGiB(c.source.estimatedBytes))
                row("镜像格式", c.imageFormat.rawValue)
                row("目标光驱", c.drive.driveTitle)
                row("光盘介质", "\(c.drive.profileName) · 剩余 \(formatGiB(c.drive.freeBytes))")
                row("写入策略", "\(c.speedX)x · \(c.useStreamW12 ? "流式直写（关硬件缺陷管理）" : "标准块写入")")
                row("封盘策略", c.finalizeDisc ? "刻后永久封盘为只读（不可逆）" : (c.closeSessionOnly ? "仅关闭会话（保留可追加）" : "不封盘（仅追加写入）"))
                row("刻后校验", c.verifyAfter ? "硬件光头扫描 + 全盘 SHA-256 逐字节回读" : "跳过校验")
            }
            .padding(12)
            .background(Color.voidInk.opacity(0.65), in: RoundedRectangle(cornerRadius: 10))

            Text("提示：一次性光盘写入不可擦除。刻录期间请勿拔线或断电，雪豹会自动阻止系统休眠。")
                .font(.system(size: 11.5))
                .foregroundStyle(Color.amberWarn)

            HStack {
                Spacer()
                Button("取消") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("确认开刻") {
                    dismiss()
                    c.startBurn()
                }
                .buttonStyle(.borderedProminent)
                .tint(.glacier)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 480)
        .background(Color.deepPanel)
        .foregroundStyle(Color.frost)
        .preferredColorScheme(.dark)
    }

    private func row(_ k: String, _ v: String) -> some View {
        HStack(alignment: .top) {
            Text(k)
                .font(.system(size: 12))
                .foregroundStyle(Color.steel)
                .frame(width: 72, alignment: .leading)
            Text(v)
                .font(.system(size: 12, weight: .medium, design: .monospaced))
                .foregroundStyle(Color.frost)
            Spacer()
        }
    }
}

struct AboutView: View {
    var body: some View {
        VStack(spacing: 12) {
            Image(nsImage: appLogoImage)
                .resizable()
                .interpolation(.none)
                .frame(width: 108, height: 108)
                .clipShape(RoundedRectangle(cornerRadius: 24))
            Text("雪豹")
                .font(.custom("Songti SC Bold", size: 28))
                .tracking(4)
            Text("SNOW LEOPARD  ·  1.2")
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .tracking(2)
                .foregroundStyle(Color.glacier)
            Divider().overlay(Color.hairline).padding(.vertical, 4)
            Text("macOS 原生蓝光 / DVD 刻录、镜像与校验工具")
                .font(.system(size: 12.5))
                .foregroundStyle(Color.frost)
            Text("底层原生直通 · 零第三方依赖 · 非商业源码共享")
                .font(.system(size: 11))
                .foregroundStyle(Color.steel)
            Divider().overlay(Color.hairline).padding(.vertical, 4)
            Text("作者")
                .font(.system(size: 11))
                .foregroundStyle(Color.steel)
            Text("FFF132（在刻录蓝光时）")
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(Color.frost)
                .textSelection(.enabled)
            Link("GitHub  ↗", destination: URL(string: "https://github.com/FFF-666/SnowLeopard")!)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color.glacier)
        }
        .padding(28)
        .frame(width: 360, height: 430)
        .foregroundStyle(Color.frost)
        .background(
            LinearGradient(colors: [Color(0x13223B), Color.voidInk], startPoint: .top, endPoint: .bottom)
        )
        .preferredColorScheme(.dark)
    }
}

struct MainWindow: View {
    @StateObject private var c = BurnerController()

    var body: some View {
        GeometryReader { g in
            HStack(spacing: 0) {
                LeftStage(c: c).frame(width: g.size.width * 0.405)
                Rectangle()
                    .fill(LinearGradient(colors: [.clear, Color.glacier.opacity(0.22), Color.hairline, .clear], startPoint: .top, endPoint: .bottom))
                    .frame(width: 1)
                RightDeck(c: c).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .background(Color.voidInk)
        }
        .foregroundStyle(Color.frost)
        .tint(.glacier)
        .preferredColorScheme(.dark)
        .frame(minWidth: 960, minHeight: 650)
        .sheet(isPresented: $c.showConfirmBurn) {
            BurnConfirmSheet(c: c)
        }
        .alert(
            c.pendingDanger?.title ?? "确认操作",
            isPresented: Binding(
                get: { c.pendingDanger != nil },
                set: { if !$0 { c.pendingDanger = nil } }
            ),
            presenting: c.pendingDanger
        ) { action in
            Button("取消", role: .cancel) { c.pendingDanger = nil }
            Button(action.confirmButton, role: .destructive) {
                c.pendingDanger = nil
                c.runDangerAction(action)
            }
        } message: { action in
            Text(action.detail)
        }
        .alert("雪豹", isPresented: Binding(
            get: { !c.alertError.isEmpty },
            set: { if !$0 { c.alertError = "" } }
        )) {
            Button("好") { c.alertError = "" }
        } message: {
            Text(c.alertError)
        }
    }
}

struct AboutMenuCommands: Commands {
    @Environment(\.openWindow) private var openWindow
    var body: some Commands {
        CommandGroup(replacing: .appInfo) {
            Button("关于雪豹") { openWindow(id: "about") }
        }
    }
}

#if !TESTING
@main
struct SnowLeopardApp: App {
    var body: some Scene {
        Window("雪豹", id: "main") { MainWindow() }
            .defaultSize(width: 1040, height: 690)
            .windowStyle(.hiddenTitleBar)
            .windowResizability(.contentMinSize)
            .commands {
                AboutMenuCommands()
                CommandGroup(replacing: .newItem) {}
            }
        Window("关于雪豹", id: "about") { AboutView() }
            .windowStyle(.hiddenTitleBar)
            .windowResizability(.contentSize)
    }
}
#endif
