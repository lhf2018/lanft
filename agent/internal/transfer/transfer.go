package transfer

import (
	"bytes"
	"context"
	"crypto/rand"
	"encoding/hex"
	"errors"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"time"

	"github.com/lhf2018/lanft/internal/config"
	"github.com/lhf2018/lanft/internal/idutil"
)

type OfferStatus string

const (
	// KindFile is a regular file offer; KindText marks a text message that is
	// transferred as a small UTF-8 .txt file so older clients still receive it.
	KindFile = "file"
	KindText = "text"

	// MaxTextBytes is the largest text message kept in memory for display.
	MaxTextBytes = 128 << 10
)

const (
	StatusPending   OfferStatus = "pending"
	StatusAccepted  OfferStatus = "accepted"
	StatusRejected  OfferStatus = "rejected"
	StatusExpired   OfferStatus = "expired"
	StatusDone      OfferStatus = "done"
	StatusFailed    OfferStatus = "failed"
	StatusSending   OfferStatus = "sending"
	StatusReceiving OfferStatus = "receiving"
	StatusCancelled OfferStatus = "cancelled"
)

type Offer struct {
	OfferID       string      `json:"offerId"`
	FromID        string      `json:"fromId"`
	FromName      string      `json:"fromName"`
	Name          string      `json:"name"`
	Size          int64       `json:"size"`
	Status        OfferStatus `json:"status"`
	Token         string      `json:"token,omitempty"`
	CreatedAt     time.Time   `json:"createdAt"`
	Direction     string      `json:"direction"` // in | out
	PeerHost      string      `json:"peerHost,omitempty"`
	PeerPort      int         `json:"peerPort,omitempty"`
	PeerID        string      `json:"peerId,omitempty"`
	PeerName      string      `json:"peerName,omitempty"`
	RemoteOfferID string      `json:"remoteOfferId,omitempty"`
	LocalPath     string      `json:"localPath,omitempty"`
	Error         string      `json:"error,omitempty"`
	Kind          string      `json:"kind,omitempty"`
	Preview       string      `json:"preview,omitempty"`
	Text          string      `json:"text,omitempty"`
	SaveDir       string      `json:"saveDir,omitempty"`
}

type Progress struct {
	OfferID     string      `json:"offerId"`
	Name        string      `json:"name"`
	Direction   string      `json:"direction"`
	Status      OfferStatus `json:"status"`
	Total       int64       `json:"total"`
	Done        int64       `json:"done"`
	BytesPerSec int64       `json:"bytesPerSec"`
	Error       string      `json:"error,omitempty"`
	PeerName    string      `json:"peerName,omitempty"`
	PeerHost    string      `json:"peerHost,omitempty"`
	PeerPort    int         `json:"peerPort,omitempty"`
	LocalPath   string      `json:"localPath,omitempty"`
	Kind        string      `json:"kind,omitempty"`
	Preview     string      `json:"preview,omitempty"`
	Text        string      `json:"text,omitempty"`
	SaveDir     string      `json:"saveDir,omitempty"`
	CreatedAt   time.Time   `json:"createdAt"`
}

type Manager struct {
	mu       sync.RWMutex
	inbox    map[string]*Offer
	outbound map[string]*Offer
	tokens   map[string]string // token -> offerId
	progress map[string]*Progress
	cancels  map[string]context.CancelFunc
	saveDir  string
}

func NewManager(saveDir string) *Manager {
	return &Manager{
		inbox:    make(map[string]*Offer),
		outbound: make(map[string]*Offer),
		tokens:   make(map[string]string),
		progress: make(map[string]*Progress),
		cancels:  make(map[string]context.CancelFunc),
		saveDir:  saveDir,
	}
}

func (m *Manager) SetSaveDir(dir string) {
	m.mu.Lock()
	m.saveDir = dir
	m.mu.Unlock()
}

func (m *Manager) SaveDir() string {
	m.mu.RLock()
	defer m.mu.RUnlock()
	return m.saveDir
}

func SanitizeFileName(name string) (string, error) {
	name = filepath.Base(strings.ReplaceAll(name, "\\", "/"))
	name = strings.TrimSpace(name)
	if name == "" || name == "." || name == ".." {
		return "", errors.New("非法文件名")
	}
	if strings.Contains(name, "..") {
		return "", errors.New("非法文件名")
	}
	return name, nil
}

