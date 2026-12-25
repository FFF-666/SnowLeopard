package main

import (
	"encoding/binary"
	"errors"
	"fmt"
	"io"
	"os"
	"strings"
	"unicode/utf16"
)

const isoSectorSize = 2048

// udfCRC16 computes the ECMA-167 CRC-16 (poly 0x1021, init 0).
func udfCRC16(data []byte) uint16 {
	var crc uint16
	for _, b := range data {
		crc ^= uint16(b) << 8
		for i := 0; i < 8; i++ {
			if crc&0x8000 != 0 {
				crc = (crc << 1) ^ 0x1021
			} else {
				crc <<= 1
			}
		}
	}
	return crc
}

func udfTagChecksum(sec []byte) byte {
	var sum uint16
	for i := 0; i < 16; i++ {
		if i == 4 {
			continue
		}
		sum += uint16(sec[i])
	}
	return byte(sum & 0xFF)
}

func updateUDFTagCRC(sec []byte) {
	if len(sec) < 16 {
		return
	}
	descLen := int(binary.LittleEndian.Uint16(sec[10:12]))
	if descLen > 0 && 16+descLen <= len(sec) {
		binary.LittleEndian.PutUint16(sec[8:10], udfCRC16(sec[16:16+descLen]))
	}
	sec[4] = udfTagChecksum(sec)
}

func decodeOSTA(b []byte) string {
	if len(b) < 2 {
		return ""
	}
	comp := b[0]
	totalLen := int(b[len(b)-1])
	if totalLen <= 1 || totalLen > len(b)-1 {
		totalLen = len(b) - 1
	}
	data := b[1:totalLen]
	switch comp {
	case 8:
		if idx := strings.IndexByte(string(data), 0); idx >= 0 {
			data = data[:idx]
		}
		return strings.TrimSpace(string(data))
	case 16:
		n := len(data) / 2
		u16 := make([]uint16, 0, n)
		for i := 0; i < n; i++ {
			v := binary.BigEndian.Uint16(data[i*2 : i*2+2])
			if v == 0 {
				break
			}
			u16 = append(u16, v)
		}
		return strings.TrimSpace(string(utf16.Decode(u16)))
	default:
		return ""
	}
}

func encodeOSTA(label string, fieldLen int) ([]byte, error) {
	out := make([]byte, fieldLen)
	if fieldLen < 2 {
		return nil, errors.New("field too short")
	}
	isASCII := true
	for _, r := range label {
		if r > 0x7F {
			isASCII = false
			break
		}
	}
	if isASCII {
		raw := []byte(label)
		if len(raw) > fieldLen-2 {
			return nil, fmt.Errorf("英文卷标过长：最多 %d 个字符", fieldLen-2)
		}
		out[0] = 8
		copy(out[1:], raw)
		out[fieldLen-1] = byte(len(raw) + 1)
		return out, nil
	}
	u16 := utf16.Encode([]rune(label))
	if len(u16)*2 > fieldLen-2 {
		return nil, fmt.Errorf("中文/Unicode 卷标过长：最多 %d 个字符", (fieldLen-2)/2)
	}
	out[0] = 16
	for i, v := range u16 {
		binary.BigEndian.PutUint16(out[1+i*2:3+i*2], v)
	}
	out[fieldLen-1] = byte(len(u16)*2 + 1)
	return out, nil
}

// ISOVolumeInfo describes the detected labels inside an ISO image.
type ISOVolumeInfo struct {
	HasISO9660 bool   `json:"hasISO9660"`
	HasJoliet  bool   `json:"hasJoliet"`
	HasUDF     bool   `json:"hasUDF"`
	Label      string `json:"label"`
	ISO9660    string `json:"iso9660"`
	Joliet     string `json:"joliet"`
	UDF        string `json:"udf"`
	MaxASCII   int    `json:"maxASCII"`
	MaxUnicode int    `json:"maxUnicode"`
}

func sanitizeISO9660Label(s string) string {
	var b strings.Builder
	for _, r := range strings.ToUpper(s) {
		if (r >= 'A' && r <= 'Z') || (r >= '0' && r <= '9') || r == '_' {
			b.WriteRune(r)
		} else if r == ' ' || r == '-' {
			b.WriteByte('_')
		}
		if b.Len() >= 32 {
			break
		}
	}
	if b.Len() == 0 {
		return "SNOWLEOPARD"
	}
	return b.String()
}

