# LanFT Desktop

桌面端复用同一套 Go Agent 和 Web UI，只用一个原生窗口把界面呈现出来：

- Windows：Win32 窗口 + Microsoft Edge WebView2（`agent/cmd/lanftdesktop`）
- macOS：AppKit 窗口 + WKWebView（`desktop/macos/LanFTApp.swift`）
- 两端都内嵌 `web/dist` 的同一份页面资源，外观与浏览器版完全一致

Windows 桌面应用把服务直接跑在应用进程内，不需要额外的后台进程；macOS 外壳则启动应用包内的 `lanft-agent` 子进程。两者行为一致：关闭窗口即停止共享，再次启动会复用/唤醒已有实例。

## Windows 桌面应用

要求：Windows 10/11、Go 1.22+、Microsoft Edge WebView2 Runtime。

```powershell
# 构建并安装到 G:\software\lanf（默认）
.\scripts\install-windows-app.ps1

# 只构建，不安装
.\scripts\build-windows-app.ps1

# 指定安装目录
.\scripts\install-windows-app.ps1 -InstallDir "D:\Apps\LanFT" -Launch
```

构建产物：`desktop\dist\windows\LanFT.exe`。

安装脚本额外生成：

- 桌面与开始菜单快捷方式 `LanFT`
- 开始菜单快捷方式 `LanFT 防火墙修复`（右键以管理员身份运行，或直接双击触发 UAC）

安装目录结构：

```text
G:\software\lanf\
├── LanFT.exe            桌面应用
├── Received\            默认接收目录（可在设置中更改）
├── data\                WebView2 用户数据
├── peers.json           手动添加的设备（重启后保留，无需重复输入 IP）
├── lanft.log            运行日志（UTF-8）
├── fix-firewall.ps1     放行 TCP 53317 / UDP 53319
└── README.txt           给最终用户的使用说明
```

参数（可选）：

```powershell
& "G:\software\lanf\LanFT.exe" -name "办公室电脑" -save-dir "D:\LanFT"
& "G:\software\lanf\LanFT.exe" -debug          # 打开开发者工具与右键菜单
```

卸载：

```powershell
.\scripts\install-windows-app.ps1 -Uninstall   # 停止应用、删除快捷方式，保留文件
```

## 构建 macOS 应用

要求：macOS 12+、Go 1.22+、Xcode Command Line Tools。

```bash
./desktop/scripts/build-macos.sh
open desktop/dist/LanFT.app
```

默认构建当前机器架构。构建 Intel + Apple Silicon 通用包：

```bash
LANFT_MACOS_ARCH=universal ./desktop/scripts/build-macos.sh
```

构建脚本会先将 `web/dist` 同步到 `agent/internal/agentapp/webdist`，所以 macOS 与 Windows 使用完全相同的页面资源。
应用图标由 `macos/GenerateIcon.swift` 根据界面配色生成，并自动打包为 macOS `AppIcon.icns`；Windows 图标由 `agent/cmd/lanfticon` 生成 `.ico`，两者出自同一套图形描述。

开发壳时，也可以指定一个已编译的 Agent：

```bash
LANFT_AGENT_PATH=/absolute/path/to/lanft-agent ./LanFT
```

## 排障

- **窗口一片空白 / 提示缺少 WebView2**：安装 Microsoft Edge WebView2 Runtime，或更新 Edge。
- **端口被占用**：本机已有 LanFT 在 `53318` 上运行时，桌面应用会直接复用它；若是别的程序占用，请先结束该程序，或用 `-local-port` 换端口。
- **看不到设备**：以管理员身份运行 `fix-firewall.ps1`，并确认网络为“专用网络”。若只有单向可见（例如 iPhone 能看到电脑、电脑看不到 iPhone），说明手机发出的 UDP 广播被 AP 或安全软件拦截；把 iPhone 上的 LanFT 更新到包含“单播回复”的版本，或直接在「手动添加 IP」里填手机地址（会保存到 `peers.json`）。
- **日志**：安装目录下的 `lanft.log`（用支持 UTF-8 的编辑器打开）。