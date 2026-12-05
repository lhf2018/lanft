# LanFT 协议 v1

Windows Agent 与后续 iOS 等客户端必须对齐本契约。变更需升 `ver`。

## 端口

| 端口 | 绑定 | 用途 |
|------|------|------|
| TCP **53317** | `0.0.0.0` | 设备间传文件（Peer HTTP） |
| TCP **53318** | `127.0.0.1` | 本机 UI + 控制 API + 静态页 |
| UDP **53319** | 各网卡广播 | 设备发现 |

## UDP 发现（约每 3 秒）

向子网广播地址发送 JSON（UTF-8）：

```json
{
  "magic": "LANFT1",
  "ver": 1,
  "id": "<uuid>",
  "name": "<显示名>",
  "port": 53317,
  "platform": "windows"
}
```

- `magic` 必须为 `LANFT1`，`ver` 必须为 `1`。
- `platform` 为显示平台名，当前使用 `windows`、`macOS` 等值。
- `port` 为对方 **TCP 传输端口**（默认 53317）。
- 约 **15 秒** 未再收到某 `id` 的包 → 视为离线（手动添加的节点可保留）。

## Peer HTTP（`:53317`）

### `GET /v1/health`

```json
{ "ok": true }
```

### `GET /v1/device`

```json
{
  "id": "<uuid>",
  "name": "<显示名>",
  "platform": "windows",
  "ver": 1
}
```

### `POST /v1/offer`

请求：

```json
{
  "offerId": "<可选，发送方建议 id>",
  "fromId": "<发送方 device id>",
  "fromName": "<发送方显示名>",
  "name": "<仅文件名，不含路径>",
  "size": 123456789
}
```

立即响应（是否接收由对方 UI 异步决定）：

```json
{ "ok": true, "offerId": "<接收方分配的 id，后续以它为准>" }
```

### `GET /v1/offer/{offerId}`

发送方轮询：

```json
{
  "status": "pending|accepted|rejected|expired|receiving|done|failed|cancelled",
  "token": "<仅 status 为 accepted/receiving 时出现>"
}
```

### `POST /v1/offer/{offerId}/cancel`

发送方撤销请求或中断进行中的上传时调用。接收方把该 offer 落为 `cancelled`、清除 token，如果正在写盘则中断并删除 `.part`。

成功：`{ "ok": true }`。

### `PUT /v1/blob`

请求头：

- `Authorization: Bearer <token>`
- `Content-Length: <与 offer 中 size 一致>`

Body：文件**原始字节**（禁止压缩 / Content-Encoding）。

成功：`{ "ok": true }`。接收方先写入 `<最终文件名>.part`，校验通过后原子改名为最终文件。

大小不符、token 无效或传输被停止则 4xx，接收方删除 `.part`。

## 本机控制 API（`:53318`，仅 localhost）

| 方法 | 路径 | 说明 |
|------|------|------|
| GET | `/api/state` | `me` / `peers` / `inbox` / `transfers` / `settings` / `hint` |
| POST | `/api/settings` | `{ "name", "saveDir" }` |
| POST | `/api/pick-dir` | 系统文件夹对话框；成功 `{ ok, path }`；取消 `{ ok:false, cancelled:true }` |
| POST | `/api/peers/manual` | `{ "host", "port" }`，会尝试 `GET /v1/device` 补全信息 |
| POST | `/api/send` | `multipart/form-data`：`peerId` + `file` |
| POST | `/api/inbox/{offerId}/accept` | 同意入站，生成 token |
| POST | `/api/inbox/{offerId}/reject` | 拒绝 |
| POST | `/api/transfers/{offerId}/cancel` | 停止传输；接收端删除 `.part`，发送端中断上传并通知对端 |
| POST | `/api/transfers/{offerId}/retry` | 重试失败或已停止的**发送**记录（保留本地临时源文件时可用） |

静态 UI 由同一端口的 `/` 提供（嵌入 `webdist`）。

## 安全规则

1. 未 UI 确认不得下发 token，不得写入最终文件。  
2. token 约 5 分钟有效，仅用于一次 blob。  
3. 控制 API 不得绑定到非本机地址。  
4. 文件名只取 basename，拒绝 `..` 与空名。  
5. 进程退出即停止发现与两个 HTTP 服务。
