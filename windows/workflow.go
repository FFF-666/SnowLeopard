package main

import (
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"io"
	"io/fs"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"strings"
	"time"
)

func isAppleJunk(name string) bool {
	return name == ".DS_Store" || name == "__MACOSX" || strings.HasPrefix(name, "._") || name == "Thumbs.db" || name == "desktop.ini"
}

func sha256File(path string) (string, error) {
	f, err := os.Open(path)
	if err != nil {
		return "", err
	}
	defer f.Close()
	h := sha256.New()
	if _, err := io.Copy(h, f); err != nil {
		return "", err
	}
	return hex.EncodeToString(h.Sum(nil)), nil
}

// VerifyResult summarizes file-level SHA256SUMS.txt verification.
type VerifyResult struct {
	OK      int      `json:"ok"`
	Fail    int      `json:"fail"`
	Total   int      `json:"total"`
	Details []string `json:"details"`
}

func verifyDiscSHA256(root string, logf func(string)) (VerifyResult, error) {
	sumsPath := filepath.Join(root, "SHA256SUMS.txt")
	data, err := os.ReadFile(sumsPath)
	if err != nil {
		return VerifyResult{}, fmt.Errorf("未找到 SHA256SUMS.txt：%w", err)
	}
	var res VerifyResult
	lines := strings.Split(strings.ReplaceAll(string(data), "\r\n", "\n"), "\n")
	for _, line := range lines {
		line = strings.TrimSpace(line)
		if line == "" {
			continue
		}
		parts := strings.SplitN(line, "  ", 2)
		if len(parts) != 2 {
			continue
		}
		res.Total++
		want := strings.ToLower(strings.TrimSpace(parts[0]))
		rel := strings.TrimSpace(parts[1])
		full := filepath.Join(root, filepath.FromSlash(rel))
		got, err := sha256File(full)
		if err != nil {
			res.Fail++
			msg := fmt.Sprintf("[FAIL] 读取失败: %s (%v)", rel, err)
			res.Details = append(res.Details, msg)
			if logf != nil {
				logf(msg)
			}
			continue
		}
		if got == want {
			res.OK++
			if logf != nil && (res.Total%20 == 0 || strings.HasSuffix(strings.ToLower(rel), ".gguf")) {
				logf(fmt.Sprintf("[OK] %s", rel))
			}
		} else {
			res.Fail++
			msg := fmt.Sprintf("[FAIL] 哈希不匹配: %s", rel)
			res.Details = append(res.Details, msg)
			if logf != nil {
				logf(msg)
			}
		}
	}
	return res, nil
}

func generateSHA256Sums(dir string, stripJunk bool) (string, int, error) {
	outPath := filepath.Join(dir, "SHA256SUMS.txt")
	var lines []string
	err := filepath.WalkDir(dir, func(p string, d fs.DirEntry, err error) error {
		if err != nil {
			return err
		}
		if d.IsDir() {
			if stripJunk && isAppleJunk(d.Name()) {
				return filepath.SkipDir
			}
			return nil
		}
		if stripJunk && isAppleJunk(d.Name()) {
			return nil
		}
		if filepath.Clean(p) == filepath.Clean(outPath) || d.Name() == "snowlotus-index.json" {
			return nil
		}
		sum, serr := sha256File(p)
		if serr != nil {
			return serr
		}
		rel, _ := filepath.Rel(dir, p)
		lines = append(lines, sum+"  "+filepath.ToSlash(rel))
		return nil
	})
	if err != nil {
		return "", 0, err
	}
	if err := os.WriteFile(outPath, []byte(strings.Join(lines, "\n")+"\n"), 0644); err != nil {
		return "", 0, err
	}
	return outPath, len(lines), nil
}

