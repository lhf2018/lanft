# 文档索引

| 文档 | 受众 | 内容 |
|------|------|------|
| [../README.md](../README.md) | 所有人 | 项目简介、快速编译运行 |
| [usage.md](usage.md) | 终端用户 | 互传步骤、界面、排障 |
| [phase1-win-ios.md](phase1-win-ios.md) | 开发 | 一期范围与选型（当前落地依据） |
| [tech-design.md](tech-design.md) | 开发 | 多端总体架构与远期能力 |
| [../shared/proto/README.md](../shared/proto/README.md) | 开发 | HTTP/UDP 协议契约 |

## 当前实现状态（相对一期方案）

| 能力 | 状态 |
|------|------|
| Windows Agent + 本机 Web UI | 已实现 |
| UDP 发现 + 手动 IP | 已实现 |
| 确认接收 + 短时 token + 流式传输 | 已实现 |
| 保存目录系统选择器 | 已实现 |
| 启动自动打开浏览器 | 已实现 |
| 一键启动 / 重启 / 停止脚本（`start-lanft.cmd`） | 已实现 |
| iOS SwiftUI 客户端 | 已实现并完成真机构建、签名与安装 |
| TLS / mDNS / 续传 / 文件夹 | 明确不做（一期） |
