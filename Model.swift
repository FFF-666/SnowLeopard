// Model.swift — SnowLeopard (雪豹) v1.2 state, standalone ISO maker, SnowLotus indexer, rewritable erase & SCSI bridge
import AppKit
import AVFoundation
import CryptoKit
import Foundation
import SwiftUI

enum AppTab: String, CaseIterable, Identifiable {
    case burn = "刻录光盘"
    case makeISO = "制作镜像"
    case inspect = "盘片体检"
    case more = "更多功能"
    case logs = "底层日志"

    var id: String { rawValue }
    var shortTitle: String { rawValue }
    var icon: String {
        switch self {
        case .burn: return "flame.fill"
        case .makeISO: return "opticaldisc.fill"
        case .inspect: return "checkmark.shield.fill"
        case .more: return "square.grid.2x2.fill"
        case .logs: return "terminal.fill"
        }
    }
}

enum ImageFormat: String, CaseIterable, Identifiable {
    case udf150 = "纯 UDF 1.50"
    case udf201 = "纯 UDF 2.01"
    case hybrid = "UDF + ISO9660 混合"
    case iso9660 = "ISO9660 + Joliet"

    var id: String { rawValue }

    var subtitle: String {
        switch self {
        case .udf150: return "推荐 · 支持 4 GB 以上大文件，Win / Mac / Linux 通用"
        case .udf201: return "现代蓝光高清归档标准，支持超长文件名与大文件"
        case .hybrid: return "兼顾新旧系统与大文件，通用性广"
        case .iso9660: return "经典 CD / 车载与老式设备最佳兼容（单文件限 4 GB）"
        }
    }

    var shortTag: String {
        switch self {
        case .udf150: return "推荐归档"
        case .udf201: return "蓝光标准"
        case .hybrid: return "新旧兼顾"
        case .iso9660: return "经典兼容"
        }
    }

    func hdiutilArgs(volumeLabel: String, outPath: String, srcPath: String) -> [String] {
        switch self {
        case .udf150:
            return ["makehybrid", "-udf", "-udf-version", "1.50", "-default-volume-name", volumeLabel, "-o", outPath, srcPath]
        case .udf201:
            return ["makehybrid", "-udf", "-udf-version", "2.01", "-default-volume-name", volumeLabel, "-o", outPath, srcPath]
        case .hybrid:
            return ["makehybrid", "-udf", "-iso", "-joliet", "-default-volume-name", volumeLabel, "-o", outPath, srcPath]
        case .iso9660:
            return ["makehybrid", "-iso", "-joliet", "-default-volume-name", volumeLabel, "-o", outPath, srcPath]
        }
    }
}

enum BurnSource: Equatable {
    case none
    case folder(URL, fileCount: Int, totalBytes: UInt64, label: String)
    case iso(URL, totalBytes: UInt64, sha256: String?)

    var displayName: String {
        switch self {
        case .none: return ""
        case let .folder(u, _, _, _): return u.lastPathComponent
        case let .iso(u, _, _): return u.lastPathComponent
        }
    }

    var estimatedBytes: UInt64 {
        switch self {
        case .none: return 0
        case let .folder(_, _, bytes, _):
            return bytes + max(4_194_304, bytes / 250)
        case let .iso(_, bytes, _): return bytes
        }
    }

    var url: URL? {
        switch self {
        case .none: return nil
        case let .folder(u, _, _, _): return u
        case let .iso(u, _, _): return u
        }
    }
}

enum DangerAction: Identifiable {
    case eraseQuick
    case eraseFull
    case closeSession
    case finalizeDisc

    var id: String {
        switch self {
        case .eraseQuick: return "eraseQuick"
        case .eraseFull: return "eraseFull"
        case .closeSession: return "closeSession"
        case .finalizeDisc: return "finalizeDisc"
        }
    }

    var title: String {
        switch self {
        case .eraseQuick: return "确认擦除 / 格式化可擦写光盘"
        case .eraseFull: return "确认完整格式化可擦写光盘"
        case .closeSession: return "确认关闭当前会话"
        case .finalizeDisc: return "确认永久封盘为只读"
        }
    }

    var detail: String {
        switch self {
        case .eraseQuick: return "CD-RW / DVD-RW 使用 MMC BLANK 快速擦除；BD-RE / DVD+RW 使用 FORMAT UNIT。原有数据将不可访问，实际耗时与效果由介质和光驱决定。"
        case .eraseFull: return "将执行完整擦除或完整格式化（CD-RW / DVD-RW 走 BLANK；BD-RE / DVD+RW 走 FORMAT UNIT）。耗时较长。"
        case .closeSession: return "将同步缓存并关闭当前轨道与会话，使数据可直接被系统挂载读取，同时保留剩余空间可继续追加。"
        case .finalizeDisc: return "将把当前光盘永久封盘为只读归档盘！封盘后不可再追加任何数据（不可逆）。"
        }
    }

    var confirmButton: String {
        switch self {
        case .eraseQuick: return "开始擦除 / 格式化"
        case .eraseFull: return "开始完整格式化"
        case .closeSession: return "关闭会话"
        case .finalizeDisc: return "确认永久封盘"
        }
    }
}

struct TrackRow: Identifiable, Equatable {
    let id: Int
    let trackNo: Int
    let sessionNo: Int
    let startAddr: UInt32
    let trackSize: UInt32
    let freeBlocks: UInt32
    let nwa: UInt32
    let lra: UInt32
    let packetSize: UInt32
    let blank: Bool
    let damage: Bool
    let nwaValid: Bool
    let lraValid: Bool

    var sizeGiB: Double { Double(trackSize) * 2048.0 / 1_073_741_824.0 }
    var freeGiB: Double { Double(freeBlocks) * 2048.0 / 1_073_741_824.0 }
}

struct DriveSnapshot: Equatable {
    var found = false
    var hasMedia = false
    var errorMsg = "正在探测光驱…"
    var vendor = ""
    var product = ""
    var revision = ""
    var bsdName = ""
    var profile: UInt16 = 0
    var profileName = "无光盘"
    var isBD = false
    var isDVD = false
    var isCD = false
    var erasable = false
    var discStatus: UInt8 = 0
    var numSessions: Int = 0
    var lastTrack: Int = 0
    var writeSpeedsX: [Int] = []
    var tracks: [TrackRow] = []
    var activeTrackNo: Int = 0
    var activeNwa: UInt32 = 0
    var activeFreeBlocks: UInt32 = 0
    var activePacketSize: UInt32 = 32
    var totalBlocks: UInt32 = 0
    var usedBlocks: UInt32 = 0
    var canWrite = false

    var isRewritable: Bool {
        erasable || profile == 0x000A || profile == 0x0013 || profile == 0x0014 || profile == 0x001A || profile == 0x0043
    }

    var driveTitle: String {
        let s = "\(vendor) \(product)".trimmingCharacters(in: .whitespaces)
        return s.isEmpty ? "未检测到光驱" : "\(s) · \(revision)"
    }

    var statusText: String {
        if !found { return "未连接光驱" }
        if !hasMedia { return "空仓 · 等待放盘" }
        if isRewritable {
            return discStatus == 0 ? "可擦写空白盘 · 可刻录" : "可擦写盘 · 可擦除复用"
        }
        switch discStatus {
        case 0: return "全新空白盘 · 可刻录"
        case 1: return "可追加盘 · 剩 \(formatGiB(freeBytes))"
        case 2: return "已封盘 · 只读归档"
        default: return "就绪"
        }
    }

    var freeBytes: UInt64 { UInt64(activeFreeBlocks) * 2048 }
    var totalBytes: UInt64 { UInt64(totalBlocks) * 2048 }
    var usedBytes: UInt64 { UInt64(usedBlocks) * 2048 }

    static func from(_ c: SLDriveInfo) -> DriveSnapshot {
        func str(_ ptr: UnsafeRawPointer, _ maxLen: Int) -> String {
            let bound = ptr.assumingMemoryBound(to: CChar.self)
            var bytes = [UInt8]()
            for i in 0 ..< maxLen {
                let ch = UInt8(bitPattern: bound[i])
                if ch == 0 { break }
                bytes.append(ch)
            }
            return String(decoding: bytes, as: UTF8.self)
        }
        var copy = c
        var snap = DriveSnapshot()
        snap.found = copy.found
        snap.hasMedia = copy.hasMedia
        snap.errorMsg = withUnsafeBytes(of: &copy.errorMsg) { str($0.baseAddress!, 256) }
        snap.vendor = withUnsafeBytes(of: &copy.vendor) { str($0.baseAddress!, 16) }
        snap.product = withUnsafeBytes(of: &copy.product) { str($0.baseAddress!, 32) }
        snap.revision = withUnsafeBytes(of: &copy.revision) { str($0.baseAddress!, 16) }
        snap.bsdName = withUnsafeBytes(of: &copy.bsdName) { str($0.baseAddress!, 64) }
        snap.profile = copy.profile
        snap.profileName = withUnsafeBytes(of: &copy.profileName) { str($0.baseAddress!, 32) }
        snap.isBD = copy.isBD
        snap.isDVD = copy.isDVD
        snap.isCD = copy.isCD
        snap.erasable = copy.erasable
        snap.discStatus = copy.discStatus
        snap.numSessions = Int(copy.numSessions)
        snap.lastTrack = Int(copy.lastTrack)
        snap.activeTrackNo = Int(copy.activeTrackNo)
        snap.activeNwa = copy.activeNwa
        snap.activeFreeBlocks = copy.activeFreeBlocks
        snap.activePacketSize = copy.activePacketSize
        snap.totalBlocks = copy.totalBlocks
        snap.usedBlocks = copy.usedBlocks
        snap.canWrite = copy.canWrite

        let baseKbps: Double = copy.isBD ? 4495.5 : (copy.isDVD ? 1385.0 : 176.4)
        var speeds = [Int]()
        withUnsafeBytes(of: &copy.writeSpeedsKbps) { raw in
            let buf = raw.bindMemory(to: UInt32.self)
            for i in 0 ..< min(Int(copy.speedCount), 8) {
                let x = max(1, Int((Double(buf[i]) / baseKbps).rounded()))
                if !speeds.contains(x) { speeds.append(x) }
            }
        }
        snap.writeSpeedsX = speeds.sorted()

        var rows = [TrackRow]()
        withUnsafeBytes(of: &copy.tracks) { raw in
            let buf = raw.bindMemory(to: SLTrackInfo.self)
            for i in 0 ..< min(Int(copy.trackCount), 32) {
                let t = buf[i]
                rows.append(TrackRow(
                    id: Int(t.trackNo),
                    trackNo: Int(t.trackNo),
                    sessionNo: Int(t.sessionNo),
                    startAddr: t.startAddr,
                    trackSize: t.trackSize,
                    freeBlocks: t.freeBlocks,
                    nwa: t.nwa,
                    lra: t.lra,
                    packetSize: t.packetSize,
                    blank: t.blank,
                    damage: t.damage,
                    nwaValid: t.nwaValid,
                    lraValid: t.lraValid
                ))
            }
        }
        snap.tracks = rows
        return snap
    }
}