func generateSnowLotusIndex(dir, volumeLabel string) (string, int, error) {
	type trackItem struct {
		Path   string `json:"path"`
		Title  string `json:"title"`
		Bytes  int64  `json:"bytes"`
		SHA256 string `json:"sha256"`
	}
	var tracks []trackItem
	audioExt := map[string]bool{".flac": true, ".wav": true, ".aiff": true, ".aif": true, ".alac": true, ".m4a": true}
	err := filepath.WalkDir(dir, func(p string, d fs.DirEntry, err error) error {
		if err != nil || d.IsDir() {
			return err
		}
		if isAppleJunk(d.Name()) {
			return nil
		}
		if !audioExt[strings.ToLower(filepath.Ext(d.Name()))] {
			return nil
		}
		info, _ := d.Info()
		sum, serr := sha256File(p)
		if serr != nil {
			return serr
		}
		rel, _ := filepath.Rel(dir, p)
		tracks = append(tracks, trackItem{
			Path:   filepath.ToSlash(rel),
			Title:  strings.TrimSuffix(d.Name(), filepath.Ext(d.Name())),
			Bytes:  info.Size(),
			SHA256: sum,
		})
		return nil
	})
	if err != nil {
		return "", 0, err
	}
	doc := map[string]any{
		"schema":      "snowlotus-data-disc/v1",
		"volumeLabel": volumeLabel,
		"generatedAt": time.Now().UTC().Format(time.RFC3339),
		"trackCount":  len(tracks),
		"tracks":      tracks,
	}
	data, _ := json.MarshalIndent(doc, "", "  ")
	outPath := filepath.Join(dir, "snowlotus-index.json")
	return outPath, len(tracks), os.WriteFile(outPath, data, 0644)
}

func findImgBurn(custom string) string {
	candidates := []string{}
	if custom != "" {
		candidates = append(candidates, custom)
	}
	if p, err := exec.LookPath("ImgBurn.exe"); err == nil {
		candidates = append(candidates, p)
	}
	candidates = append(candidates,
		`C:\Program Files (x86)\ImgBurn\ImgBurn.exe`,
		`C:\Program Files\ImgBurn\ImgBurn.exe`,
	)
	if runtime.GOOS == "windows" {
		for _, ch := range "ABCDEFGHIJKLMNOPQRSTUVWXYZ" {
			candidates = append(candidates, fmt.Sprintf(`%c:\ImgBurn\ImgBurn.exe`, ch))
		}
	}
	for _, c := range candidates {
		if st, err := os.Stat(c); err == nil && !st.IsDir() {
			return c
		}
	}
	return ""
}

func buildImgBurnArgs(isoPath, driveLetter string, speedX int, verify bool, logPath string) []string {
	dest := strings.TrimSpace(driveLetter)
	dest = strings.TrimRight(dest, `\`)
	if len(dest) == 1 {
		dest += ":"
	}
	v := "NO"
	if verify {
		v = "YES"
	}
	spd := fmt.Sprintf("%dx", speedX)
	if speedX <= 0 {
		spd = "2x"
	}
	args := []string{
		"/MODE", "WRITE",
		"/SRC", isoPath,
		"/DEST", dest,
		"/SPEED", spd,
		"/VERIFY", v,
		"/START",
	}
	if logPath != "" {
		args = append(args, "/LOG", logPath)
	}
	return args
}

// PreflightReport captures optical drive, power, USB selective suspend and ImgBurn status.
type PreflightReport struct {
	Platform          string   `json:"platform"`
	Drives            []Drive  `json:"drives"`
	ImgBurnPath       string   `json:"imgBurnPath"`
	ACPower           string   `json:"acPower"`
	USBSelectiveSusp  string   `json:"usbSelectiveSuspend"`
	SleepAC           string   `json:"sleepAC"`
	PowerAdvice       []string `json:"powerAdvice"`
	RawPowerOutput    string   `json:"rawPowerOutput"`
}

type Drive struct {
	Letter      string `json:"letter"`
	Caption     string `json:"caption"`
	MediaLoaded bool   `json:"mediaLoaded"`
	DeviceID    string `json:"deviceId"`
	SCSIVendor  string `json:"scsiVendor"`
	SCSIProduct string `json:"scsiProduct"`
	SCSIRev     string `json:"scsiRev"`
	DiscStatus  string `json:"discStatus"`
}
