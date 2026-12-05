package main

import (
	"embed"
	"flag"
	"fmt"
	"io/fs"
	"log"
	"net/http"
	"os"
	"os/signal"
	"syscall"
	"time"

	"github.com/lhf2018/lanft/internal/api"
	"github.com/lhf2018/lanft/internal/config"
	"github.com/lhf2018/lanft/internal/discovery"
	"github.com/lhf2018/lanft/internal/idutil"
	"github.com/lhf2018/lanft/internal/platform"
	"github.com/lhf2018/lanft/internal/transfer"
)

//go:embed all:webdist
var webEmbed embed.FS

func main() {
	transferPort := flag.Int("transfer-port", config.TransferPort, "peer HTTP port")
	localPort := flag.Int("local-port", config.LocalPort, "localhost UI port")
	discoveryPort := flag.Int("discovery-port", config.DiscoveryPort, "UDP discovery port")
	name := flag.String("name", "", "device display name")
	saveDir := flag.String("save-dir", "", "download directory")
	noOpen := flag.Bool("no-open", false, "do not open browser")
	flag.Parse()

	config.SetPorts(*transferPort, *localPort, *discoveryPort)

	deviceName := *name
	if deviceName == "" {
		deviceName = platform.DefaultDeviceName()
	}
	dir := *saveDir
	if dir == "" {
		dir = platform.DefaultSaveDir()
	}
	_ = os.MkdirAll(dir, 0o755)

	deviceID := idutil.New()
	self := discovery.Announce{
		Magic:    config.Magic,
		Ver:      config.ProtocolVer,
		ID:       deviceID,
		Name:     deviceName,
		Port:     config.TransferPort,
		Platform: platform.DisplayPlatform(),
	}
	reg := discovery.NewRegistry(self)
	disc, err := discovery.Start(reg)
	if err != nil {
		log.Fatalf("discovery: %v (try another -discovery-port)", err)
	}
	defer disc.Stop()

	xfer := transfer.NewManager(dir)

	var webFS fs.FS
	if sub, err := fs.Sub(webEmbed, "webdist"); err == nil {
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

	peerSrv := &http.Server{
		Addr:              fmt.Sprintf(":%d", config.TransferPort),
		Handler:           app.PeerMux(),
		ReadHeaderTimeout: 10 * time.Second,
	}
	localSrv := &http.Server{
		Addr:              fmt.Sprintf("127.0.0.1:%d", config.LocalPort),
		Handler:           app.LocalMux(),
		ReadHeaderTimeout: 10 * time.Second,
	}

	go func() {
		log.Printf("peer transfer :%d", config.TransferPort)
		if err := peerSrv.ListenAndServe(); err != nil && err != http.ErrServerClosed {
			log.Fatalf("peer server: %v", err)
		}
	}()
	go func() {
		log.Printf("UI http://127.0.0.1:%d", config.LocalPort)
		if err := localSrv.ListenAndServe(); err != nil && err != http.ErrServerClosed {
			log.Fatalf("local server: %v", err)
		}
	}()

	uiURL := fmt.Sprintf("http://127.0.0.1:%d/", config.LocalPort)
	if !*noOpen {
		time.Sleep(400 * time.Millisecond)
		if err := platform.OpenBrowser(uiURL); err != nil {
			log.Printf("open browser failed: %v — open %s manually", err, uiURL)
		}
	}

	log.Printf("LanFT %q ready. %s", deviceName, platform.FirewallHint())

	ch := make(chan os.Signal, 1)
	signal.Notify(ch, os.Interrupt, syscall.SIGTERM)
	<-ch
	log.Println("stopping — sharing ended")
	_ = peerSrv.Close()
	_ = localSrv.Close()
}
