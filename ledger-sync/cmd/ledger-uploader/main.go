// ledger-uploader runs on a guild member's PC next to World of Warcraft.
//
// WoW addons cannot reach the network, so the game only hands data out
// through its SavedVariables file, which it writes on logout and /reload.
// The uploader watches that file and sends the guild's data to the server,
// then downloads the merged guild record into the addon folder as
// ServerData.lua, which the addon reads the next time it loads.
//
// First run asks for the server address and guild token and remembers them.
// Flags override the saved settings:
//
//	-server https://ledger.example.com   server address
//	-token sml_...                       guild token
//	-wow "C:\Program Files (x86)\World of Warcraft"
//	-once                                sync once and exit
package main

import (
	"bufio"
	"bytes"
	"compress/gzip"
	"encoding/json"
	"errors"
	"flag"
	"fmt"
	"io"
	"log"
	"net/http"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"time"

	"github.com/chuckomuffin/silvermyst_smugglers/ledger-sync/internal/guild"
	"github.com/chuckomuffin/silvermyst_smugglers/ledger-sync/internal/luadata"
)

const (
	addonName    = "SilvermystLedger"
	svVar        = "SilvermystLedgerDB"
	serverVar    = "SilvermystLedgerServerData"
	serverFile   = "ServerData.lua"
	userAgent    = "silvermyst-ledger-uploader/1"
	pullInterval = 5 * time.Minute
)

type Config struct {
	Server string `json:"server"`
	Token  string `json:"token"`
	WoW    string `json:"wow,omitempty"`
}

func main() {
	log.SetFlags(log.Ltime)
	cfgPath := flag.String("config", defaultConfigPath(), "settings file")
	server := flag.String("server", "", "server address, such as https://ledger.example.com")
	token := flag.String("token", "", "guild token")
	wow := flag.String("wow", "", "World of Warcraft install folder")
	once := flag.Bool("once", false, "sync once and exit")
	interval := flag.Duration("interval", 10*time.Second, "how often to check for a new SavedVariables file")
	flag.Parse()

	cfg, _ := loadConfig(*cfgPath)
	if *server != "" {
		cfg.Server = *server
	}
	if *token != "" {
		cfg.Token = *token
	}
	if *wow != "" {
		cfg.WoW = *wow
	}
	interactive := cfg.Server == "" || cfg.Token == ""
	if interactive {
		if err := ask(&cfg); err != nil {
			fail(err, true)
		}
	}
	cfg.Server = strings.TrimRight(strings.TrimSpace(cfg.Server), "/")
	if !strings.Contains(cfg.Server, "://") {
		cfg.Server = "https://" + cfg.Server
	}
	if strings.HasPrefix(cfg.Server, "http://") && !isLocal(cfg.Server) {
		log.Printf("Warning: %s is not HTTPS, so the guild token travels unencrypted.", cfg.Server)
	}

	dirs, err := findGameDirs(cfg.WoW)
	if err != nil {
		fail(err, interactive)
	}
	c := &client{cfg: cfg, http: &http.Client{Timeout: 60 * time.Second}, seen: map[string]fileStamp{}, written: map[string]int64{}}
	name, err := c.guildName()
	if err != nil {
		fail(err, interactive)
	}
	c.guild = name
	if err := saveConfig(*cfgPath, cfg); err != nil {
		log.Printf("Could not save settings to %s: %v", *cfgPath, err)
	}
	log.Printf("Connected to %s as guild %q.", cfg.Server, name)
	for _, d := range dirs {
		log.Printf("Watching %s", d)
	}

	c.dirs = dirs
	lastPull := time.Time{}
	for {
		uploaded := c.uploadChanged()
		if uploaded || time.Since(lastPull) >= pullInterval {
			if err := c.pull(); err != nil {
				log.Printf("Download failed: %v", err)
			} else {
				lastPull = time.Now()
			}
		}
		if *once {
			return
		}
		time.Sleep(*interval)
	}
}

func fail(err error, wait bool) {
	log.Printf("Error: %v", err)
	if wait && runtime.GOOS == "windows" {
		fmt.Print("Press Enter to close.")
		bufio.NewReader(os.Stdin).ReadString('\n')
	}
	os.Exit(1)
}

