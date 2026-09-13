package api

import (
	"encoding/json"
	"fmt"
	"io"
	"io/fs"
	"net"
	"net/http"
	"os"
	"strings"
	"time"

	"github.com/lhf2018/lanft/internal/config"
	"github.com/lhf2018/lanft/internal/discovery"
	"github.com/lhf2018/lanft/internal/idutil"
	"github.com/lhf2018/lanft/internal/platform"
	"github.com/lhf2018/lanft/internal/transfer"
)

type App struct {
	Reg        *discovery.Registry
	Xfer       *transfer.Manager
	WebFS      fs.FS
	DeviceID   string
	DeviceName string
	Platform   string
	PeerPort   int
}

func (a *App) PeerMux() http.Handler {
	mux := http.NewServeMux()
	mux.HandleFunc("/v1/health", a.handleHealth)
	mux.HandleFunc("/v1/device", a.handleDevice)
	mux.HandleFunc("/v1/offer", a.handleOffer)
	mux.HandleFunc("/v1/offer/", a.handleOfferStatus)
	mux.HandleFunc("/v1/blob", a.handleBlob)
	return mux
}

func (a *App) LocalMux() http.Handler {
	mux := http.NewServeMux()
	mux.HandleFunc("/api/state", a.handleState)
	mux.HandleFunc("/api/settings", a.handleSettings)
	mux.HandleFunc("/api/pick-dir", a.handlePickDir)
	mux.HandleFunc("/api/peers/manual", a.handleManualPeer)
	mux.HandleFunc("/api/send", a.handleSend)
	mux.HandleFunc("/api/inbox/", a.handleInboxAction)
	mux.HandleFunc("/api/hint", func(w http.ResponseWriter, r *http.Request) {
		writeJSON(w, map[string]string{"hint": platform.FirewallHint()})
	})
	if a.WebFS != nil {
		fileServer := http.FileServer(http.FS(a.WebFS))
		mux.Handle("/", fileServer)
	} else {
		mux.HandleFunc("/", func(w http.ResponseWriter, r *http.Request) {
			w.Header().Set("Content-Type", "text/html; charset=utf-8")
			_, _ = w.Write([]byte("<h1>LanFT</h1><p>web UI missing — build web/dist</p>"))
		})
	}
	return withCORS(mux)
}

func (a *App) handleHealth(w http.ResponseWriter, r *http.Request) {
	writeJSON(w, map[string]any{"ok": true})
}

func (a *App) handleDevice(w http.ResponseWriter, r *http.Request) {
	writeJSON(w, map[string]any{
		"id":       a.DeviceID,
		"name":     a.DeviceName,
		"platform": a.Platform,
		"ver":      config.ProtocolVer,
	})
}

func (a *App) handleOffer(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		http.Error(w, "method", http.StatusMethodNotAllowed)
		return
	}
	var body struct {
		OfferID  string `json:"offerId"`
		FromID   string `json:"fromId"`
		FromName string `json:"fromName"`
		Name     string `json:"name"`
		Size     int64  `json:"size"`
	}
	if err := json.NewDecoder(r.Body).Decode(&body); err != nil {
		http.Error(w, "bad json", http.StatusBadRequest)
		return
	}
	o, err := a.Xfer.CreateIncoming(body.FromID, body.FromName, body.Name, body.Size)
	if err != nil {
		http.Error(w, err.Error(), http.StatusBadRequest)
		return
	}
	if body.OfferID != "" {
		// keep client id if provided — recreate with same id not supported; return ours
	}
	writeJSON(w, map[string]any{"ok": true, "offerId": o.OfferID})
}

func (a *App) handleOfferStatus(w http.ResponseWriter, r *http.Request) {
	id := strings.TrimPrefix(r.URL.Path, "/v1/offer/")
	if id == "" {
		http.NotFound(w, r)
		return
	}
	o, ok := a.Xfer.GetOffer(id)
	if !ok {
		http.Error(w, "not found", http.StatusNotFound)
		return
	}
	resp := map[string]any{"status": o.Status}
	if o.Status == transfer.StatusAccepted || o.Status == transfer.StatusReceiving {
		resp["token"] = o.Token
	}
	writeJSON(w, resp)
}

