package server

import (
	"context"
	"crypto/rand"
	"crypto/subtle"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"net"
	"net/http"
	"strconv"
	"strings"
	"time"

	"github.com/gamefab-cn/iplay/bt/internal/config"
	"github.com/gamefab-cn/iplay/bt/internal/engine"
)

type Server struct {
	mgr        *engine.Manager
	token      string
	httpServer *http.Server
	listener   net.Listener
	shutdownCh chan struct{}
}

func New(mgr *engine.Manager, listenAddr string) (*Server, error) {
	if strings.TrimSpace(listenAddr) == "" {
		listenAddr = "127.0.0.1:0"
	}
	ln, err := net.Listen("tcp", listenAddr)
	if err != nil {
		return nil, fmt.Errorf("listen %s: %w", listenAddr, err)
	}
	tokBytes := make([]byte, 32)
	if _, err := rand.Read(tokBytes); err != nil {
		_ = ln.Close()
		return nil, fmt.Errorf("generate token: %w", err)
	}
	s := &Server{
		mgr:        mgr,
		token:      hex.EncodeToString(tokBytes),
		listener:   ln,
		shutdownCh: make(chan struct{}),
	}
	s.httpServer = &http.Server{
		Handler:           s.withSecurity(http.HandlerFunc(s.route)),
		ReadHeaderTimeout: 10 * time.Second,
	}
	return s, nil
}

func (s *Server) Port() int {
	return s.listener.Addr().(*net.TCPAddr).Port
}

func (s *Server) Token() string {
	return s.token
}

func (s *Server) ShutdownChan() <-chan struct{} {
	return s.shutdownCh
}

func (s *Server) Serve() error {
	err := s.httpServer.Serve(s.listener)
	if errors.Is(err, http.ErrServerClosed) {
		return nil
	}
	return err
}

func (s *Server) Close(ctx context.Context) error {
	return s.httpServer.Shutdown(ctx)
}

func (s *Server) withSecurity(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		// Reject any browser-originated cross-origin requests.
		if r.Header.Get("Origin") != "" {
			http.Error(w, "forbidden origin", http.StatusForbidden)
			return
		}
		if r.URL.Path == "/health" {
			next.ServeHTTP(w, r)
			return
		}
		if !s.checkToken(r) {
			http.Error(w, "unauthorized", http.StatusUnauthorized)
			return
		}
		next.ServeHTTP(w, r)
	})
}

func (s *Server) checkToken(r *http.Request) bool {
	var supplied string
	if auth := r.Header.Get("Authorization"); strings.HasPrefix(auth, "Bearer ") {
		supplied = strings.TrimSpace(strings.TrimPrefix(auth, "Bearer "))
	} else {
		supplied = r.URL.Query().Get("token")
	}
	if len(supplied) != len(s.token) {
		return false
	}
	return subtle.ConstantTimeCompare([]byte(supplied), []byte(s.token)) == 1
}

func (s *Server) route(w http.ResponseWriter, r *http.Request) {
	switch {
	case r.URL.Path == "/health" && r.Method == http.MethodGet:
		writeJSON(w, http.StatusOK, map[string]any{
			"ok":      true,
			"version": config.Version,
			"mode":    s.mgr.Mode(),
		})
	case r.URL.Path == "/v1/shutdown" && r.Method == http.MethodPost:
		writeJSON(w, http.StatusOK, map[string]any{"ok": true})
		select {
		case <-s.shutdownCh:
		default:
			close(s.shutdownCh)
		}
	case r.URL.Path == "/v1/torrents" && r.Method == http.MethodPost:
		s.handleAddTorrent(w, r)
	case strings.HasPrefix(r.URL.Path, "/v1/torrents/"):
		s.routeTorrent(w, r)
	default:
		http.NotFound(w, r)
	}
}

func (s *Server) handleAddTorrent(w http.ResponseWriter, r *http.Request) {
	r.Body = http.MaxBytesReader(w, r.Body, 16<<20)
	var req struct {
		URI           string   `json:"uri"`
		TorrentBase64 string   `json:"torrent_base64"`
		ExtraTrackers []string `json:"extra_trackers"`
	}
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		writeError(w, http.StatusBadRequest, "invalid json body")
		return
	}
	var (
		info engine.TorrentInfo
		err  error
	)
	switch {
	case strings.TrimSpace(req.URI) != "":
		info, err = s.mgr.AddMagnet(req.URI, req.ExtraTrackers)
	case strings.TrimSpace(req.TorrentBase64) != "":
		info, err = s.mgr.AddTorrentBase64(req.TorrentBase64, req.ExtraTrackers)
	default:
		writeError(w, http.StatusBadRequest, "uri or torrent_base64 is required")
		return
	}
	if err != nil {
		writeError(w, http.StatusBadRequest, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, info)
}

