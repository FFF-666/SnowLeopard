//go:build windows

package main

import (
	"encoding/json"
	"fmt"
	"os/exec"
	"runtime"
	"strings"
	"syscall"
	"unsafe"
)

const (
	createNoWindow              = 0x08000000
	ioctlSCSIPassThroughDirect  = 0x0004D014
	scsiIoctlDataIn             = 1
	genericRead                 = 0x80000000
	genericWrite                = 0x40000000
	fileShareRead               = 1
	fileShareWrite              = 2
	openExisting                = 3
	esContinuous                = 0x80000000
	esSystemRequired            = 0x00000001
)

var (
	kernel32                    = syscall.NewLazyDLL("kernel32.dll")
	procSetThreadExecutionState = kernel32.NewProc("SetThreadExecutionState")
)

type scsiPassThroughDirect struct {
	Length             uint16
	ScsiStatus         byte
	PathId             byte
	TargetId           byte
	Lun                byte
	CdbLength          byte
	SenseInfoLength    byte
	DataIn             byte
	DataTransferLength uint32
	TimeOutValue       uint32
	DataBuffer         uintptr
	SenseInfoOffset    uint32
	Cdb                [16]byte
}

type sptdWithSense struct {
	Sptd  scsiPassThroughDirect
	Fill  uint32
	Sense [32]byte
}

func runPSHidden(script string) (string, error) {
	cmd := exec.Command("powershell.exe", "-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass", "-Command",
		"[Console]::OutputEncoding=[System.Text.Encoding]::UTF8; "+script)
	cmd.SysProcAttr = &syscall.SysProcAttr{CreationFlags: createNoWindow}
	out, err := cmd.CombinedOutput()
	return strings.TrimSpace(string(out)), err
}

