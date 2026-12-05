# LanFT

局域网文件互传：同一 Wi‑Fi / 有线网内，设备之间直接传照片、视频和大文件。  
**不走公网、不压缩、不限大小**；用完退出即停止共享。

当前已实现 **Windows 客户端**（本机网页 UI），并提供复用同一界面的 **macOS 桌面应用壳**。iOS 按同一协议后续对接。

| 文档 | 说明 |
|------|------|
| [快速使用](#快速使用windows) | 编译、启动、两台电脑互传 |
| [docs/phase1-win-ios.md](docs/phase1-win-ios.md) | 一期方案（简单 / 免费 / 相对安全） |
| [docs/tech-design.md](docs/tech-design.md) | 总体技术愿景（含后续端） |
| [shared/proto/README.md](shared/proto/README.md) | 协议契约（跨端必须对齐） |
| [docs/usage.md](docs/usage.md) | 使用说明与排障 |

---

## 特性（一期）

- 启动后自动打开本机 UI，扫描附近已开启的 LanFT
- 选设备 → 选文件发送；对方弹窗确认后才落盘
- 进度条与传输状态；保存目录可用系统文件夹选择器
- 发现失败时可手动填 IP
- 退出进程即停止广播与接收

**安全说明**：适合家庭/办公室可信局域网。收文件必须人工确认；传输使用短时 token。不做端到端加密，不建议在不可信公共 Wi‑Fi 使用。

---

## 环境要求

- Windows 10/11
- [Go 1.22+](https://go.dev/dl/)（仅编译需要）
- 两台设备同一局域网（有线或 Wi‑Fi 均可）

---

## 快速使用（Windows）

### 1. 编译

```powershell
cd lanft
.\scripts\build-windows.ps1
```

或手动：

```powershell
cd agent
Copy-Item -Recurse -Force ..\web\dist\* .\webdist\
go build -o lanft.exe .
```

### 2. 启动

```powershell
.\agent\lanft.exe
```

浏览器会打开：http://127.0.0.1:53318/

常用参数：

| 参数 | 默认 | 说明 |
|------|------|------|
| `-name` | 主机名 | 显示名称 |
| `-save-dir` | `下载\LanFT` | 默认保存目录 |
| `-no-open` | 关 | 不自动打开浏览器 |
| `-transfer-port` | 53317 | 对端传文件端口 |
| `-local-port` | 53318 | 本机 UI 端口 |
| `-discovery-port` | 53319 | UDP 发现端口 |

### 3. 两台电脑互传

1. 两边都运行 `lanft.exe`
2. 网络配置文件设为「专用」，防火墙放行下表端口
3. 在「附近设备」点对方 →「发送文件」；对方点「接收」
4. 若列表为空：用「手动添加 IP」（对方局域网 IP + `53317`）

### 4. 同机双开自测

端口不能冲突，例如：

```powershell
.\lanft.exe -name Alpha -no-open
.\lanft.exe -name Beta -no-open -transfer-port 53417 -local-port 53418 -discovery-port 53419
```

在 Alpha 的 UI（53318）手动添加 `127.0.0.1:53417`。

---

## 构建 macOS 应用

需要 Go 1.22+ 与 Xcode Command Line Tools：

```bash
./desktop/scripts/build-macos.sh
open desktop/dist/LanFT.app
```

构建 Intel + Apple Silicon 通用应用：

```bash
LANFT_MACOS_ARCH=universal ./desktop/scripts/build-macos.sh
```

macOS 与 Windows 复用 `web/dist`，界面与交互保持一致。更多说明见 [`desktop/README.md`](desktop/README.md)。

---

## 端口

| 端口 | 绑定 | 用途 |
|------|------|------|
| TCP 53317 | 全网卡 | 设备间传文件 |
| TCP 53318 | 仅 127.0.0.1 | 本机 UI / 控制 API |
| UDP 53319 | 全网卡 | 设备发现广播 |

---

## 仓库结构

```
lanft/
├── agent/           # Go 节点（发现 + 传输 + 托管 UI）
├── web/dist/        # 前端静态页（构建时复制到 agent/webdist）
├── shared/proto/    # 跨端协议说明
├── docs/            # 设计与使用文档
└── scripts/         # 构建脚本
```

---

## 开发与协议

实现或对接新客户端（如 iOS）时，以 [`shared/proto/README.md`](shared/proto/README.md) 为准：

1. UDP 广播发现  
2. `POST /v1/offer` → 对方确认 → 短时 token  
3. `PUT /v1/blob` 原始字节流（不压缩）  

本地控制面仅 localhost，见协议文档中的 `/api/*`。

---

## License

尚未指定许可证；提交代码前请与仓库维护者确认。
