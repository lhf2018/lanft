# LanFT

LanFT 是一个面向可信局域网的跨平台文件互传工具。设备连接到同一个 Wi‑Fi 或有线网络后，可以直接发送文件、照片和视频。

- 文件在设备之间直接传输，不经过云端
- 传输前由接收方确认
- 原始字节流传输，不压缩文件
- 支持自动发现，也支持手动填写局域网 IP
- Windows、macOS 与 iOS 使用同一套 `LANFT1` 协议

> LanFT 当前适合家庭、办公室等可信网络。传输通道为局域网 HTTP 明文，不建议在公共 Wi‑Fi 中传输敏感文件。

![LanFT 深色界面](preview/v4-dark.png)

## 平台状态

| 平台 | 实现方式 | 发送 | 接收 | 自动发现 | 备注 |
|------|----------|------|------|----------|------|
| Windows 10/11 | 原生桌面应用（Win32 + WebView2）+ Go Agent + Web UI | ✅ | ✅ | ✅ | 独立窗口，支持拖拽、粘贴、多文件 |
| macOS 12+ | 原生应用壳 + Go Agent + Web UI | ✅ | ✅ | ✅ | 与 Windows 使用同一套页面样式 |
| iOS 16+ | 原生 SwiftUI | ✅ | ✅ | 视签名权限而定 | 支持“文件”App、相册照片和视频多选 |

Windows 桌面应用双击即用：一个窗口同时承载传输服务和界面，不需要浏览器，也不需要单独启动后台进程。

Web 页面不是公网服务。它由本机 Agent 托管，并且控制界面只监听 `127.0.0.1:53318`。

## 主要功能

- 自动扫描同一局域网内已经启动的 LanFT 设备；「刷新」还会主动扫描本机所在网段，绕过被 AP 过滤的广播
- 手动输入对方 IP，解决广播被路由器或系统权限拦截的问题
- 一次选择多个文件并依次发送
- 一个发送入口同时支持文件与文字（接收端可查看、复制文字）
- 接收文件时可临时选择本次的保存位置，不改则使用默认目录
- Windows/macOS 支持拖拽文件和粘贴文件
- iOS 支持从“文件”App选择文件，或从系统相册多选照片和视频
- 接收方确认后才开始写入文件
- 显示传输进度、速度和结果
- 发送端可停止传输，失败或停止后可重试
- 深色/浅色主题和统一的跨端视觉风格
- 使用短时 token 校验上传请求

## 快速开始

至少在两台设备上启动 LanFT。设备应位于同一局域网，并避免使用开启了客户端隔离的访客 Wi‑Fi。

### Windows

要求：Windows 10/11、Go 1.22+、Microsoft Edge WebView2 Runtime（Windows 11 自带，Windows 10 如缺失请从微软官网安装）。

```powershell
git clone https://github.com/lhf2018/lanft.git
cd lanft
.\scripts\install-windows-app.ps1
```

安装脚本会构建 `LanFT.exe` 并安装到 `G:\software\lanf`（用 `-InstallDir` 可改到其它目录，避免写入系统盘），同时创建桌面与开始菜单快捷方式。安装后的目录：

| 路径 | 用途 |
|------|------|
| `LanFT.exe` | 桌面应用，双击启动 |
| `Received\` | 默认接收目录，可在设置中更改 |
| `data\` | WebView2 用户数据（缓存、主题等） |
| `peers.json` | 手动添加的设备，重启后保留 |
| `lanft.log` | 运行日志 |
| `fix-firewall.ps1` | 右键“以管理员身份运行”可放行防火墙端口 |

窗口标题栏、任务栏与开始菜单都使用 LanFT 图标；重复双击只会把已打开的窗口提到前台，不会启动第二个实例。

![LanFT Windows 桌面应用](preview/windows-desktop.png)

只构建不安装：

```powershell
.\scripts\build-windows-app.ps1                        # 输出 desktop\dist\windows\LanFT.exe
.\scripts\build-windows-app.ps1 -OutputDir "D:\LanFT"  # 指定输出目录
```

卸载（只删除快捷方式，文件保留）：

```powershell
.\scripts\install-windows-app.ps1 -Uninstall
```

如果设备无法互相发现，以管理员身份运行安装目录中的 `fix-firewall.ps1`（对应仓库里的 `.\scripts\fix-firewall.ps1`），它会放行 TCP `53317` 和 UDP `53319`。

#### 浏览器模式（可选）

不使用桌面窗口时，仍可按原来的方式在后台运行 Agent，并用浏览器打开界面：

```powershell
.\scripts\build-windows.ps1
.\start-lanft.cmd            # 启动；已经运行时直接打开界面
.\start-lanft.cmd -Restart   # 重启
.\start-lanft.cmd -Stop      # 停止
```

日志默认保存在 `agent\lanft.log`，界面地址为 `http://127.0.0.1:53318/`。桌面应用启动时会自动复用这个已在运行的实例。

