package main

import (
	"context"
	"encoding/json"
	"flag"
	"fmt"
	"os"
	"os/signal"
	"path/filepath"
	"strings"
	"syscall"
	"time"

	"github.com/gamefab-cn/iplay/bt/internal/config"
	"github.com/gamefab-cn/iplay/bt/internal/engine"
	"github.com/gamefab-cn/iplay/bt/internal/server"
)

func main() {
	var (
		showVersion  bool
		listenAddr   string
		portFile     string
		parentPID    int
		mode         string
		cacheDir     string
		cacheLimitMB int64
		memLimitMB   int64
		trackersCSV  string
		disableDHT   bool
	)

	flag.BoolVar(&showVersion, "version", false, "print version and exit")
	flag.StringVar(&listenAddr, "listen", "127.0.0.1:0", "HTTP listen address")
	flag.StringVar(&portFile, "port-file", "", "atomic JSON file to write bound port and token")
	flag.IntVar(&parentPID, "parent-pid", 0, "parent PID to watch for exit")
	flag.StringVar(&mode, "mode", config.ModeEphemeral, "storage mode: ephemeral | keep | private")
	flag.StringVar(&cacheDir, "cache-dir", "", "disk cache or download directory")
	flag.Int64Var(&cacheLimitMB, "cache-limit-mb", 4096, "disk LRU limit in MiB (ephemeral mode)")
	flag.Int64Var(&memLimitMB, "mem-limit-mb", 512, "memory LRU limit in MiB (private mode)")
	flag.StringVar(&trackersCSV, "extra-trackers", "", "comma-separated extra tracker URLs")
	flag.BoolVar(&disableDHT, "disable-dht", false, "disable DHT")
	flag.Parse()

	if showVersion {
		fmt.Printf("iplay-bt %s\n", config.Version)
		return
	}

	mode = config.NormalizeMode(mode)
	if mode != config.ModePrivate && strings.TrimSpace(cacheDir) == "" {
		cacheDir = filepath.Join(os.TempDir(), fmt.Sprintf("iplay-bt-%d", os.Getpid()))
	}

	var extraTrackers []string
	for _, raw := range strings.Split(trackersCSV, ",") {
		if t := strings.TrimSpace(raw); t != "" {
			extraTrackers = append(extraTrackers, t)
		}
	}

	cfg := config.Config{
		ListenAddr:    listenAddr,
		PortFile:      portFile,
		ParentPID:     parentPID,
		Mode:          mode,
		CacheDir:      cacheDir,
		CacheLimitMB:  cacheLimitMB,
		MemLimitMB:    memLimitMB,
		ExtraTrackers: extraTrackers,
		DisableDHT:    disableDHT,
	}

	mgr, err := engine.NewManager(cfg)
	if err != nil {
		fmt.Fprintf(os.Stderr, "iplay-bt: engine init failed: %v\n", err)
		os.Exit(1)
	}
	defer mgr.Close()

	srv, err := server.New(mgr, cfg.ListenAddr)
	if err != nil {
		fmt.Fprintf(os.Stderr, "iplay-bt: server init failed: %v\n", err)
		os.Exit(1)
	}

	if cfg.PortFile != "" {
		if err := writePortFileAtomic(cfg.PortFile, srv.Port(), srv.Token()); err != nil {
			fmt.Fprintf(os.Stderr, "iplay-bt: write port file failed: %v\n", err)
			os.Exit(1)
		}
		defer os.Remove(cfg.PortFile)
	}

	sigCh := make(chan os.Signal, 2)
	signal.Notify(sigCh, os.Interrupt, syscall.SIGTERM)

	parentGone := make(chan struct{})
	if cfg.ParentPID > 0 {
		go func() {
			ticker := time.NewTicker(2 * time.Second)
			defer ticker.Stop()
			for range ticker.C {
				if !isParentAlive(cfg.ParentPID) {
					close(parentGone)
					return
				}
			}
		}()
	}

	errCh := make(chan error, 1)
	go func() {
		errCh <- srv.Serve()
	}()

	select {
	case <-sigCh:
	case <-parentGone:
	case <-srv.ShutdownChan():
	case err := <-errCh:
		if err != nil {
			fmt.Fprintf(os.Stderr, "iplay-bt: server error: %v\n", err)
			os.Exit(1)
		}
	}

	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	_ = srv.Close(ctx)
}

func writePortFileAtomic(path string, port int, token string) error {
	if err := os.MkdirAll(filepath.Dir(path), 0o755); err != nil {
		return err
	}
	payload, err := json.Marshal(map[string]any{
		"port":  port,
		"token": token,
		"pid":   os.Getpid(),
	})
	if err != nil {
		return err
	}
	tmp := fmt.Sprintf("%s.tmp.%d", path, os.Getpid())
	if err := os.WriteFile(tmp, payload, 0o600); err != nil {
		return err
	}
	return os.Rename(tmp, path)
}