func (a *App) handleBlob(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPut {
		http.Error(w, "method", http.StatusMethodNotAllowed)
		return
	}
	auth := r.Header.Get("Authorization")
	token := strings.TrimPrefix(auth, "Bearer ")
	token = strings.TrimSpace(token)
	if token == "" || token == auth {
		http.Error(w, "需要 token", http.StatusUnauthorized)
		return
	}
	o, path, err := a.Xfer.BeginReceive(token)
	if err != nil {
		http.Error(w, err.Error(), http.StatusForbidden)
		return
	}
	f, err := os.Create(path)
	if err != nil {
		a.Xfer.FinishReceive(o.OfferID, err)
		http.Error(w, err.Error(), http.StatusInternalServerError)
		return
	}
	defer f.Close()

	var written int64
	start := time.Now()
	last := start
	var window int64
	cw := &transfer.CountingWriter{W: f, OnWrite: func(n int) {
		written += int64(n)
		window += int64(n)
		now := time.Now()
		if now.Sub(last) >= 200*time.Millisecond {
			bps := int64(float64(window) / now.Sub(last).Seconds())
			a.Xfer.WriteProgress(o.OfferID, written, bps)
			last = now
			window = 0
		}
	}}

	limited := io.LimitReader(r.Body, o.Size)
	n, err := io.Copy(cw, limited)
	if err != nil {
		a.Xfer.FinishReceive(o.OfferID, err)
		http.Error(w, err.Error(), http.StatusBadRequest)
		return
	}
	if n != o.Size {
		err = fmt.Errorf("大小不匹配: got %d want %d", n, o.Size)
		a.Xfer.FinishReceive(o.OfferID, err)
		http.Error(w, err.Error(), http.StatusBadRequest)
		return
	}
	a.Xfer.WriteProgress(o.OfferID, n, 0)
	a.Xfer.FinishReceive(o.OfferID, nil)
	writeJSON(w, map[string]any{"ok": true})
}

func (a *App) handleState(w http.ResponseWriter, r *http.Request) {
	writeJSON(w, map[string]any{
		"me": map[string]any{
			"id":       a.DeviceID,
			"name":     a.DeviceName,
			"platform": a.Platform,
			"port":     a.PeerPort,
		},
		"peers":     a.Reg.List(),
		"inbox":     a.Xfer.InboxPending(),
		"transfers": a.Xfer.ProgressList(),
		"settings": map[string]any{
			"name":    a.DeviceName,
			"saveDir": a.Xfer.SaveDir(),
		},
		"hint": platform.FirewallHint(),
	})
}

func (a *App) handleSettings(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		http.Error(w, "method", http.StatusMethodNotAllowed)
		return
	}
	var body struct {
		Name    string `json:"name"`
		SaveDir string `json:"saveDir"`
	}
	if err := json.NewDecoder(r.Body).Decode(&body); err != nil {
		http.Error(w, "bad json", http.StatusBadRequest)
		return
	}
	if strings.TrimSpace(body.Name) != "" {
		a.DeviceName = strings.TrimSpace(body.Name)
		a.Reg.SetSelfName(a.DeviceName)
	}
	if strings.TrimSpace(body.SaveDir) != "" {
		a.Xfer.SetSaveDir(strings.TrimSpace(body.SaveDir))
	}
	writeJSON(w, map[string]any{"ok": true})
}

func (a *App) handlePickDir(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		http.Error(w, "method", http.StatusMethodNotAllowed)
		return
	}
	path, err := platform.PickDirectory("选择 LanFT 保存目录")
	if err != nil {
		http.Error(w, "无法打开文件夹选择："+err.Error(), http.StatusInternalServerError)
		return
	}
	if path == "" {
		writeJSON(w, map[string]any{"ok": false, "cancelled": true})
		return
	}
	if err := os.MkdirAll(path, 0o755); err != nil {
		http.Error(w, err.Error(), http.StatusBadRequest)
		return
	}
	a.Xfer.SetSaveDir(path)
	writeJSON(w, map[string]any{"ok": true, "path": path})
}