func (m *Manager) CreateIncoming(fromID, fromName, name string, size int64, kind, preview string) (*Offer, error) {
	safe, err := SanitizeFileName(name)
	if err != nil {
		return nil, err
	}
	if size < 0 {
		return nil, errors.New("非法大小")
	}
	if kind != KindText {
		kind = KindFile
	}
	o := &Offer{
		OfferID:   idutil.New(),
		FromID:    fromID,
		FromName:  fromName,
		Name:      safe,
		Size:      size,
		Status:    StatusPending,
		CreatedAt: time.Now(),
		Direction: "in",
		Kind:      kind,
		Preview:   preview,
	}
	m.mu.Lock()
	m.inbox[o.OfferID] = o
	m.mu.Unlock()
	return o, nil
}

func (m *Manager) GetOffer(offerID string) (*Offer, bool) {
	m.mu.RLock()
	defer m.mu.RUnlock()
	if o, ok := m.inbox[offerID]; ok {
		cp := *o
		return &cp, true
	}
	if o, ok := m.outbound[offerID]; ok {
		cp := *o
		return &cp, true
	}
	return nil, false
}

func (m *Manager) Accept(offerID, saveDir string) (string, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	o, ok := m.inbox[offerID]
	if !ok {
		return "", errors.New("找不到请求")
	}
	if o.Status != StatusPending {
		return "", errors.New("请求状态不可接受")
	}
	if time.Since(o.CreatedAt) > time.Duration(config.OfferTTL)*time.Second {
		o.Status = StatusExpired
		return "", errors.New("请求已过期")
	}
	if saveDir != "" {
		if err := os.MkdirAll(saveDir, 0o755); err != nil {
			return "", fmt.Errorf("保存目录不可用：%w", err)
		}
		o.SaveDir = saveDir
	}
	token, err := randomToken()
	if err != nil {
		return "", err
	}
	o.Status = StatusAccepted
	o.Token = token
	m.tokens[token] = o.OfferID
	return token, nil
}

func (m *Manager) Reject(offerID string) error {
	m.mu.Lock()
	defer m.mu.Unlock()
	o, ok := m.inbox[offerID]
	if !ok {
		return errors.New("找不到请求")
	}
	if o.Status != StatusPending {
		return errors.New("请求状态不可拒绝")
	}
	o.Status = StatusRejected
	return nil
}

func (m *Manager) PeekByToken(token string) (*Offer, error) {
	m.mu.RLock()
	defer m.mu.RUnlock()
	id, ok := m.tokens[token]
	if !ok {
		return nil, errors.New("无效 token")
	}
	o := m.inbox[id]
	if o == nil {
		return nil, errors.New("无效 token")
	}
	if o.Status != StatusAccepted && o.Status != StatusReceiving {
		return nil, errors.New("尚未接受或已结束")
	}
	if time.Since(o.CreatedAt) > time.Duration(config.TokenTTL)*time.Second {
		return nil, errors.New("token 已过期")
	}
	cp := *o
	return &cp, nil
}

func (m *Manager) BeginReceive(token string) (*Offer, string, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	id, ok := m.tokens[token]
	if !ok {
		return nil, "", errors.New("无效 token")
	}
	o := m.inbox[id]
	if o == nil || (o.Status != StatusAccepted && o.Status != StatusReceiving) {
		return nil, "", errors.New("尚未接受")
	}
	if time.Since(o.CreatedAt) > time.Duration(config.TokenTTL)*time.Second {
		o.Status = StatusExpired
		return nil, "", errors.New("token 已过期")
	}
	dir := o.SaveDir
	if dir == "" {
		dir = m.saveDir
	}
	if err := os.MkdirAll(dir, 0o755); err != nil {
		return nil, "", err
	}
	path := uniquePath(dir, o.Name)
	o.Status = StatusReceiving
	o.LocalPath = path
	m.progress[o.OfferID] = &Progress{
		OfferID:   o.OfferID,
		Name:      o.Name,
		Direction: "in",
		Status:    StatusReceiving,
		Total:     o.Size,
		PeerName:  o.FromName,
		PeerHost:  o.PeerHost,
		PeerPort:  o.PeerPort,
		LocalPath: path,
		Kind:      o.Kind,
		Preview:   o.Preview,
		SaveDir:   o.SaveDir,
		CreatedAt: o.CreatedAt,
	}
	cp := *o
	return &cp, path, nil
}