func decodeUTF16BE(b []byte) string {
	n := len(b) / 2
	u16 := make([]uint16, 0, n)
	for i := 0; i < n; i++ {
		u16 = append(u16, binary.BigEndian.Uint16(b[i*2:i*2+2]))
	}
	return strings.TrimRight(string(utf16.Decode(u16)), "\x00 ")
}

func encodeUTF16BE(s string, fieldLen int) []byte {
	out := make([]byte, fieldLen)
	u16 := utf16.Encode([]rune(s))
	max := fieldLen / 2
	if len(u16) > max {
		u16 = u16[:max]
	}
	for i, v := range u16 {
		binary.BigEndian.PutUint16(out[i*2:i*2+2], v)
	}
	return out
}

func readSector(f *os.File, lba uint64, buf []byte) bool {
	if _, err := f.ReadAt(buf[:isoSectorSize], int64(lba*isoSectorSize)); err != nil {
		return false
	}
	return true
}

func isValidUDFTag(sec []byte, tagID uint16) bool {
	if len(sec) < 16 {
		return false
	}
	if binary.LittleEndian.Uint16(sec[0:2]) != tagID {
		return false
	}
	return sec[4] == udfTagChecksum(sec)
}

func readISOVolumeInfo(path string) (ISOVolumeInfo, error) {
	f, err := os.Open(path)
	if err != nil {
		return ISOVolumeInfo{}, err
	}
	defer f.Close()
	info := ISOVolumeInfo{MaxASCII: 30, MaxUnicode: 15}
	sec := make([]byte, isoSectorSize)

	// ISO9660 / Joliet volume descriptors start at sector 16.
	for lba := uint64(16); lba < 64; lba++ {
		if !readSector(f, lba, sec) {
			break
		}
		if string(sec[1:6]) != "CD001" {
			break
		}
		typ := sec[0]
		if typ == 255 {
			break
		}
		if typ == 1 {
			info.HasISO9660 = true
			info.ISO9660 = strings.TrimSpace(string(sec[40:72]))
		} else if typ == 2 {
			info.HasJoliet = true
			info.Joliet = decodeUTF16BE(sec[40:72])
		}
	}

	// UDF Anchor Volume Descriptor Pointer at sector 256.
	if readSector(f, 256, sec) && isValidUDFTag(sec, 2) {
		mvdsLen := uint64(binary.LittleEndian.Uint32(sec[16:20]))
		mvdsLoc := uint64(binary.LittleEndian.Uint32(sec[20:24]))
		sectors := mvdsLen / isoSectorSize
		if sectors > 64 {
			sectors = 64
		}
		for i := uint64(0); i < sectors; i++ {
			if !readSector(f, mvdsLoc+i, sec) {
				break
			}
			if isValidUDFTag(sec, 1) { // PVD
				info.HasUDF = true
				info.UDF = decodeOSTA(sec[24:56])
				break
			}
		}
	}

	switch {
	case info.UDF != "":
		info.Label = info.UDF
	case info.Joliet != "":
		info.Label = info.Joliet
	default:
		info.Label = info.ISO9660
	}
	if !info.HasUDF && info.HasISO9660 && !info.HasJoliet {
		info.MaxASCII = 32
		info.MaxUnicode = 0
	}
	return info, nil
}

