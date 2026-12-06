// Package agentapp wires the LanFT discovery, transfer and local control
// services into a single runnable unit. The command line agent and the desktop
// shell both embed it, so every platform serves the exact same Web UI.
package agentapp

import (
	"context"
	"embed"
	"encoding/json"
	"fmt"
	"io/fs"
	"log"
	"net"
	"net/http"
	"os"
	"sort"
	"sync"
	"time"

	"github.com/lhf2018/lanft/internal/api"
	"github.com/lhf2018/lanft/internal/config"
	"github.com/lhf2018/lanft/internal/discovery"
	"github.com/lhf2018/lanft/internal/idutil"
	"github.com/lhf2018/lanft/internal/platform"
	"github.com/lhf2018/lanft/internal/transfer"
)

//go:embed all:webdist
var webAssets embed.FS

// Options controls how the service starts. Zero values fall back to the
// defaults used by the command line agent.
type Options struct {
	Name          string
	SaveDir       string
	TransferPort  int
	LocalPort     int
	DiscoveryPort int

	// ManualPeersFile persists peers that were added by hand so a device that
	// cannot be discovered automatically only has to be entered once.
	ManualPeersFile string
	// DebugDiscovery logs every received discovery packet.
	DebugDiscovery bool
}

// Service is a running LanFT node. It owns the UDP discovery socket, the LAN
// transfer listener and the localhost control/UI listener.
type Service struct {
	url        string
	reg        *discovery.Registry
	peerSrv    *http.Server
	localSrv   *http.Server
	peerLn     net.Listener
	localLn    net.Listener
	discovery  *discovery.Service
	stopOnce   sync.Once
	stopCh     chan struct{}
	manualWake chan struct{}
}

// Start brings the service up. The returned Service is ready to serve requests
// as soon as Start returns successfully.
func Start(opts Options) (*Service, error) {
	config.SetPorts(opts.TransferPort, opts.LocalPort, opts.DiscoveryPort)

	deviceName := opts.Name
	if deviceName == "" {
		deviceName = platform.DefaultDeviceName()
	}
	saveDir := opts.SaveDir
	if saveDir == "" {
		saveDir = platform.DefaultSaveDir()
	}
	if err := os.MkdirAll(saveDir, 0o755); err != nil {
		log.Printf("create save dir %s: %v", saveDir, err)
	}

	deviceID := idutil.New()
	self := discovery.Announce{
		Magic:    config.Magic,
		Ver:      config.ProtocolVer,
		ID:       deviceID,
		Name:     deviceName,
		Port:     config.TransferPort,
		Platform: platform.DisplayPlatform(),
	}
	discovery.Debug = opts.DebugDiscovery

	reg := discovery.NewRegistry(self)
	loadManualPeers(reg, opts.ManualPeersFile)
	disc, err := discovery.Start(reg)
	if err != nil {
		return nil, fmt.Errorf("discovery: %w (try another -discovery-port)", err)
	}

	xfer := transfer.NewManager(saveDir)

	var webFS fs.FS
	if sub, err := fs.Sub(webAssets, "webdist"); err == nil {
		webFS = sub
	}

	app := &api.App{
		Reg:        reg,
		Xfer:       xfer,
		WebFS:      webFS,
		DeviceID:   deviceID,
		DeviceName: deviceName,
		Platform:   platform.DisplayPlatform(),
		PeerPort:   config.TransferPort,
	}
	peerLn, err := net.Listen("tcp", fmt.Sprintf(":%d", config.TransferPort))
	if err != nil {
		disc.Stop()
		return nil, fmt.Errorf("peer port %d: %w", config.TransferPort, err)
	}
	localLn, err := net.Listen("tcp", fmt.Sprintf("127.0.0.1:%d", config.LocalPort))
	if err != nil {
		_ = peerLn.Close()
		disc.Stop()
		return nil, fmt.Errorf("local UI port %d: %w", config.LocalPort, err)
	}

	s := &Service{
		url: fmt.Sprintf("http://127.0.0.1:%d/", config.LocalPort),
		reg: reg,
		peerSrv: &http.Server{
			Handler:           app.PeerMux(),
			ReadHeaderTimeout: 10 * time.Second,
		},
		localSrv: &http.Server{
			Handler:           app.LocalMux(),
			ReadHeaderTimeout: 10 * time.Second,
		},
		peerLn:     peerLn,
		localLn:    localLn,
		discovery:  disc,
		stopCh:     make(chan struct{}),
		manualWake: make(chan struct{}, 1),
	}

	log.Printf("peer transfer :%d", config.TransferPort)
	go serve(s.peerSrv, peerLn)
	log.Printf("UI %s", s.url)
	go serve(s.localSrv, localLn)

	if opts.ManualPeersFile != "" {
		app.OnManualPeersChanged = func() {
			saveManualPeers(opts.ManualPeersFile, reg)
			select {
			case s.manualWake <- struct{}{}:
			default:
			}
		}
		go s.refreshManualPeers(opts.ManualPeersFile, app.ScanAndMerge)
	}

	log.Printf("LanFT %q ready. save dir %q. %s", deviceName, saveDir, platform.FirewallHint())
	return s, nil
}

func serve(srv *http.Server, ln net.Listener) {
	if err := srv.Serve(ln); err != nil && err != http.ErrServerClosed {
		log.Printf("http server stopped: %v", err)
	}
}

