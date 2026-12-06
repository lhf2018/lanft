package main

import (
	"flag"
	"log"
	"os"
	"os/signal"
	"path/filepath"
	"syscall"
	"time"

	"github.com/lhf2018/lanft/internal/agentapp"
	"github.com/lhf2018/lanft/internal/config"
	"github.com/lhf2018/lanft/internal/platform"
)

func main() {
	transferPort := flag.Int("transfer-port", config.TransferPort, "peer HTTP port")
	localPort := flag.Int("local-port", config.LocalPort, "localhost UI port")
	discoveryPort := flag.Int("discovery-port", config.DiscoveryPort, "UDP discovery port")
	name := flag.String("name", "", "device display name")
	saveDir := flag.String("save-dir", "", "download directory")
	noOpen := flag.Bool("no-open", false, "do not open browser")
	debug := flag.Bool("debug", false, "verbose discovery logging")
	flag.Parse()

	saveDirPath := *saveDir
	if saveDirPath == "" {
		saveDirPath = platform.DefaultSaveDir()
	}

	svc, err := agentapp.Start(agentapp.Options{
		Name:            *name,
		SaveDir:         saveDirPath,
		TransferPort:    *transferPort,
		LocalPort:       *localPort,
		DiscoveryPort:   *discoveryPort,
		ManualPeersFile: filepath.Join(saveDirPath, "peers.json"),
		DebugDiscovery:  *debug,
	})
	if err != nil {
		log.Fatalf("%v", err)
	}

	if !*noOpen {
		time.Sleep(400 * time.Millisecond)
		if err := platform.OpenBrowser(svc.URL()); err != nil {
			log.Printf("open browser failed: %v — open %s manually", err, svc.URL())
		}
	}

	ch := make(chan os.Signal, 1)
	signal.Notify(ch, os.Interrupt, syscall.SIGTERM)
	<-ch
	log.Println("stopping — sharing ended")
	svc.Stop()
}
