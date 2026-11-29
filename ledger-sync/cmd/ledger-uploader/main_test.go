package main

import (
	"bytes"
	"encoding/json"
	"flag"
	"net/http"
	"net/http/httptest"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/chuckomuffin/silvermyst_smugglers/ledger-sync/internal/api"
	"github.com/chuckomuffin/silvermyst_smugglers/ledger-sync/internal/guild"
	"github.com/chuckomuffin/silvermyst_smugglers/ledger-sync/internal/luadata"
	"github.com/chuckomuffin/silvermyst_smugglers/ledger-sync/internal/store"
)

var update = flag.Bool("update", false, "rewrite tests/fixtures/ServerData.lua")

const golden = "../../../tests/fixtures/ServerData.lua"

// fakeWoW lays out a World of Warcraft folder with the addon installed and
// one account's SavedVariables file.
func fakeWoW(t *testing.T) (root, sv, addon string) {
	root = t.TempDir()
	game := filepath.Join(root, "_forever_")
	addon = filepath.Join(game, "Interface", "AddOns", addonName)
	svDir := filepath.Join(game, "WTF", "Account", "SMUGGLER", "SavedVariables")
	for _, d := range []string{addon, svDir} {
		if err := os.MkdirAll(d, 0o755); err != nil {
			t.Fatal(err)
		}
	}
	src, err := os.ReadFile("../../testdata/SilvermystLedger.lua")
	if err != nil {
		t.Fatal(err)
	}
	sv = filepath.Join(svDir, addonName+".lua")
	writeOld(t, sv, src)
	return root, sv, addon
}

// writeOld writes a file with a modification time far enough back that the
// uploader treats it as finished.
func writeOld(t *testing.T, path string, b []byte) {
	if err := os.WriteFile(path, b, 0o644); err != nil {
		t.Fatal(err)
	}
	old := time.Now().Add(-time.Minute)
	os.Chtimes(path, old, old)
}

func startServer(t *testing.T) (*httptest.Server, string) {
	srv, token, _ := startServerStore(t)
	return srv, token
}