struct USBTopologyInfo: Equatable {
    var summary = "检测连接链路…"
    var detail = ""
    var isHealthy = true
    var isDirect = false
}

struct LogEntry: Identifiable {
    let id = UUID()
    let time: String
    let level: Level
    let text: String
    enum Level { case info, ok, warn, error }
}

struct OutcomeReport: Equatable {
    let passed: Bool
    let title: String
    let subtitle: String
    let writeSha256: String
    let readSha256: String
    let summaryLine: String
    var createdISO: URL? = nil
}

struct SHA256FileReport: Equatable {
    let volumeName: String
    let totalFiles: Int
    let okCount: Int
    let failedFiles: [String]
    let elapsedSec: Double
}

func formatBytes(_ bytes: UInt64) -> String {
    let d = Double(bytes)
    if d >= 1_073_741_824 { return String(format: "%.2f GiB", d / 1_073_741_824.0) }
    if d >= 1_048_576 { return String(format: "%.1f MiB", d / 1_048_576.0) }
    if d >= 1024 { return String(format: "%.1f KiB", d / 1024.0) }
    return "\(bytes) B"
}

func formatGiB(_ bytes: UInt64) -> String {
    String(format: "%.2f GiB", Double(bytes) / 1_073_741_824.0)
}

func formatDuration(_ sec: Double) -> String {
    let t = max(0, Int(sec))
    let h = t / 3600, m = (t % 3600) / 60, s = t % 60
    if h > 0 { return String(format: "%d:%02d:%02d", h, m, s) }
    return String(format: "%02d:%02d", m, s)
}

func makeTimestamp() -> String {
    let f = DateFormatter()
    f.dateFormat = "HH:mm:ss"
    return f.string(from: Date())
}

func sanitizeVolumeLabel(_ raw: String) -> String {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    let cleaned = trimmed.replacingOccurrences(of: "/", with: "_")
        .replacingOccurrences(of: ":", with: "_")
    if cleaned.isEmpty { return "SNOWLEOPARD_DISC" }
    return String(cleaned.prefix(31))
}

// MARK: - In-place UDF 1.50/2.01 & ISO9660/Joliet Volume Label Reader/Rewriter

enum ISOVolumeLabelError: LocalizedError {
    case unreadable
    case notSupportedFormat
    case labelTooLong(String)
    case crcMismatch(UInt32)

    var errorDescription: String? {
        switch self {
        case .unreadable: return "无法读写镜像文件，请确认文件存在且有写入权限。"
        case .notSupportedFormat: return "未识别到可改写的 UDF 或 ISO9660 卷标描述符。"
        case let .labelTooLong(msg): return msg
        case let .crcMismatch(lba): return "扇区 \(lba) 的 UDF 校验不匹配，已中止改写以保护镜像安全。"
        }
    }
}

enum ISOVolumeLabel {
    static let sectorSize = 2048

    private static let crc16Table: [UInt16] = {
        (0 ..< 256).map { i -> UInt16 in
            var c = UInt16(i) << 8
            for _ in 0 ..< 8 {
                c = (c & 0x8000) != 0 ? (c << 1) ^ 0x1021 : (c << 1)
            }
            return c
        }
    }()

    static func crc16CCITT(_ bytes: ArraySlice<UInt8>) -> UInt16 {
        var crc: UInt16 = 0
        for b in bytes {
            let idx = Int(((crc >> 8) ^ UInt16(b)) & 0xFF)
            crc = (crc << 8) ^ crc16Table[idx]
        }
        return crc
    }

    private static func readU16LE(_ b: [UInt8], _ off: Int) -> UInt16 {
        UInt16(b[off]) | (UInt16(b[off + 1]) << 8)
    }

    private static func writeU16LE(_ b: inout [UInt8], _ off: Int, _ v: UInt16) {
        b[off] = UInt8(v & 0xFF)
        b[off + 1] = UInt8((v >> 8) & 0xFF)
    }

    private static func readU32LE(_ b: [UInt8], _ off: Int) -> UInt32 {
        UInt32(b[off]) | (UInt32(b[off + 1]) << 8) | (UInt32(b[off + 2]) << 16) | (UInt32(b[off + 3]) << 24)
    }

    private static func updateTagChecksums(_ blk: inout [UInt8]) {
        let crcLen = Int(readU16LE(blk, 10))
        if crcLen > 0 && 16 + crcLen <= blk.count {
            let newCRC = crc16CCITT(blk[16 ..< (16 + crcLen)])
            writeU16LE(&blk, 8, newCRC)
        }
        var sum: UInt8 = 0
        for i in 0 ..< 16 where i != 4 {
            sum = sum &+ blk[i]
        }
        blk[4] = sum
    }

    private static func verifyTag(_ blk: [UInt8]) -> Bool {
        var sum: UInt8 = 0
        for i in 0 ..< 16 where i != 4 {
            sum = sum &+ blk[i]
        }
        guard sum == blk[4] else { return false }
        let crcLen = Int(readU16LE(blk, 10))
        guard crcLen == 0 || (16 + crcLen <= blk.count && crc16CCITT(blk[16 ..< (16 + crcLen)]) == readU16LE(blk, 8)) else {
            return false
        }
        return true
    }

    static func decodeUDFDString(_ slice: ArraySlice<UInt8>) -> String? {
        let b = Array(slice)
        guard b.count >= 2 else { return nil }
        let len = Int(b[b.count - 1])
        guard len >= 1 && len <= b.count - 1 else { return nil }
        let compId = b[0]
        let payload = Array(b[1 ..< len])
        if compId == 8 {
            let s = String(bytes: payload, encoding: .isoLatin1)?.trimmingCharacters(in: CharacterSet(charactersIn: "\0 ")) ?? ""
            return s.isEmpty ? nil : s
        } else if compId == 16 {
            let even = payload.count - (payload.count % 2)
            let s = String(bytes: payload[0 ..< even], encoding: .utf16BigEndian)?.trimmingCharacters(in: CharacterSet(charactersIn: "\0 ")) ?? ""
            return s.isEmpty ? nil : s
        }
        return nil
    }

    static func encodeUDFDString(_ text: String, fieldSize: Int) -> [UInt8]? {
        let maxPayload = fieldSize - 2 // compId (1) + length byte at end (1)
        let isLatin1 = text.unicodeScalars.allSatisfy { $0.value <= 0xFF }
        var out = [UInt8](repeating: 0, count: fieldSize)
        if isLatin1 {
            let raw = Array(text.unicodeScalars.map { UInt8($0.value) })
            let clipped = Array(raw.prefix(maxPayload))
            out[0] = 8
            for (i, byte) in clipped.enumerated() { out[1 + i] = byte }
            out[fieldSize - 1] = UInt8(1 + clipped.count)
            return out
        } else {
            let raw = Array(text.utf16)
            var bytes = [UInt8]()
            for unit in raw {
                if bytes.count + 2 > maxPayload { break }
                bytes.append(UInt8((unit >> 8) & 0xFF))
                bytes.append(UInt8(unit & 0xFF))
            }
            out[0] = 16
            for (i, byte) in bytes.enumerated() { out[1 + i] = byte }
            out[fieldSize - 1] = UInt8(1 + bytes.count)
            return out
        }
    }

    static func readSector(_ fh: FileHandle, lba: UInt32) -> [UInt8]? {
        do {
            try fh.seek(toOffset: UInt64(lba) * UInt64(sectorSize))
            let data = try fh.read(upToCount: sectorSize) ?? Data()
            guard data.count == sectorSize else { return nil }
            return Array(data)
        } catch {
            return nil
        }
    }

    static func writeSector(_ fh: FileHandle, lba: UInt32, _ bytes: [UInt8]) throws {
        try fh.seek(toOffset: UInt64(lba) * UInt64(sectorSize))
        try fh.write(contentsOf: Data(bytes))
    }