func isLocal(u string) bool {
	return strings.Contains(u, "://localhost") || strings.Contains(u, "://127.0.0.1")
}

func defaultConfigPath() string {
	dir, err := os.UserConfigDir()
	if err != nil {
		return "ledger-uploader.json"
	}
	return filepath.Join(dir, "SilvermystLedger", "uploader.json")
}

func loadConfig(path string) (Config, error) {
	var cfg Config
	b, err := os.ReadFile(path)
	if err != nil {
		return cfg, err
	}
	return cfg, json.Unmarshal(b, &cfg)
}

func saveConfig(path string, cfg Config) error {
	if err := os.MkdirAll(filepath.Dir(path), 0o700); err != nil {
		return err
	}
	b, _ := json.MarshalIndent(cfg, "", "  ")
	return os.WriteFile(path, b, 0o600)
}

func ask(cfg *Config) error {
	in := bufio.NewReader(os.Stdin)
	fmt.Println("Silvermyst Ledger uploader setup. Ask your guild officer for these.")
	prompt := func(label, cur string) (string, error) {
		if cur != "" {
			return cur, nil
		}
		fmt.Print(label + ": ")
		s, err := in.ReadString('\n')
		s = strings.TrimSpace(s)
		if s == "" {
			if err != nil {
				return "", errors.New("no answer given")
			}
			return "", fmt.Errorf("%s is required", strings.ToLower(label))
		}
		return s, nil
	}
	var err error
	if cfg.Server, err = prompt("Server address", cfg.Server); err != nil {
		return err
	}
	if cfg.Token, err = prompt("Guild token", cfg.Token); err != nil {
		return err
	}
	return nil
}

// findGameDirs returns the game folders (such as ..._forever_) that have the
// addon installed. root may be the World of Warcraft folder or one flavour.
func findGameDirs(root string) ([]string, error) {
	var roots []string
	if root != "" {
		roots = []string{root}
	} else {
		roots = defaultRoots()
	}
	var found []string
	for _, r := range roots {
		cands := []string{r}
		if subs, err := filepath.Glob(filepath.Join(r, "_*_")); err == nil {
			cands = append(cands, subs...)
		}
		for _, d := range cands {
			if fi, err := os.Stat(filepath.Join(d, "Interface", "AddOns", addonName)); err == nil && fi.IsDir() {
				found = append(found, d)
			}
		}
	}
	if len(found) == 0 {
		where := strings.Join(roots, ", ")
		return nil, fmt.Errorf("no World of Warcraft folder with the %s addon found (looked in %s). Install the addon, or pass -wow with your World of Warcraft folder", addonName, where)
	}
	return found, nil
}

func defaultRoots() []string {
	switch runtime.GOOS {
	case "windows":
		var out []string
		for _, drive := range []string{"C:", "D:", "E:", "F:"} {
			out = append(out,
				drive+`\Program Files (x86)\World of Warcraft`,
				drive+`\Program Files\World of Warcraft`,
				drive+`\World of Warcraft`,
				drive+`\Games\World of Warcraft`,
			)
		}
		return out
	case "darwin":
		home, _ := os.UserHomeDir()
		return []string{"/Applications/World of Warcraft", filepath.Join(home, "Applications", "World of Warcraft")}
	default:
		home, _ := os.UserHomeDir()
		return []string{
			filepath.Join(home, "Games", "world-of-warcraft", "drive_c", "Program Files (x86)", "World of Warcraft"),
			filepath.Join(home, ".wine", "drive_c", "Program Files (x86)", "World of Warcraft"),
		}
	}
}

type fileStamp struct {
	mod  time.Time
	size int64
}

type client struct {
	cfg     Config
	http    *http.Client
	guild   string
	dirs    []string
	seen    map[string]fileStamp
	written map[string]int64 // ServerData.lua path -> version written
	etag    string
	data    []byte
}

