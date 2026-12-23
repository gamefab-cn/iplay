package config

import "strings"

const (
	ModeEphemeral = "ephemeral"
	ModeKeep      = "keep"
	ModePrivate   = "private"

	Version = "1.0.0"
)

// DefaultTrackers provides reliable public trackers appended to magnet links
// to speed up peer discovery behind symmetric NATs.
var DefaultTrackers = []string{
	"udp://tracker.opentrackr.org:1337/announce",
	"udp://open.stealth.si:80/announce",
	"udp://tracker.torrent.eu.org:451/announce",
	"udp://exodus.desync.com:6969/announce",
	"udp://tracker.moeking.me:6969/announce",
	"udp://open.demonii.com:1337/announce",
	"https://tracker.tamersunion.org:443/announce",
	"http://tracker.opentrackr.org:1337/announce",
}

type Config struct {
	ListenAddr     string
	PortFile       string
	ParentPID      int
	Mode           string
	CacheDir       string
	CacheLimitMB   int64
	MemLimitMB     int64
	ExtraTrackers  []string
	DisableDHT     bool
	DisableTracker bool
	ListenPort     int
}

func NormalizeMode(mode string) string {
	switch strings.ToLower(strings.TrimSpace(mode)) {
	case ModeKeep:
		return ModeKeep
	case ModePrivate:
		return ModePrivate
	default:
		return ModeEphemeral
	}
}
