package server_test

import (
	"bytes"
	"context"
	"encoding/base64"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"os"
	"path/filepath"
	"testing"
	"time"

	"github.com/anacrolix/torrent"
	"github.com/anacrolix/torrent/bencode"
	"github.com/anacrolix/torrent/metainfo"

	"github.com/gamefab-cn/iplay/bt/internal/config"
	"github.com/gamefab-cn/iplay/bt/internal/engine"
	"github.com/gamefab-cn/iplay/bt/internal/server"
)

func createTestTorrent(t *testing.T, dir string, videoData, subData []byte) ([]byte, *metainfo.MetaInfo) {
	t.Helper()
	mediaDir := filepath.Join(dir, "movie_pack")
	if err := os.MkdirAll(mediaDir, 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(mediaDir, "demo.mp4"), videoData, 0o644); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(mediaDir, "demo.srt"), subData, 0o644); err != nil {
		t.Fatal(err)
	}

	info := metainfo.Info{
		PieceLength: 64 << 10,
	}
	if err := info.BuildFromFilePath(mediaDir); err != nil {
		t.Fatal(err)
	}
	mi := &metainfo.MetaInfo{}
	var err error
	mi.InfoBytes, err = bencode.Marshal(info)
	if err != nil {
		t.Fatal(err)
	}
	var buf bytes.Buffer
	if err := mi.Write(&buf); err != nil {
		t.Fatal(err)
	}
	return buf.Bytes(), mi
}

func startLocalSeeder(t *testing.T, seedDir string, mi *metainfo.MetaInfo) (*torrent.Client, int) {
	t.Helper()
	cfg := torrent.NewDefaultClientConfig()
	cfg.DataDir = seedDir
	cfg.Seed = true
	cfg.NoDHT = true
	cfg.DisableTrackers = true
	cfg.DisableIPv6 = true
	cfg.ListenPort = 0
	cl, err := torrent.NewClient(cfg)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { cl.Close() })

	tor, err := cl.AddTorrent(mi)
	if err != nil {
		t.Fatal(err)
	}
	<-tor.GotInfo()
	tor.VerifyData()
	return cl, cl.LocalPort()
}

func TestServerSecurityAndLoopbackStreaming(t *testing.T) {
	seedDir := t.TempDir()
	videoData := make([]byte, 512<<10) // 512 KiB deterministic payload
	for i := range videoData {
		videoData[i] = byte((i*31 + 17) % 251)
	}
	subData := []byte("1\n00:00:01,000 --> 00:00:03,000\nHello iplay BT\n")

	torrentBytes, mi := createTestTorrent(t, seedDir, videoData, subData)
	_, seederPort := startLocalSeeder(t, seedDir, mi)

	// Test private (zero-disk memory LRU) mode.
	cacheDir := filepath.Join(t.TempDir(), "should_not_exist")
	mgr, err := engine.NewManager(config.Config{
		Mode:           config.ModePrivate,
		CacheDir:       cacheDir,
		MemLimitMB:     64,
		DisableDHT:     true,
		DisableTracker: true,
	})
	if err != nil {
		t.Fatal(err)
	}
	defer mgr.Close()

	srv, err := server.New(mgr, "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	go srv.Serve()
	defer func() {
		ctx, cancel := context.WithTimeout(context.Background(), 3*time.Second)
		defer cancel()
		_ = srv.Close(ctx)
	}()

	baseURL := fmt.Sprintf("http://127.0.0.1:%d", srv.Port())
	httpClient := &http.Client{Timeout: 10 * time.Second}

	// 1. Origin header must be rejected with 403.
	req, _ := http.NewRequest(http.MethodGet, baseURL+"/health", nil)
	req.Header.Set("Origin", "https://evil.example")
	resp, err := httpClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	resp.Body.Close()
	if resp.StatusCode != http.StatusForbidden {
		t.Fatalf("expected 403 for Origin header, got %d", resp.StatusCode)
	}

	// 2. Missing token on /v1/* must return 401.
	resp, err = httpClient.Post(baseURL+"/v1/torrents", "application/json", bytes.NewBufferString(`{}`))
	if err != nil {
		t.Fatal(err)
	}
	resp.Body.Close()
	if resp.StatusCode != http.StatusUnauthorized {
		t.Fatalf("expected 401 without token, got %d", resp.StatusCode)
	}

	// 3. Add torrent with valid Bearer token.
	addBody, _ := json.Marshal(map[string]any{
		"torrent_base64": base64.StdEncoding.EncodeToString(torrentBytes),
	})
	req, _ = http.NewRequest(http.MethodPost, baseURL+"/v1/torrents", bytes.NewReader(addBody))
	req.Header.Set("Authorization", "Bearer "+srv.Token())
	req.Header.Set("Content-Type", "application/json")
	resp, err = httpClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("add torrent failed with status %d", resp.StatusCode)
	}
	var info engine.TorrentInfo
	if err := json.NewDecoder(resp.Body).Decode(&info); err != nil {
		t.Fatal(err)
	}
	if info.State != "ready" || len(info.Files) != 2 {
		t.Fatalf("unexpected torrent info: %+v", info)
	}

	// Connect leecher to our local seeder directly (offline loopback).
	if err := mgr.AddPeerForTest(info.ID, fmt.Sprintf("127.0.0.1:%d", seederPort)); err != nil {
		t.Fatal(err)
	}

	var videoIdx, subIdx int = -1, -1
	for _, f := range info.Files {
		if f.MediaKind == "video" {
			videoIdx = f.Index
		} else if f.MediaKind == "subtitle" {
			subIdx = f.Index
		}
	}
	if videoIdx < 0 || subIdx < 0 {
		t.Fatalf("expected video and subtitle files, got %+v", info.Files)
	}

	// 4. Test Range 206 Partial Content near tail (simulating MP4 moov seek).
	tailStart := len(videoData) - 4096
	tailEnd := len(videoData) - 1
	streamURL := fmt.Sprintf("%s/v1/torrents/%s/stream/%d?token=%s", baseURL, info.ID, videoIdx, srv.Token())
	req, _ = http.NewRequest(http.MethodGet, streamURL, nil)
	req.Header.Set("Range", fmt.Sprintf("bytes=%d-%d", tailStart, tailEnd))
	resp, err = httpClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	gotTail, err := io.ReadAll(resp.Body)
	resp.Body.Close()
	if err != nil {
		t.Fatal(err)
	}
	if resp.StatusCode != http.StatusPartialContent {
		t.Fatalf("expected 206 Partial Content, got %d", resp.StatusCode)
	}
	if !bytes.Equal(gotTail, videoData[tailStart:tailEnd+1]) {
		t.Fatalf("tail range payload mismatch")
	}

	// 5. Test subtitle fetch endpoint.
	subURL := fmt.Sprintf("%s/v1/torrents/%s/subtitle/%d?token=%s", baseURL, info.ID, subIdx, srv.Token())
	resp, err = httpClient.Get(subURL)
	if err != nil {
		t.Fatal(err)
	}
	gotSub, err := io.ReadAll(resp.Body)
	resp.Body.Close()
	if err != nil {
		t.Fatal(err)
	}
	if resp.StatusCode != http.StatusOK || !bytes.Equal(gotSub, subData) {
		t.Fatalf("subtitle mismatch: status=%d got=%q", resp.StatusCode, string(gotSub))
	}

	// 6. Verify private mode created zero files on disk.
	if _, err := os.Stat(cacheDir); !os.IsNotExist(err) {
		t.Fatalf("private mode must not create cacheDir on disk")
	}
}