func (c *client) request(method, path string, body []byte) (*http.Response, error) {
	var rd io.Reader
	if body != nil {
		var buf bytes.Buffer
		zw := gzip.NewWriter(&buf)
		zw.Write(body)
		zw.Close()
		rd = &buf
	}
	req, err := http.NewRequest(method, c.cfg.Server+path, rd)
	if err != nil {
		return nil, err
	}
	req.Header.Set("Authorization", "Bearer "+c.cfg.Token)
	req.Header.Set("User-Agent", userAgent)
	if body != nil {
		req.Header.Set("Content-Type", "application/json")
		req.Header.Set("Content-Encoding", "gzip")
	}
	if method == http.MethodGet && c.etag != "" {
		req.Header.Set("If-None-Match", c.etag)
	}
	resp, err := c.http.Do(req)
	if err != nil {
		return nil, err
	}
	if resp.StatusCode >= 400 {
		defer resp.Body.Close()
		var e struct{ Error string }
		b, _ := io.ReadAll(io.LimitReader(resp.Body, 4096))
		json.Unmarshal(b, &e)
		if e.Error == "" {
			e.Error = strings.TrimSpace(string(b))
		}
		return nil, fmt.Errorf("server said %s: %s", resp.Status, e.Error)
	}
	return resp, nil
}

func (c *client) guildName() (string, error) {
	if _, err := c.fetch(); err != nil {
		return "", err
	}
	var pub guild.Public
	if err := json.Unmarshal(c.data, &pub); err != nil {
		return "", err
	}
	return pub.Name, nil
}

// fetch downloads the guild record, reusing the last copy when unchanged.
func (c *client) fetch() (bool, error) {
	resp, err := c.request(http.MethodGet, "/api/v1/guild", nil)
	if err != nil {
		return false, err
	}
	defer resp.Body.Close()
	if resp.StatusCode == http.StatusNotModified {
		return false, nil
	}
	b, err := io.ReadAll(resp.Body)
	if err != nil {
		return false, err
	}
	c.data = b
	c.etag = resp.Header.Get("ETag")
	return true, nil
}

// savedVariablesFiles lists every account's SavedVariables file for the addon.
func (c *client) savedVariablesFiles() []string {
	var out []string
	for _, d := range c.dirs {
		m, _ := filepath.Glob(filepath.Join(d, "WTF", "Account", "*", "SavedVariables", addonName+".lua"))
		out = append(out, m...)
	}
	return out
}

func (c *client) uploadChanged() bool {
	any := false
	for _, path := range c.savedVariablesFiles() {
		fi, err := os.Stat(path)
		if err != nil {
			continue
		}
		stamp := fileStamp{fi.ModTime(), fi.Size()}
		if c.seen[path] == stamp {
			continue
		}
		// WoW may still be writing; wait for the file to settle.
		if time.Since(fi.ModTime()) < 2*time.Second {
			continue
		}
		if err := c.uploadFile(path); err != nil {
			log.Printf("Upload of %s failed: %v", path, err)
			continue // retry next round
		}
		c.seen[path] = stamp
		any = true
	}
	return any
}

func (c *client) uploadFile(path string) error {
	src, err := os.ReadFile(path)
	if err != nil {
		return err
	}
	up, err := BuildUpload(src, c.guild)
	if err != nil {
		return err
	}
	if up == nil {
		log.Printf("%s has no data for %q yet; log in on a guild character first.", path, c.guild)
		return nil
	}
	body, err := json.Marshal(up)
	if err != nil {
		return err
	}
	resp, err := c.request(http.MethodPost, "/api/v1/upload", body)
	if err != nil {
		return err
	}
	defer resp.Body.Close()
	var res struct {
		guild.Result
		Version int64
	}
	json.NewDecoder(resp.Body).Decode(&res)
	log.Printf("Uploaded %d members and %d banks: %d new, %d updated, %d banks newer.",
		len(up.Members), len(up.Banks), res.MembersAdded, res.MembersUpdated, res.BanksUpdated)
	return nil
}