func (a *App) handleManualPeer(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		http.Error(w, "method", http.StatusMethodNotAllowed)
		return
	}
	var body struct {
		Host string `json:"host"`
		Port int    `json:"port"`
	}
	if err := json.NewDecoder(r.Body).Decode(&body); err != nil {
		http.Error(w, "bad json", http.StatusBadRequest)
		return
	}
	host := strings.TrimSpace(body.Host)
	if host == "" {
		http.Error(w, "需要 host", http.StatusBadRequest)
		return
	}
	port := body.Port
	if port == 0 {
		port = config.TransferPort
	}
	// probe device
	client := &http.Client{Timeout: 3 * time.Second}
	resp, err := client.Get(fmt.Sprintf("http://%s/v1/device", net.JoinHostPort(host, fmt.Sprintf("%d", port))))
	p := a.Reg.AddManual(host, port)
	if err == nil && resp != nil {
		defer resp.Body.Close()
		var dev struct {
			ID       string `json:"id"`
			Name     string `json:"name"`
			Platform string `json:"platform"`
		}
		if json.NewDecoder(resp.Body).Decode(&dev) == nil && dev.ID != "" {
			a.Reg.Upsert(discovery.Peer{
				ID:       dev.ID,
				Name:     dev.Name,
				Host:     host,
				Port:     port,
				Platform: dev.Platform,
				LastSeen: time.Now(),
				Manual:   true,
			})
			if peer, ok := a.Reg.Get(dev.ID); ok {
				p = peer
			}
		}
	}
	writeJSON(w, map[string]any{"ok": true, "peer": p})
}

func (a *App) handleSend(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		http.Error(w, "method", http.StatusMethodNotAllowed)
		return
	}
	if err := r.ParseMultipartForm(64 << 20); err != nil {
		http.Error(w, "请选择文件（multipart）", http.StatusBadRequest)
		return
	}
	peerID := r.FormValue("peerId")
	peer, ok := a.Reg.Get(peerID)
	if !ok {
		http.Error(w, "找不到设备", http.StatusNotFound)
		return
	}
	file, header, err := r.FormFile("file")
	if err != nil {
		http.Error(w, "请选择文件", http.StatusBadRequest)
		return
	}
	defer file.Close()

	name, err := transfer.SanitizeFileName(header.Filename)
	if err != nil {
		http.Error(w, err.Error(), http.StatusBadRequest)
		return
	}
	size := header.Size
	if size <= 0 {
		http.Error(w, "空文件", http.StatusBadRequest)
		return
	}

	tmp, err := os.CreateTemp("", "lanft-send-*")
	if err != nil {
		http.Error(w, err.Error(), http.StatusInternalServerError)
		return
	}
	tmpPath := tmp.Name()
	if _, err := io.Copy(tmp, file); err != nil {
		tmp.Close()
		_ = os.Remove(tmpPath)
		http.Error(w, err.Error(), http.StatusInternalServerError)
		return
	}
	tmp.Close()

	offerID := idutil.New()
	o := &transfer.Offer{
		OfferID:   offerID,
		FromID:    a.DeviceID,
		FromName:  a.DeviceName,
		Name:      name,
		Size:      size,
		Status:    transfer.StatusPending,
		CreatedAt: time.Now(),
		Direction: "out",
		PeerHost:  peer.Host,
		PeerPort:  peer.Port,
		PeerID:    peer.ID,
		LocalPath: tmpPath,
	}
	a.Xfer.TrackOutbound(o)
	go func() {
		defer os.Remove(tmpPath)
		a.runSend(o, peer)
	}()
	writeJSON(w, map[string]any{"ok": true, "offerId": offerID})
}

