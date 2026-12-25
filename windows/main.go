package main

import (
	"crypto/rand"
	"embed"
	"encoding/hex"
	"encoding/json"
	"flag"
	"fmt"
	"io/fs"
	"net"
	"net/http"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"strings"
	"sync"
	"time"
)

//go:embed assets/ui/*
var uiFS embed.FS

const appVersion = "1.2.1"

type App struct {
	mu           sync.Mutex
	tok          string
	port         int
	imgBurnPath  string
	logs         []string
	preflight    PreflightReport
	taskRunning  bool
	taskStatus   string
}

func newApp() *App {
	b := make([]byte, 16)
	_, _ = rand.Read(b)
	a := &App{
		tok:        hex.EncodeToString(b),
		taskStatus: "就绪",
	}
	a.imgBurnPath = findImgBurn("")
	a.addLog("雪豹 Windows v" + appVersion + " 已启动。")
	if a.imgBurnPath != "" {
		a.addLog("检测到 ImgBurn：" + a.imgBurnPath)
	} else {
		a.addLog("未检测到 ImgBurn；可直接使用内置 IMAPI2 或在「更多功能」中配置纯净版 ImgBurn。")
	}
	return a
}

func (a *App) addLog(line string) {
	ts := time.Now().Format("15:04:05")
	a.mu.Lock()
	defer a.mu.Unlock()
	a.logs = append(a.logs, fmt.Sprintf("[%s] %s", ts, line))
	if len(a.logs) > 600 {
		a.logs = a.logs[len(a.logs)-600:]
	}
}

func (a *App) requireTok(next http.HandlerFunc) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		tok := r.Header.Get("X-SL-Token")
		if tok == "" {
			tok = r.URL.Query().Get("token")
		}
		if tok != a.tok {
			http.Error(w, "unauthorized", http.StatusUnauthorized)
			return
		}
		next(w, r)
	}
}

func writeJSON(w http.ResponseWriter, v any) {
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	_ = json.NewEncoder(w).Encode(v)
}

func openEdgeApp(targetURL string) {
	cands := []string{
		`C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe`,
		`C:\Program Files\Microsoft\Edge\Application\msedge.exe`,
		`C:\Program Files\Google\Chrome\Application\chrome.exe`,
	}
	for _, c := range cands {
		if st, err := os.Stat(c); err == nil && !st.IsDir() {
			_ = exec.Command(c, "--app="+targetURL, "--window-size=1140,760").Start()
			return
		}
	}
	if runtime.GOOS == "windows" {
		_ = exec.Command("rundll32", "url.dll,FileProtocolHandler", targetURL).Start()
	}
}

