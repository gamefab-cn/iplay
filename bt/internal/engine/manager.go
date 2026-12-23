package engine

import (
	"bytes"
	"context"
	"encoding/base64"
	"errors"
	"fmt"
	"io"
	"mime"
	"path/filepath"
	"strings"
	"sync"
	"time"

	"github.com/anacrolix/torrent"
	"github.com/anacrolix/torrent/metainfo"
	"github.com/anacrolix/torrent/types"
	"golang.org/x/time/rate"

	"github.com/gamefab-cn/iplay/bt/internal/config"
	btstorage "github.com/gamefab-cn/iplay/bt/internal/storage"
)

const (
	headPrefetchBytes = 4 << 20 // 4 MiB for container headers & initial keyframes
	tailPrefetchBytes = 2 << 20 // 2 MiB for MP4 moov atom & MKV Cues index
	activeReadahead   = 32 << 20
	pausedReadahead   = 4 << 20
	maxSubtitleBytes  = 16 << 20
)

var (
	ErrNotFound     = errors.New("torrent not found")
	ErrMetadataWait = errors.New("torrent metadata not ready")
	ErrInvalidFile  = errors.New("file index out of range")
)

type FileInfo struct {
	Index     int    `json:"index"`
	Path      string `json:"path"`
	Name      string `json:"name"`
	Length    int64  `json:"length"`
	MediaKind string `json:"media_kind"`
	IsSample  bool   `json:"is_sample"`
}

type TorrentInfo struct {
	ID          string     `json:"id"`
	Name        string     `json:"name"`
	State       string     `json:"state"` // "metadata" | "ready"
	TotalLength int64      `json:"total_length"`
	Files       []FileInfo `json:"files"`
}

type TorrentStats struct {
	ID            string  `json:"id"`
	State         string  `json:"state"`
	DownloadBPS   int64   `json:"download_bps"`
	UploadBPS     int64   `json:"upload_bps"`
	PeersTotal    int     `json:"peers_total"`
	PeersActive   int     `json:"peers_active"`
	Seeders       int     `json:"seeders"`
	BufferedBytes int64   `json:"buffered_bytes"`
	FileProgress  float64 `json:"file_progress"`
}

type session struct {
	t           *torrent.Torrent
	activeFile  int
	paused      bool
	lastRead    int64
	lastWritten int64
	lastSample  time.Time
	downBPS     int64
	upBPS       int64
}

type Manager struct {
	cfg      config.Config
	client   *torrent.Client
	store    btstorage.CloserClient
	mu       sync.Mutex
	sessions map[string]*session
	downLim  *rate.Limiter
	upLim    *rate.Limiter
}

func NewManager(cfg config.Config) (*Manager, error) {
	mode := config.NormalizeMode(cfg.Mode)
	cfg.Mode = mode

	var (
		store btstorage.CloserClient
		err   error
	)
	switch mode {
	case config.ModePrivate:
		limit := cfg.MemLimitMB
		if limit <= 0 {
			limit = 512
		}
		store = btstorage.NewMemoryLRU(limit << 20)
	case config.ModeKeep:
		store, err = btstorage.NewKeepFiles(cfg.CacheDir)
	default:
		limit := cfg.CacheLimitMB
		if limit <= 0 {
			limit = 4096
		}
		store, err = btstorage.NewDiskLRU(cfg.CacheDir, limit<<20)
	}
	if err != nil {
		return nil, fmt.Errorf("init storage: %w", err)
	}

	tc := torrent.NewDefaultClientConfig()
	tc.DefaultStorage = store
	tc.ListenPort = cfg.ListenPort
	tc.NoDHT = cfg.DisableDHT
	tc.DisableTrackers = cfg.DisableTracker
	tc.DisableIPv6 = false
	tc.NoUpload = false
	tc.Seed = false
	tc.HTTPUserAgent = "iplay-bt/" + config.Version
	tc.ExtendedHandshakeClientVersion = "iplay-bt " + config.Version

	// Avoid writing any DHT / state files in private mode.
	if mode == config.ModePrivate {
		tc.DataDir = ""
	}

	downLim := rate.NewLimiter(rate.Inf, 1<<20)
	upLim := rate.NewLimiter(rate.Inf, 256<<10)
	tc.DownloadRateLimiter = downLim
	tc.UploadRateLimiter = upLim

	cl, err := torrent.NewClient(tc)
	if err != nil {
		_ = store.Close()
		return nil, fmt.Errorf("create torrent client: %w", err)
	}

	return &Manager{
		cfg:      cfg,
		client:   cl,
		store:    store,
		sessions: make(map[string]*session),
		downLim:  downLim,
		upLim:    upLim,
	}, nil
}