func (s *Server) routeTorrent(w http.ResponseWriter, r *http.Request) {
	rest := strings.TrimPrefix(r.URL.Path, "/v1/torrents/")
	parts := strings.Split(strings.Trim(rest, "/"), "/")
	if len(parts) == 0 || parts[0] == "" {
		http.NotFound(w, r)
		return
	}
	id := parts[0]

	if len(parts) == 1 {
		switch r.Method {
		case http.MethodGet:
			info, err := s.mgr.GetInfo(id)
			if err != nil {
				writeEngineErr(w, err)
				return
			}
			writeJSON(w, http.StatusOK, info)
		case http.MethodDelete:
			if err := s.mgr.Remove(id); err != nil {
				writeEngineErr(w, err)
				return
			}
			writeJSON(w, http.StatusOK, map[string]any{"ok": true})
		default:
			http.Error(w, "method not allowed", http.StatusMethodNotAllowed)
		}
		return
	}

	switch parts[1] {
	case "stats":
		if r.Method != http.MethodGet {
			http.Error(w, "method not allowed", http.StatusMethodNotAllowed)
			return
		}
		st, err := s.mgr.GetStats(id)
		if err != nil {
			writeEngineErr(w, err)
			return
		}
		writeJSON(w, http.StatusOK, st)

	case "playback":
		if r.Method != http.MethodPost {
			http.Error(w, "method not allowed", http.StatusMethodNotAllowed)
			return
		}
		var req struct {
			FileIndex  int   `json:"file_index"`
			Paused     bool  `json:"paused"`
			MaxDownBPS int64 `json:"max_down_bps"`
			MaxUpBPS   int64 `json:"max_up_bps"`
		}
		req.FileIndex = -1
		if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 1<<20)).Decode(&req); err != nil {
			writeError(w, http.StatusBadRequest, "invalid json body")
			return
		}
		if err := s.mgr.UpdatePlayback(id, req.FileIndex, req.Paused, req.MaxDownBPS, req.MaxUpBPS); err != nil {
			writeEngineErr(w, err)
			return
		}
		writeJSON(w, http.StatusOK, map[string]any{"ok": true})

	case "stream":
		if (r.Method != http.MethodGet && r.Method != http.MethodHead) || len(parts) != 3 {
			http.Error(w, "bad stream path", http.StatusBadRequest)
			return
		}
		fileIdx, err := strconv.Atoi(parts[2])
		if err != nil {
			writeError(w, http.StatusBadRequest, "invalid file index")
			return
		}
		s.handleStream(w, r, id, fileIdx)

	case "subtitle":
		if r.Method != http.MethodGet || len(parts) != 3 {
			http.Error(w, "bad subtitle path", http.StatusBadRequest)
			return
		}
		fileIdx, err := strconv.Atoi(parts[2])
		if err != nil {
			writeError(w, http.StatusBadRequest, "invalid file index")
			return
		}
		ctx, cancel := context.WithTimeout(r.Context(), 15*time.Second)
		defer cancel()
		name, data, err := s.mgr.ReadSubtitle(ctx, id, fileIdx)
		if err != nil {
			writeEngineErr(w, err)
			return
		}
		w.Header().Set("Content-Type", "application/octet-stream")
		w.Header().Set("Content-Disposition", fmt.Sprintf("inline; filename=%q", name))
		w.WriteHeader(http.StatusOK)
		_, _ = w.Write(data)

	default:
		http.NotFound(w, r)
	}
}

func (s *Server) handleStream(w http.ResponseWriter, r *http.Request, id string, fileIdx int) {
	handle, err := s.mgr.OpenStream(r.Context(), id, fileIdx)
	if err != nil {
		writeEngineErr(w, err)
		return
	}
	defer handle.Reader.Close()

	w.Header().Set("Content-Type", handle.ContentType)
	w.Header().Set("Accept-Ranges", "bytes")
	w.Header().Set("Cache-Control", "no-store")
	http.ServeContent(w, r, handle.Name, time.Time{}, handle.Reader)
}

func writeEngineErr(w http.ResponseWriter, err error) {
	switch {
	case errors.Is(err, engine.ErrNotFound):
		writeError(w, http.StatusNotFound, err.Error())
	case errors.Is(err, engine.ErrInvalidFile):
		writeError(w, http.StatusBadRequest, err.Error())
	case errors.Is(err, context.Canceled):
		// Client disconnected during seek.
	default:
		writeError(w, http.StatusInternalServerError, err.Error())
	}
}

func writeError(w http.ResponseWriter, code int, msg string) {
	writeJSON(w, code, map[string]any{"error": msg})
}

func writeJSON(w http.ResponseWriter, code int, payload any) {
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	w.WriteHeader(code)
	_ = json.NewEncoder(w).Encode(payload)
}
