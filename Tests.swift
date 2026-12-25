// Tests.swift — Unit tests for SnowLeopard v1.2.1 (ISO formats, presets, SHA256SUMS, C bridge)
import CryptoKit
import Foundation

@main
struct SnowLeopardTests {
    static func makeImage(format: ImageFormat, srcDir: URL, isoURL: URL) throws {
        let mk = Process()
        mk.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
        mk.arguments = format.hdiutilArgs(volumeLabel: "ORIG_DISC_01", outPath: isoURL.path, srcPath: srcDir.path)
        mk.standardOutput = FileHandle.nullDevice
        mk.standardError = FileHandle.nullDevice
        try mk.run()
        mk.waitUntilExit()
        precondition(mk.terminationStatus == 0, "hdiutil makehybrid failed for \(format.rawValue)")
    }

    static func fileSize(_ url: URL) throws -> UInt64 {
        (try FileManager.default.attributesOfItem(atPath: url.path)[.size] as? UInt64) ?? 0
    }

    static func mountAndCheck(isoURL: URL, expectedLabel: String, files: [String: String]) throws {
        let att = Process(), attOut = Pipe()
        att.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
        att.arguments = ["attach", "-readonly", "-nobrowse", "-plist", isoURL.path]
        att.standardOutput = attOut
        att.standardError = FileHandle.nullDevice
        try att.run()
        att.waitUntilExit()
        precondition(att.terminationStatus == 0, "hdiutil attach failed for \(isoURL.lastPathComponent)")
        let attData = attOut.fileHandleForReading.readDataToEndOfFile()
        guard let plist = try PropertyListSerialization.propertyList(from: attData, format: nil) as? [String: Any],
              let entities = plist["system-entities"] as? [[String: Any]],
              let mp = entities.compactMap({ $0["mount-point"] as? String }).first, !mp.isEmpty else {
            preconditionFailure("hdiutil did not report a mount point for \(isoURL.lastPathComponent)")
        }
        defer {
            let det = Process()
            det.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
            det.arguments = ["detach", mp]
            det.standardOutput = FileHandle.nullDevice
            det.standardError = FileHandle.nullDevice
            try? det.run()
            det.waitUntilExit()
        }
        precondition(URL(fileURLWithPath: mp).lastPathComponent == expectedLabel,
                     "mounted label mismatch for \(isoURL.lastPathComponent): \(mp)")
        for (relativePath, expected) in files {
            let fileURL = URL(fileURLWithPath: mp).appendingPathComponent(relativePath)
            let content = try String(contentsOf: fileURL, encoding: .utf8)
            precondition(content == expected, "file content mismatch after label rewrite: \(relativePath)")
        }
    }