func (a *App) runSend(o *transfer.Offer, peer *discovery.Peer) {
	base := fmt.Sprintf("http://%s", net.JoinHostPort(peer.Host, fmt.Sprintf("%d", peer.Port)))
	client := &http.Client{Timeout: 0}
	payload, _ := json.Marshal(map[string]any{
		"offerId":  o.OfferID,
		"fromId":   a.DeviceID,
		"fromName": a.DeviceName,
		"name":     o.Name,
		"size":     o.Size,
	})
	resp, err := client.Post(base+"/v1/offer", "application/json", strings.NewReader(string(payload)))
	if err != nil {
		a.Xfer.UpdateOutbound(o.OfferID, transfer.StatusFailed, 0, 0, "连不上对方，检查防火墙或改用手动 IP")
		return
	}
	var offerResp struct {
		OfferID string `json:"offerId"`
	}
	_ = json.NewDecoder(resp.Body).Decode(&offerResp)
	resp.Body.Close()
	if resp.StatusCode >= 300 {
		a.Xfer.UpdateOutbound(o.OfferID, transfer.StatusFailed, 0, 0, "对方拒绝接收请求")
		return
	}
	remoteID := offerResp.OfferID
	if remoteID == "" {
		remoteID = o.OfferID
	}

	deadline := time.Now().Add(time.Duration(config.OfferTTL) * time.Second)
	var token string
	for time.Now().Before(deadline) {
		st, err := client.Get(base + "/v1/offer/" + remoteID)
		if err != nil {
			a.Xfer.UpdateOutbound(o.OfferID, transfer.StatusFailed, 0, 0, "等待确认时断线")
			return
		}
		var body struct {
			Status string `json:"status"`
			Token  string `json:"token"`
		}
		_ = json.NewDecoder(st.Body).Decode(&body)
		st.Body.Close()
		switch body.Status {
		case string(transfer.StatusAccepted), string(transfer.StatusReceiving):
			token = body.Token
		case string(transfer.StatusRejected):
			a.Xfer.UpdateOutbound(o.OfferID, transfer.StatusRejected, 0, 0, "对方拒绝了")
			return
		case string(transfer.StatusExpired):
			a.Xfer.UpdateOutbound(o.OfferID, transfer.StatusExpired, 0, 0, "请求已过期")
			return
		}
		if token != "" {
			break
		}
		time.Sleep(400 * time.Millisecond)
	}
	if token == "" {
		a.Xfer.UpdateOutbound(o.OfferID, transfer.StatusExpired, 0, 0, "对方未确认，已超时")
		return
	}

	f, err := os.Open(o.LocalPath)
	if err != nil {
		a.Xfer.UpdateOutbound(o.OfferID, transfer.StatusFailed, 0, 0, err.Error())
		return
	}
	defer f.Close()

	a.Xfer.UpdateOutbound(o.OfferID, transfer.StatusSending, 0, 0, "")
	pr, pw := io.Pipe()
	go func() {
		defer pw.Close()
		buf := make([]byte, 1<<20)
		var written int64
		last := time.Now()
		var window int64
		for {
			n, err := f.Read(buf)
			if n > 0 {
				if _, werr := pw.Write(buf[:n]); werr != nil {
					return
				}
				written += int64(n)
				window += int64(n)
				now := time.Now()
				if now.Sub(last) >= 200*time.Millisecond {
					bps := int64(float64(window) / now.Sub(last).Seconds())
					a.Xfer.UpdateOutbound(o.OfferID, transfer.StatusSending, written, bps, "")
					last = now
					window = 0
				}
			}
			if err == io.EOF {
				a.Xfer.UpdateOutbound(o.OfferID, transfer.StatusSending, written, 0, "")
				return
			}
			if err != nil {
				_ = pw.CloseWithError(err)
				return
			}
		}
	}()

	req, err := http.NewRequest(http.MethodPut, base+"/v1/blob", pr)
	if err != nil {
		a.Xfer.UpdateOutbound(o.OfferID, transfer.StatusFailed, 0, 0, err.Error())
		return
	}
	req.Header.Set("Authorization", "Bearer "+token)
	req.ContentLength = o.Size
	putResp, err := client.Do(req)
	if err != nil {
		a.Xfer.UpdateOutbound(o.OfferID, transfer.StatusFailed, 0, 0, "传输失败："+err.Error())
		return
	}
	defer putResp.Body.Close()
	if putResp.StatusCode >= 300 {
		b, _ := io.ReadAll(putResp.Body)
		a.Xfer.UpdateOutbound(o.OfferID, transfer.StatusFailed, 0, 0, "传输失败："+string(b))
		return
	}
	a.Xfer.UpdateOutbound(o.OfferID, transfer.StatusDone, o.Size, 0, "")
}

func (a *App) handleInboxAction(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		http.Error(w, "method", http.StatusMethodNotAllowed)
		return
	}
	path := strings.TrimPrefix(r.URL.Path, "/api/inbox/")
	parts := strings.Split(path, "/")
	if len(parts) != 2 {
		http.NotFound(w, r)
		return
	}
	id, action := parts[0], parts[1]
	switch action {
	case "accept":
		token, err := a.Xfer.Accept(id)
		if err != nil {
			http.Error(w, err.Error(), http.StatusBadRequest)
			return
		}
		writeJSON(w, map[string]any{"ok": true, "token": token})
	case "reject":
		if err := a.Xfer.Reject(id); err != nil {
			http.Error(w, err.Error(), http.StatusBadRequest)
			return
		}
		writeJSON(w, map[string]any{"ok": true})
	default:
		http.NotFound(w, r)
	}
}

func writeJSON(w http.ResponseWriter, v any) {
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	_ = json.NewEncoder(w).Encode(v)
}

func withCORS(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Access-Control-Allow-Origin", "*")
		w.Header().Set("Access-Control-Allow-Headers", "Content-Type, Authorization")
		w.Header().Set("Access-Control-Allow-Methods", "GET, POST, PUT, OPTIONS")
		if r.Method == http.MethodOptions {
			w.WriteHeader(http.StatusNoContent)
			return
		}
		next.ServeHTTP(w, r)
	})
}