### macOS

构建要求：macOS 12+、Go 1.22+、Xcode Command Line Tools。

```bash
git clone https://github.com/lhf2018/lanft.git
cd lanft
./desktop/scripts/build-macos.sh
open desktop/dist/LanFT.app
```

安装到“应用程序”目录：

```bash
rm -rf /Applications/LanFT.app
cp -R desktop/dist/LanFT.app /Applications/LanFT.app
open /Applications/LanFT.app
```

构建同时支持 Apple Silicon 和 Intel 的通用应用：

```bash
LANFT_MACOS_ARCH=universal ./desktop/scripts/build-macos.sh
```

构建脚本会把最新的 `web/dist` 同步到应用包，因此 macOS 与 Windows 会使用相同的 UI。更新源码后如果仍看到旧界面，请完全退出旧版 LanFT，重新构建并覆盖 `/Applications/LanFT.app`。

详细说明见 [`desktop/README.md`](desktop/README.md)。

### iOS

构建要求：iOS 16+、完整版 Xcode、已登录的 Apple ID。仅安装 Command Line Tools 无法编译 iPhone 应用。

1. 使用数据线连接 iPhone，并在手机中开启“开发者模式”。
2. 打开工程：

   ```bash
   open mobile/ios/LanFT.xcodeproj
   ```

3. 在 Xcode 中选择 `LanFT` Target → **Signing & Capabilities**。
4. 选择自己的 Team，并把 Bundle Identifier 改成自己账户下的唯一值。
5. 在运行目标中选择已连接的 iPhone，点击 Run。
6. 首次启动时允许“本地网络”访问。

iOS 发送流程：

1. 选择附近设备或手动添加对方 IP。
2. 点击发送按钮。
3. 选择“照片或视频”或“文件”。
4. 相册一次最多可选择 30 项；应用会按顺序发送。

接收的文件保存在“文件”App →“我的 iPhone”→ `LanFT`。发送或接收大文件时，请让 LanFT 保持在前台；iOS 进入后台后可能暂停普通网络服务。

#### Multicast Networking 权限

iOS 的 UDP 自动发现依赖 `Multicast Networking` entitlement：

- 具备该权限的开发者 Team 可以直接使用自动发现。
- Personal Team 或未获批该权限的账户可能无法签名包含此 entitlement 的应用。
- 无法使用该权限时，可在 Xcode 中移除 Multicast Networking capability，并通过“手动添加设备”填写对方局域网 IP；文件传输功能仍可使用。

详细说明见 [`mobile/ios/README.md`](mobile/ios/README.md)。

## 如何传文件

1. 在发送端和接收端都启动 LanFT。
2. 等待“附近设备”出现对方，或手动添加对方 IP。
3. 选择接收设备和要发送的内容。
4. 接收方确认请求。
5. 在“传输”区域查看进度。

桌面端还支持：

- 把文件拖入窗口
- 把文件拖到指定设备行
- 使用 `Ctrl/⌘ + V` 粘贴文件
- 使用 `Ctrl/⌘ + K` 打开命令面板

## 常用启动参数

直接运行 Agent 时可使用以下参数。Windows 启动脚本接受对应的大写形式。

| 参数 | 默认值 | 说明 |
|------|--------|------|
| `-name` | 系统设备名 | 局域网中显示的名称 |
| `-save-dir` | 系统下载目录下的 `LanFT` | 接收文件保存位置 |
| `-no-open` | 关闭 | 不自动打开本地 UI |
| `-transfer-port` | `53317` | 设备间文件传输端口 |
| `-local-port` | `53318` | 本机 UI 与控制 API 端口 |
| `-discovery-port` | `53319` | UDP 设备发现端口 |

Windows 示例：

```powershell
.\agent\lanft.exe -name "Office PC" -save-dir "D:\LanFT"
```

Windows 桌面应用接受同样的参数（额外提供 `-debug` 打开开发者工具）：

```powershell
& "G:\software\lanf\LanFT.exe" -name "Office PC" -save-dir "D:\LanFT"
```

## 端口

| 协议与端口 | 绑定范围 | 用途 |
|------------|----------|------|
| TCP `53317` | 局域网网卡 | 设备探测、确认请求和文件传输 |
| TCP `53318` | `127.0.0.1` | 本机 Web UI 与控制 API |
| UDP `53319` | 局域网网卡 | 设备发现广播 |

自动发现不可用时，只要 TCP `53317` 可达，仍可使用手动 IP 发送文件。

## 常见问题

### 看不到附近设备

依次检查：