    static func read(from url: URL) -> String? {
        guard let fh = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? fh.close() }
        // 1. Try UDF AVDP at LBA 256 -> MVDS LVD (tag 6) / PVD (tag 1)
        if let avdp = readSector(fh, lba: 256), readU16LE(avdp, 0) == 2, verifyTag(avdp) {
            let mvdsLen = readU32LE(avdp, 16)
            let mvdsLoc = readU32LE(avdp, 20)
            let count = min(64, mvdsLen / UInt32(sectorSize))
            var pvdName: String?
            for i in 0 ..< count {
                guard let blk = readSector(fh, lba: mvdsLoc + i) else { break }
                let tid = readU16LE(blk, 0)
                if tid == 0 || tid == 8 { break }
                if tid == 6, let name = decodeUDFDString(blk[84 ..< 212]) { return name }
                if tid == 1, pvdName == nil { pvdName = decodeUDFDString(blk[24 ..< 56]) }
            }
            if let pvdName { return pvdName }
        }
        // 2. Fallback: Joliet SVD (LBA 17) or ISO9660 PVD (LBA 16)
        if let svd = readSector(fh, lba: 17), svd[0] == 2, Array(svd[1 ..< 6]) == Array("CD001".utf8) {
            let esc = Array(svd[88 ..< 91])
            if esc == [0x25, 0x2F, 0x40] || esc == [0x25, 0x2F, 0x43] || esc == [0x25, 0x2F, 0x45] {
                if let s = String(bytes: svd[40 ..< 72], encoding: .utf16BigEndian)?.trimmingCharacters(in: CharacterSet(charactersIn: "\0 ")), !s.isEmpty {
                    return s
                }
            }
        }
        if let pvd = readSector(fh, lba: 16), pvd[0] == 1, Array(pvd[1 ..< 6]) == Array("CD001".utf8) {
            if let s = String(bytes: pvd[40 ..< 72], encoding: .ascii)?.trimmingCharacters(in: CharacterSet(charactersIn: "\0 ")), !s.isEmpty {
                return s
            }
        }
        return nil
    }

    static func maxCharHint(for text: String) -> Int {
        text.unicodeScalars.allSatisfy { $0.value <= 0xFF } ? 30 : 15
    }

    static func rewrite(url: URL, newLabel rawLabel: String) throws -> String {
        let label = sanitizeVolumeLabel(rawLabel)
        let isLatin1 = label.unicodeScalars.allSatisfy { $0.value <= 0xFF }
        if !isLatin1 && label.utf16.count > 15 {
            throw ISOVolumeLabelError.labelTooLong("含中文/日文字符的 UDF 光盘卷标最长支持 15 个字符（当前 \(label.utf16.count) 个）。")
        }
        if isLatin1 && label.unicodeScalars.count > 30 {
            throw ISOVolumeLabelError.labelTooLong("英文/数字 UDF 光盘卷标最长支持 30 个字符（当前 \(label.unicodeScalars.count) 个）。")
        }
        guard let d32 = encodeUDFDString(label, fieldSize: 32),
              let d128 = encodeUDFDString(label, fieldSize: 128) else {
            throw ISOVolumeLabelError.labelTooLong("卷标编码失败。")
        }

        let fh: FileHandle
        do {
            fh = try FileHandle(forUpdating: url)
        } catch {
            throw ISOVolumeLabelError.unreadable
        }
        defer { try? fh.close() }

        var touched = 0

        // 1. Update UDF descriptors in both MVDS and RVDS, plus FSD at partition start
        if let avdp = readSector(fh, lba: 256), readU16LE(avdp, 0) == 2, verifyTag(avdp) {
            let mvdsLen = readU32LE(avdp, 16), mvdsLoc = readU32LE(avdp, 20)
            let rvdsLen = readU32LE(avdp, 24), rvdsLoc = readU32LE(avdp, 28)
            var partStart: UInt32?
            for (start, len) in [(mvdsLoc, mvdsLen), (rvdsLoc, rvdsLen)] where len > 0 {
                let count = min(64, len / UInt32(sectorSize))
                for i in 0 ..< count {
                    let lba = start + i
                    guard var blk = readSector(fh, lba: lba) else { break }
                    let tid = readU16LE(blk, 0)
                    if tid == 0 { continue }
                    if tid == 8 { break }
                    if tid == 5 && partStart == nil {
                        partStart = readU32LE(blk, 188)
                    }
                    if tid == 1 || tid == 4 || tid == 6 {
                        guard verifyTag(blk) else { throw ISOVolumeLabelError.crcMismatch(lba) }
                        if tid == 1 {
                            blk.replaceSubrange(24 ..< 56, with: d32)
                            // Preserve 16-char unique hex prefix in VolumeSetIdentifier (offset 72..200) if present
                            let oldVS = decodeUDFDString(blk[72 ..< 200]) ?? ""
                            let prefix = oldVS.count >= 16 && oldVS.prefix(16).allSatisfy({ $0.isHexDigit || $0 == " " })
                                ? String(oldVS.prefix(16))
                                : ""
                            let vsLabel = prefix.isEmpty ? label : (prefix + label)
                            if let dvs = encodeUDFDString(vsLabel, fieldSize: 128) {
                                blk.replaceSubrange(72 ..< 200, with: dvs)
                            }
                        } else if tid == 4 {
                            blk.replaceSubrange(116 ..< 244, with: d128)
                        } else if tid == 6 {
                            blk.replaceSubrange(84 ..< 212, with: d128)
                        }
                        updateTagChecksums(&blk)
                        try writeSector(fh, lba: lba, blk)
                        touched += 1
                    }
                }
            }
            if let ps = partStart {
                for off in UInt32(0) ..< 8 {
                    let lba = ps + off
                    guard var fblk = readSector(fh, lba: lba) else { break }
                    if readU16LE(fblk, 0) == 256 {
                        guard verifyTag(fblk) else { throw ISOVolumeLabelError.crcMismatch(lba) }
                        fblk.replaceSubrange(112 ..< 240, with: d128)
                        fblk.replaceSubrange(304 ..< 336, with: d32)
                        updateTagChecksums(&fblk)
                        try writeSector(fh, lba: lba, fblk)
                        touched += 1
                        break
                    }
                }
            }
        }

        // 2. Update ISO9660 PVD (LBA 16) and Joliet SVD (LBA 17) if present
        if var pvd = readSector(fh, lba: 16), pvd[0] == 1, Array(pvd[1 ..< 6]) == Array("CD001".utf8) {
            var field = [UInt8](repeating: 0x20, count: 32)
            let asciiBytes = label.unicodeScalars.map { $0.value <= 0x7E ? UInt8($0.value) : UInt8(ascii: "_") }
            for (i, b) in asciiBytes.prefix(32).enumerated() { field[i] = b }
            pvd.replaceSubrange(40 ..< 72, with: field)
            try writeSector(fh, lba: 16, pvd)
            touched += 1
        }
        if var svd = readSector(fh, lba: 17), svd[0] == 2, Array(svd[1 ..< 6]) == Array("CD001".utf8) {
            let esc = Array(svd[88 ..< 91])
            if esc == [0x25, 0x2F, 0x40] || esc == [0x25, 0x2F, 0x43] || esc == [0x25, 0x2F, 0x45] {
                var field = [UInt8](repeating: 0, count: 32)
                var pos = 0
                for unit in label.utf16 {
                    if pos + 2 > 32 { break }
                    field[pos] = UInt8((unit >> 8) & 0xFF)
                    field[pos + 1] = UInt8(unit & 0xFF)
                    pos += 2
                }
                while pos + 2 <= 32 {
                    field[pos] = 0x00; field[pos + 1] = 0x20; pos += 2
                }
                svd.replaceSubrange(40 ..< 72, with: field)
                try writeSector(fh, lba: 17, svd)
                touched += 1
            }
        }

        try fh.synchronize()
        guard touched > 0 else { throw ISOVolumeLabelError.notSupportedFormat }
        return label
    }
}

func parseSHA256Sums(_ text: String) -> [(hash: String, path: String)] {
    var out = [(String, String)]()
    for raw in text.components(separatedBy: .newlines) {
        let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard line.count >= 66, !line.hasPrefix("#") else { continue }
        let idx = line.index(line.startIndex, offsetBy: 64)
        let hash = String(line[..<idx]).lowercased()
        guard hash.allSatisfy({ $0.isHexDigit }) else { continue }
        var rest = String(line[idx...]).trimmingCharacters(in: .whitespaces)
        if rest.hasPrefix("*") { rest.removeFirst() }
        if rest.hasPrefix("./") { rest.removeFirst(2) }
        guard !rest.isEmpty else { continue }
        out.append((hash, rest))
    }
    return out
}

// Native Swift SnowLotus v1.2 compatible snowlotus-index.json builder (zero Python dependency!)
struct SLMusicIndex: Codable {
    struct TrackItem: Codable {
        let path: String
        let filename: String
        let title: String
        let sampleRate: Double?
        let channels: UInt32?
        let bitDepth: Int?
        let duration: Double?
        let sha256: String
    }
    struct AlbumItem: Codable {
        let id: String
        let title: String
        let artist: String
        let folder: String
        let cover: String?
        let tracks: [TrackItem]
    }
    let version: Int
    let generatedAt: String
    let volumeName: String
    let albumCount: Int
    let trackCount: Int
    let albums: [AlbumItem]
}

private final class CallbackBox {
    weak var owner: BurnerController?
    init(_ owner: BurnerController) { self.owner = owner }
}

private let cProgressBridge: SLProgressCallback = { ctx, phaseC, frac, done, total, curMB, avgMB, spdX, maxMs, retries, errs, msgC in
    guard let ctx else { return }
    let box = Unmanaged<CallbackBox>.fromOpaque(ctx).takeUnretainedValue()
    let phase = phaseC.map { String(cString: $0) } ?? ""
    let msg = msgC.map { String(cString: $0) }
    DispatchQueue.main.async {
        box.owner?.handleEngineTick(
            phase: phase, fraction: frac, bytesDone: done, bytesTotal: total,
            curMBps: curMB, avgMBps: avgMB, speedX: spdX, maxClusterMs: maxMs,
            lwipRetries: retries, errorCount: errs, message: msg
        )
    }
}

final class BurnerController: ObservableObject {
    @Published var tab: AppTab = .burn
    @Published var drive = DriveSnapshot()
    @Published var topology = USBTopologyInfo()
    @Published var source: BurnSource = .none
    @Published var volumeLabel = "ARCHIVE_DISC"
    @Published var isoLoadedLabel = ""
    @Published var isoLabelSupported = false

