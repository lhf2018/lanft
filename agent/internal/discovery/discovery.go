package discovery

import (
	"encoding/json"
	"log"
	"net"
	"sync"
	"time"

	"github.com/lhf2018/lanft/internal/config"
)

// Debug turns on verbose discovery logging. The CLI and the desktop app both
// expose it as -debug.
var Debug bool

type Announce struct {
	Magic    string `json:"magic"`
	Ver      int    `json:"ver"`
	ID       string `json:"id"`
	Name     string `json:"name"`
	Port     int    `json:"port"`
	Platform string `json:"platform"`
}

type Peer struct {
	ID       string    `json:"id"`
	Name     string    `json:"name"`
	Host     string    `json:"host"`
	Port     int       `json:"port"`
	Platform string    `json:"platform"`
	LastSeen time.Time `json:"lastSeen"`
	Manual   bool      `json:"manual"`
	Scanned  bool      `json:"scanned,omitempty"`
}

type Registry struct {
	mu    sync.RWMutex
	peers map[string]*Peer
	self  Announce
}

func NewRegistry(self Announce) *Registry {
	return &Registry{
		peers: make(map[string]*Peer),
		self:  self,
	}
}

func (r *Registry) SetSelfName(name string) {
	r.mu.Lock()
	r.self.Name = name
	r.mu.Unlock()
}

func (r *Registry) Self() Announce {
	r.mu.RLock()
	defer r.mu.RUnlock()
	return r.self
}

func (r *Registry) Upsert(p Peer) {
	if p.ID == "" || p.ID == r.self.ID {
		return
	}
	r.mu.Lock()
	defer r.mu.Unlock()
	existing, ok := r.peers[p.ID]
	if ok {
		existing.Name = p.Name
		existing.Host = p.Host
		existing.Port = p.Port
		existing.Platform = p.Platform
		existing.LastSeen = p.LastSeen
		if p.Manual {
			existing.Manual = true
		}
		if p.Scanned {
			existing.Scanned = true
		}
		return
	}
	cp := p
	r.peers[p.ID] = &cp
}

func (r *Registry) AddManual(host string, port int) *Peer {
	id := "manual-" + host
	p := Peer{
		ID:       id,
		Name:     host,
		Host:     host,
		Port:     port,
		Platform: "unknown",
		LastSeen: time.Now(),
		Manual:   true,
	}
	r.Upsert(p)
	return &p
}

func (r *Registry) Remove(id string) {
	r.mu.Lock()
	delete(r.peers, id)
	r.mu.Unlock()
}

func (r *Registry) Get(id string) (*Peer, bool) {
	r.mu.RLock()
	defer r.mu.RUnlock()
	p, ok := r.peers[id]
	if !ok {
		return nil, false
	}
	cp := *p
	return &cp, true
}

func (r *Registry) List() []Peer {
	r.mu.Lock()
	defer r.mu.Unlock()
	now := time.Now()
	out := make([]Peer, 0, len(r.peers))
	for id, p := range r.peers {
		if !p.Manual && !p.Scanned && now.Sub(p.LastSeen) > time.Duration(config.PeerTTLSeconds)*time.Second {
			delete(r.peers, id)
			continue
		}
		out = append(out, *p)
	}
	return out
}

// ListManual returns the peers that survive restarts: entries added by hand
// and entries found by a subnet scan. Neither is expired by the discovery TTL.
func (r *Registry) ListManual() []Peer {
	r.mu.RLock()
	defer r.mu.RUnlock()
	out := make([]Peer, 0)
	for _, p := range r.peers {
		if p.Manual || p.Scanned {
			out = append(out, *p)
		}
	}
	return out
}

type Service struct {
	reg  *Registry
	conn *net.UDPConn
	stop chan struct{}

	replyMu   sync.Mutex
	lastReply map[string]time.Time
}

func Start(reg *Registry) (*Service, error) {
	addr, err := net.ResolveUDPAddr("udp4", ":"+itoa(config.DiscoveryPort))
	if err != nil {
		return nil, err
	}
	conn, err := net.ListenUDP("udp4", addr)
	if err != nil {
		return nil, err
	}
	_ = conn.SetReadBuffer(1 << 20)
	s := &Service{
		reg:       reg,
		conn:      conn,
		stop:      make(chan struct{}),
		lastReply: make(map[string]time.Time),
	}
	go s.readLoop()
	go s.announceLoop()
	return s, nil
}

func (s *Service) Stop() {
	close(s.stop)
	_ = s.conn.Close()
}

