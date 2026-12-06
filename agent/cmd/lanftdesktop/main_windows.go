//go:build windows

// Command lanftdesktop is the LanFT desktop application for Windows.
//
// It embeds the same Go transfer service and the same Web UI that the command
// line agent serves, and renders it in a native window through Microsoft Edge
// WebView2. Closing the window stops the service; launching the app again
// brings the existing window to the front instead of starting a second node.
package main

import (
	"encoding/json"
	"errors"
	"flag"
	"fmt"
	"io"
	"log"
	"math"
	"net/http"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"time"

	webview2 "github.com/jchv/go-webview2"

	"github.com/lhf2018/lanft/internal/agentapp"
	"github.com/lhf2018/lanft/internal/config"
	"github.com/lhf2018/lanft/internal/platform"
)

const (
	// Sizes are device independent pixels. The default is wide enough for the
	// two column layout of the Web UI; both dimensions are scaled by the monitor
	// DPI and clamped to the work area before the native window is created.
	windowWidth      = 1120
	windowHeight     = 760
	minimumWidth     = 760
	minimumHeight    = 560
	windowTitle      = "LanFT"
	appUserModelID   = "LanFT.Desktop.1"
	loadingMessageZH = "正在启动局域网传输服务…"
)

func main() {
	transferPort := flag.Int("transfer-port", config.TransferPort, "peer HTTP port")
	localPort := flag.Int("local-port", config.LocalPort, "localhost UI port")
	discoveryPort := flag.Int("discovery-port", config.DiscoveryPort, "UDP discovery port")
	name := flag.String("name", "", "device display name")
	saveDir := flag.String("save-dir", "", "download directory")
	dataDir := flag.String("data-dir", "", "WebView2 user data directory")
	debug := flag.Bool("debug", false, "enable devtools and the default context menu")
	flag.Parse()

	installDir := executableDir()
	closeLog := setupLogging(installDir)
	defer closeLog()

	setAppUserModelID(appUserModelID)

	// A second launch only raises the window that is already open. The mutex is
	// process-wide; the handle intentionally lives until the process exits.
	if anotherInstanceOwnsMutex() {
		activateRunningWindow()
		return
	}

	log.Printf("LanFT desktop starting (dir %s)", installDir)

	uiURL := fmt.Sprintf("http://127.0.0.1:%d/", effectiveLocalPort(*localPort))
	var svc *agentapp.Service
	reused := serviceResponding(uiURL, 700*time.Millisecond)
	if reused {
		log.Printf("reusing the LanFT service already listening on %s", uiURL)
	} else {
		service, err := agentapp.Start(agentapp.Options{
			Name:            *name,
			SaveDir:         defaultSaveDir(installDir, *saveDir),
			TransferPort:    *transferPort,
			LocalPort:       *localPort,
			DiscoveryPort:   *discoveryPort,
			ManualPeersFile: filepath.Join(installDir, "peers.json"),
			DebugDiscovery:  *debug,
		})
		if err != nil {
			log.Printf("start service: %v", err)
			runWindow(htmlFailure("传输服务启动失败", describeStartError(err, *localPort)), "", *debug, installDir, *dataDir)
			return
		}
		svc = service
		uiURL = service.URL()
	}
	if svc != nil {
		defer svc.Stop()
	}

	// Show the styled loading state while the local API finishes binding.
	runWindow(htmlLoading(loadingMessageZH), uiURL, *debug, installDir, *dataDir)
	log.Printf("LanFT desktop stopped")
}

// runWindow creates the native window and blocks until it is closed. When
// uiURL is set, the Web UI replaces the loading page as soon as the API
// answers; otherwise the given status page stays on screen.
func runWindow(page string, uiURL string, debug bool, installDir string, dataDir string) {
	width, height := initialWindowSize()
	w := webview2.NewWithOptions(webview2.WebViewOptions{
		Debug:     debug,
		AutoFocus: true,
		DataPath:  webViewDataDir(installDir, dataDir),
		WindowOptions: webview2.WindowOptions{
			Title:  windowTitle,
			Width:  uint(width),
			Height: uint(height),
			IconId: 1, // icon group 1 embedded by the build script
			Center: true,
		},
	})
	if w == nil {
		log.Printf("WebView2 is unavailable; install the Microsoft Edge WebView2 Runtime")
		showMessageBox("LanFT 无法启动",
			"缺少 Microsoft Edge WebView2 Runtime。\n\n"+
				"请安装后重试：\nhttps://developer.microsoft.com/microsoft-edge/webview2/\n\n"+
				"Windows 11 通常已自带该组件。")
		return
	}
	applyWindowIcon(w.Window())
	useDarkTitleBar(w.Window())

	// Keep the layout usable at its smallest size instead of collapsing it.
	scale := windowScale()
	minWidth := int(math.Round(minimumWidth * scale))
	minHeight := int(math.Round(minimumHeight * scale))
	w.SetSize(minWidth, minHeight, webview2.HintMin)
	w.SetHtml(page)

	if uiURL != "" {
		var once sync.Once
		showApp := func() {
			once.Do(func() {
				w.Dispatch(func() {
					w.Navigate(uiURL)
				})
			})
		}
		go func() {
			if waitForService(uiURL, 30*time.Second) {
				showApp()
				return
			}
			log.Printf("local service did not answer on %s", uiURL)
			w.Dispatch(func() {
				w.SetHtml(htmlFailure("连接本机服务超时",
					"LanFT 服务没有在预期时间内响应。请检查端口是否被占用，或查看安装目录下的 lanft.log。"))
			})
		}()
	}

	w.Run()
}

