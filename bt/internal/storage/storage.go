package storage

import (
	"container/list"
	"context"
	"encoding/hex"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"sync"

	"github.com/anacrolix/torrent/metainfo"
	tstorage "github.com/anacrolix/torrent/storage"
)

// CloserClient extends anacrolix storage.ClientImpl with a Close hook.
type CloserClient interface {
	tstorage.ClientImpl
	Close() error
}

// ---------- Memory LRU Storage (for private / zero-disk mode) ----------

type memPieceKey struct {
	infoHash metainfo.Hash
	index    int
}

type memPieceEntry struct {
	key      memPieceKey
	data     []byte
	complete bool
	elem     *list.Element
}

// MemoryLRU stores torrent pieces strictly in memory with a bounded LRU budget.
type MemoryLRU struct {
	mu      sync.Mutex
	limit   int64
	used    int64
	lru     *list.List
	entries map[memPieceKey]*memPieceEntry
}

func NewMemoryLRU(limitBytes int64) *MemoryLRU {
	if limitBytes < 64<<20 {
		limitBytes = 64 << 20
	}
	return &MemoryLRU{
		limit:   limitBytes,
		lru:     list.New(),
		entries: make(map[memPieceKey]*memPieceEntry),
	}
}

func (m *MemoryLRU) OpenTorrent(_ context.Context, _ *metainfo.Info, infoHash metainfo.Hash) (tstorage.TorrentImpl, error) {
	return tstorage.TorrentImpl{
		Piece: func(p metainfo.Piece) tstorage.PieceImpl {
			return &memPiece{
				store: m,
				key:   memPieceKey{infoHash: infoHash, index: p.Index()},
				size:  p.Length(),
			}
		},
		Close: func() error {
			m.purgeTorrent(infoHash)
			return nil
		},
	}, nil
}

func (m *MemoryLRU) Close() error {
	m.mu.Lock()
	defer m.mu.Unlock()
	for k, e := range m.entries {
		clear(e.data)
		delete(m.entries, k)
	}
	m.lru.Init()
	m.used = 0
	return nil
}

func (m *MemoryLRU) purgeTorrent(ih metainfo.Hash) {
	m.mu.Lock()
	defer m.mu.Unlock()
	for k, e := range m.entries {
		if k.infoHash == ih {
			m.lru.Remove(e.elem)
			m.used -= int64(len(e.data))
			clear(e.data)
			delete(m.entries, k)
		}
	}
}

func (m *MemoryLRU) evictLocked(keep memPieceKey) {
	for m.used > m.limit {
		back := m.lru.Back()
		if back == nil {
			break
		}
		e := back.Value.(*memPieceEntry)
		if e.key == keep && m.lru.Len() == 1 {
			break
		}
		if e.key == keep {
			prev := back.Prev()
			if prev == nil {
				break
			}
			e = prev.Value.(*memPieceEntry)
		}
		m.lru.Remove(e.elem)
		m.used -= int64(len(e.data))
		clear(e.data)
		delete(m.entries, e.key)
	}
}

type memPiece struct {
	store *MemoryLRU
	key   memPieceKey
	size  int64
}

func (p *memPiece) ReadAt(b []byte, off int64) (int, error) {
	p.store.mu.Lock()
	defer p.store.mu.Unlock()
	e, ok := p.store.entries[p.key]
	if !ok {
		return 0, io.EOF
	}
	p.store.lru.MoveToFront(e.elem)
	if off >= int64(len(e.data)) {
		return 0, io.EOF
	}
	n := copy(b, e.data[off:])
	if n < len(b) {
		return n, io.EOF
	}
	return n, nil
}

func (p *memPiece) WriteAt(b []byte, off int64) (int, error) {
	p.store.mu.Lock()
	defer p.store.mu.Unlock()
	e, ok := p.store.entries[p.key]
	if !ok {
		e = &memPieceEntry{
			key:  p.key,
			data: make([]byte, p.size),
		}
		e.elem = p.store.lru.PushFront(e)
		p.store.entries[p.key] = e
		p.store.used += int64(len(e.data))
		p.store.evictLocked(p.key)
	} else {
		p.store.lru.MoveToFront(e.elem)
	}
	if off < 0 || off > int64(len(e.data)) {
		return 0, fmt.Errorf("offset out of range: %d", off)
	}
	n := copy(e.data[off:], b)
	return n, nil
}

func (p *memPiece) MarkComplete() error {
	p.store.mu.Lock()
	defer p.store.mu.Unlock()
	if e, ok := p.store.entries[p.key]; ok {
		e.complete = true
		p.store.lru.MoveToFront(e.elem)
	}
	return nil
}

func (p *memPiece) MarkNotComplete() error {
	p.store.mu.Lock()
	defer p.store.mu.Unlock()
	if e, ok := p.store.entries[p.key]; ok {
		e.complete = false
	}
	return nil
}

func (p *memPiece) Completion() tstorage.Completion {
	p.store.mu.Lock()
	defer p.store.mu.Unlock()
	if e, ok := p.store.entries[p.key]; ok {
		return tstorage.Completion{Complete: e.complete, Ok: true}
	}
	return tstorage.Completion{Complete: false, Ok: true}
}

// ---------- Bounded Disk LRU Storage (for ephemeral streaming mode) ----------

type diskPieceEntry struct {
	key      memPieceKey
	path     string
	size     int64
	complete bool
	elem     *list.Element
}

// DiskLRU stores pieces on disk under cacheDir with an upper byte limit and automatic cleanup.
type DiskLRU struct {
	mu       sync.Mutex
	rootDir  string
	limit    int64
	used     int64
	lru      *list.List
	entries  map[memPieceKey]*diskPieceEntry
}