func (m *Manager) WriteProgress(offerID string, done int64, bps int64) {
	m.mu.Lock()
	defer m.mu.Unlock()
	if p, ok := m.progress[offerID]; ok && p.Status != StatusCancelled {
		p.Done = done
		p.BytesPerSec = bps
	}
}

func (m *Manager) FinishReceive(offerID string, err error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	o := m.inbox[offerID]
	if o == nil {
		return
	}
	delete(m.tokens, o.Token)
	if o.Status == StatusCancelled {
		if p, ok := m.progress[offerID]; ok {
			p.Status = StatusCancelled
			p.BytesPerSec = 0
		}
		return
	}
	if err != nil {
		o.Status = StatusFailed
		o.Error = err.Error()
		if p, ok := m.progress[offerID]; ok {
			p.Status = StatusFailed
			p.BytesPerSec = 0
			p.Error = err.Error()
		}
		if o.LocalPath != "" {
			_ = os.Remove(o.LocalPath)
		}
		return
	}
	o.Status = StatusDone
	if o.Kind == KindText && o.Size <= MaxTextBytes {
		if data, err := os.ReadFile(o.LocalPath); err == nil {
			o.Text = string(bytes.TrimPrefix(data, []byte("ï»¿")))
		}
	}
	if p, ok := m.progress[offerID]; ok {
		p.Status = StatusDone
		p.Done = o.Size
		p.BytesPerSec = 0
		p.Kind = o.Kind
		p.Text = o.Text
	}
}

func (m *Manager) TrackOutbound(o *Offer) {
	m.mu.Lock()
	m.outbound[o.OfferID] = o
	m.progress[o.OfferID] = &Progress{
		OfferID:   o.OfferID,
		Name:      o.Name,
		Direction: "out",
		Status:    o.Status,
		Total:     o.Size,
		PeerName:  o.PeerName,
		PeerHost:  o.PeerHost,
		PeerPort:  o.PeerPort,
		LocalPath: o.LocalPath,
		Kind:      o.Kind,
		Preview:   o.Preview,
		Text:      o.Text,
		SaveDir:   o.SaveDir,
		CreatedAt: o.CreatedAt,
	}
	m.mu.Unlock()
}

func (m *Manager) UpdateOutbound(offerID string, status OfferStatus, done, bps int64, errMsg string) {
	m.mu.Lock()
	defer m.mu.Unlock()
	if o, ok := m.outbound[offerID]; ok {
		if o.Status == StatusCancelled {
			return
		}
		o.Status = status
		o.Error = errMsg
	}
	if p, ok := m.progress[offerID]; ok {
		if p.Status == StatusCancelled {
			return
		}
		p.Status = status
		p.Done = done
		p.BytesPerSec = bps
		p.Error = errMsg
	}
}

// RegisterCancel stores a cancel function for an in-flight offer. Calling
// Cancel runs it, which aborts the HTTP body copy or the peer upload.
func (m *Manager) RegisterCancel(offerID string, cancel context.CancelFunc) {
	m.mu.Lock()
	m.cancels[offerID] = cancel
	m.mu.Unlock()
}

func (m *Manager) ClearCancel(offerID string) {
	m.mu.Lock()
	delete(m.cancels, offerID)
	m.mu.Unlock()
}

func (m *Manager) SetRemoteOfferID(offerID, remoteID string) {
	m.mu.Lock()
	if o, ok := m.outbound[offerID]; ok {
		o.RemoteOfferID = remoteID
	}
	m.mu.Unlock()
}

// Cancel stops a pending or running transfer. Outbound source files are kept
// so the user can retry; inbound partial files are removed by the blob handler.
func (m *Manager) Cancel(offerID string) error {
	m.mu.Lock()
	var o *Offer
	if v, ok := m.inbox[offerID]; ok {
		o = v
	} else if v, ok := m.outbound[offerID]; ok {
		o = v
	}
	if o == nil {
		m.mu.Unlock()
		return errors.New("找不到传输")
	}
	switch o.Status {
	case StatusPending, StatusAccepted, StatusSending, StatusReceiving:
	default:
		m.mu.Unlock()
		return errors.New("传输已结束")
	}
	o.Status = StatusCancelled
	o.Error = ""
	if o.Token != "" {
		delete(m.tokens, o.Token)
	}
	if p, ok := m.progress[offerID]; ok {
		p.Status = StatusCancelled
		p.BytesPerSec = 0
		p.Error = ""
	}
	cancel := m.cancels[offerID]
	delete(m.cancels, offerID)
	m.mu.Unlock()
	if cancel != nil {
		cancel()
	}
	return nil
}

