package api

import (
	"encoding/json"
	"fmt"
	"log"
	"net"
	"net/http"
	"sort"
	"sync"
	"time"

	"github.com/lhf2018/lanft/internal/config"
	"github.com/lhf2018/lanft/internal/discovery"
)

// ScanResult is one LanFT node found by a subnet scan.
type ScanResult struct {
	ID       string `json:"id"`
	Name     string `json:"name"`
	Host     string `json:"host"`
	Port     int    `json:"port"`
	Platform string `json:"platform"`
}

// handleScan probes the local /24 networks for LanFT nodes. This finds devices
// whose discovery broadcasts are filtered by the access point, including phones
// that Windows never hears from.
func (a *App) handleScan(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		http.Error(w, "method", http.StatusMethodNotAllowed)
		return
	}
	results := a.ScanAndMerge()
	writeJSON(w, map[string]any{"ok": true, "found": results})
}

// ScanAndMerge probes the local network, registers every LanFT node it finds
// and drops stale manual-IP placeholders that the scan proved unreachable.
func (a *App) ScanAndMerge() []ScanResult {
	port := a.PeerPort
	if port <= 0 {
		port = config.TransferPort
	}
	if discovery.Debug {
		log.Printf("scan: probing local network on port %d", port)
	}
	results := probeLanFT(a.DeviceID, port)
	if len(results) == 0 {
		return results
	}
	log.Printf("scan: found %d LanFT device(s)", len(results))
	found := make(map[string]bool, len(results))
	for _, res := range results {
		found[res.Host] = true
		a.Reg.Upsert(discovery.Peer{
			ID:       res.ID,
			Name:     res.Name,
			Host:     res.Host,
			Port:     res.Port,
			Platform: res.Platform,
			LastSeen: time.Now(),
			Scanned:  true,
		})
		a.Reg.Remove("manual-" + res.Host)
	}
	// Drop stale "manual-<ip>" placeholders once a real device was found: the
	// phone very likely changed address and the old entry can never resolve.
	for _, peer := range a.Reg.ListManual() {
		if peer.Manual && !peer.Scanned && peer.Platform == "unknown" && peer.Name == peer.Host && !found[peer.Host] {
			a.Reg.Remove(peer.ID)
		}
	}
	if a.OnManualPeersChanged != nil {
		a.OnManualPeersChanged()
	}
	return results
}

func probeLanFT(selfID string, port int) []ScanResult {
	targets := scanTargets(port)
	results := make([]ScanResult, 0)
	var mu sync.Mutex
	var wg sync.WaitGroup
	sem := make(chan struct{}, 128)
	client := &http.Client{Timeout: 1500 * time.Millisecond}

	for _, target := range targets {
		wg.Add(1)
		go func(target string) {
			defer wg.Done()
			sem <- struct{}{}
			defer func() { <-sem }()

			conn, err := net.DialTimeout("tcp", target, 400*time.Millisecond)
			if err != nil {
				return
			}
			_ = conn.Close()

			resp, err := client.Get("http://" + target + "/v1/device")
			if err != nil {
				return
			}
			defer resp.Body.Close()
			if resp.StatusCode != http.StatusOK {
				return
			}
			var device struct {
				ID       string `json:"id"`
				Name     string `json:"name"`
				Platform string `json:"platform"`
			}
			if err := json.NewDecoder(resp.Body).Decode(&device); err != nil || device.ID == "" || device.ID == selfID {
				return
			}
			host, _, err := net.SplitHostPort(target)
			if err != nil {
				return
			}
			mu.Lock()
			results = append(results, ScanResult{ID: device.ID, Name: device.Name, Host: host, Port: port, Platform: device.Platform})
			mu.Unlock()
		}(target)
	}
	wg.Wait()
	sort.Slice(results, func(i, j int) bool { return results[i].Host < results[j].Host })
	return results
}

// scanTargets builds the list of host:port probes for every local /24.
func scanTargets(port int) []string {
	var targets []string
	seen := map[string]bool{}
	ifaces, err := net.Interfaces()
	if err != nil {
		return targets
	}
	for _, iface := range ifaces {
		if iface.Flags&net.FlagUp == 0 || iface.Flags&net.FlagLoopback != 0 {
			continue
		}
		addrs, _ := iface.Addrs()
		for _, addr := range addrs {
			ipnet, ok := addr.(*net.IPNet)
			if !ok {
				continue
			}
			ip := ipnet.IP.To4()
			if ip == nil || ip.IsLoopback() || ip.IsLinkLocalUnicast() {
				continue
			}
			ones, bits := ipnet.Mask.Size()
			if bits != 32 || ones == 0 {
				continue
			}
			// Cap the scan at a /24 so a large corporate subnet is not flooded.
			prefix := ones
			if prefix < 24 {
				prefix = 24
			}
			network := ip.Mask(net.CIDRMask(prefix, 32))
			size := 1 << uint(32-prefix)
			for i := 1; i < size-1; i++ {
				host := make(net.IP, 4)
				base := int(network[0])<<24 | int(network[1])<<16 | int(network[2])<<8 | int(network[3])
				value := base + i
				host[0] = byte(value >> 24)
				host[1] = byte(value >> 16)
				host[2] = byte(value >> 8)
				host[3] = byte(value)
				key := fmt.Sprintf("%s:%d", host.String(), port)
				if seen[key] {
					continue
				}
				seen[key] = true
				targets = append(targets, key)
				if len(targets) >= 1024 {
					return targets
				}
			}
		}
	}
	return targets
}