// rewriteISOVolumeLabel rewrites UDF 1.50/2.01 (MVDS/RVDS/FSD) and ISO9660/Joliet labels in place.
func rewriteISOVolumeLabel(path, newLabel string) (ISOVolumeInfo, error) {
	newLabel = strings.TrimSpace(newLabel)
	if newLabel == "" {
		return ISOVolumeInfo{}, errors.New("卷标不能为空")
	}
	info, err := readISOVolumeInfo(path)
	if err != nil {
		return ISOVolumeInfo{}, err
	}
	if !info.HasUDF && !info.HasISO9660 && !info.HasJoliet {
		return ISOVolumeInfo{}, errors.New("未识别到 UDF 或 ISO9660 卷标描述符")
	}
	var osta32 []byte
	var osta128 []byte
	if info.HasUDF {
		osta32, err = encodeOSTA(newLabel, 32)
		if err != nil {
			return ISOVolumeInfo{}, err
		}
		osta128, err = encodeOSTA(newLabel, 128)
		if err != nil {
			return ISOVolumeInfo{}, err
		}
	}
	f, err := os.OpenFile(path, os.O_RDWR, 0)
	if err != nil {
		return ISOVolumeInfo{}, err
	}
	defer f.Close()
	sec := make([]byte, isoSectorSize)

	// 1. ISO9660 & Joliet
	for lba := uint64(16); lba < 64; lba++ {
		if !readSector(f, lba, sec) {
			break
		}
		if string(sec[1:6]) != "CD001" {
			break
		}
		typ := sec[0]
		if typ == 255 {
			break
		}
		if typ == 1 {
			padded := []byte(fmt.Sprintf("%-32s", sanitizeISO9660Label(newLabel)))
			copy(sec[40:72], padded[:32])
			if _, err := f.WriteAt(sec, int64(lba*isoSectorSize)); err != nil {
				return ISOVolumeInfo{}, err
			}
		} else if typ == 2 {
			copy(sec[40:72], encodeUTF16BE(newLabel, 32))
			if _, err := f.WriteAt(sec, int64(lba*isoSectorSize)); err != nil {
				return ISOVolumeInfo{}, err
			}
		}
	}

	// 2. UDF MVDS + RVDS + FSD
	if info.HasUDF && readSector(f, 256, sec) && isValidUDFTag(sec, 2) {
		mvdsLen := uint64(binary.LittleEndian.Uint32(sec[16:20]))
		mvdsLoc := uint64(binary.LittleEndian.Uint32(sec[20:24]))
		rvdsLen := uint64(binary.LittleEndian.Uint32(sec[24:28]))
		rvdsLoc := uint64(binary.LittleEndian.Uint32(sec[28:32]))

		var partStart uint64
		var fsdRel uint64
		hasPart, hasFSD := false, false

		patchVDS := func(loc, length uint64) error {
			sectors := length / isoSectorSize
			if sectors > 64 {
				sectors = 64
			}
			for i := uint64(0); i < sectors; i++ {
				curLBA := loc + i
				if !readSector(f, curLBA, sec) {
					break
				}
				tag := binary.LittleEndian.Uint16(sec[0:2])
				if sec[4] != udfTagChecksum(sec) {
					continue
				}
				switch tag {
				case 1: // PVD: VolumeIdentifier at offset 24..55
					copy(sec[24:56], osta32)
					updateUDFTagCRC(sec)
					if _, err := f.WriteAt(sec, int64(curLBA*isoSectorSize)); err != nil {
						return err
					}
				case 4: // IUVD: LogicalVolumeIdentifier at offset 248..375 (after ImplementationUse? LVIdentifier is offset 248 in ECMA-167 / UDF 1.50+)
					// In UDF IUVD: Tag(16) + Seq(4) + ImplId(32) + LVCharSet(64) + LVIdentifier(128) = offset 116..243!
					copy(sec[116:244], osta128)
					updateUDFTagCRC(sec)
					if _, err := f.WriteAt(sec, int64(curLBA*isoSectorSize)); err != nil {
						return err
					}
				case 5: // Partition Descriptor: starting location at 188..191
					if !hasPart {
						partStart = uint64(binary.LittleEndian.Uint32(sec[188:192]))
						hasPart = true
					}
				case 6: // LVD: LogicalVolumeIdentifier at offset 84..211, FSD addr at 248..263
					copy(sec[84:212], osta128)
					if !hasFSD {
						fsdRel = uint64(binary.LittleEndian.Uint32(sec[252:256]))
						hasFSD = true
					}
					updateUDFTagCRC(sec)
					if _, err := f.WriteAt(sec, int64(curLBA*isoSectorSize)); err != nil {
						return err
					}
				}
			}
			return nil
		}
		if err := patchVDS(mvdsLoc, mvdsLen); err != nil {
			return ISOVolumeInfo{}, err
		}
		if rvdsLen > 0 {
			if err := patchVDS(rvdsLoc, rvdsLen); err != nil {
				return ISOVolumeInfo{}, err
			}
		}
		if hasPart && hasFSD {
			fsdLBA := partStart + fsdRel
			if readSector(f, fsdLBA, sec) && isValidUDFTag(sec, 256) {
				// FSD LogicalVolumeIdentifier at offset 304..431
				copy(sec[304:432], osta128)
				updateUDFTagCRC(sec)
				if _, err := f.WriteAt(sec, int64(fsdLBA*isoSectorSize)); err != nil {
					return ISOVolumeInfo{}, err
				}
			}
		}
	}
	if err := f.Sync(); err != nil && !errors.Is(err, io.EOF) {
		return ISOVolumeInfo{}, err
	}
	return readISOVolumeInfo(path)
}