// BuildUpload pulls the named guild's table out of a SavedVariables file.
// It returns nil when the file has no data for that guild.
func BuildUpload(src []byte, guildName string) (*guild.Upload, error) {
	vars, err := luadata.Parse(src)
	if err != nil {
		return nil, err
	}
	db, _ := vars[svVar].(map[string]any)
	guilds, _ := db["guilds"].(map[string]any)
	key, ok := pickGuild(guilds, guildName)
	if !ok {
		return nil, nil
	}
	g, _ := guilds[key].(map[string]any)
	up := &guild.Upload{Members: map[string]map[string]any{}, Banks: map[string]map[string]any{}}
	up.RosterScanned, _ = g["rosterScanned"].(float64)
	members, _ := g["members"].(map[string]any)
	for name, v := range members {
		if m, ok := v.(map[string]any); ok {
			for _, f := range guild.PrivateFields {
				delete(m, f)
			}
			up.Members[name] = m
		}
	}
	banks, _ := g["banks"].(map[string]any)
	for k, v := range banks {
		if b, ok := v.(map[string]any); ok {
			up.Banks[k] = b
		}
	}
	// The lottery table holds deposits this member saw, the Guild Banker
	// setting and prizes the Banker paid. Fields the server doesn't take
	// (such as the Banker's payout progress) are dropped by the decode.
	if lot, ok := g["lottery"].(map[string]any); ok {
		if dep, ok := lot["deposits"].(map[string]any); ok && len(dep) == 0 {
			delete(lot, "deposits") // an empty Lua table reads as a keyed one
		}
		b, err := json.Marshal(lot)
		if err != nil {
			return nil, err
		}
		var lu guild.LotteryUpload
		if err := json.Unmarshal(b, &lu); err != nil {
			return nil, fmt.Errorf("lottery data: %w", err)
		}
		up.Lottery = &lu
	}
	return up, nil
}

// pickGuild finds the guild's key: the addon stores "Name" or "Name-Realm".
func pickGuild(guilds map[string]any, name string) (string, bool) {
	if _, ok := guilds[name]; ok {
		return name, true
	}
	lower := strings.ToLower(name)
	for k := range guilds {
		lk := strings.ToLower(k)
		if lk == lower || strings.HasPrefix(lk, lower+"-") {
			return k, true
		}
	}
	return "", false
}

// pull writes the merged guild record into each addon folder.
func (c *client) pull() error {
	if _, err := c.fetch(); err != nil {
		return err
	}
	var pub guild.Public
	if err := json.Unmarshal(c.data, &pub); err != nil {
		return err
	}
	for _, d := range c.dirs {
		path := filepath.Join(d, "Interface", "AddOns", addonName, serverFile)
		if c.written[path] == pub.Version && pub.Version != 0 {
			if _, err := os.Stat(path); err == nil {
				continue
			}
		}
		if err := WriteServerData(path, &pub, time.Now()); err != nil {
			log.Printf("Could not write %s: %v", path, err)
			continue
		}
		c.written[path] = pub.Version
		log.Printf("Saved guild data v%d (%d members) for the addon. It loads on next login or /reload.", pub.Version, len(pub.Members))
	}
	return nil
}

// WriteServerData renders the merged record as a Lua file the addon loads.
func WriteServerData(path string, pub *guild.Public, now time.Time) error {
	members := map[string]any{}
	for k, v := range pub.Members {
		members[k] = v
	}
	banks := map[string]any{}
	for k, v := range pub.Banks {
		banks[k] = v
	}
	data := map[string]any{
		"guild": pub.Name, "version": float64(pub.Version), "updated": float64(pub.Updated),
		"fetched": float64(now.Unix()), "members": members, "banks": banks,
	}
	if pub.Lottery != nil {
		b, err := json.Marshal(pub.Lottery)
		if err != nil {
			return err
		}
		var lot map[string]any
		if err := json.Unmarshal(b, &lot); err != nil {
			return err
		}
		data["lottery"] = lot
	}
	src := "-- Written by the Silvermyst Ledger uploader. Do not edit; it is replaced\n" +
		"-- whenever guild data changes on the server.\n" + luadata.Write(serverVar, data)
	tmp := path + ".tmp"
	if err := os.WriteFile(tmp, []byte(src), 0o644); err != nil {
		return err
	}
	return os.Rename(tmp, path)
}