func (a *App) routes() http.Handler {
	mux := http.NewServeMux()
	sub, _ := fs.Sub(uiFS, "assets/ui")
	mux.Handle("/", http.FileServer(http.FS(sub)))

	mux.HandleFunc("/api/state", a.requireTok(func(w http.ResponseWriter, r *http.Request) {
		a.mu.Lock()
		resp := map[string]any{
			"version":     appVersion,
			"platform":    runtime.GOOS + "/" + runtime.GOARCH,
			"imgBurnPath": a.imgBurnPath,
			"preflight":   a.preflight,
			"logs":        a.logs,
			"taskRunning": a.taskRunning,
			"taskStatus":  a.taskStatus,
			"usbFixCmd":   runDisableUSBPowerHint(),
		}
		a.mu.Unlock()
		writeJSON(w, resp)
	}))

	mux.HandleFunc("/api/preflight", a.requireTok(func(w http.ResponseWriter, r *http.Request) {
		a.mu.Lock()
		custom := a.imgBurnPath
		a.mu.Unlock()
		rep := runPreflight(custom)
		a.mu.Lock()
		a.preflight = rep
		if rep.ImgBurnPath != "" {
			a.imgBurnPath = rep.ImgBurnPath
		}
		a.mu.Unlock()
		a.addLog(fmt.Sprintf("盘片与电源体检完成：检测到 %d 台光驱，电源=%s，USB选择性暂停=%s", len(rep.Drives), rep.ACPower, rep.USBSelectiveSusp))
		writeJSON(w, rep)
	}))

	mux.HandleFunc("/api/imgburn/path", a.requireTok(func(w http.ResponseWriter, r *http.Request) {
		var body struct {
			Path string `json:"path"`
		}
		_ = json.NewDecoder(r.Body).Decode(&body)
		found := findImgBurn(body.Path)
		a.mu.Lock()
		a.imgBurnPath = found
		a.mu.Unlock()
		if found == "" {
			writeJSON(w, map[string]any{"ok": false, "error": "未找到 ImgBurn.exe"})
			return
		}
		a.addLog("已设置 ImgBurn 路径：" + found)
		writeJSON(w, map[string]any{"ok": true, "path": found})
	}))

	mux.HandleFunc("/api/iso/inspect", a.requireTok(func(w http.ResponseWriter, r *http.Request) {
		var body struct {
			Path string `json:"path"`
		}
		_ = json.NewDecoder(r.Body).Decode(&body)
		info, err := readISOVolumeInfo(body.Path)
		if err != nil {
			writeJSON(w, map[string]any{"ok": false, "error": err.Error()})
			return
		}
		writeJSON(w, map[string]any{"ok": true, "info": info})
	}))

	mux.HandleFunc("/api/iso/relabel", a.requireTok(func(w http.ResponseWriter, r *http.Request) {
		var body struct {
			Path  string `json:"path"`
			Label string `json:"label"`
		}
		_ = json.NewDecoder(r.Body).Decode(&body)
		info, err := rewriteISOVolumeLabel(body.Path, body.Label)
		if err != nil {
			writeJSON(w, map[string]any{"ok": false, "error": err.Error()})
			return
		}
		a.addLog("原地改写卷标完成：" + body.Path + " → " + info.Label)
		writeJSON(w, map[string]any{"ok": true, "info": info})
	}))

	mux.HandleFunc("/api/iso/make", a.requireTok(func(w http.ResponseWriter, r *http.Request) {
		var body struct {
			SrcDir         string `json:"srcDir"`
			OutISO         string `json:"outISO"`
			Label          string `json:"label"`
			Format         string `json:"format"`
			StripJunk      bool   `json:"stripJunk"`
			GenSHA256      bool   `json:"genSHA256"`
			GenSnowLotus   bool   `json:"genSnowLotus"`
		}
		if err := json.NewDecoder(r.Body).Decode(&body); err != nil {
			http.Error(w, err.Error(), 400)
			return
		}
		if body.SrcDir == "" || body.OutISO == "" {
			writeJSON(w, map[string]any{"ok": false, "error": "请填写源文件夹与输出 ISO 路径"})
			return
		}
		if body.Label == "" {
			body.Label = filepath.Base(body.SrcDir)
		}
		a.mu.Lock()
		a.taskRunning = true
		a.taskStatus = "正在制作镜像…"
		a.mu.Unlock()
		go func() {
			defer func() {
				a.mu.Lock()
				a.taskRunning = false
				a.mu.Unlock()
			}()
			if body.GenSHA256 {
				a.addLog("正在生成 SHA256SUMS.txt …")
				if p, n, err := generateSHA256Sums(body.SrcDir, body.StripJunk); err != nil {
					a.addLog("[ERR] 生成 SHA256SUMS.txt 失败：" + err.Error())
				} else {
					a.addLog(fmt.Sprintf("已生成 %s（%d 项）", p, n))
				}
			}
			if body.GenSnowLotus {
				a.addLog("正在生成 snowlotus-index.json …")
				if p, n, err := generateSnowLotusIndex(body.SrcDir, body.Label); err != nil {
					a.addLog("[ERR] 生成 snowlotus-index.json 失败：" + err.Error())
				} else {
					a.addLog(fmt.Sprintf("已生成 %s（%d 首无损音轨）", p, n))
				}
			}
			if err := makeISOWithIMAPI2(body.SrcDir, body.OutISO, body.Label, body.Format, body.StripJunk, a.addLog); err != nil {
				a.addLog("[ERR] 制镜像失败：" + err.Error())
				a.mu.Lock()
				a.taskStatus = "制镜像失败"
				a.mu.Unlock()
				return
			}
			a.mu.Lock()
			a.taskStatus = "ISO 制作完成"
			a.mu.Unlock()
		}()
		writeJSON(w, map[string]any{"ok": true})
	}))

	mux.HandleFunc("/api/burn", a.requireTok(func(w http.ResponseWriter, r *http.Request) {
		var body struct {
			Backend  string `json:"backend"` // "imgburn" | "imapi2"
			ISOPath  string `json:"isoPath"`
			Drive    string `json:"drive"`
			SpeedX   int    `json:"speedX"`
			Verify   bool   `json:"verify"`
			Finalize bool   `json:"finalize"`
		}
		if err := json.NewDecoder(r.Body).Decode(&body); err != nil {
			http.Error(w, err.Error(), 400)
			return
		}
		if body.ISOPath == "" || body.Drive == "" {
			writeJSON(w, map[string]any{"ok": false, "error": "请填写 ISO 路径与目标光驱盘符（如 D:）"})
			return
		}
		if body.SpeedX <= 0 {
			body.SpeedX = 2
		}
		if body.Backend == "imgburn" {
			a.mu.Lock()
			exe := a.imgBurnPath
			a.mu.Unlock()
			if exe == "" {
				writeJSON(w, map[string]any{"ok": false, "error": "未检测到 ImgBurn.exe，请在「更多功能」指定路径或改用 IMAPI2 内核"})
				return
			}
			logPath := filepath.Join(filepath.Dir(body.ISOPath), "SnowLeopard-ImgBurn-"+time.Now().Format("20060102-150405")+".log")
			args := buildImgBurnArgs(body.ISOPath, body.Drive, body.SpeedX, body.Verify, logPath)
			a.addLog("启动 ImgBurn 内核：" + exe + " " + strings.Join(args, " "))
			if err := launchImgBurn(exe, args); err != nil {
				writeJSON(w, map[string]any{"ok": false, "error": err.Error()})
				return
			}
			writeJSON(w, map[string]any{"ok": true, "mode": "imgburn", "cmd": exe + " " + strings.Join(args, " ")})
			return
		}
		a.mu.Lock()
		a.taskRunning = true
		a.taskStatus = "IMAPI2 刻录中…"
		a.mu.Unlock()
		go func() {
			defer func() {
				a.mu.Lock()
				a.taskRunning = false
				a.mu.Unlock()
			}()
			if err := burnWithIMAPI2(body.ISOPath, body.Drive, body.SpeedX, body.Finalize, a.addLog); err != nil {
				a.addLog("[ERR] IMAPI2 刻录失败：" + err.Error())
				a.mu.Lock()
				a.taskStatus = "刻录失败"
				a.mu.Unlock()
				return
			}
			a.mu.Lock()
			a.taskStatus = "IMAPI2 刻录完成"
			a.mu.Unlock()
		}()
		writeJSON(w, map[string]any{"ok": true, "mode": "imapi2"})
	}))

	mux.HandleFunc("/api/verify", a.requireTok(func(w http.ResponseWriter, r *http.Request) {
		var body struct {
			Drive string `json:"drive"`
		}
		_ = json.NewDecoder(r.Body).Decode(&body)
		root := body.Drive
		if len(strings.TrimSpace(root)) == 1 {
			root = strings.TrimSpace(root) + `:\`
		} else if len(strings.TrimSpace(root)) == 2 && strings.HasSuffix(root, ":") {
			root += `\`
		}
		res, err := verifyDiscSHA256(root, a.addLog)
		if err != nil {
			writeJSON(w, map[string]any{"ok": false, "error": err.Error()})
			return
		}
		a.addLog(fmt.Sprintf("SHA256SUMS 校验完成：OK=%d FAIL=%d TOTAL=%d", res.OK, res.Fail, res.Total))
		writeJSON(w, map[string]any{"ok": res.Fail == 0, "result": res})
	}))

	return mux
}

func main() {
	selfTest := flag.Bool("self-test", false, "run non-GUI Windows probes and print JSON")
	noOpen := flag.Bool("no-open", false, "do not auto-open browser UI")
	port := flag.Int("port", 0, "HTTP listen port on 127.0.0.1")
	flag.Parse()

	app := newApp()
	if *selfTest {
		rep := runPreflight(app.imgBurnPath)
		b, _ := json.MarshalIndent(map[string]any{
			"ok":        true,
			"app":       "SnowLeopard",
			"version":   appVersion,
			"preflight": rep,
		}, "", "  ")
		fmt.Println(string(b))
		return
	}

	ln, err := net.Listen("tcp", fmt.Sprintf("127.0.0.1:%d", *port))
	if err != nil {
		fmt.Fprintln(os.Stderr, err)
		os.Exit(1)
	}
	app.port = ln.Addr().(*net.TCPAddr).Port
	url := fmt.Sprintf("http://127.0.0.1:%d/?token=%s", app.port, app.tok)
	if *noOpen {
		fmt.Println(url)
	} else {
		openEdgeApp(url)
	}
	_ = http.Serve(ln, app.routes())
}