func (m *Manager) Mode() string {
	return m.cfg.Mode
}

func (m *Manager) ListenPort() int {
	return m.client.LocalPort()
}

func (m *Manager) Close() error {
	m.mu.Lock()
	for id, s := range m.sessions {
		s.t.Drop()
		delete(m.sessions, id)
	}
	m.mu.Unlock()
	errs := m.client.Close()
	serr := m.store.Close()
	if len(errs) > 0 {
		return errs[0]
	}
	return serr
}

func (m *Manager) AddMagnet(uri string, extraTrackers []string) (TorrentInfo, error) {
	uri = strings.TrimSpace(uri)
	if !strings.HasPrefix(strings.ToLower(uri), "magnet:") {
		return TorrentInfo{}, errors.New("invalid magnet URI")
	}
	t, err := m.client.AddMagnet(uri)
	if err != nil {
		return TorrentInfo{}, err
	}
	m.attachTrackers(t, extraTrackers)
	return m.registerSession(t), nil
}

func (m *Manager) AddTorrentBase64(b64 string, extraTrackers []string) (TorrentInfo, error) {
	raw, err := base64.StdEncoding.DecodeString(strings.TrimSpace(b64))
	if err != nil {
		return TorrentInfo{}, fmt.Errorf("decode torrent base64: %w", err)
	}
	return m.AddTorrentBytes(raw, extraTrackers)
}

func (m *Manager) AddTorrentBytes(raw []byte, extraTrackers []string) (TorrentInfo, error) {
	mi, err := metainfo.Load(bytes.NewReader(raw))
	if err != nil {
		return TorrentInfo{}, fmt.Errorf("parse torrent: %w", err)
	}
	t, err := m.client.AddTorrent(mi)
	if err != nil {
		return TorrentInfo{}, err
	}
	m.attachTrackers(t, extraTrackers)
	return m.registerSession(t), nil
}

func (m *Manager) attachTrackers(t *torrent.Torrent, extra []string) {
	if m.cfg.DisableTracker {
		return
	}
	var tiers [][]string
	if len(extra) > 0 {
		tiers = append(tiers, extra)
	}
	if len(m.cfg.ExtraTrackers) > 0 {
		tiers = append(tiers, m.cfg.ExtraTrackers)
	}
	if len(config.DefaultTrackers) > 0 {
		tiers = append(tiers, config.DefaultTrackers)
	}
	if len(tiers) > 0 {
		t.AddTrackers(tiers)
	}
}

func (m *Manager) registerSession(t *torrent.Torrent) TorrentInfo {
	id := t.InfoHash().HexString()
	m.mu.Lock()
	if _, exists := m.sessions[id]; !exists {
		m.sessions[id] = &session{
			t:          t,
			activeFile: -1,
			lastSample: time.Now(),
		}
	}
	m.mu.Unlock()
	return buildTorrentInfo(t)
}

func (m *Manager) GetInfo(id string) (TorrentInfo, error) {
	s, err := m.getSession(id)
	if err != nil {
		return TorrentInfo{}, err
	}
	return buildTorrentInfo(s.t), nil
}