// initialWindowSize converts the design size into physical pixels for the
// current display and keeps the window inside the usable work area.
func initialWindowSize() (int, int) {
	scale := windowScale()
	width := int(math.Round(windowWidth * scale))
	height := int(math.Round(windowHeight * scale))
	workWidth, workHeight := workAreaSize()
	if workWidth > 0 && width > int(float64(workWidth)*0.92) {
		width = int(float64(workWidth) * 0.92)
	}
	if workHeight > 0 && height > int(float64(workHeight)*0.92) {
		height = int(float64(workHeight) * 0.92)
	}
	return width, height
}

func effectiveLocalPort(port int) int {
	if port > 0 {
		return port
	}
	return config.LocalPort
}

// executableDir is the folder the application was installed into. Logs, WebView2
// state and the default receive folder live next to the executable so nothing is
// written to the user profile drive.
func executableDir() string {
	exe, err := os.Executable()
	if err != nil {
		if wd, werr := os.Getwd(); werr == nil {
			return wd
		}
		return "."
	}
	if resolved, err := filepath.EvalSymlinks(exe); err == nil {
		exe = resolved
	}
	return filepath.Dir(exe)
}

func setupLogging(dir string) func() {
	_ = os.MkdirAll(dir, 0o755)
	path := filepath.Join(dir, "lanft.log")
	file, err := os.OpenFile(path, os.O_CREATE|os.O_APPEND|os.O_WRONLY, 0o644)
	if err != nil {
		log.SetOutput(io.Discard)
		return func() {}
	}
	log.SetOutput(file)
	log.SetFlags(log.LstdFlags)
	log.Printf("--- lanft desktop %s ---", time.Now().Format("2006-01-02 15:04:05"))
	return func() { _ = file.Close() }
}

// defaultSaveDir prefers a folder next to the installed application so received
// files never land on the system drive. It falls back to the platform default
// when the install directory is read-only.
func defaultSaveDir(installDir, requested string) string {
	if strings.TrimSpace(requested) != "" {
		return requested
	}
	candidate := filepath.Join(installDir, "Received")
	if err := os.MkdirAll(candidate, 0o755); err == nil {
		return candidate
	}
	return platform.DefaultSaveDir()
}

func webViewDataDir(installDir, requested string) string {
	if strings.TrimSpace(requested) != "" {
		return requested
	}
	candidate := filepath.Join(installDir, "data", "webview2")
	if err := os.MkdirAll(candidate, 0o755); err == nil {
		return candidate
	}
	return ""
}

func describeStartError(err error, localPort int) string {
	port := effectiveLocalPort(localPort)
	switch {
	case errors.Is(err, os.ErrPermission):
		return fmt.Sprintf("没有权限在端口 %d 上启动服务。请换一个端口，或以有权限的账户运行。", port)
	default:
		return fmt.Sprintf("%v。端口 %d 可能已被占用，请在安装目录查看 lanft.log。", err, port)
	}
}

// serviceResponding reports whether a LanFT control API already answers on the
// UI port, for example a browser-mode agent started by start-lanft.cmd.
func serviceResponding(baseURL string, timeout time.Duration) bool {
	client := &http.Client{Timeout: timeout}
	resp, err := client.Get(strings.TrimSuffix(baseURL, "/") + "/api/state")
	if err != nil {
		return false
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		return false
	}
	var state struct {
		Me struct {
			ID string `json:"id"`
		} `json:"me"`
	}
	return json.NewDecoder(resp.Body).Decode(&state) == nil && state.Me.ID != ""
}

func waitForService(baseURL string, timeout time.Duration) bool {
	deadline := time.Now().Add(timeout)
	for time.Now().Before(deadline) {
		if serviceResponding(baseURL, time.Second) {
			return true
		}
		time.Sleep(250 * time.Millisecond)
	}
	return false
}