func probeDriveSCSI(driveLetter string) (Drive, error) {
	dl := strings.TrimRight(strings.TrimSpace(driveLetter), `\`)
	if len(dl) == 1 {
		dl += ":"
	}
	d := Drive{Letter: dl}
	devPath, err := syscall.UTF16PtrFromString(`\\.\` + dl)
	if err != nil {
		return d, err
	}
	h, err := syscall.CreateFile(devPath, genericRead|genericWrite, fileShareRead|fileShareWrite, nil, openExisting, 0, 0)
	if err != nil {
		// Retry read-only for unprivileged probe
		h, err = syscall.CreateFile(devPath, genericRead, fileShareRead|fileShareWrite, nil, openExisting, 0, 0)
		if err != nil {
			return d, fmt.Errorf("打开光驱 %s 失败（%w）", dl, err)
		}
	}
	defer syscall.CloseHandle(h)

	// INQUIRY (0x12)
	inq := make([]byte, 36)
	var s sptdWithSense
	s.Sptd.Length = uint16(unsafe.Sizeof(s.Sptd))
	s.Sptd.CdbLength = 6
	s.Sptd.SenseInfoLength = uint8(len(s.Sense))
	s.Sptd.DataIn = scsiIoctlDataIn
	s.Sptd.DataTransferLength = uint32(len(inq))
	s.Sptd.TimeOutValue = 15
	s.Sptd.DataBuffer = uintptr(unsafe.Pointer(&inq[0]))
	s.Sptd.SenseInfoOffset = uint32(unsafe.Offsetof(s.Sense))
	s.Sptd.Cdb = [16]byte{0x12, 0, 0, 0, 36, 0}
	var ret uint32
	if err := syscall.DeviceIoControl(h, ioctlSCSIPassThroughDirect,
		(*byte)(unsafe.Pointer(&s)), uint32(unsafe.Sizeof(s)),
		(*byte)(unsafe.Pointer(&s)), uint32(unsafe.Sizeof(s)),
		&ret, nil); err != nil {
		return d, fmt.Errorf("SCSI INQUIRY 失败：%w", err)
	}
	d.SCSIVendor = strings.TrimSpace(string(inq[8:16]))
	d.SCSIProduct = strings.TrimSpace(string(inq[16:32]))
	d.SCSIRev = strings.TrimSpace(string(inq[32:36]))

	// READ DISC INFORMATION (0x51)
	di := make([]byte, 32)
	var s2 sptdWithSense
	s2.Sptd.Length = uint16(unsafe.Sizeof(s2.Sptd))
	s2.Sptd.CdbLength = 10
	s2.Sptd.SenseInfoLength = uint8(len(s2.Sense))
	s2.Sptd.DataIn = scsiIoctlDataIn
	s2.Sptd.DataTransferLength = uint32(len(di))
	s2.Sptd.TimeOutValue = 15
	s2.Sptd.DataBuffer = uintptr(unsafe.Pointer(&di[0]))
	s2.Sptd.SenseInfoOffset = uint32(unsafe.Offsetof(s2.Sense))
	s2.Sptd.Cdb = [16]byte{0x51, 0, 0, 0, 0, 0, 0, 0, 32, 0}
	if err := syscall.DeviceIoControl(h, ioctlSCSIPassThroughDirect,
		(*byte)(unsafe.Pointer(&s2)), uint32(unsafe.Sizeof(s2)),
		(*byte)(unsafe.Pointer(&s2)), uint32(unsafe.Sizeof(s2)),
		&ret, nil); err == nil && s2.Sptd.ScsiStatus == 0 {
		switch di[2] & 0x03 {
		case 0:
			d.DiscStatus = "空白可刻录"
		case 1:
			d.DiscStatus = "可追加会话"
		case 2:
			d.DiscStatus = "已封盘/只读"
		default:
			d.DiscStatus = "其它"
		}
		d.MediaLoaded = true
	} else {
		d.DiscStatus = "无盘片或未就绪"
	}
	return d, nil
}

func runPreflight(customImgBurn string) PreflightReport {
	rep := PreflightReport{
		Platform:    runtime.GOOS + "/" + runtime.GOARCH,
		ImgBurnPath: findImgBurn(customImgBurn),
		PowerAdvice: []string{
			"优先使用单根 USB 数据线直插电脑高供电原生 USB 口，避免外置无源 Hub。",
			"切勿将 Y 型双头供电线的两个 USB 头同时插在同一台电脑上（实测会引发端口限流与 Bulk 超时）。",
			"正式 25G/50G/100G 冷备份建议锁定 2x 并开启刻后 Verify + 文件级 SHA256SUMS.txt 核验。",
		},
	}
	out, _ := runPSHidden(`
$drives = @(Get-CimInstance Win32_CDROMDrive -ErrorAction SilentlyContinue | ForEach-Object {
  @{ letter=$_.Drive; caption=$_.Caption; mediaLoaded=[bool]$_.MediaLoaded; deviceId=$_.PNPDeviceID }
})
$bat = Get-CimInstance Win32_Battery -ErrorAction SilentlyContinue | Select-Object -First 1
$ac = if ($bat) { if ($bat.BatteryStatus -eq 2 -or $bat.BatteryStatus -ge 6) { "已接电源" } else { "未接电源（建议插电）" } } else { "台式机/交流电" }
$usb = (powercfg /query SCHEME_CURRENT 2a737441-1930-4402-8d77-b2bebba308a3 48e6b7a6-50f5-4782-a5d4-53bb8f07e226 2>&1) -join [char]10
$slp = (powercfg /query SCHEME_CURRENT 238c9fa8-0aad-41ed-83f4-97be242c8f20 29f6c1db-86da-48c5-9fdb-f2b67b1f44da 2>&1) -join [char]10
@{ drives=$drives; ac=$ac; usb=$usb; sleep=$slp } | ConvertTo-Json -Depth 4 -Compress
`)
	var parsed struct {
		Drives []Drive `json:"drives"`
		AC     string  `json:"ac"`
		USB    string  `json:"usb"`
		Sleep  string  `json:"sleep"`
	}
	if err := json.Unmarshal([]byte(out), &parsed); err == nil {
		rep.Drives = parsed.Drives
		rep.ACPower = parsed.AC
		rep.RawPowerOutput = parsed.USB + "\n" + parsed.Sleep
		if strings.Contains(parsed.USB, "0x00000000") {
			rep.USBSelectiveSusp = "已禁用（推荐）"
		} else if strings.Contains(parsed.USB, "0x00000001") {
			rep.USBSelectiveSusp = "已启用（建议关闭）"
		} else {
			rep.USBSelectiveSusp = "未知"
		}
		if strings.Contains(parsed.Sleep, "0x00000000") {
			rep.SleepAC = "从不休眠（推荐）"
		} else {
			rep.SleepAC = "已设置超时"
		}
	}
	for i := range rep.Drives {
		if rep.Drives[i].Letter != "" {
			if probed, perr := probeDriveSCSI(rep.Drives[i].Letter); perr == nil {
				rep.Drives[i].SCSIVendor = probed.SCSIVendor
				rep.Drives[i].SCSIProduct = probed.SCSIProduct
				rep.Drives[i].SCSIRev = probed.SCSIRev
				rep.Drives[i].DiscStatus = probed.DiscStatus
			}
		}
	}
	return rep
}

func makeISOWithIMAPI2(srcDir, outISO, label, format string, stripJunk bool, logf func(string)) error {
	procSetThreadExecutionState.Call(esContinuous | esSystemRequired)
	defer procSetThreadExecutionState.Call(esContinuous)

	fsFlag := "4" // UDF
	switch format {
	case "iso9660":
		fsFlag = "3" // ISO9660 + Joliet
	case "hybrid":
		fsFlag = "7" // ISO9660 + Joliet + UDF
	}
	udfRev := "0x0150"
	if format == "udf201" {
		udfRev = "0x0201"
	}
	srcEsc := strings.ReplaceAll(srcDir, `'`, `''`)
	outEsc := strings.ReplaceAll(outISO, `'`, `''`)
	lblEsc := strings.ReplaceAll(label, `'`, `''`)
	script := fmt.Sprintf(`
$ErrorActionPreference = 'Stop'
Add-Type -TypeDefinition @"
using System;
using System.IO;
using System.Runtime.InteropServices;
using System.Runtime.InteropServices.ComTypes;
public static class SLStreamCopy {
    public static long CopyToFile(object comStream, string outPath) {
        IStream s = (IStream)comStream;
        byte[] buf = new byte[1048576];
        IntPtr readPtr = Marshal.AllocHGlobal(4);
        long total = 0;
        try {
            using (FileStream fs = new FileStream(outPath, FileMode.Create, FileAccess.Write)) {
                while (true) {
                    s.Read(buf, buf.Length, readPtr);
                    int got = Marshal.ReadInt32(readPtr);
                    if (got <= 0) break;
                    fs.Write(buf, 0, got);
                    total += got;
                }
            }
        } finally {
            Marshal.FreeHGlobal(readPtr);
        }
        return total;
    }
}
"@
$fsi = New-Object -ComObject IMAPI2FS.MsftFileSystemImage
$fsi.FileSystemsToCreate = %s
$fsi.VolumeName = '%s'
if ((%s -band 4) -ne 0) { $fsi.UDFRevision = %s }
$fsi.ChooseImageDefaultsForMediaType(18)
$fsi.Root.AddTree('%s', $false)
$res = $fsi.CreateResultImage()
$written = [SLStreamCopy]::CopyToFile($res.ImageStream, '%s')
Write-Output "ISO_OK bytes=$written"
`, fsFlag, lblEsc, fsFlag, udfRev, srcEsc, outEsc)
	if logf != nil {
		logf("正在调用 Windows IMAPI2FS 封装 ISO（卷标=" + label + "，格式=" + format + "）…")
	}
	out, err := runPSHidden(script)
	if logf != nil && out != "" {
		logf(out)
	}
	return err
}

func burnWithIMAPI2(isoPath, driveLetter string, speedX int, finalize bool, logf func(string)) error {
	procSetThreadExecutionState.Call(esContinuous | esSystemRequired)
	defer procSetThreadExecutionState.Call(esContinuous)

	isoEsc := strings.ReplaceAll(isoPath, `'`, `''`)
	dlEsc := strings.ReplaceAll(strings.TrimRight(driveLetter, `\`), `'`, `''`)
	finStr := "$true"
	if !finalize {
		finStr = "$false"
	}
	script := fmt.Sprintf(`
$ErrorActionPreference = 'Stop'
Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
using System.Runtime.InteropServices.ComTypes;
public static class SLFileStream {
    [DllImport("shlwapi.dll", CharSet = CharSet.Unicode, PreserveSig = false)]
    public static extern void SHCreateStreamOnFileEx(string pszFile, uint grfMode, uint dwAttributes, bool fCreate, IStream pstmTemplate, out IStream ppstm);
}
"@
$dm = New-Object -ComObject IMAPI2.MsftDiscMaster2
$rec = $null
for ($i = 0; $i -lt $dm.Count; $i++) {
  $r = New-Object -ComObject IMAPI2.MsftDiscRecorder2
  $r.InitializeDiscRecorder($dm.Item($i))
  if ($r.VolumePathNames -like '*%s*') { $rec = $r; break }
}
if (-not $rec) { throw '未找到目标光驱 %s' }
$fmt = New-Object -ComObject IMAPI2.MsftDiscFormat2Data
$fmt.Recorder = $rec
$fmt.ClientName = 'SnowLeopard'
$fmt.ForceMediaToBeClosed = %s
$stream = $null
[SLFileStream]::SHCreateStreamOnFileEx('%s', 0x00000020, 0, $false, $null, [ref]$stream)
try {
  $fmt.Write($stream)
} finally {
  [System.Runtime.InteropServices.Marshal]::ReleaseComObject($stream) | Out-Null
}
Write-Output "IMAPI2_BURN_OK"
`, dlEsc, dlEsc, finStr, isoEsc)
	if logf != nil {
		logf("正在调用 Windows IMAPI2 写入光盘 " + dlEsc + " …")
	}
	out, err := runPSHidden(script)
	if logf != nil && out != "" {
		logf(out)
	}
	return err
}

func launchImgBurn(exe string, args []string) error {
	cmd := exec.Command(exe, args...)
	return cmd.Start()
}

func runDisableUSBPowerHint() string {
	return "powercfg /SETACVALUEINDEX SCHEME_CURRENT 2a737441-1930-4402-8d77-b2bebba308a3 48e6b7a6-50f5-4782-a5d4-53bb8f07e226 0; powercfg /SETDCVALUEINDEX SCHEME_CURRENT 2a737441-1930-4402-8d77-b2bebba308a3 48e6b7a6-50f5-4782-a5d4-53bb8f07e226 0; powercfg /SETACTIVE SCHEME_CURRENT"
}