func startServerStore(t *testing.T) (*httptest.Server, string, *store.Store) {
	st, err := store.Open(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	token, _, err := st.AddGuild("Silvermyst Smugglers")
	if err != nil {
		t.Fatal(err)
	}
	srv := httptest.NewServer(api.New(st, false))
	t.Cleanup(srv.Close)
	return srv, token, st
}

func newClient(t *testing.T, server, token, wow string) *client {
	dirs, err := findGameDirs(wow)
	if err != nil {
		t.Fatal(err)
	}
	c := &client{cfg: Config{Server: server, Token: token}, http: http.DefaultClient,
		seen: map[string]fileStamp{}, written: map[string]int64{}, dirs: dirs}
	if c.guild, err = c.guildName(); err != nil {
		t.Fatal(err)
	}
	return c
}

func readServerData(t *testing.T, path string) map[string]any {
	b, err := os.ReadFile(path)
	if err != nil {
		t.Fatal(err)
	}
	vars, err := luadata.Parse(b)
	if err != nil {
		t.Fatal(err)
	}
	return vars[serverVar].(map[string]any)
}

func TestUploadAndDownload(t *testing.T) {
	srv, token := startServer(t)
	wow, sv, addon := fakeWoW(t)
	c := newClient(t, srv.URL, token, wow)
	if c.guild != "Silvermyst Smugglers" {
		t.Fatalf("guild name %q", c.guild)
	}
	if !c.uploadChanged() {
		t.Fatal("nothing uploaded")
	}
	if c.uploadChanged() {
		t.Error("an unchanged file was uploaded again")
	}
	if err := c.pull(); err != nil {
		t.Fatal(err)
	}
	data := readServerData(t, filepath.Join(addon, serverFile))
	if data["guild"] != "Silvermyst Smugglers" || data["version"] != 1.0 {
		t.Errorf("header: guild %v version %v", data["guild"], data["version"])
	}
	members := data["members"].(map[string]any)
	if len(members) != 3 {
		t.Errorf("%d members", len(members))
	}
	bonky := members["Brother Bonky"].(map[string]any)
	if bonky["spec"].(map[string]any)["name"] != "Retribution" {
		t.Errorf("Bonky's spec: %v", bonky["spec"])
	}
	if _, ok := members["Lil Glen"].(map[string]any)["officerNote"]; ok {
		t.Error("officer note reached the server")
	}
	tabs := data["banks"].(map[string]any)["Guild Bank"].(map[string]any)["tabs"].([]any)
	if tabs[0].(map[string]any)["items"].(map[string]any)["2589"] != 27.0 {
		t.Errorf("bank tab: %v", tabs[0])
	}

	// A second member uploads newer data for Bonky (he respecced).
	src, _ := os.ReadFile(sv)
	src = bytes.Replace(src, []byte(`"Retribution"`), []byte(`"Protection"`), 1)
	src = bytes.Replace(src, []byte(`["dataTime"] = 1790000005`), []byte(`["dataTime"] = 1790000500`), 1)
	writeOld(t, sv, src)
	os.Chtimes(sv, time.Now().Add(-30*time.Second), time.Now().Add(-30*time.Second))
	if !c.uploadChanged() {
		t.Fatal("changed file was not uploaded")
	}
	if err := c.pull(); err != nil {
		t.Fatal(err)
	}
	data = readServerData(t, filepath.Join(addon, serverFile))
	bonky = data["members"].(map[string]any)["Brother Bonky"].(map[string]any)
	if bonky["spec"].(map[string]any)["name"] != "Protection" || data["version"] != 2.0 {
		t.Errorf("after respec: spec %v version %v", bonky["spec"], data["version"])
	}
}

func TestWrongTokenIsRefused(t *testing.T) {
	srv, _ := startServer(t)
	c := &client{cfg: Config{Server: srv.URL, Token: "sml_not_the_token_at_all"}, http: http.DefaultClient}
	_, err := c.guildName()
	if err == nil || !strings.Contains(err.Error(), "401") {
		t.Fatalf("expected 401, got %v", err)
	}
	req, _ := http.NewRequest("POST", srv.URL+"/api/v1/upload", strings.NewReader("{}"))
	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	if resp.StatusCode != 401 {
		t.Errorf("upload without a token: %d", resp.StatusCode)
	}
}

func TestBadUploadIsRejected(t *testing.T) {
	srv, token := startServer(t)
	for _, body := range []string{"not json", `{"members": {"": {}}}`} {
		req, _ := http.NewRequest("POST", srv.URL+"/api/v1/upload", strings.NewReader(body))
		req.Header.Set("Authorization", "Bearer "+token)
		resp, err := http.DefaultClient.Do(req)
		if err != nil {
			t.Fatal(err)
		}
		if resp.StatusCode < 400 || resp.StatusCode >= 500 {
			t.Errorf("%q: status %d", body, resp.StatusCode)
		}
	}
}

func TestNoAddonFolder(t *testing.T) {
	if _, err := findGameDirs(t.TempDir()); err == nil {
		t.Error("expected an error when the addon is not installed")
	}
}

// The golden ServerData.lua is what the addon's Lua tests load, so the Go
// writer and the addon reader are checked against the same file.
func TestGoldenServerData(t *testing.T) {
	srv, token, st := startServerStore(t)
	rules := guild.DefaultRules()
	if err := rules.Prepare(); err != nil {
		t.Fatal(err)
	}
	lottery := func(at time.Time) {
		e := st.Guilds()[0]
		if err := st.Update(e, func(g *guild.Guild) (bool, error) { return g.RunLottery(rules, at), nil }); err != nil {
			t.Fatal(err)
		}
	}
	pick := guild.Pick
	guild.Pick = func(n int) int { return 0 }
	defer func() { guild.Pick = pick }()
	// The lottery started on Monday 14 Sep 2026. The fixture's deposits were
	// seen on Monday 21 Sep; the server draws both weeks on Monday 28 Sep.
	lottery(time.Unix(1789400000, 0))
	wow, _, _ := fakeWoW(t)
	c := newClient(t, srv.URL, token, wow)
	c.uploadChanged()
	lottery(time.Unix(1790600000, 0))
	c.etag = ""
	if _, err := c.fetch(); err != nil {
		t.Fatal(err)
	}
	var pub guild.Public
	if err := json.Unmarshal(c.data, &pub); err != nil {
		t.Fatal(err)
	}
	pub.Updated = 1790000100
	out := filepath.Join(t.TempDir(), serverFile)
	if err := WriteServerData(out, &pub, time.Unix(1790000200, 0)); err != nil {
		t.Fatal(err)
	}
	got, _ := os.ReadFile(out)
	if *update {
		if err := os.WriteFile(golden, got, 0o644); err != nil {
			t.Fatal(err)
		}
	}
	want, err := os.ReadFile(golden)
	if err != nil {
		t.Fatalf("%v (run go test ./cmd/ledger-uploader -update)", err)
	}
	if !bytes.Equal(got, want) {
		t.Errorf("ServerData.lua differs from %s; run with -update if the change is intended", golden)
	}
	if lua, err := exec.LookPath("lua5.1"); err == nil {
		cmd := exec.Command(lua, out)
		if b, err := cmd.CombinedOutput(); err != nil {
			t.Errorf("lua5.1 could not load the file: %v\n%s", err, b)
		}
	}
}

// The Banker's paid mark and banker setting travel from SavedVariables to the
// server; the Banker's local payout progress does not.
func TestBuildUploadLottery(t *testing.T) {
	src := []byte(`SilvermystLedgerDB = { ["guilds"] = { ["Silvermyst Smugglers"] = {
		["members"] = {},
		["lottery"] = {
			["deposits"] = {},
			["banker"] = { ["name"] = "Orsten Vahlamed", ["time"] = 1790000045 },
			["paid"] = { ["2026-09-27"] = { ["winner"] = "Brother Bonky", ["amount"] = 50000, ["by"] = "Orsten Vahlamed", ["time"] = 1790700000 } },
			["payout"] = { ["2026-09-27"] = { ["withdrawn"] = 1790690000 } },
		},
		["lotteryServer"] = { ["draws"] = {} },
	} } }`)
	up, err := BuildUpload(src, "Silvermyst Smugglers")
	if err != nil {
		t.Fatal(err)
	}
	if up.Lottery == nil || up.Lottery.Banker.Name != "Orsten Vahlamed" || up.Lottery.Paid["2026-09-27"].Amount != 50000 {
		t.Fatalf("lottery upload: %+v", up.Lottery)
	}
	if err := up.Validate(); err != nil {
		t.Error(err)
	}
}