func (m *Manager) GetStats(id string) (TorrentStats, error) {
	m.mu.Lock()
	s, ok := m.sessions[strings.ToLower(id)]
	if !ok {
		m.mu.Unlock()
		return TorrentStats{}, ErrNotFound
	}
	st := s.t.Stats()
	now := time.Now()
	readNow := st.BytesReadUsefulData.Int64()
	writtenNow := st.BytesWrittenData.Int64()
	dt := now.Sub(s.lastSample).Seconds()
	if dt >= 0.25 {
		if readNow >= s.lastRead {
			s.downBPS = int64(float64(readNow-s.lastRead) / dt)
		}
		if writtenNow >= s.lastWritten {
			s.upBPS = int64(float64(writtenNow-s.lastWritten) / dt)
		}
		s.lastRead = readNow
		s.lastWritten = writtenNow
		s.lastSample = now
	}
	downBPS := s.downBPS
	upBPS := s.upBPS
	activeIdx := s.activeFile
	t := s.t
	m.mu.Unlock()

	state := "metadata"
	var buffered int64
	var progress float64
	if t.Info() != nil {
		state = "ready"
		buffered = t.BytesCompleted()
		files := t.Files()
		if activeIdx >= 0 && activeIdx < len(files) {
			f := files[activeIdx]
			buffered = f.BytesCompleted()
			if f.Length() > 0 {
				progress = float64(buffered) / float64(f.Length())
			}
		} else if t.Length() > 0 {
			progress = float64(buffered) / float64(t.Length())
		}
	}

	return TorrentStats{
		ID:            t.InfoHash().HexString(),
		State:         state,
		DownloadBPS:   downBPS,
		UploadBPS:     upBPS,
		PeersTotal:    st.TotalPeers,
		PeersActive:   st.ActivePeers,
		Seeders:       st.ConnectedSeeders,
		BufferedBytes: buffered,
		FileProgress:  progress,
	}, nil
}

func (m *Manager) UpdatePlayback(id string, fileIdx int, paused bool, maxDownBPS, maxUpBPS int64) error {
	m.mu.Lock()
	s, ok := m.sessions[strings.ToLower(id)]
	if !ok {
		m.mu.Unlock()
		return ErrNotFound
	}
	s.paused = paused
	if fileIdx >= 0 {
		s.activeFile = fileIdx
	}
	m.mu.Unlock()

	if maxDownBPS > 0 {
		m.downLim.SetLimit(rate.Limit(maxDownBPS))
		m.downLim.SetBurst(int(max(maxDownBPS/2, 64<<10)))
	} else if maxDownBPS == 0 {
		m.downLim.SetLimit(rate.Inf)
	}
	if maxUpBPS > 0 {
		m.upLim.SetLimit(rate.Limit(maxUpBPS))
		m.upLim.SetBurst(int(max(maxUpBPS/2, 32<<10)))
	} else if maxUpBPS == 0 {
		m.upLim.SetLimit(rate.Inf)
	}
	return nil
}

func (m *Manager) Remove(id string) error {
	m.mu.Lock()
	s, ok := m.sessions[strings.ToLower(id)]
	if ok {
		delete(m.sessions, strings.ToLower(id))
	}
	m.mu.Unlock()
	if !ok {
		return ErrNotFound
	}
	s.t.Drop()
	return nil
}

// AddPeerForTest injects a direct peer address (e.g. 127.0.0.1:port) for offline loopback testing.
func (m *Manager) AddPeerForTest(id, addr string) error {
	s, err := m.getSession(id)
	if err != nil {
		return err
	}
	s.t.AddPeers([]torrent.PeerInfo{{
		Addr: peerStringAddr(addr),
	}})
	return nil
}

type peerStringAddr string

func (a peerStringAddr) String() string { return string(a) }

type StreamHandle struct {
	Reader      torrent.Reader
	Name        string
	ContentType string
	Size        int64
}

func (m *Manager) OpenStream(ctx context.Context, id string, fileIdx int) (*StreamHandle, error) {
	s, err := m.getSession(id)
	if err != nil {
		return nil, err
	}
	select {
	case <-s.t.GotInfo():
	case <-ctx.Done():
		return nil, ctx.Err()
	}

	files := s.t.Files()
	if fileIdx < 0 || fileIdx >= len(files) {
		return nil, ErrInvalidFile
	}
	target := files[fileIdx]

	m.mu.Lock()
	s.activeFile = fileIdx
	paused := s.paused
	m.mu.Unlock()

	// Demote other large files to focus swarm bandwidth on the active video file.
	for i, f := range files {
		if i != fileIdx && classifyMedia(f.DisplayPath()) != "subtitle" {
			f.SetPriority(types.PiecePriorityNone)
		}
	}

	prioritizeHeadAndTail(s.t, target)

	r := target.NewReader()
	r.SetContext(ctx)
	r.SetResponsive()
	if paused {
		r.SetReadahead(pausedReadahead)
	} else {
		r.SetReadahead(activeReadahead)
	}

	ct := mime.TypeByExtension(strings.ToLower(filepath.Ext(target.DisplayPath())))
	if ct == "" {
		ct = "application/octet-stream"
	}
	return &StreamHandle{
		Reader:      r,
		Name:        filepath.Base(target.DisplayPath()),
		ContentType: ct,
		Size:        target.Length(),
	}, nil
}