    // Burn & format options
    @Published var imageFormat: ImageFormat = .udf150
    @Published var speedX: Int = 2
    @Published var useStreamW12: Bool = true
    @Published var finalizeDisc: Bool = true
    @Published var closeSessionOnly: Bool = false
    @Published var verifyAfter: Bool = true
    @Published var generateSHA256: Bool = true
    @Published var generateSnowLotusIndex: Bool = false
    @Published var stripAppleJunk: Bool = true
    @Published var keepTempISO: Bool = false

    // Standalone ISO maker state
    @Published var isoSourceFolder: URL?
    @Published var isoFolderFiles: Int = 0
    @Published var isoFolderBytes: UInt64 = 0
    @Published var isoVolumeLabel = "MY_DISC_01"
    @Published var lastBuiltISO: URL?

    // Diagnostic write-test options
    @Published var testMiB: Int = 128
    @Published var testSpeedX: Int = 2
    @Published var testStreamW12: Bool = true

    // Live operation telemetry
    @Published var busy = false
    @Published var scanning = false
    @Published var phase = "idle"
    @Published var phaseLabel = "待命"
    @Published var progress: Double = 0
    @Published var bytesDone: UInt64 = 0
    @Published var bytesTotal: UInt64 = 0
    @Published var curMBps: Double = 0
    @Published var avgMBps: Double = 0
    @Published var curSpeedX: Double = 0
    @Published var maxClusterMs: Double = 0
    @Published var lwipRetries: UInt32 = 0
    @Published var errorCount: UInt32 = 0
    @Published var elapsedSec: Double = 0
    @Published var speedSamples: [Double] = []

    @Published var logs: [LogEntry] = []
    @Published var outcome: OutcomeReport?
    @Published var shaReport: SHA256FileReport?
    @Published var showConfirmBurn = false
    @Published var pendingDanger: DangerAction?
    @Published var alertError = ""
    @Published var mountedDiscURL: URL?
    @Published var activePresetName: String = "冷备份满盘"

    private let work = DispatchQueue(label: "snowleopard.scsi", qos: .userInitiated)
    private var cancelFlagPtr = UnsafeMutablePointer<Int32>.allocate(capacity: 1)
    private var runStart = Date()
    private var elapsedTimer: Timer?
    private var observers: [NSObjectProtocol] = []
    private var activeProcess: Process?

