// Package store keeps guild tokens and guild records as JSON files in one
// data directory, so the whole server state is a folder you can back up.
//
//	guilds.json        guild names and the SHA-256 of each guild's token
//	guild-<id>.json    one guild's merged record
package store

import (
	"crypto/rand"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"regexp"
	"strings"
	"sync"
	"time"

	"github.com/chuckomuffin/silvermyst_smugglers/ledger-sync/internal/guild"
)

type GuildEntry struct {
	ID          string `json:"id"`
	Name        string `json:"name"`
	TokenSHA256 string `json:"tokenSha256"`
	Created     int64  `json:"created"`
}

type registry struct {
	Guilds []GuildEntry `json:"guilds"`
}

type Store struct {
	dir string

	mu       sync.Mutex
	reg      registry
	regMtime time.Time
	byHash   map[string]*GuildEntry
	guilds   map[string]*guild.Guild // by id, loaded lazily
}

func Open(dir string) (*Store, error) {
	if err := os.MkdirAll(dir, 0o700); err != nil {
		return nil, err
	}
	s := &Store{dir: dir, guilds: map[string]*guild.Guild{}}
	s.mu.Lock()
	defer s.mu.Unlock()
	if err := s.reloadLocked(true); err != nil {
		return nil, err
	}
	return s, nil
}

func (s *Store) regPath() string { return filepath.Join(s.dir, "guilds.json") }

// reloadLocked re-reads guilds.json if it changed on disk, so `add-guild`
// takes effect without restarting the server.
func (s *Store) reloadLocked(force bool) error {
	fi, err := os.Stat(s.regPath())
	if errors.Is(err, os.ErrNotExist) {
		s.reg = registry{}
		s.byHash = map[string]*GuildEntry{}
		return nil
	}
	if err != nil {
		return err
	}
	if !force && fi.ModTime().Equal(s.regMtime) {
		return nil
	}
	b, err := os.ReadFile(s.regPath())
	if err != nil {
		return err
	}
	var reg registry
	if err := json.Unmarshal(b, &reg); err != nil {
		return fmt.Errorf("guilds.json: %w", err)
	}
	s.reg = reg
	s.regMtime = fi.ModTime()
	s.byHash = map[string]*GuildEntry{}
	for i := range s.reg.Guilds {
		s.byHash[s.reg.Guilds[i].TokenSHA256] = &s.reg.Guilds[i]
	}
	return nil
}

func HashToken(token string) string {
	sum := sha256.Sum256([]byte(token))
	return hex.EncodeToString(sum[:])
}

// Authenticate returns the guild a token belongs to.
func (s *Store) Authenticate(token string) (GuildEntry, bool) {
	if len(token) < 16 {
		return GuildEntry{}, false
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	_ = s.reloadLocked(false)
	e, ok := s.byHash[HashToken(token)]
	if !ok {
		return GuildEntry{}, false
	}
	return *e, true
}

var nonID = regexp.MustCompile(`[^a-z0-9]+`)

func slug(name string) string {
	id := strings.Trim(nonID.ReplaceAllString(strings.ToLower(name), "-"), "-")
	if id == "" {
		id = "guild"
	}
	return id
}

// AddGuild registers a guild, or gives an existing one a new token (the old
// token stops working). It returns the new token, which is not stored.
func (s *Store) AddGuild(name string) (string, bool, error) {
	name = strings.TrimSpace(name)
	if name == "" || len(name) > 64 {
		return "", false, errors.New("guild name must be 1 to 64 characters")
	}
	raw := make([]byte, 24)
	if _, err := rand.Read(raw); err != nil {
		return "", false, err
	}
	token := "sml_" + hex.EncodeToString(raw)

	s.mu.Lock()
	defer s.mu.Unlock()
	if err := s.reloadLocked(true); err != nil {
		return "", false, err
	}
	rotated := false
	for i := range s.reg.Guilds {
		if strings.EqualFold(s.reg.Guilds[i].Name, name) {
			s.reg.Guilds[i].TokenSHA256 = HashToken(token)
			rotated = true
		}
	}
	if !rotated {
		id := slug(name)
		for n := 2; s.hasID(id); n++ {
			id = fmt.Sprintf("%s-%d", slug(name), n)
		}
		s.reg.Guilds = append(s.reg.Guilds, GuildEntry{
			ID: id, Name: name, TokenSHA256: HashToken(token), Created: time.Now().Unix(),
		})
	}
	if err := writeJSON(s.regPath(), s.reg); err != nil {
		return "", false, err
	}
	return token, rotated, s.reloadLocked(true)
}

func (s *Store) hasID(id string) bool {
	for _, g := range s.reg.Guilds {
		if g.ID == id {
			return true
		}
	}
	return false
}

func (s *Store) Guilds() []GuildEntry {
	s.mu.Lock()
	defer s.mu.Unlock()
	_ = s.reloadLocked(true)
	return append([]GuildEntry(nil), s.reg.Guilds...)
}

func (s *Store) guildPath(id string) string { return filepath.Join(s.dir, "guild-"+id+".json") }

func (s *Store) loadLocked(e GuildEntry) (*guild.Guild, error) {
	if g, ok := s.guilds[e.ID]; ok {
		return g, nil
	}
	g := guild.New(e.Name)
	b, err := os.ReadFile(s.guildPath(e.ID))
	if err == nil {
		if err := json.Unmarshal(b, g); err != nil {
			return nil, fmt.Errorf("guild-%s.json: %w", e.ID, err)
		}
		g.Name = e.Name
		g.Lottery.RestoreRules()
	} else if !errors.Is(err, os.ErrNotExist) {
		return nil, err
	}
	s.guilds[e.ID] = g
	return g, nil
}

// View runs fn with the guild's record while holding the lock.
func (s *Store) View(e GuildEntry, fn func(*guild.Guild) error) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	g, err := s.loadLocked(e)
	if err != nil {
		return err
	}
	return fn(g)
}

// Update runs fn and saves the record if fn reports a change.
func (s *Store) Update(e GuildEntry, fn func(*guild.Guild) (bool, error)) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	g, err := s.loadLocked(e)
	if err != nil {
		return err
	}
	changed, err := fn(g)
	if err != nil || !changed {
		return err
	}
	return writeJSON(s.guildPath(e.ID), g)
}

// writeJSON replaces a file atomically, keeping the previous copy as .bak.
func writeJSON(path string, v any) error {
	b, err := json.MarshalIndent(v, "", " ")
	if err != nil {
		return err
	}
	tmp := path + ".tmp"
	if err := os.WriteFile(tmp, b, 0o600); err != nil {
		return err
	}
	if _, err := os.Stat(path); err == nil {
		_ = copyFile(path, path+".bak")
	}
	return os.Rename(tmp, path)
}

func copyFile(src, dst string) error {
	b, err := os.ReadFile(src)
	if err != nil {
		return err
	}
	return os.WriteFile(dst, b, 0o600)
}
