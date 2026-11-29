// Package guild holds one guild's merged record and the rules for folding a
// member's upload into it. The rules mirror the addon's own sync: addon
// fields (spec, professions) follow the record's dataTime, roster fields
// follow when the uploader last scanned the guild roster, and bank snapshots
// follow their scan time. Newer always wins, so uploads can arrive in any
// order and re-uploading the same file changes nothing.
package guild

import (
	"errors"
	"fmt"
	"math"
	"strings"
	"time"
)

// Fields the member's own addon reports, which travel together with dataTime.
var AddonFields = []string{"spec", "spec2", "professions", "dataTime", "addonVersion"}

// Fields read from the guild roster.
var RosterFields = []string{
	"rank", "rankIndex", "level", "class", "classFile", "zone", "note",
	"online", "inGuild", "leftTime", "guid",
}

// Fields never stored or shared: officer notes are only visible to officers
// in game, and sending them to the server would show them to everyone.
var PrivateFields = []string{"officerNote"}

// Limits that keep a bad or hostile upload from bloating the record.
const (
	MaxMembers     = 5000
	MaxBanks       = 50
	MaxStringBytes = 512
	MaxDepth       = 8
	FutureSlack    = 24 * time.Hour
)

// Guild is the merged record kept on the server.
type Guild struct {
	Name    string                    `json:"name"`
	Version int64                     `json:"version"`
	Updated int64                     `json:"updated"`
	Members map[string]map[string]any `json:"members"`
	Banks   map[string]map[string]any `json:"banks"`
	// When each member's roster fields were last read in game.
	RosterTimes map[string]int64 `json:"rosterTimes,omitempty"`
	Lottery     *Lottery         `json:"lottery,omitempty"`
}

// Upload is what the uploader sends: the guild's table from SavedVariables.
type Upload struct {
	RosterScanned float64                   `json:"rosterScanned"`
	Members       map[string]map[string]any `json:"members"`
	Banks         map[string]map[string]any `json:"banks"`
	Lottery       *LotteryUpload            `json:"lottery,omitempty"`
}

// Public is what members download.
type Public struct {
	Name    string                    `json:"name"`
	Version int64                     `json:"version"`
	Updated int64                     `json:"updated"`
	Members map[string]map[string]any `json:"members"`
	Banks   map[string]map[string]any `json:"banks"`
	Lottery *LotteryPublic            `json:"lottery,omitempty"`
}

// Result says what an upload changed.
type Result struct {
	MembersAdded   int  `json:"membersAdded"`
	MembersUpdated int  `json:"membersUpdated"`
	BanksUpdated   int  `json:"banksUpdated"`
	LotteryUpdated bool `json:"lotteryUpdated"`
}

func (r Result) Changed() bool {
	return r.MembersAdded+r.MembersUpdated+r.BanksUpdated > 0 || r.LotteryUpdated
}

func New(name string) *Guild {
	return &Guild{
		Name: name, Members: map[string]map[string]any{},
		Banks: map[string]map[string]any{}, RosterTimes: map[string]int64{},
	}
}

func (g *Guild) Public() Public {
	return Public{Name: g.Name, Version: g.Version, Updated: g.Updated, Members: g.Members, Banks: g.Banks,
		Lottery: g.Lottery.Public()}
}

// Validate rejects uploads that are too large or not shaped like addon data.
func (u *Upload) Validate() error {
	if len(u.Members) > MaxMembers {
		return fmt.Errorf("too many members (%d)", len(u.Members))
	}
	if len(u.Banks) > MaxBanks {
		return fmt.Errorf("too many banks (%d)", len(u.Banks))
	}
	for name, m := range u.Members {
		if err := checkName(name); err != nil {
			return err
		}
		if err := checkValue(m, 0); err != nil {
			return fmt.Errorf("member %q: %w", name, err)
		}
	}
	for key, b := range u.Banks {
		if err := checkName(key); err != nil {
			return err
		}
		if err := checkValue(b, 0); err != nil {
			return fmt.Errorf("bank %q: %w", key, err)
		}
	}
	if err := u.Lottery.validate(); err != nil {
		return fmt.Errorf("lottery: %w", err)
	}
	return nil
}

func checkName(s string) error {
	if s == "" || len(s) > 64 || strings.ContainsAny(s, "\x00\n\r") {
		return fmt.Errorf("bad name %q", s)
	}
	return nil
}

func checkValue(v any, depth int) error {
	if depth > MaxDepth {
		return errors.New("nested too deeply")
	}
	switch x := v.(type) {
	case string:
		if len(x) > MaxStringBytes {
			return errors.New("string too long")
		}
	case map[string]any:
		if len(x) > 2000 {
			return errors.New("table too large")
		}
		for k, item := range x {
			if len(k) > MaxStringBytes {
				return errors.New("key too long")
			}
			if err := checkValue(item, depth+1); err != nil {
				return err
			}
		}
	case []any:
		if len(x) > 2000 {
			return errors.New("list too large")
		}
		for _, item := range x {
			if err := checkValue(item, depth+1); err != nil {
				return err
			}
		}
	}
	return nil
}

