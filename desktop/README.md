# LanFT Desktop

桌面端复用同一套 Go Agent 和 Web UI。macOS 外壳只负责：

- 启动应用包内的 `lanft-agent -no-open`
- 等待本机 `http://127.0.0.1:53318/` 就绪
- 用 `WKWebView` 展示与 Windows 相同的界面
- 应用退出时停止 Agent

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

构建脚本会先将 `web/dist` 同步到 `agent/webdist`，所以 macOS 与 Windows 使用完全相同的页面资源。
应用图标由 `macos/GenerateIcon.swift` 根据界面配色生成，并自动打包为 macOS `AppIcon.icns`。

开发壳时，也可以指定一个已编译的 Agent：

```bash
LANFT_AGENT_PATH=/absolute/path/to/lanft-agent ./LanFT
```