// CancelIncoming stops an inbound offer, either when the local user cancels it
// or when the sender tells us it aborted the request.
func (m *Manager) CancelIncoming(offerID string) error {
	m.mu.Lock()
	o := m.inbox[offerID]
	if o == nil {
		m.mu.Unlock()
		return errors.New("找不到请求")
	}
	switch o.Status {
	case StatusPending, StatusAccepted, StatusSending, StatusReceiving:
	default:
		m.mu.Unlock()
		return errors.New("请求已结束")
	}
	o.Status = StatusCancelled
	o.Error = ""
	if o.Token != "" {
		delete(m.tokens, o.Token)
	}
	if p, ok := m.progress[offerID]; ok {
		p.Status = StatusCancelled
		p.BytesPerSec = 0
		p.Error = ""
	}
	cancel := m.cancels[offerID]
	delete(m.cancels, offerID)
	m.mu.Unlock()
	if cancel != nil {
		cancel()
	}
	return nil
}

// PrepareRetry resets a failed or cancelled outbound offer. The caller restarts
// runSend with the retained local temp file.
func (m *Manager) PrepareRetry(offerID string) (*Offer, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	o := m.outbound[offerID]
	if o == nil {
		return nil, errors.New("找不到发送记录")
	}
	if o.Status != StatusFailed && o.Status != StatusCancelled {
		return nil, errors.New("当前状态不可重试")
	}
	if o.LocalPath == "" {
		return nil, errors.New("源文件已清理")
	}
	if _, err := os.Stat(o.LocalPath); err != nil {
		return nil, errors.New("源文件已清理")
	}
	o.Status = StatusPending
	o.Error = ""
	o.RemoteOfferID = ""
	if p, ok := m.progress[offerID]; ok {
		p.Status = StatusPending
		p.Done = 0
		p.BytesPerSec = 0
		p.Error = ""
	}
	cp := *o
	return &cp, nil
}

func (m *Manager) InboxPending() []Offer {
	m.mu.RLock()
	defer m.mu.RUnlock()
	out := []Offer{}
	for _, o := range m.inbox {
		if o.Status == StatusPending {
			out = append(out, *o)
		}
	}
	return out
}

func (m *Manager) ProgressList() []Progress {
	m.mu.RLock()
	defer m.mu.RUnlock()
	out := make([]Progress, 0, len(m.progress))
	for _, p := range m.progress {
		out = append(out, *p)
	}
	return out
}

func randomToken() (string, error) {
	b := make([]byte, 24)
	if _, err := rand.Read(b); err != nil {
		return "", err
	}
	return hex.EncodeToString(b), nil
}

func uniquePath(dir, name string) string {
	path := filepath.Join(dir, name)
	if _, err := os.Stat(path); os.IsNotExist(err) {
		return path
	}
	ext := filepath.Ext(name)
	base := strings.TrimSuffix(name, ext)
	for i := 1; i < 1000; i++ {
		cand := filepath.Join(dir, fmt.Sprintf("%s (%d)%s", base, i, ext))
		if _, err := os.Stat(cand); os.IsNotExist(err) {
			return cand
		}
	}
	return filepath.Join(dir, fmt.Sprintf("%s-%s%s", base, idutil.New()[:8], ext))
}

// CountingWriter tracks bytes for progress.
type CountingWriter struct {
	W       io.Writer
	OnWrite func(n int)
}

func (c *CountingWriter) Write(p []byte) (int, error) {
	n, err := c.W.Write(p)
	if n > 0 && c.OnWrite != nil {
		c.OnWrite(n)
	}
	return n, err
}

// ContextReader aborts reads once the transfer is cancelled.
type ContextReader struct {
	Ctx context.Context
	R   io.Reader
}

func (c *ContextReader) Read(p []byte) (int, error) {
	select {
	case <-c.Ctx.Done():
		return 0, c.Ctx.Err()
	default:
	}
	return c.R.Read(p)
}