1. 两台设备是否连接同一个局域网。
2. 是否使用了访客 Wi‑Fi，路由器是否开启 AP/客户端隔离。
3. Windows 网络类型是否为“专用网络”。
4. 防火墙是否允许 TCP `53317` 和 UDP `53319`。
5. VPN、代理或虚拟网卡是否改变了局域网路由。
6. 尝试填写对方真实的局域网 IPv4 地址。

### Windows 显示 `bogon`，平台显示 `darwin`

`bogon` 通常是系统主机名或反向 DNS 结果，`darwin` 是 macOS 的内核平台名。当前版本会优先广播用户可读的设备名称，并把 `darwin` 显示为 `macOS`。可以在设置中修改显示名称。

### 提示 `Address already in use`

同一台设备上已有 LanFT 占用了端口。退出旧进程，或为第二个实例指定不同的传输、UI 和发现端口。

Windows 同机双开示例：

```powershell
.\start-lanft.cmd -Name Alpha -NoOpen
.\start-lanft.cmd -Name Beta -NoOpen -TransferPort 53417 -LocalPort 53418 -DiscoveryPort 53419
```

然后在 Alpha 中手动添加 `127.0.0.1:53417`。

### iPhone 能看到 Windows，Windows 看不到 iPhone

这是单向广播被拦截的典型现象。新版收发两端在收到公告后会向来源地址**单播回复**，可绕过被过滤的广播；请把 iPhone 上的 LanFT 更新到最新代码后重试。

Windows 端还会主动扫描本机所在网段：点「刷新」即可立即扫描，程序在存在未解析设备时也会每 30 秒自动扫描一次。**前提是手机上的 LanFT 处于前台并亮屏**，否则 iOS 会挂起它的服务。扫描到后会显示真实设备名，旧的 IP 占位会自动删除。也可以检查腾讯电脑管家等第三方安全软件是否拦截了 UDP 53319。

### iPhone 能安装但不能自动发现设备

先确认已经允许“本地网络”权限。若使用 Personal Team 签名，则通常需要使用手动 IP，因为该签名可能不包含 Multicast Networking entitlement。

### 可以传大文件吗

桌面端和 iOS 端均使用流式网络传输，不设置应用层文件大小上限，实际限制取决于可用磁盘空间、网络稳定性和 iOS 前台运行时间。

### 可以传文件夹吗

当前版本发送的是文件。请先把文件夹压缩成 ZIP 再发送。

更多排障信息见 [`docs/usage.md`](docs/usage.md)。

## 仓库结构

```text
lanft/
├── agent/           # Go Agent：发现、传输、本地 API、托管 Web UI
│   ├── cmd/lanftdesktop/  # Windows 桌面窗口（WebView2）
│   ├── cmd/lanfticon/     # 应用图标生成器
│   └── internal/agentapp/ # 可复用的服务启动入口 + 内嵌 Web UI
├── web/dist/        # Windows/macOS 共用的前端静态资源
├── desktop/         # macOS 原生应用壳、Windows 资源与构建脚本
├── mobile/ios/      # 原生 SwiftUI iOS 客户端
├── shared/proto/    # LANFT1 跨端协议说明
├── docs/            # 设计、使用与排障文档
├── scripts/         # Windows 构建、安装和防火墙脚本
└── start-lanft.cmd  # 浏览器模式一键启动入口
```

## 协议概览

跨端实现以 [`shared/proto/README.md`](shared/proto/README.md) 为准：

1. UDP 广播发现设备。
2. `POST /v1/offer` 创建发送请求。
3. 接收方确认后返回短时 token。
4. `PUT /v1/blob` 上传原始文件字节流。

本机控制面只允许 localhost 访问，接口位于 `/api/*`。

## 开发验证

Go Agent 与 Windows 桌面窗口：

```bash
cd agent
go test ./...
go vet ./...
go build ./cmd/lanftdesktop   # 仅 Windows 会编译出窗口程序
```

iOS Swift 静态类型检查：

```bash
swiftc -typecheck mobile/ios/LanFTKit/*.swift mobile/ios/App/*.swift
```

iOS 真机或模拟器构建仍需使用完整版 Xcode。

## 文档

- [`docs/usage.md`](docs/usage.md)：使用与排障
- [`docs/phase1-win-ios.md`](docs/phase1-win-ios.md)：一期设计方案
- [`docs/tech-design.md`](docs/tech-design.md)：总体技术设计
- [`desktop/README.md`](desktop/README.md)：macOS 构建说明
- [`mobile/ios/README.md`](mobile/ios/README.md)：iOS 构建说明
- [`shared/proto/README.md`](shared/proto/README.md)：协议契约

## License

仓库目前尚未声明开源许可证。未经许可，请勿假设可以用于再分发或商业用途。