    init() {
        cancelFlagPtr.initialize(to: 0)
        log(.info, "雪豹底层引擎已就绪（原生直通，完全绕开系统刻录框架）。")
        let nc = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification] {
            observers.append(nc.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                    guard let s = self, !s.busy, !s.scanning else { return }
                    s.refreshAll()
                }
            })
        }
        refreshAll()
    }

    deinit {
        cancelFlagPtr.deallocate()
        for o in observers { NSWorkspace.shared.notificationCenter.removeObserver(o) }
    }

    func log(_ level: LogEntry.Level, _ text: String) {
        let entry = LogEntry(time: makeTimestamp(), level: level, text: text)
        if Thread.isMainThread {
            logs.append(entry)
            if logs.count > 600 { logs.removeFirst(logs.count - 600) }
        } else {
            DispatchQueue.main.async {
                self.logs.append(entry)
                if self.logs.count > 600 { self.logs.removeFirst(self.logs.count - 600) }
            }
        }
    }

    // MARK: - Presets (One-click efficiency!)

    func applyPreset(_ name: String) {
        activePresetName = name
        switch name {
        case "冷备份满盘":
            speedX = 2; useStreamW12 = true; imageFormat = .udf150
            finalizeDisc = true; closeSessionOnly = false; verifyAfter = true
            generateSHA256 = true; generateSnowLotusIndex = false; stripAppleJunk = true
            log(.ok, "已切换方案「冷备份满盘」：2x · 流式直写 · 纯 UDF 1.50 · 封盘只读 · 双重校验。")
        case "雪莲无损音乐盘":
            speedX = 2; useStreamW12 = true; imageFormat = .udf150
            finalizeDisc = true; closeSessionOnly = false; verifyAfter = true
            generateSHA256 = true; generateSnowLotusIndex = true; stripAppleJunk = true
            log(.ok, "已切换方案「雪莲无损音乐盘」：自动生成 snowlotus-index.json 与 SHA256SUMS.txt，供雪莲 v1.2 索引数据音乐盘。")
        case "高速数据盘":
            speedX = 6; useStreamW12 = true; imageFormat = .udf150
            finalizeDisc = true; closeSessionOnly = false; verifyAfter = true
            generateSHA256 = true; generateSnowLotusIndex = false; stripAppleJunk = true
            log(.ok, "已切换方案「高速数据盘」：6x 全速写入 · 流式直写 · 封盘只读 · 双重校验。")
        case "多会话追加":
            speedX = 2; useStreamW12 = true; imageFormat = .udf150
            finalizeDisc = false; closeSessionOnly = true; verifyAfter = true
            generateSHA256 = true; generateSnowLotusIndex = false; stripAppleJunk = true
            log(.ok, "已切换方案「多会话追加」：写后仅关闭当前会话，保留剩余空间供后续追加。")
        default:
            break
        }
    }

    func refreshAll() {
        guard !busy else { return }
        scanning = true
        work.async {
            var raw = SLDriveInfo()
            _ = sl_probe_drive(&raw)
            let snap = DriveSnapshot.from(raw)
            let topo = Self.inspectUSBTopology(productHint: snap.product.isEmpty ? "BP55EB40" : snap.product)
            let mounted = Self.findMountedVolume(bsdName: snap.bsdName)
            DispatchQueue.main.async {
                self.drive = snap
                self.topology = topo
                self.mountedDiscURL = mounted
                self.scanning = false
                if !snap.writeSpeedsX.isEmpty && !snap.writeSpeedsX.contains(self.speedX) {
                    self.speedX = snap.writeSpeedsX.contains(2) ? 2 : snap.writeSpeedsX[0]
                }
                if snap.found {
                    self.log(.info, "已刷新光驱：\(snap.driveTitle) · \(snap.profileName) · \(snap.statusText)")
                }
            }
        }
    }

    private static func findMountedVolume(bsdName: String) -> URL? {
        guard !bsdName.isEmpty else { return nil }
        let proc = Process(), pipe = Pipe()
        proc.executableURL = URL(fileURLWithPath: "/usr/sbin/diskutil")
        proc.arguments = ["info", "-plist", bsdName]
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice
        guard (try? proc.run()) != nil else { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        if let dict = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
           let mp = dict["MountPoint"] as? String, !mp.isEmpty {
            return URL(fileURLWithPath: mp)
        }
        return nil
    }

    private static func inspectUSBTopology(productHint: String) -> USBTopologyInfo {
        let proc = Process(), pipe = Pipe()
        proc.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
        proc.arguments = ["SPUSBHostDataType"]
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice
        guard (try? proc.run()) != nil else {
            return USBTopologyInfo(summary: "连接拓扑未知", detail: "", isHealthy: true, isDirect: false)
        }
        let text = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        proc.waitUntilExit()
        let lines = text.components(separatedBy: .newlines)
        guard let idx = lines.firstIndex(where: { $0.localizedCaseInsensitiveContains(productHint) || $0.contains("0x5917") }) else {
            return USBTopologyInfo(summary: "未发现光驱连接", detail: "请单根数据线直连电脑或独立供电雷雳坞", isHealthy: false, isDirect: false)
        }
        let context = lines[max(0, idx - 80) ... min(lines.count - 1, idx + 12)].joined(separator: "\n")
        if context.contains("Thunderbolt") || context.contains("AppleUSBXHCITR") {
            let dock = context.contains("VIA Labs") ? "雷雳扩展坞连接" : "雷雳总线连接"
            return USBTopologyInfo(summary: dock, detail: "建议使用独立供电的雷雳坞", isHealthy: true, isDirect: false)
        }
        if context.contains("AppleT81") || context.contains("Built-in") {
            if context.contains("VIA Labs") {
                return USBTopologyInfo(summary: "外置无源分线器链路", detail: "建议改插机身直插口或独立供电雷雳坞", isHealthy: false, isDirect: false)
            }
            return USBTopologyInfo(summary: "机身原生直插", detail: "优先使用机身直插口", isHealthy: true, isDirect: true)
        }
        return USBTopologyInfo(summary: "外部 USB 连接", detail: "请勿双头并插同一台电脑", isHealthy: true, isDirect: false)
    }

    // MARK: - Source pickers (Burn & Standalone ISO Maker)

    func pickFolder() {
        let p = NSOpenPanel()
        p.title = "选择要刻录到光盘的文件夹"
        p.prompt = "选择文件夹"
        p.canChooseFiles = false
        p.canChooseDirectories = true
        if p.runModal() == .OK, let url = p.url { loadSource(url) }
    }

    func pickISO() {
        let p = NSOpenPanel()
        p.title = "选择要刻录的镜像文件（.iso / .cdr / .img）"
        p.prompt = "选择镜像"
        p.canChooseFiles = true
        p.canChooseDirectories = false
        if p.runModal() == .OK, let url = p.url { loadSource(url) }
    }

    func pickISOFolderSource() {
        let p = NSOpenPanel()
        p.title = "选择要封装为镜像的源文件夹"
        p.prompt = "选择文件夹"
        p.canChooseFiles = false
        p.canChooseDirectories = true
        if p.runModal() == .OK, let url = p.url { loadISOFolder(url) }
    }

    func loadISOFolder(_ url: URL) {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue else {
            alertError = "请选择一个有效的文件夹。"
            return
        }
        isoSourceFolder = url
        isoVolumeLabel = sanitizeVolumeLabel(url.lastPathComponent)
        isoFolderFiles = 0
        isoFolderBytes = 0
        log(.info, "正在统计待封装文件夹：\(url.lastPathComponent)…")
        work.async {
            let (cnt, bytes) = Self.countFolder(url)
            DispatchQueue.main.async {
                self.isoFolderFiles = cnt
                self.isoFolderBytes = bytes
                self.log(.ok, "镜像源目录就绪：\(cnt) 个文件，共 \(formatBytes(bytes))")
            }
        }
    }

    func loadSource(_ url: URL) {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else {
            alertError = "路径不存在：\(url.path)"
            return
        }
        outcome = nil
        if isDir.boolValue {
            let label = sanitizeVolumeLabel(url.lastPathComponent)
            volumeLabel = label
            log(.info, "正在统计文件夹体积：\(url.lastPathComponent)…")
            work.async {
                let (count, bytes) = Self.countFolder(url)
                DispatchQueue.main.async {
                    self.source = .folder(url, fileCount: count, totalBytes: bytes, label: label)
                    self.log(.ok, "已载入文件夹「\(url.lastPathComponent)」：\(count) 个文件，共 \(formatBytes(bytes))")
                }
            }
        } else {
            let ext = url.pathExtension.lowercased()
            guard ext == "iso" || ext == "cdr" || ext == "img" else {
                alertError = "请选择 .iso / .cdr / .img 镜像文件或文件夹。"
                return
            }
            let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? UInt64) ?? 0
            let detected = ISOVolumeLabel.read(from: url)
            isoLabelSupported = (detected != nil)
            if let detected {
                volumeLabel = detected
                isoLoadedLabel = detected
                log(.ok, "已载入镜像「\(url.lastPathComponent)」：\(formatBytes(size))（\((size + 2047) / 2048) 扇区，当前卷标：\(detected)）")
            } else {
                isoLoadedLabel = ""
                volumeLabel = sanitizeVolumeLabel(url.deletingPathExtension().lastPathComponent)
                log(.ok, "已载入镜像「\(url.lastPathComponent)」：\(formatBytes(size))（\((size + 2047) / 2048) 扇区）")
            }
            source = .iso(url, totalBytes: size, sha256: nil)
        }
    }

    var isoLabelDirty: Bool {
        if case .iso = source, isoLabelSupported {
            return sanitizeVolumeLabel(volumeLabel) != isoLoadedLabel
        }
        return false
    }

    func applyVolumeLabelToISO() {
        guard !busy, case let .iso(url, _, _) = source else { return }
        let target = sanitizeVolumeLabel(volumeLabel)
        do {
            let applied = try ISOVolumeLabel.rewrite(url: url, newLabel: target)
            volumeLabel = applied
            isoLoadedLabel = applied
            log(.ok, "已将光盘卷标写入镜像「\(url.lastPathComponent)」：\(applied)（数据区未改动）")
        } catch {
            alertError = error.localizedDescription
            log(.error, "修改 ISO 卷标失败：\(error.localizedDescription)")
        }
    }

    private static func countFolder(_ url: URL) -> (Int, UInt64) {
        var count = 0
        var bytes: UInt64 = 0
        let fm = FileManager.default
        if let e = fm.enumerator(
            at: url,
            includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) {
            for case let f as URL in e {
                let name = f.lastPathComponent
                if name == ".DS_Store" || name.hasPrefix("._") { continue }
                if let vals = try? f.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                   vals.isRegularFile == true {
                    count += 1
                    bytes += UInt64(vals.fileSize ?? 0)
                }
            }
        }
        return (count, bytes)
    }

    var sourceExceedsDisc: Bool {
        guard drive.hasMedia, drive.canWrite, source != .none else { return false }
        return source.estimatedBytes > drive.freeBytes
    }

    var canStartBurn: Bool {
        !busy && !scanning && drive.hasMedia && drive.canWrite && source != .none && !sourceExceedsDisc
    }

    // MARK: - Execution Lifecycle

    private func beginOperation(_ initialPhase: String, label: String, totalBytes: UInt64) {
        cancelFlagPtr.pointee = 0
        busy = true
        outcome = nil
        phase = initialPhase
        phaseLabel = label
        progress = 0
        bytesDone = 0
        bytesTotal = totalBytes
        curMBps = 0
        avgMBps = 0
        curSpeedX = 0
        maxClusterMs = 0
        lwipRetries = 0
        errorCount = 0
        elapsedSec = 0
        speedSamples = []
        runStart = Date()
        elapsedTimer?.invalidate()
        elapsedTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            guard let s = self else { return }
            s.elapsedSec = Date().timeIntervalSince(s.runStart)
        }
    }

    private func endOperation() {
        elapsedTimer?.invalidate()
        elapsedTimer = nil
        activeProcess = nil
        busy = false
        phase = "idle"
        phaseLabel = "待命"
        refreshAll()
    }

    func cancelOperation() {
        cancelFlagPtr.pointee = 1
        activeProcess?.terminate()
        log(.warn, "已请求安全中止，等待当前底层指令与缓存同步结束…")
    }

    func handleEngineTick(
        phase: String, fraction: Double, bytesDone: UInt64, bytesTotal: UInt64,
        curMBps: Double, avgMBps: Double, speedX: Double, maxClusterMs: Double,
        lwipRetries: UInt32, errorCount: UInt32, message: String?
    ) {
        self.phase = phase
        self.progress = min(1.0, max(0.0, fraction))
        self.bytesDone = bytesDone
        if bytesTotal > 0 { self.bytesTotal = bytesTotal }
        self.curMBps = curMBps
        self.avgMBps = avgMBps
        self.curSpeedX = speedX
        if maxClusterMs > 0 { self.maxClusterMs = maxClusterMs }
        self.lwipRetries = lwipRetries
        self.errorCount = errorCount

        switch phase {
        case "prepare": phaseLabel = "准备光驱与介质"
        case "package": phaseLabel = "封装光盘镜像"
        case "write": phaseLabel = "正在刻录写入"
        case "sync": phaseLabel = "同步光驱缓存"
        case "close": phaseLabel = finalizeDisc ? "封盘为只读归档" : "关闭当前会话"
        case "verify": phaseLabel = "光头硬件扫描校验"
        case "readback": phaseLabel = "全量回读与逐字节核验"
        case "erase": phaseLabel = "正在擦除 / 格式化光盘"
        case "rip": phaseLabel = "正在提取原盘为镜像"
        case "done": phaseLabel = "全部完成"
        case "error": phaseLabel = "执行中断"
        default: break
        }

        if curMBps > 0.05 && (phase == "write" || phase == "verify" || phase == "readback" || phase == "rip") {
            speedSamples.append(curMBps)
            if speedSamples.count > 90 { speedSamples.removeFirst() }
        }
        if let m = message, !m.isEmpty {
            let lvl: LogEntry.Level = m.contains("[SCSI ERR]") || m.contains("[DATA ERR]") || phase == "error"
                ? .error
                : (m.contains("[WARN]") ? .warn : (phase == "done" ? .ok : .info))
            log(lvl, m)
        }
    }

    // MARK: - Standalone ISO Maker (Folder -> .iso, NO burning!)

    func createStandaloneISO() {
        guard !busy, let folderURL = isoSourceFolder else { return }
        let label = sanitizeVolumeLabel(isoVolumeLabel)
        let save = NSSavePanel()
        save.title = "保存制作好的光盘镜像"
        save.nameFieldStringValue = "\(label).iso"
        save.canCreateDirectories = true
        guard save.runModal() == .OK, let outputURL = save.url else { return }

        let fmt = imageFormat
        let doSums = generateSHA256
        let doMusicIdx = generateSnowLotusIndex
        let doStrip = stripAppleJunk
        let bytes = isoFolderBytes

        beginOperation("package", label: "制作 \(fmt.rawValue) 镜像…", totalBytes: max(1, bytes))
        work.async {
            let t0 = Date()
            var stageToDelete: URL?
            defer { if let s = stageToDelete { try? FileManager.default.removeItem(at: s) } }
            do {
                let (builtURL, stageURL) = try self.packageFolderToISO(
                    folderURL: folderURL,
                    outputURL: outputURL,
                    volumeLabel: label,
                    format: fmt,
                    totalBytes: bytes,
                    stripJunk: doStrip,
                    generateSums: doSums,
                    generateLotusIdx: doMusicIdx
                )
                stageToDelete = stageURL
                let finalSize = (try? FileManager.default.attributesOfItem(atPath: builtURL.path)[.size] as? UInt64) ?? 0
                DispatchQueue.main.async { self.phaseLabel = "计算镜像 SHA-256 校验值…"; self.progress = 0.85 }
                let isoHash = try self.sha256File(builtURL) { _ in }
                let elapsed = Date().timeIntervalSince(t0)
                DispatchQueue.main.async {
                    self.lastBuiltISO = builtURL
                    self.log(.ok, "镜像制作完成：\(builtURL.lastPathComponent)（\(formatBytes(finalSize))，SHA-256=\(isoHash)）")
                    self.outcome = OutcomeReport(
                        passed: true,
                        title: "镜像制作完成（\(fmt.rawValue)）",
                        subtitle: "已保存至 \(builtURL.lastPathComponent)（\(formatBytes(finalSize))，耗时 \(formatDuration(elapsed))）",
                        writeSha256: isoHash,
                        readSha256: isoHash,
                        summaryLine: "可直接点击下方「载入此镜像去刻录」，或在访达中查看。",
                        createdISO: builtURL
                    )
                    self.endOperation()
                }
            } catch {
                let msg = error.localizedDescription
                DispatchQueue.main.async {
                    self.log(.error, "制作镜像失败：\(msg)")
                    self.outcome = OutcomeReport(
                        passed: false, title: "镜像制作未完成", subtitle: msg,
                        writeSha256: "", readSha256: "", summaryLine: "请检查剩余空间或目录权限。"
                    )
                    self.endOperation()
                }
            }
        }
    }

    // MARK: - Rip Optical Disc -> .iso

    func ripDiscToISO() {
        guard !busy, !scanning, drive.hasMedia else { return }
        // Determine readable recorded sector span (use last recorded track or usedBlocks)
        let firstNonBlank = drive.tracks.first { !$0.blank }
        let startLba = firstNonBlank?.startAddr ?? 0
        var totalSectors: UInt32 = 0
        if let t = firstNonBlank {
            if t.lraValid && t.lra >= t.startAddr {
                totalSectors = t.lra - t.startAddr + 1
            } else {
                totalSectors = t.trackSize > t.freeBlocks ? (t.trackSize - t.freeBlocks) : t.trackSize
            }
        }
        guard totalSectors > 0 else {
            alertError = "当前光盘为空白盘，没有可提取的数据。"
            return
        }

        let save = NSSavePanel()
        save.title = "保存从光盘提取的镜像"
        save.nameFieldStringValue = "\(mountedDiscURL?.lastPathComponent ?? "DISC_BACKUP").iso"
        guard save.runModal() == .OK, let outURL = save.url else { return }

        beginOperation("rip", label: "提取原盘镜像（\(formatBytes(UInt64(totalSectors) * 2048))）", totalBytes: UInt64(totalSectors) * 2048)
        work.async {
            let box = CallbackBox(self)
            let opaque = Unmanaged.passRetained(box).toOpaque()
            var result = SLBurnResult()
            let rc = outURL.path.withCString { cPath in
                sl_rip_to_iso(cPath, startLba, totalSectors, self.cancelFlagPtr, cProgressBridge, opaque, &result)
            }
            Unmanaged<CallbackBox>.fromOpaque(opaque).release()
            self.finishWithBurnResult(rc: rc, result: result, titlePrefix: "原盘镜像提取", keptISO: rc == 0 ? outURL : nil)
        }
    }

    // MARK: - Main Burn Action

    func startBurn() {
        guard canStartBurn else { return }
        let currentSource = source
        let spd = UInt32(speedX)
        let stream12 = useStreamW12
        let doFinalize = finalizeDisc
        let doCloseSess = !finalizeDisc && closeSessionOnly
        let doVerify = verifyAfter
        let doSums = generateSHA256
        let doMusicIdx = generateSnowLotusIndex
        let doStrip = stripAppleJunk
        let keepISO = keepTempISO
        let fmt = imageFormat
        let label = sanitizeVolumeLabel(volumeLabel)
        let shouldRewriteISOLabel = isoLabelSupported && label != isoLoadedLabel

        beginOperation("prepare", label: "准备刻录任务…", totalBytes: currentSource.estimatedBytes)

        work.async {
            var isoToBurn: URL?
            var tempIsoToDelete: URL?
            var tempStageToDelete: URL?

            defer {
                if let st = tempStageToDelete { try? FileManager.default.removeItem(at: st) }
                if let ti = tempIsoToDelete, !keepISO { try? FileManager.default.removeItem(at: ti) }
            }

            switch currentSource {
            case .none:
                DispatchQueue.main.async { self.endOperation() }
                return
            case let .iso(url, _, _):
                if shouldRewriteISOLabel {
                    do {
                        let applied = try ISOVolumeLabel.rewrite(url: url, newLabel: label)
                        DispatchQueue.main.async {
                            self.volumeLabel = applied
                            self.isoLoadedLabel = applied
                            self.log(.ok, "刻录前已更新镜像卷标为：\(applied)（仅重写卷标头，数据区未改动）")
                        }
                    } catch {
                        let msg = error.localizedDescription
                        DispatchQueue.main.async {
                            self.log(.error, "更新 ISO 卷标失败：\(msg)")
                            self.outcome = OutcomeReport(
                                passed: false, title: "卷标修改未完成", subtitle: msg,
                                writeSha256: "", readSha256: "", summaryLine: "未触碰光盘，可调整卷标后重试。"
                            )
                            self.endOperation()
                        }
                        return
                    }
                }
                isoToBurn = url
            case let .folder(folderURL, _, totalBytes, _):
                do {
                    let (isoURL, stageURL) = try self.packageFolderToISO(
                        folderURL: folderURL,
                        outputURL: nil,
                        volumeLabel: label,
                        format: fmt,
                        totalBytes: totalBytes,
                        stripJunk: doStrip,
                        generateSums: doSums,
                        generateLotusIdx: doMusicIdx
                    )
                    isoToBurn = isoURL
                    tempIsoToDelete = isoURL
                    tempStageToDelete = stageURL
                } catch {
                    let msg = error.localizedDescription
                    DispatchQueue.main.async {
                        self.log(.error, "镜像封装失败：\(msg)")
                        self.outcome = OutcomeReport(
                            passed: false, title: "镜像封装未完成", subtitle: msg,
                            writeSha256: "", readSha256: "", summaryLine: "未触碰光盘，可调整设置后重试。"
                        )
                        self.endOperation()
                    }
                    return
                }
            }

            guard let isoURL = isoToBurn, self.cancelFlagPtr.pointee == 0 else {
                DispatchQueue.main.async { self.endOperation() }
                return
            }

            let box = CallbackBox(self)
            let opaque = Unmanaged.passRetained(box).toOpaque()
            var result = SLBurnResult()
            let rc = isoURL.path.withCString { cPath in
                sl_burn_iso(
                    cPath, spd, stream12, doCloseSess, doFinalize, doVerify,
                    self.cancelFlagPtr, cProgressBridge, opaque, &result
                )
            }
            Unmanaged<CallbackBox>.fromOpaque(opaque).release()
            self.finishWithBurnResult(rc: rc, result: result, titlePrefix: "刻录", keptISO: keepISO ? tempIsoToDelete : nil)
        }
    }

    private func packageFolderToISO(
        folderURL: URL,
        outputURL: URL?,
        volumeLabel: String,
        format: ImageFormat,
        totalBytes: UInt64,
        stripJunk: Bool,
        generateSums: Bool,
        generateLotusIdx: Bool
    ) throws -> (URL, URL?) {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory
        let isoURL: URL
        if let explicit = outputURL {
            if fm.fileExists(atPath: explicit.path) { try? fm.removeItem(at: explicit) }
            isoURL = explicit
        } else {
            let needBytes = totalBytes + max(64_000_000, totalBytes / 50)
            let sysFree = (try? tempRoot.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
                .volumeAvailableCapacityForImportantUsage).map { UInt64(max(0, $0)) } ?? 0
            let parentDir = folderURL.deletingLastPathComponent()
            let parentFree = (try? parentDir.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
                .volumeAvailableCapacityForImportantUsage).map { UInt64(max(0, $0)) } ?? 0
            let outBase: URL
            if sysFree >= needBytes { outBase = tempRoot }
            else if parentFree >= needBytes { outBase = parentDir }
            else {
                throw NSError(domain: "SnowLeopard", code: 1, userInfo: [
                    NSLocalizedDescriptionKey: "磁盘临时空间不足（需要约 \(formatGiB(needBytes)) 存放临时镜像）。"
                ])
            }
            isoURL = outBase.appendingPathComponent("SnowLeopard_\(volumeLabel)_\(Int(Date().timeIntervalSince1970)).iso")
        }

        var packSource = folderURL
        var stageDir: URL?

        if stripJunk || generateSums || generateLotusIdx {
            let candidateStage = tempRoot.appendingPathComponent("SnowLeopardStage_\(UUID().uuidString)")
            let cp = Process()
            cp.executableURL = URL(fileURLWithPath: "/bin/cp")
            cp.arguments = ["-cR", folderURL.path, candidateStage.path]
            cp.standardError = FileHandle.nullDevice
            cp.standardOutput = FileHandle.nullDevice
            if (try? cp.run()) != nil {
                cp.waitUntilExit()
                if cp.terminationStatus == 0 {
                    stageDir = candidateStage
                    packSource = candidateStage
                    if stripJunk, let e = fm.enumerator(at: candidateStage, includingPropertiesForKeys: nil) {
                        var toRemove = [URL]()
                        for case let u as URL in e {
                            let n = u.lastPathComponent
                            if n == ".DS_Store" || n.hasPrefix("._") || n == ".Spotlight-V100" || n == ".Trashes" {
                                toRemove.append(u)
                            }
                        }
                        for u in toRemove { try? fm.removeItem(at: u) }
                    }
                    log(.info, "已建立临时打包区（APFS 上使用零空间克隆；不改动原始文件）。")
                } else {
                    try? fm.removeItem(at: candidateStage)
                }
            }
        }

        if generateSums || generateLotusIdx {
            DispatchQueue.main.async {
                self.phase = "package"
                self.phaseLabel = generateLotusIdx ? "正在生成校验清单与雪莲音乐索引…" : "正在生成 SHA256SUMS.txt…"
            }
            try generateManifestAndMusicIndex(
                in: packSource,
                volumeLabel: volumeLabel,
                totalBytes: totalBytes,
                writeSums: generateSums,
                writeLotusIndex: generateLotusIdx
            )
        }

        DispatchQueue.main.async {
            self.phase = "package"
            self.phaseLabel = "正在封装 \(format.rawValue) 镜像…"
            self.progress = 0.55
        }
        log(.info, "封装镜像（\(format.rawValue)，卷标：\(volumeLabel)）…")

        let hdi = Process()
        let errPipe = Pipe()
        hdi.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
        hdi.arguments = format.hdiutilArgs(volumeLabel: volumeLabel, outPath: isoURL.path, srcPath: packSource.path)
        hdi.standardError = errPipe
        hdi.standardOutput = FileHandle.nullDevice
        DispatchQueue.main.async { self.activeProcess = hdi }
        try hdi.run()
        hdi.waitUntilExit()
        if cancelFlagPtr.pointee != 0 {
            try? fm.removeItem(at: isoURL)
            throw NSError(domain: "SnowLeopard", code: 2, userInfo: [NSLocalizedDescriptionKey: "用户已取消镜像封装。"])
        }
        guard hdi.terminationStatus == 0 else {
            let errText = String(decoding: errPipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            throw NSError(domain: "SnowLeopard", code: 3, userInfo: [
                NSLocalizedDescriptionKey: errText.isEmpty ? "镜像封装工具返回错误代码 \(hdi.terminationStatus)" : errText
            ])
        }
        let isoSize = (try? fm.attributesOfItem(atPath: isoURL.path)[.size] as? UInt64) ?? 0
        log(.ok, "镜像封装完成（\(format.rawValue)）：\(formatBytes(isoSize))")
        return (isoURL, stageDir)
    }

    private func generateManifestAndMusicIndex(
        in root: URL,
        volumeLabel: String,
        totalBytes: UInt64,
        writeSums: Bool,
        writeLotusIndex: Bool
    ) throws {
        let fm = FileManager.default
        let audioExts: Set<String> = ["wav", "flac", "m4a", "aif", "aiff", "mp3"]
        let coverStems: Set<String> = ["cover", "folder", "front", "album"]
        let coverExts: Set<String> = ["jpg", "jpeg", "png", "webp"]

        var files = [URL]()
        var dirCovers = [URL: URL]()
        if let e = fm.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]) {
            for case let u as URL in e {
                let n = u.lastPathComponent
                if n == "SHA256SUMS.txt" || n == "snowlotus-index.json" || n == ".DS_Store" || n.hasPrefix("._") { continue }
                if (try? u.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true {
                    let std = u.standardizedFileURL
                    files.append(std)
                    let ext = std.pathExtension.lowercased()
                    if coverExts.contains(ext) {
                        let parent = std.deletingLastPathComponent()
                        let stem = std.deletingPathExtension().lastPathComponent.lowercased()
                        if coverStems.contains(stem) || dirCovers[parent] == nil {
                            dirCovers[parent] = std
                        }
                    }
                }
            }
        }
        files.sort { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
        let basePath = root.standardizedFileURL.path.hasSuffix("/")
            ? root.standardizedFileURL.path
            : root.standardizedFileURL.path + "/"

        var lines = [String]()
        var albumTracks = [URL: [SLMusicIndex.TrackItem]]()
        var done: UInt64 = 0

        for u in files {
            if cancelFlagPtr.pointee != 0 {
                throw NSError(domain: "SnowLeopard", code: 2, userInfo: [NSLocalizedDescriptionKey: "用户取消。"])
            }
            let digest = try sha256File(u) { chunk in
                done += UInt64(chunk)
                if totalBytes > 0 {
                    let frac = min(0.5, Double(done) / Double(totalBytes) * 0.5)
                    DispatchQueue.main.async { self.progress = frac; self.bytesDone = done }
                }
            }
            let rel = u.path.hasPrefix(basePath) ? String(u.path.dropFirst(basePath.count)) : u.lastPathComponent
            lines.append("\(digest)  \(rel)")

            if writeLotusIndex && audioExts.contains(u.pathExtension.lowercased()) {
                var sr: Double? = nil, ch: UInt32? = nil, bits: Int? = nil, dur: Double? = nil
                if let af = try? AVAudioFile(forReading: u), af.processingFormat.sampleRate > 0 {
                    sr = af.processingFormat.sampleRate
                    ch = af.processingFormat.channelCount
                    let b = Int(af.fileFormat.streamDescription.pointee.mBitsPerChannel)
                    bits = b > 0 ? b : (af.fileFormat.settings[AVLinearPCMBitDepthKey] as? Int)
                    dur = Double(af.length) / af.processingFormat.sampleRate
                }
                let parent = u.deletingLastPathComponent()
                albumTracks[parent, default: []].append(SLMusicIndex.TrackItem(
                    path: rel,
                    filename: u.lastPathComponent,
                    title: u.deletingPathExtension().lastPathComponent,
                    sampleRate: sr,
                    channels: ch,
                    bitDepth: bits,
                    duration: dur,
                    sha256: digest
                ))
            }
        }

        if writeSums {
            try (lines.joined(separator: "\n") + "\n").write(
                to: root.appendingPathComponent("SHA256SUMS.txt"),
                atomically: true,
                encoding: .utf8
            )
            log(.ok, "已生成 SHA256SUMS.txt（\(lines.count) 项文件校验值）。")
        }

        if writeLotusIndex && !albumTracks.isEmpty {
            let sortedDirs = albumTracks.keys.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
            var albums = [SLMusicIndex.AlbumItem]()
            for dir in sortedDirs {
                let relDir = dir.path == root.standardizedFileURL.path
                    ? "."
                    : (dir.path.hasPrefix(basePath) ? String(dir.path.dropFirst(basePath.count)) : dir.lastPathComponent)
                let parts = relDir == "." ? [] : relDir.split(separator: "/").map(String.init)
                let title = parts.last ?? volumeLabel
                let artist = parts.count >= 2 ? parts[parts.count - 2] : ""
                let coverRel = dirCovers[dir].map { c -> String in
                    c.path.hasPrefix(basePath) ? String(c.path.dropFirst(basePath.count)) : c.lastPathComponent
                }
                albums.append(SLMusicIndex.AlbumItem(
                    id: relDir, title: title, artist: artist, folder: relDir,
                    cover: coverRel, tracks: albumTracks[dir] ?? []
                ))
            }
            let fmtDate = ISO8601DateFormatter().string(from: Date())
            let doc = SLMusicIndex(
                version: 1,
                generatedAt: fmtDate,
                volumeName: volumeLabel,
                albumCount: albums.count,
                trackCount: albums.reduce(0) { $0 + $1.tracks.count },
                albums: albums
            )
            let enc = JSONEncoder()
            enc.outputFormatting = [.prettyPrinted, .sortedKeys]
            try enc.encode(doc).write(to: root.appendingPathComponent("snowlotus-index.json"), options: .atomic)
            log(.ok, "已生成雪莲专用索引 snowlotus-index.json（\(doc.albumCount) 张专辑，\(doc.trackCount) 首曲目）。")
        }
    }

    // MARK: - Rewritable Erase / Manual Close & Finalize / Write Test / Raw Verify

    func runDangerAction(_ action: DangerAction) {
        guard !busy, !scanning else { return }
        switch action {
        case .eraseQuick:
            beginOperation("erase", label: "擦除 / 格式化可擦写光盘…", totalBytes: 1000)
            work.async {
                let box = CallbackBox(self)
                let opaque = Unmanaged.passRetained(box).toOpaque()
                var result = SLBurnResult()
                let rc = sl_blank_rewritable(false, self.cancelFlagPtr, cProgressBridge, opaque, &result)
                Unmanaged<CallbackBox>.fromOpaque(opaque).release()
                self.finishWithBurnResult(rc: rc, result: result, titlePrefix: "擦除 / 格式化", keptISO: nil)
            }
        case .eraseFull:
            beginOperation("erase", label: "完整格式化可擦写光盘…", totalBytes: 1000)
            work.async {
                let box = CallbackBox(self)
                let opaque = Unmanaged.passRetained(box).toOpaque()
                var result = SLBurnResult()
                let rc = sl_blank_rewritable(true, self.cancelFlagPtr, cProgressBridge, opaque, &result)
                Unmanaged<CallbackBox>.fromOpaque(opaque).release()
                self.finishWithBurnResult(rc: rc, result: result, titlePrefix: "完整格式化", keptISO: nil)
            }
        case .closeSession:
            beginOperation("close", label: "关闭当前会话（保留可追加）…", totalBytes: 100)
            work.async {
                let box = CallbackBox(self)
                let opaque = Unmanaged.passRetained(box).toOpaque()
                var result = SLBurnResult()
                let rc = sl_close_disc(false, self.cancelFlagPtr, cProgressBridge, opaque, &result)
                Unmanaged<CallbackBox>.fromOpaque(opaque).release()
                self.finishWithBurnResult(rc: rc, result: result, titlePrefix: "关闭会话", keptISO: nil)
            }
        case .finalizeDisc:
            beginOperation("close", label: "永久封盘为只读光盘…", totalBytes: 100)
            work.async {
                let box = CallbackBox(self)
                let opaque = Unmanaged.passRetained(box).toOpaque()
                var result = SLBurnResult()
                let rc = sl_close_disc(true, self.cancelFlagPtr, cProgressBridge, opaque, &result)
                Unmanaged<CallbackBox>.fromOpaque(opaque).release()
                self.finishWithBurnResult(rc: rc, result: result, titlePrefix: "永久封盘", keptISO: nil)
            }
        }
    }

    func startWriteTest() {
        guard !busy, !scanning, drive.hasMedia, drive.canWrite else { return }
        let mib = UInt32(testMiB)
        let spd = UInt32(testSpeedX)
        let stream12 = testStreamW12
        let seed = UInt64(Date().timeIntervalSince1970) ^ 0x20261223CAFEBABE
        beginOperation("prepare", label: "不封盘写入测试（\(mib) MiB · \(spd)x）", totalBytes: UInt64(mib) * 1_048_576)

        work.async {
            let box = CallbackBox(self)
            let opaque = Unmanaged.passRetained(box).toOpaque()
            var result = SLBurnResult()
            let rc = sl_write_test(mib, spd, stream12, seed, self.cancelFlagPtr, cProgressBridge, opaque, &result)
            Unmanaged<CallbackBox>.fromOpaque(opaque).release()
            self.finishWithBurnResult(rc: rc, result: result, titlePrefix: "不封盘压测", keptISO: nil)
        }
    }

    func startRawVerify(track: TrackRow) {
        guard !busy, !scanning, drive.hasMedia else { return }
        let sectors = track.trackSize > track.freeBlocks ? (track.trackSize - track.freeBlocks) : 0
        guard sectors > 0 else {
            alertError = "第 \(track.trackNo) 轨没有已写入扇区可校验。"
            return
        }
        let scanSectors = min(sectors, track.lraValid && track.lra >= track.startAddr ? (track.lra - track.startAddr + 1) : sectors)
        beginOperation("verify", label: "扫描第 \(track.trackNo) 轨（\(formatBytes(UInt64(scanSectors) * 2048))）",
                       totalBytes: UInt64(scanSectors) * 2048)

        work.async {
            let box = CallbackBox(self)
            let opaque = Unmanaged.passRetained(box).toOpaque()
            var result = SLBurnResult()
            let rc = sl_verify_sectors(track.startAddr, scanSectors, nil, true, self.cancelFlagPtr, cProgressBridge, opaque, &result)
            Unmanaged<CallbackBox>.fromOpaque(opaque).release()
            self.finishWithBurnResult(rc: rc, result: result, titlePrefix: "扇区健康扫描", keptISO: nil)
        }
    }

    func verifyMountedSHA256Sums(at folder: URL? = nil) {
        let target: URL
        if let f = folder {
            target = f
        } else if let m = mountedDiscURL {
            target = m
        } else {
            let p = NSOpenPanel()
            p.title = "选择包含 SHA256SUMS.txt 的光盘卷或文件夹"
            p.canChooseFiles = false
            p.canChooseDirectories = true
            guard p.runModal() == .OK, let u = p.url else { return }
            target = u
        }

        let sumsURL = target.appendingPathComponent("SHA256SUMS.txt")
        guard let text = try? String(contentsOf: sumsURL, encoding: .utf8) else {
            alertError = "在「\(target.lastPathComponent)」根目录未找到 SHA256SUMS.txt。"
            return
        }
        let entries = parseSHA256Sums(text)
        guard !entries.isEmpty else {
            alertError = "SHA256SUMS.txt 内容为空或格式无法识别。"
            return
        }

        shaReport = nil
        beginOperation("readback", label: "核验清单（共 \(entries.count) 项）", totalBytes: 1)
        log(.info, "开始核验 \(target.lastPathComponent)/SHA256SUMS.txt（共 \(entries.count) 项）…")

        work.async {
            let t0 = Date()
            var totalBytes: UInt64 = 0
            for e in entries {
                let u = target.appendingPathComponent(e.path)
                totalBytes += (try? FileManager.default.attributesOfItem(atPath: u.path)[.size] as? UInt64) ?? 0
            }
            DispatchQueue.main.async { self.bytesTotal = max(1, totalBytes) }

            var okCount = 0
            var failed = [String]()
            var doneBytes: UInt64 = 0
            var lastTick = Date()
            var lastBytes: UInt64 = 0

            for (i, e) in entries.enumerated() {
                if self.cancelFlagPtr.pointee != 0 { break }
                let fileURL = target.appendingPathComponent(e.path)
                DispatchQueue.main.async {
                    self.phaseLabel = "核验 (\(i + 1)/\(entries.count))：\(fileURL.lastPathComponent)"
                }
                do {
                    let actual = try self.sha256File(fileURL) { chunk in
                        doneBytes += UInt64(chunk)
                        let now = Date()
                        if now.timeIntervalSince(lastTick) >= 0.35 {
                            let dt = now.timeIntervalSince(lastTick)
                            let cur = Double(doneBytes - lastBytes) / 1_048_576.0 / max(dt, 0.01)
                            let avg = Double(doneBytes) / 1_048_576.0 / max(now.timeIntervalSince(t0), 0.01)
                            DispatchQueue.main.async {
                                self.bytesDone = doneBytes
                                self.progress = Double(doneBytes) / Double(max(1, totalBytes))
                                self.curMBps = cur
                                self.avgMBps = avg
                                self.curSpeedX = cur / 4.287
                                self.speedSamples.append(cur)
                                if self.speedSamples.count > 90 { self.speedSamples.removeFirst() }
                            }
                            lastTick = now
                            lastBytes = doneBytes
                        }
                    }
                    if actual == e.hash {
                        okCount += 1
                    } else {
                        failed.append("\(e.path)（哈希不符）")
                        self.log(.error, "[异常] \(e.path) 哈希不符：期望 \(e.hash.prefix(12))… 实际 \(actual.prefix(12))…")
                    }
                } catch {
                    failed.append("\(e.path)（读取失败）")
                    self.log(.error, "[异常] 无法读取 \(e.path)：\(error.localizedDescription)")
                }
            }

            let elapsed = Date().timeIntervalSince(t0)
            let rep = SHA256FileReport(
                volumeName: target.lastPathComponent,
                totalFiles: entries.count,
                okCount: okCount,
                failedFiles: failed,
                elapsedSec: elapsed
            )
            DispatchQueue.main.async {
                self.shaReport = rep
                if self.cancelFlagPtr.pointee != 0 {
                    self.log(.warn, "用户取消了文件清单核验。")
                } else if failed.isEmpty {
                    self.log(.ok, "文件核验 100% 通过：\(okCount)/\(entries.count) 项全部一致（耗时 \(formatDuration(elapsed))）。")
                } else {
                    self.log(.error, "文件核验发现 \(failed.count) 项异常！")
                }
                self.endOperation()
            }
        }
    }

    private func sha256File(_ url: URL, onChunk: (Int) -> Void) throws -> String {
        let fh = try FileHandle(forReadingFrom: url)
        defer { try? fh.close() }
        var hasher = SHA256()
        while true {
            if cancelFlagPtr.pointee != 0 {
                throw NSError(domain: "SnowLeopard", code: 2, userInfo: [NSLocalizedDescriptionKey: "已取消"])
            }
            let data = try fh.read(upToCount: 1_048_576) ?? Data()
            if data.isEmpty { break }
            hasher.update(data: data)
            onChunk(data.count)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private func finishWithBurnResult(rc: Int32, result: SLBurnResult, titlePrefix: String, keptISO: URL?) {
        var r = result
        func cstr(_ ptr: UnsafeRawPointer, _ maxLen: Int) -> String {
            let b = ptr.assumingMemoryBound(to: CChar.self)
            var arr = [UInt8]()
            for i in 0 ..< maxLen {
                let c = UInt8(bitPattern: b[i])
                if c == 0 { break }
                arr.append(c)
            }
            return String(decoding: arr, as: UTF8.self)
        }
        let wSha = withUnsafeBytes(of: &r.writeSha256) { cstr($0.baseAddress!, 65) }
        let rSha = withUnsafeBytes(of: &r.readSha256) { cstr($0.baseAddress!, 65) }
        let errTxt = withUnsafeBytes(of: &r.errorMsg) { cstr($0.baseAddress!, 512) }

        DispatchQueue.main.async {
            if rc == 0 && r.passed {
                let isBurn = titlePrefix == "刻录"
                let hadReadback = r.verifySec > 0 || r.readSec > 0
                let verified = hadReadback && r.shaMatch && !rSha.isEmpty
                var parts = [String]()
                if r.writeSec > 0 && r.avgWriteMBps > 0 {
                    parts.append("写入 \(String(format: "%.2f", r.avgWriteMBps)) MB/s (\(formatDuration(r.writeSec)))")
                } else if r.writeSec > 0 {
                    parts.append("耗时 \(formatDuration(r.writeSec))")
                }
                if r.closeSec > 0 {
                    parts.append("封盘/关会话 \(formatDuration(r.closeSec))")
                }
                if hadReadback {
                    parts.append("校验/读取 \(String(format: "%.2f", r.avgReadMBps)) MB/s (\(formatDuration(r.verifySec + r.readSec)))")
                }
                if isBurn && !hadReadback {
                    parts.append("未执行刻后校验")
                } else {
                    parts.append("0 错误 · \(r.lwipRetries) 重试")
                }
                let title: String
                let subtitle: String
                if isBurn {
                    title = verified ? "刻录校验通过" : "刻录完成（未校验）"
                    subtitle = verified ? "硬件扫描与 SHA-256 逐字节回读一致" : "写入与收尾完成；本次未执行刻后校验"
                } else {
                    title = "\(titlePrefix)完成"
                    subtitle = verified ? "硬件扫描与 SHA-256 逐字节回读一致" : "操作已顺利完成"
                }
                self.outcome = OutcomeReport(
                    passed: true,
                    title: title,
                    subtitle: subtitle,
                    writeSha256: wSha,
                    readSha256: rSha,
                    summaryLine: parts.joined(separator: " · "),
                    createdISO: keptISO
                )
            } else if r.canceled || rc == 1 {
                self.outcome = OutcomeReport(
                    passed: false,
                    title: "\(titlePrefix)已安全中止",
                    subtitle: errTxt.isEmpty ? "用户主动中止。" : errTxt,
                    writeSha256: wSha,
                    readSha256: rSha,
                    summaryLine: "已完成缓冲收尾。"
                )
            } else {
                self.outcome = OutcomeReport(
                    passed: false,
                    title: "\(titlePrefix)未通过",
                    subtitle: errTxt.isEmpty ? "底层返回错误码 \(rc)" : errTxt,
                    writeSha256: wSha,
                    readSha256: rSha,
                    summaryLine: "光头校验错 \(r.verifyErrors) · 读取错 \(r.readErrors) · 数据错 \(r.dataErrors)"
                )
            }
            self.endOperation()
        }
    }

    func ejectDisc() {
        guard !busy, !scanning else { return }
        scanning = true
        work.async {
            var buf = [CChar](repeating: 0, count: 256)
            let ok = sl_eject_drive(&buf, 256)
            let msg = String(cString: buf)
            DispatchQueue.main.async {
                self.scanning = false
                if ok {
                    self.log(.ok, "光盘已安全推出。")
                    self.refreshAll()
                } else {
                    self.alertError = msg.isEmpty ? "退盘失败。" : msg
                    self.log(.error, self.alertError)
                }
            }
        }
    }

    func exportLogs() {
        let p = NSSavePanel()
        p.nameFieldStringValue = "雪豹日志-\(Int(Date().timeIntervalSince1970)).log"
        if p.runModal() == .OK, let u = p.url {
            let text = logs.map { "[\($0.time)] \($0.text)" }.joined(separator: "\n") + "\n"
            try? text.write(to: u, atomically: true, encoding: .utf8)
        }
    }
}