func (s *Service) readLoop() {
	buf := make([]byte, 4096)
	for {
		n, remote, err := s.conn.ReadFromUDP(buf)
		if err != nil {
			select {
			case <-s.stop:
				return
			default:
				continue
			}
		}
		var a Announce
		if err := json.Unmarshal(buf[:n], &a); err != nil {
			if Debug {
				log.Printf("discovery: ignored %d bytes from %s (bad json)", n, remote)
			}
			continue
		}
		if a.Magic != config.Magic || a.Ver != config.ProtocolVer || a.ID == "" {
			continue
		}
		if a.ID == s.reg.Self().ID {
			continue
		}
		host := remote.IP.String()
		if _, seen := s.reg.Get(a.ID); !seen {
			log.Printf("discovered %q (%s) at %s", a.Name, a.Platform, host)
		} else if Debug {
			log.Printf("discovery: %q at %s port %d", a.Name, host, a.Port)
		}
		s.reg.Upsert(Peer{
			ID:       a.ID,
			Name:     a.Name,
			Host:     host,
			Port:     a.Port,
			Platform: a.Platform,
			LastSeen: time.Now(),
		})
		// Replace the "manual-<ip>" placeholder once the real device announces
		// from that address, so the list never shows the same device twice.
		s.reg.Remove("manual-" + host)
		s.replyUnicast(remote)
	}
}

// replyUnicast answers an announcement directly to its sender. Broadcast can be
// filtered asymmetrically (access points often drop client broadcasts, and iOS
// may send a limited broadcast out of another interface), while a unicast reply
// always follows the route back to the device that was heard.
func (s *Service) replyUnicast(remote *net.UDPAddr) {
	if remote == nil {
		return
	}
	host := remote.IP.String()
	s.replyMu.Lock()
	if last, ok := s.lastReply[host]; ok && time.Since(last) < 2*time.Second {
		s.replyMu.Unlock()
		return
	}
	s.lastReply[host] = time.Now()
	s.replyMu.Unlock()

	payload, err := json.Marshal(s.reg.Self())
	if err != nil {
		return
	}
	port := remote.Port
	if port <= 0 {
		port = config.DiscoveryPort
	}
	dst := &net.UDPAddr{IP: remote.IP, Port: port}
	if _, err := s.conn.WriteToUDP(payload, dst); err != nil {
		if Debug {
			log.Printf("discovery: unicast reply to %s failed: %v", dst, err)
		}
	} else if Debug {
		log.Printf("discovery: unicast reply to %s", dst)
	}
}

func (s *Service) announceLoop() {
	ticker := time.NewTicker(time.Duration(config.AnnounceEvery) * time.Second)
	defer ticker.Stop()
	s.broadcast()
	for {
		select {
		case <-s.stop:
			return
		case <-ticker.C:
			s.broadcast()
		}
	}
}

func (s *Service) broadcast() {
	self := s.reg.Self()
	payload, _ := json.Marshal(self)
	ifaces, err := net.Interfaces()
	if err != nil {
		return
	}
	dstPort := config.DiscoveryPort
	for _, iface := range ifaces {
		if iface.Flags&net.FlagUp == 0 || iface.Flags&net.FlagLoopback != 0 {
			continue
		}
		addrs, _ := iface.Addrs()
		for _, addr := range addrs {
			ipnet, ok := addr.(*net.IPNet)
			if !ok || ipnet.IP.To4() == nil {
				continue
			}
			bcast := broadcastAddr(ipnet)
			if bcast == nil {
				continue
			}
			dst := &net.UDPAddr{IP: bcast, Port: dstPort}
			_, _ = s.conn.WriteToUDP(payload, dst)
		}
	}
	// Limited broadcast: some networks forward only this form, others only the
	// subnet-directed one, so send both.
	_, _ = s.conn.WriteToUDP(payload, &net.UDPAddr{IP: net.IPv4bcast, Port: dstPort})
	// also localhost for same-machine two-process tests
	_, _ = s.conn.WriteToUDP(payload, &net.UDPAddr{IP: net.IPv4(127, 0, 0, 1), Port: dstPort})
}

func broadcastAddr(n *net.IPNet) net.IP {
	ip := n.IP.To4()
	mask := n.Mask
	if ip == nil || len(mask) != 4 {
		return nil
	}
	out := make(net.IP, 4)
	for i := 0; i < 4; i++ {
		out[i] = ip[i] | ^mask[i]
	}
	return out
}

func itoa(n int) string {
	if n == 0 {
		return "0"
	}
	var b [16]byte
	i := len(b)
	for n > 0 {
		i--
		b[i] = byte('0' + n%10)
		n /= 10
	}
	return string(b[i:])
}
