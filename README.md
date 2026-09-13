# LanFT — 局域网文件互传

一期：Windows Agent + 本机 Web UI。详见 `docs/phase1-win-ios.md`。

## 运行（Windows）

```powershell
cd agent
# 若尚未复制前端
Copy-Item -Recurse -Force ..\web\dist\* .\webdist\
go mod tidy
go build -o lanft.exe .
.\lanft.exe
```

浏览器会自动打开 `http://127.0.0.1:53318/`。

同机双实例测试需换端口：

```powershell
.\lanft.exe -name A -transfer-port 53317 -local-port 53318 -discovery-port 53319
.\lanft.exe -name B -transfer-port 53417 -local-port 53418 -discovery-port 53419 -no-open
# 在 A 的 UI 里手动添加 127.0.0.1:53417
```

## 端口

| 端口 | 用途 |
|------|------|
| TCP 53317 | 设备间传文件 |
| TCP 53318 | 本机 UI |
| UDP 53319 | 设备发现 |

## 防火墙

将网络设为「专用」，并允许上述端口入站。
