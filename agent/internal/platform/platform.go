package platform

import (
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"strings"
)

func DefaultSaveDir() string {
	home, err := os.UserHomeDir()
	if err != nil {
		return filepath.Join(".", "LanFT")
	}
	return filepath.Join(home, "Downloads", "LanFT")
}

func DefaultDeviceName() string {
	if runtime.GOOS == "darwin" {
		if out, err := exec.Command("scutil", "--get", "ComputerName").Output(); err == nil {
			if name := strings.TrimSpace(string(out)); name != "" {
				return name
			}
		}
	}
	host, err := os.Hostname()
	if err != nil || host == "" {
		return "LanFT Device"
	}
	return host
}

func DisplayPlatform() string {
	if runtime.GOOS == "darwin" {
		return "macOS"
	}
	return runtime.GOOS
}

func OpenBrowser(url string) error {
	var cmd *exec.Cmd
	switch runtime.GOOS {
	case "windows":
		cmd = exec.Command("rundll32", "url.dll,FileProtocolHandler", url)
	case "darwin":
		cmd = exec.Command("open", url)
	default:
		cmd = exec.Command("xdg-open", url)
	}
	return cmd.Start()
}

func FirewallHint() string {
	switch runtime.GOOS {
	case "darwin":
		return "若发现不到设备：1) 在系统设置中允许 LanFT 访问本地网络；2) 检查防火墙是否允许 LanFT 接收入站连接；3) 关闭路由器 AP 隔离；4) 仍不行请用手动 IP。"
	case "windows":
		return "若发现不到设备：1) 将网络配置文件改为「专用」；2) 允许 LanFT 通过防火墙（UDP 53319 / TCP 53317）；3) 关闭路由器 AP 隔离；4) 仍不行请用手动 IP。"
	default:
		return "若发现不到设备：1) 允许 LanFT 使用本地网络（UDP 53319 / TCP 53317）；2) 检查系统防火墙；3) 关闭路由器 AP 隔离；4) 仍不行请用手动 IP。"
	}
}

// PickDirectory opens a native folder dialog and returns the selected path.
// Cancel returns ("", nil).
func PickDirectory(title string) (string, error) {
	if title == "" {
		title = "选择保存目录"
	}
	switch runtime.GOOS {
	case "windows":
		return pickDirWindows(title)
	case "darwin":
		return pickDirMac(title)
	default:
		return pickDirLinux(title)
	}
}

func pickDirWindows(title string) (string, error) {
	// PowerShell encodes [Console] output with the OEM code page (e.g. 936/GBK),
	// which mangles Chinese directory names; write raw UTF-8 bytes instead.
	script := fmt.Sprintf(`
Add-Type -AssemblyName System.Windows.Forms
$d = New-Object System.Windows.Forms.FolderBrowserDialog
$d.Description = %s
$d.ShowNewFolderButton = $true
$r = $d.ShowDialog()
if ($r -eq [System.Windows.Forms.DialogResult]::OK) {
  $bytes = [System.Text.Encoding]::UTF8.GetBytes($d.SelectedPath)
  [Console]::OpenStandardOutput().Write($bytes, 0, $bytes.Length)
}
`, powershellQuote(title))
	cmd := exec.Command("powershell", "-NoProfile", "-STA", "-Command", script)
	out, err := cmd.Output()
	if err != nil {
		return "", err
	}
	return strings.TrimSpace(string(out)), nil
}

func pickDirMac(title string) (string, error) {
	script := fmt.Sprintf(`POSIX path of (choose folder with prompt %s)`, applescriptQuote(title))
	cmd := exec.Command("osascript", "-e", script)
	out, err := cmd.Output()
	if err != nil {
		if exitErr, ok := err.(*exec.ExitError); ok && exitErr.ExitCode() == 1 {
			return "", nil
		}
		return "", err
	}
	return strings.TrimRight(strings.TrimSpace(string(out)), "/"), nil
}

func pickDirLinux(title string) (string, error) {
	cmd := exec.Command("zenity", "--file-selection", "--directory", "--title="+title)
	out, err := cmd.Output()
	if err != nil {
		if exitErr, ok := err.(*exec.ExitError); ok && exitErr.ExitCode() == 1 {
			return "", nil
		}
		return "", fmt.Errorf("需要 zenity 才能选择目录: %w", err)
	}
	return strings.TrimSpace(string(out)), nil
}

func powershellQuote(s string) string {
	return "'" + strings.ReplaceAll(s, "'", "''") + "'"
}

func applescriptQuote(s string) string {
	return `"` + strings.ReplaceAll(s, `"`, `\"`) + `"`
}
