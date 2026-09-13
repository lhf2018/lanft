# LanFT Protocol v1

Minimal contract for Windows Agent and future iOS. Keep stable.

## Ports

| Port | Bind | Role |
|------|------|------|
| 53317 | `0.0.0.0` | Peer transfer HTTP |
| 53318 | `127.0.0.1` | Local UI + control API + static web |

## UDP discovery (every ~3s)

Broadcast/subnet to UDP `53317` (same port number family; discovery uses UDP 53319 to avoid clash).

**Correction for implementation:** use UDP **53319** for discovery announce/listen so TCP 53317 stays free for HTTP.

Payload JSON:

```json
{
  "magic": "LANFT1",
  "ver": 1,
  "id": "<uuid>",
  "name": "<display name>",
  "port": 53317,
  "platform": "windows"
}
```

Offline if no packet for ~15s.

## Peer HTTP (port 53317)

### `GET /v1/health`

```json
{ "ok": true }
```

### `GET /v1/device`

```json
{
  "id": "<uuid>",
  "name": "<display name>",
  "platform": "windows",
  "ver": 1
}
```

### `POST /v1/offer`

Request:

```json
{
  "offerId": "<uuid>",
  "fromId": "<sender device id>",
  "fromName": "<sender name>",
  "name": "<filename only>",
  "size": 123456789
}
```

Response (immediate; acceptance is async via local UI):

```json
{ "ok": true, "offerId": "<uuid>" }
```

Receiver shows UI; sender polls `GET /v1/offer/{offerId}` until accepted/rejected/expired.

### `GET /v1/offer/{offerId}`

```json
{
  "status": "pending|accepted|rejected|expired",
  "token": "<only when accepted>"
}
```

### `PUT /v1/blob`

Headers:

- `Authorization: Bearer <token>`
- `Content-Length: <size>`
- `X-File-Name: <filename>` (optional; token already bound)

Body: raw file bytes (no compression).

Response: `{ "ok": true }` when fully written.

## Local control (port 53318, localhost only)

| Method | Path | Purpose |
|--------|------|---------|
| GET | `/api/state` | me, peers, inbox, transfers, settings |
| POST | `/api/pick-dir` | 弹出系统文件夹选择框，选中后写入保存目录并返回 `{ path }`；取消返回 `{ cancelled: true }` |
| POST | `/api/peers/manual` | `{ "host": "192.168.1.2", "port": 53317 }` |
| POST | `/api/send` | `multipart/form-data`: `peerId` + `file`（浏览器选文件上传到本机 Agent，再转发对端） |
| POST | `/api/inbox/{offerId}/accept` | accept incoming |
| POST | `/api/inbox/{offerId}/reject` | reject |
| POST | `/api/open-ui` | noop helper |

Static UI served from `/` (embedded or `web/dist`).

## Security rules

1. Incoming file requires UI accept before token issued.
2. Token valid ~5 minutes, single blob upload.
3. Control API only on 127.0.0.1.
4. Sanitize filenames: basename only, reject `..`.
5. Process exit stops discovery and servers.