func (m *Manager) ReadSubtitle(ctx context.Context, id string, fileIdx int) (string, []byte, error) {
	s, err := m.getSession(id)
	if err != nil {
		return "", nil, err
	}
	select {
	case <-s.t.GotInfo():
	case <-ctx.Done():
		return "", nil, ctx.Err()
	}
	files := s.t.Files()
	if fileIdx < 0 || fileIdx >= len(files) {
		return "", nil, ErrInvalidFile
	}
	target := files[fileIdx]
	if target.Length() > maxSubtitleBytes {
		return "", nil, errors.New("subtitle file too large")
	}
	target.SetPriority(types.PiecePriorityNow)
	r := target.NewReader()
	defer r.Close()
	r.SetContext(ctx)
	r.SetReadahead(target.Length())
	data, err := io.ReadAll(io.LimitReader(r, maxSubtitleBytes))
	if err != nil {
		return "", nil, err
	}
	return filepath.Base(target.DisplayPath()), data, nil
}

func (m *Manager) getSession(id string) (*session, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	s, ok := m.sessions[strings.ToLower(strings.TrimSpace(id))]
	if !ok {
		return nil, ErrNotFound
	}
	return s, nil
}

func prioritizeHeadAndTail(t *torrent.Torrent, f *torrent.File) {
	pieceLen := t.Info().PieceLength
	if pieceLen <= 0 || f.Length() <= 0 {
		return
	}
	startOffset := f.Offset()
	endOffset := startOffset + f.Length() - 1
	firstPiece := int(startOffset / pieceLen)
	lastPiece := int(endOffset / pieceLen)

	headPieces := max(1, int((headPrefetchBytes+pieceLen-1)/pieceLen))
	tailPieces := max(1, int((tailPrefetchBytes+pieceLen-1)/pieceLen))

	for i := firstPiece; i < firstPiece+headPieces && i <= lastPiece; i++ {
		t.Piece(i).SetPriority(types.PiecePriorityNow)
	}
	for i := max(firstPiece, lastPiece-tailPieces+1); i <= lastPiece; i++ {
		t.Piece(i).SetPriority(types.PiecePriorityNow)
	}
}

func buildTorrentInfo(t *torrent.Torrent) TorrentInfo {
	info := TorrentInfo{
		ID:    t.InfoHash().HexString(),
		Name:  t.Name(),
		State: "metadata",
	}
	if t.Info() == nil {
		return info
	}
	info.State = "ready"
	info.TotalLength = t.Length()
	files := t.Files()
	info.Files = make([]FileInfo, 0, len(files))
	for i, f := range files {
		displayPath := f.DisplayPath()
		name := filepath.Base(displayPath)
		lower := strings.ToLower(name)
		kind := classifyMedia(displayPath)
		isSample := kind == "video" && f.Length() < (25<<20) && strings.Contains(lower, "sample")
		info.Files = append(info.Files, FileInfo{
			Index:     i,
			Path:      displayPath,
			Name:      name,
			Length:    f.Length(),
			MediaKind: kind,
			IsSample:  isSample,
		})
	}
	return info
}

func classifyMedia(path string) string {
	switch strings.ToLower(filepath.Ext(path)) {
	case ".mp4", ".mkv", ".mov", ".webm", ".avi", ".flv", ".m4v", ".ts", ".m2ts", ".wmv", ".mpg", ".mpeg":
		return "video"
	case ".mp3", ".flac", ".wav", ".ogg", ".m4a", ".aac", ".opus", ".wma":
		return "audio"
	case ".srt", ".ass", ".ssa", ".vtt", ".sub":
		return "subtitle"
	default:
		return "other"
	}
}
