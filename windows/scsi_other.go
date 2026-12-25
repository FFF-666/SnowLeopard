//go:build !windows

package main

import (
	"errors"
	"runtime"
)

func runPreflight(customImgBurn string) PreflightReport {
	return PreflightReport{
		Platform:    runtime.GOOS + "/" + runtime.GOARCH,
		ImgBurnPath: findImgBurn(customImgBurn),
		PowerAdvice: []string{"Windows 电源与 USB 选择性暂停检测仅在 Windows 上执行。"},
	}
}

func makeISOWithIMAPI2(srcDir, outISO, label, format string, stripJunk bool, logf func(string)) error {
	return errors.New("IMAPI2FS 制镜像仅在 Windows 上可用")
}

func burnWithIMAPI2(isoPath, driveLetter string, speedX int, finalize bool, logf func(string)) error {
	return errors.New("IMAPI2 刻录仅在 Windows 上可用")
}

func launchImgBurn(exe string, args []string) error {
	return errors.New("ImgBurn 启动仅在 Windows 上可用")
}

func probeDriveSCSI(driveLetter string) (Drive, error) {
	return Drive{}, errors.New("IOCTL_SCSI_PASS_THROUGH_DIRECT 仅在 Windows 上可用")
}

func runDisableUSBPowerHint() string {
	return "请在 Windows 管理员 PowerShell 中运行电源优化命令。"
}