func num(v any) float64 {
	switch x := v.(type) {
	case float64:
		if math.IsNaN(x) || math.IsInf(x, 0) {
			return 0
		}
		return x
	case int:
		return float64(x)
	case int64:
		return float64(x)
	}
	return 0
}

// findKey matches names the way the addon does: exact, then ignoring case.
func findKey[T any](m map[string]T, name string) (string, bool) {
	if _, ok := m[name]; ok {
		return name, true
	}
	lower := strings.ToLower(name)
	for k := range m {
		if strings.ToLower(k) == lower {
			return k, true
		}
	}
	return "", false
}

// Merge folds an upload into the guild. now is the server clock.
func (g *Guild) Merge(u *Upload, now time.Time) Result {
	var res Result
	limit := float64(now.Add(FutureSlack).Unix())
	rosterTime := num(u.RosterScanned)
	if rosterTime > limit {
		rosterTime = 0 // a clock far in the future can't win forever
	}
	if g.Members == nil {
		g.Members = map[string]map[string]any{}
	}
	if g.Banks == nil {
		g.Banks = map[string]map[string]any{}
	}
	if g.RosterTimes == nil {
		g.RosterTimes = map[string]int64{}
	}

	for name, in := range u.Members {
		in = clean(in)
		if num(in["dataTime"]) > limit {
			for _, f := range AddonFields {
				delete(in, f)
			}
		}
		key, exists := findKey(g.Members, name)
		if !exists {
			if len(g.Members) >= MaxMembers {
				continue
			}
			in["name"] = name
			g.Members[name] = in
			if in["rank"] != nil {
				g.RosterTimes[name] = int64(rosterTime)
			}
			res.MembersAdded++
			continue
		}
		cur := g.Members[key]
		if mergeMember(cur, in, rosterTime, g.RosterTimes, key) {
			res.MembersUpdated++
		}
	}

	for key, in := range u.Banks {
		t := num(in["time"])
		if t <= 0 || t > limit {
			continue
		}
		k, exists := findKey(g.Banks, key)
		if exists && num(g.Banks[k]["time"]) >= t {
			continue
		}
		if !exists {
			if len(g.Banks) >= MaxBanks {
				continue
			}
			k = key
		}
		delete(in, "receivedFrom")
		g.Banks[k] = in
		res.BanksUpdated++
	}

	res.LotteryUpdated = g.mergeLottery(u.Lottery, now)

	if res.Changed() {
		g.bump(now)
	}
	return res
}

func clean(m map[string]any) map[string]any {
	out := make(map[string]any, len(m))
	for k, v := range m {
		out[k] = v
	}
	for _, f := range PrivateFields {
		delete(out, f)
	}
	return out
}

func mergeMember(cur, in map[string]any, rosterTime float64, times map[string]int64, key string) bool {
	changed := false
	set := func(f string, v any) {
		if !equal(cur[f], v) {
			changed = true
		}
		if v == nil {
			delete(cur, f)
		} else {
			cur[f] = v
		}
	}

	if num(in["dataTime"]) > num(cur["dataTime"]) {
		for _, f := range AddonFields {
			set(f, in[f])
		}
	}
	if in["rank"] != nil && int64(rosterTime) > times[key] {
		for _, f := range RosterFields {
			set(f, in[f])
		}
		times[key] = int64(rosterTime)
	}
	// Race is never wrong once known; take it when we don't have it yet, or
	// along with fresher addon data (the member's own client reported it).
	if in["race"] != nil && (cur["race"] == nil || num(in["dataTime"]) >= num(cur["dataTime"]) && num(in["dataTime"]) > 0) {
		set("race", in["race"])
		if in["raceFile"] != nil {
			set("raceFile", in["raceFile"])
		}
	}
	if num(in["lastSeen"]) > num(cur["lastSeen"]) {
		set("lastSeen", in["lastSeen"])
	}
	// Fill anything else we have never seen for this member.
	for f, v := range in {
		if _, ok := cur[f]; !ok && v != nil && !isTracked(f) {
			set(f, v)
		}
	}
	return changed
}

func isTracked(f string) bool {
	for _, list := range [][]string{AddonFields, RosterFields, PrivateFields} {
		for _, x := range list {
			if x == f {
				return true
			}
		}
	}
	return f == "race" || f == "raceFile" || f == "lastSeen" || f == "name"
}

func equal(a, b any) bool {
	return fmt.Sprintf("%#v", a) == fmt.Sprintf("%#v", b)
}
