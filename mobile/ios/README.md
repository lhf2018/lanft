# LanFT iOS

原生 SwiftUI 客户端，与 Windows、macOS 客户端使用同一套 LANFT1 协议。界面沿用新版 macOS/Web 的黑曜石背景、紫蓝与青绿色强调色、编号面板和设备雷达，并针对 iPhone 窄屏、触控和安全区域重新排版。

## 功能

- UDP 自动发现同一局域网中的 LanFT 设备
- 手动添加 IP
- 使用系统文件选择器一次选择并发送多个文件
- 发送入口可选「照片或视频」「文件」或「文字」，接收端可查看完整文字内容
- 接收前人工确认，短时 token 校验，文件流式写盘
- 接收时可点「另存到…」为本次传输选择文件夹，默认保存到 Documents/LanFT
- 显示发送/接收进度和速度
- 支持深色/浅色主题，并与 macOS 端保持一致
- 兼容对方取消传输的状态和清理流程
- 接收文件默认保存在 App Documents/LanFT，可从“文件”App 查看

## 构建与运行

1. 安装完整版 Xcode（仅 Command Line Tools 不包含 iPhoneOS SDK）。
2. 打开 `LanFT.xcodeproj`。
3. 在 Target → Signing & Capabilities 中选择自己的 Team，并按需修改 Bundle Identifier。
4. 确认签名账户已启用 **Multicast Networking** capability；UDP 自动发现依赖该 entitlement。未启用时仍可尝试手动填写对方 IP。
5. 连接 iPhone，选择真机后运行；首次启动允许“本地网络”权限。

也可修改 `project.yml` 后用 `xcodegen generate` 重新生成工程。

当前仓库中的 Swift 源码可以使用 Command Line Tools 做静态类型检查，但真正编译、签名、运行到模拟器或 iPhone，仍必须安装包含 iPhoneOS SDK 的完整版 Xcode。

为了让 iOS 可靠接收大文件，传输时请让 LanFT 保持在前台。iOS 进入后台后会暂停或终止普通网络服务。