// URL is the localhost address of the control API and the bundled Web UI.
func (s *Service) URL() string {
	if s == nil {
		return ""
	}
	return s.url
}

// Stop shuts the node down. In-flight transfers are dropped with the process or
// the listening sockets; finished offers are never touched on disk.
func (s *Service) Stop() {
	if s == nil {
		return
	}
	s.stopOnce.Do(func() {
		close(s.stopCh)
		if s.discovery != nil {
			s.discovery.Stop()
		}
		ctx, cancel := context.WithTimeout(context.Background(), 3*time.Second)
		defer cancel()
		_ = s.peerSrv.Shutdown(ctx)
		_ = s.localSrv.Shutdown(ctx)
		_ = s.peerLn.Close()
		_ = s.localLn.Close()
	})
}

// loadManualPeers restores the peers that were added by hand in an earlier run.
// Discovery peers are deliberately not persisted: they are re-announced.
func loadManualPeers(reg *discovery.Registry, path string) {
	if path == "" {
		return
	}
	data, err := os.ReadFile(path)
	if err != nil {
		if !os.IsNotExist(err) {
			log.Printf("read manual peers %s: %v", path, err)
		}
		return
	}
	var peers []discovery.Peer
	if err := json.Unmarshal(data, &peers); err != nil {
		log.Printf("parse manual peers %s: %v", path, err)
		return
	}
	now := time.Now()
	for _, peer := range peers {
		if peer.Host == "" || peer.ID == "" {
			continue
		}
		restored := peer
		if !restored.Manual && !restored.Scanned {
			restored.Manual = true
		}
		restored.LastSeen = now
		reg.Upsert(restored)
	}
}

func saveManualPeers(path string, reg *discovery.Registry) {
	peers := reg.ListManual()
	sort.Slice(peers, func(i, j int) bool { return peers[i].ID < peers[j].ID })
	data, err := json.MarshalIndent(peers, "", "  ")
	if err != nil {
		log.Printf("encode manual peers: %v", err)
		return
	}
	if err := os.WriteFile(path, append(data, '\n'), 0o644); err != nil {
		log.Printf("write manual peers %s: %v", path, err)
	}
}

// refreshManualPeers re-probes the peers that were added by hand. A phone that
// was asleep when the address was entered gets its real name and device id as
// soon as its LanFT app answers again.
func (s *Service) refreshManualPeers(path string, scan func() []api.ScanResult) {
	var lastScan time.Time
	for {
		s.refreshManualPeersOnce(path)
		if s.hasUnresolvedManualPeers() && scan != nil && time.Since(lastScan) >= 30*time.Second {
			lastScan = time.Now()
			// The phone may have received a new address from DHCP; a scan finds
			// it even when its discovery broadcast never reaches this machine.
			scan()
		}
		interval := 30 * time.Second
		// A freshly added address usually becomes reachable as soon as the
		// other device opens its app, so retry quickly until the name is known.
		if s.hasUnresolvedManualPeers() {
			interval = 5 * time.Second
		}
		select {
		case <-s.stopCh:
			return
		case <-s.manualWake:
			// A peer was just added; probe it right away instead of waiting.
		case <-time.After(interval):
		}
	}
}

func (s *Service) hasUnresolvedManualPeers() bool {
	for _, peer := range s.reg.ListManual() {
		if peer.Platform == "" || peer.Platform == "unknown" || peer.Name == peer.Host {
			return true
		}
	}
	return false
}

type deviceInfo struct {
	ID       string `json:"id"`
	Name     string `json:"name"`
	Platform string `json:"platform"`
}

func (s *Service) refreshManualPeersOnce(path string) {
	peers := s.reg.ListManual()
	if len(peers) == 0 {
		return
	}
	saved := false
	for _, peer := range peers {
		device, err := probeDevice(peer.Host, peer.Port)
		if err != nil {
			if discovery.Debug {
				log.Printf("resolve %s:%d failed: %v", peer.Host, peer.Port, err)
			}
			continue
		}
		if device.ID == "" {
			continue
		}
		log.Printf("manual peer %s resolved to %q (%s)", peer.Host, device.Name, device.Platform)
		updated := discovery.Peer{
			ID:       device.ID,
			Name:     device.Name,
			Host:     peer.Host,
			Port:     peer.Port,
			Platform: device.Platform,
			LastSeen: time.Now(),
			Manual:   true,
		}
		if updated.ID != peer.ID {
			s.reg.Remove(peer.ID)
			saved = true
		}
		if updated.ID != peer.ID || updated.Name != peer.Name || updated.Platform != peer.Platform {
			saved = true
		}
		s.reg.Upsert(updated)
	}
	if saved {
		saveManualPeers(path, s.reg)
	}
}

func probeDevice(host string, port int) (deviceInfo, error) {
	var device deviceInfo
	client := &http.Client{Timeout: 2 * time.Second}
	resp, err := client.Get(fmt.Sprintf("http://%s/v1/device", net.JoinHostPort(host, itoa(port))))
	if err != nil {
		return device, err
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		return device, fmt.Errorf("device endpoint returned %d", resp.StatusCode)
	}
	if err := json.NewDecoder(resp.Body).Decode(&device); err != nil {
		return device, err
	}
	return device, nil
}

func itoa(n int) string {
	if n <= 0 {
		return "0"
	}
	var b [8]byte
	i := len(b)
	for n > 0 {
		i--
		b[i] = byte('0' + n%10)
		n /= 10
	}
	return string(b[i:])
}