func NewDiskLRU(cacheDir string, limitBytes int64) (*DiskLRU, error) {
	if limitBytes < 128<<20 {
		limitBytes = 128 << 20
	}
	if err := os.MkdirAll(cacheDir, 0o755); err != nil {
		return nil, err
	}
	return &DiskLRU{
		rootDir: cacheDir,
		limit:   limitBytes,
		lru:     list.New(),
		entries: make(map[memPieceKey]*diskPieceEntry),
	}, nil
}

func (d *DiskLRU) OpenTorrent(_ context.Context, _ *metainfo.Info, infoHash metainfo.Hash) (tstorage.TorrentImpl, error) {
	dir := filepath.Join(d.rootDir, hex.EncodeToString(infoHash[:]))
	if err := os.MkdirAll(dir, 0o755); err != nil {
		return tstorage.TorrentImpl{}, err
	}
	return tstorage.TorrentImpl{
		Piece: func(p metainfo.Piece) tstorage.PieceImpl {
			return &diskPiece{
				store: d,
				key:   memPieceKey{infoHash: infoHash, index: p.Index()},
				path:  filepath.Join(dir, fmt.Sprintf("%06d.piece", p.Index())),
				size:  p.Length(),
			}
		},
		Close: func() error {
			d.purgeTorrent(infoHash)
			_ = os.RemoveAll(dir)
			return nil
		},
	}, nil
}

func (d *DiskLRU) Close() error {
	d.mu.Lock()
	defer d.mu.Unlock()
	for k, e := range d.entries {
		_ = os.Remove(e.path)
		delete(d.entries, k)
	}
	d.lru.Init()
	d.used = 0
	return os.RemoveAll(d.rootDir)
}

func (d *DiskLRU) purgeTorrent(ih metainfo.Hash) {
	d.mu.Lock()
	defer d.mu.Unlock()
	for k, e := range d.entries {
		if k.infoHash == ih {
			d.lru.Remove(e.elem)
			d.used -= e.size
			_ = os.Remove(e.path)
			delete(d.entries, k)
		}
	}
}

func (d *DiskLRU) evictLocked(keep memPieceKey) {
	for d.used > d.limit {
		back := d.lru.Back()
		if back == nil {
			break
		}
		e := back.Value.(*diskPieceEntry)
		if e.key == keep && d.lru.Len() == 1 {
			break
		}
		if e.key == keep {
			prev := back.Prev()
			if prev == nil {
				break
			}
			e = prev.Value.(*diskPieceEntry)
		}
		d.lru.Remove(e.elem)
		d.used -= e.size
		_ = os.Remove(e.path)
		delete(d.entries, e.key)
	}
}

type diskPiece struct {
	store *DiskLRU
	key   memPieceKey
	path  string
	size  int64
}

func (p *diskPiece) ReadAt(b []byte, off int64) (int, error) {
	p.store.mu.Lock()
	e, ok := p.store.entries[p.key]
	if ok {
		p.store.lru.MoveToFront(e.elem)
	}
	p.store.mu.Unlock()
	if !ok {
		return 0, io.EOF
	}
	f, err := os.Open(p.path)
	if err != nil {
		return 0, io.EOF
	}
	defer f.Close()
	return f.ReadAt(b, off)
}

func (p *diskPiece) WriteAt(b []byte, off int64) (int, error) {
	f, err := os.OpenFile(p.path, os.O_CREATE|os.O_RDWR, 0o644)
	if err != nil {
		return 0, err
	}
	n, werr := f.WriteAt(b, off)
	cerr := f.Close()
	if werr != nil {
		return n, werr
	}
	if cerr != nil {
		return n, cerr
	}
	p.store.mu.Lock()
	e, ok := p.store.entries[p.key]
	if !ok {
		e = &diskPieceEntry{
			key:  p.key,
			path: p.path,
			size: p.size,
		}
		e.elem = p.store.lru.PushFront(e)
		p.store.entries[p.key] = e
		p.store.used += p.size
		p.store.evictLocked(p.key)
	} else {
		p.store.lru.MoveToFront(e.elem)
	}
	p.store.mu.Unlock()
	return n, nil
}

func (p *diskPiece) MarkComplete() error {
	p.store.mu.Lock()
	defer p.store.mu.Unlock()
	if e, ok := p.store.entries[p.key]; ok {
		e.complete = true
		p.store.lru.MoveToFront(e.elem)
	}
	return nil
}

func (p *diskPiece) MarkNotComplete() error {
	p.store.mu.Lock()
	defer p.store.mu.Unlock()
	if e, ok := p.store.entries[p.key]; ok {
		e.complete = false
	}
	return nil
}

func (p *diskPiece) Completion() tstorage.Completion {
	p.store.mu.Lock()
	defer p.store.mu.Unlock()
	if e, ok := p.store.entries[p.key]; ok {
		return tstorage.Completion{Complete: e.complete, Ok: true}
	}
	return tstorage.Completion{Complete: false, Ok: true}
}

// ---------- File Storage Wrapper (for keep mode) ----------

type keepFileWrapper struct {
	inner tstorage.ClientImplCloser
}

func NewKeepFiles(dir string) (CloserClient, error) {
	if err := os.MkdirAll(dir, 0o755); err != nil {
		return nil, err
	}
	return &keepFileWrapper{
		inner: tstorage.NewFile(dir),
	}, nil
}

func (k *keepFileWrapper) OpenTorrent(ctx context.Context, info *metainfo.Info, infoHash metainfo.Hash) (tstorage.TorrentImpl, error) {
	return k.inner.OpenTorrent(ctx, info, infoHash)
}

func (k *keepFileWrapper) Close() error {
	return k.inner.Close()
}