    static func main() throws {
        // 1. Volume label sanitization
        precondition(sanitizeVolumeLabel("  My/Disc:01  ") == "My_Disc_01")
        precondition(sanitizeVolumeLabel("") == "SNOWLEOPARD_DISC")
        precondition(sanitizeVolumeLabel(String(repeating: "A", count: 50)).count == 31)

        // 2. All 4 ImageFormat hdiutil arguments
        let udf15 = ImageFormat.udf150.hdiutilArgs(volumeLabel: "D01", outPath: "/tmp/a.iso", srcPath: "/tmp/src")
        precondition(udf15.contains("-udf") && udf15.contains("1.50"))
        let udf20 = ImageFormat.udf201.hdiutilArgs(volumeLabel: "D01", outPath: "/tmp/a.iso", srcPath: "/tmp/src")
        precondition(udf20.contains("2.01"))
        let hyb = ImageFormat.hybrid.hdiutilArgs(volumeLabel: "D01", outPath: "/tmp/a.iso", srcPath: "/tmp/src")
        precondition(hyb.contains("-udf") && hyb.contains("-iso") && hyb.contains("-joliet"))
        let iso = ImageFormat.iso9660.hdiutilArgs(volumeLabel: "D01", outPath: "/tmp/a.iso", srcPath: "/tmp/src")
        precondition(iso.contains("-iso") && !iso.contains("-udf"))

        // 3. SHA256SUMS.txt parser
        let h1 = String(repeating: "a", count: 64)
        let h2 = String(repeating: "0123456789abcdef", count: 4)
        let sample = """
        # comment
        \(h1)  models/千问 4/model-01.gguf
        \(h2) *./README_光盘说明.md
        invalid line
        """
        let parsed = parseSHA256Sums(sample)
        precondition(parsed.count == 2)
        precondition(parsed[0].hash == h1 && parsed[0].path == "models/千问 4/model-01.gguf")
        precondition(parsed[1].hash == h2 && parsed[1].path == "README_光盘说明.md")

        // 4. Formatting helpers
        precondition(formatGiB(1_073_741_824) == "1.00 GiB")
        precondition(formatDuration(3665) == "1:01:05")
        precondition(formatDuration(95) == "01:35")

        // 5. ISO volume label read & in-place rewrite roundtrip across all 4 formats
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("sl_lbl_\(UUID().uuidString)")
        let srcDir = tmpDir.appendingPathComponent("src")
        try FileManager.default.createDirectory(at: srcDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        try "hello snow leopard".write(to: srcDir.appendingPathComponent("hello.txt"), atomically: true, encoding: .utf8)
        let srcSub = srcDir.appendingPathComponent("sub", isDirectory: true)
        try FileManager.default.createDirectory(at: srcSub, withIntermediateDirectories: true)
        try "snow leopard note".write(to: srcSub.appendingPathComponent("note.txt"), atomically: true, encoding: .utf8)
        let expectedFiles = ["hello.txt": "hello snow leopard", "sub/note.txt": "snow leopard note"]

        for (index, format) in ImageFormat.allCases.enumerated() {
            let isoURL = tmpDir.appendingPathComponent("test-\(index).iso")
            try makeImage(format: format, srcDir: srcDir, isoURL: isoURL)
            let origSize = try fileSize(isoURL)
            precondition(ISOVolumeLabel.read(from: isoURL) == "ORIG_DISC_01")

            let enLabel = "MUSIC_BD_2026"
            let appliedEn = try ISOVolumeLabel.rewrite(url: isoURL, newLabel: enLabel)
            precondition(appliedEn == enLabel)
            precondition(ISOVolumeLabel.read(from: isoURL) == enLabel)
            let afterEnSize = try fileSize(isoURL)
            precondition(afterEnSize == origSize)

            let zhLabel = "音乐归档盘2026"
            let appliedZh = try ISOVolumeLabel.rewrite(url: isoURL, newLabel: zhLabel)
            precondition(appliedZh == zhLabel)
            precondition(ISOVolumeLabel.read(from: isoURL) == zhLabel)
            let afterZhSize = try fileSize(isoURL)
            precondition(afterZhSize == origSize)

            // Mount each result and verify the mounted label / payload, not just bytes.
            try mountAndCheck(isoURL: isoURL, expectedLabel: zhLabel, files: expectedFiles)
            print("ISO label roundtrip OK: \(format.rawValue) (\(origSize) B)")

            if format == .udf150 {
                let valid30 = String(repeating: "A", count: 30)
                let applied30 = try ISOVolumeLabel.rewrite(url: isoURL, newLabel: valid30)
                precondition(applied30 == valid30)
                precondition(ISOVolumeLabel.read(from: isoURL) == valid30)
                let valid15 = String(repeating: "汉", count: 15)
                let applied15 = try ISOVolumeLabel.rewrite(url: isoURL, newLabel: valid15)
                precondition(applied15 == valid15)
                precondition(ISOVolumeLabel.read(from: isoURL) == valid15)

                var rejected31 = false
                do { _ = try ISOVolumeLabel.rewrite(url: isoURL, newLabel: String(repeating: "A", count: 31)) }
                catch ISOVolumeLabelError.labelTooLong { rejected31 = true }
                catch {}
                precondition(rejected31, "31 ASCII bytes should be rejected")

                var rejected16 = false
                do { _ = try ISOVolumeLabel.rewrite(url: isoURL, newLabel: String(repeating: "汉", count: 16)) }
                catch ISOVolumeLabelError.labelTooLong { rejected16 = true }
                catch {}
                precondition(rejected16, "16 UTF-16 code units should be rejected")
                print("ISO label boundaries OK: 30 Latin accepted, 15 UTF-16 units accepted, 31/16 rejected")
            }
            try FileManager.default.removeItem(at: isoURL)
        }

        // 6. Optional non-exclusive C probe bridge (never run while a burn is active)
        if CommandLine.arguments.contains("--with-drive") {
            var raw = SLDriveInfo()
            _ = sl_probe_drive(&raw)
            let snap = DriveSnapshot.from(raw)
            print("Drive probe bridge OK: found=\(snap.found) hasMedia=\(snap.hasMedia) profile=\(snap.profileName) rewritable=\(snap.isRewritable)")
        } else {
            print("Drive probe skipped (pass --with-drive to query the connected optical drive).")
        }
        print("SnowLeopard v1.2.1 unit tests ALL OK")
    }
}
