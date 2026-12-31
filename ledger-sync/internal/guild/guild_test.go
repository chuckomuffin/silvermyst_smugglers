package guild

import (
	"testing"
	"time"
)

var now = time.Unix(1800001000, 0)

func member(fields map[string]any) map[string]any { return fields }

func TestMergeNewerWins(t *testing.T) {
	g := New("Silvermyst Smugglers")
	res := g.Merge(&Upload{RosterScanned: 100, Members: map[string]map[string]any{
		"Bonky": member(map[string]any{"rank": "Deckhand", "level": 30.0, "dataTime": 50.0,
			"spec": map[string]any{"name": "Holy"}, "officerNote": "secret"}),
	}}, now)
	if res.MembersAdded != 1 || g.Version != 1 {
		t.Fatalf("first upload: %+v v%d", res, g.Version)
	}
	if _, ok := g.Members["Bonky"]["officerNote"]; ok {
		t.Error("officer note was stored")
	}

	// Older roster scan and older addon data: nothing changes.
	res = g.Merge(&Upload{RosterScanned: 90, Members: map[string]map[string]any{
		"Bonky": member(map[string]any{"rank": "Corsair", "level": 20.0, "dataTime": 40.0,
			"spec": map[string]any{"name": "Protection"}}),
	}}, now)
	if res.Changed() || g.Members["Bonky"]["rank"] != "Deckhand" || g.Version != 1 {
		t.Errorf("older upload changed data: %+v %v", res, g.Members["Bonky"])
	}

	// Newer roster, older addon data: rank moves, spec stays.
	g.Merge(&Upload{RosterScanned: 200, Members: map[string]map[string]any{
		"bonky": member(map[string]any{"rank": "Corsair", "level": 36.0, "dataTime": 40.0,
			"spec": map[string]any{"name": "Protection"}}),
	}}, now)
	b := g.Members["Bonky"]
	if b["rank"] != "Corsair" || b["level"] != 36.0 {
		t.Errorf("roster fields: %v", b)
	}
	if b["spec"].(map[string]any)["name"] != "Holy" {
		t.Errorf("spec was overwritten by older addon data: %v", b["spec"])
	}
	if len(g.Members) != 1 {
		t.Errorf("name case made a duplicate: %v", g.Members)
	}

	// Newer addon data from someone with an old roster scan: spec moves.
	g.Merge(&Upload{RosterScanned: 10, Members: map[string]map[string]any{
		"Bonky": member(map[string]any{"rank": "Deckhand", "dataTime": 60.0,
			"spec": map[string]any{"name": "Retribution"}}),
	}}, now)
	if b["spec"].(map[string]any)["name"] != "Retribution" || b["rank"] != "Corsair" {
		t.Errorf("after newer addon data: %v", b)
	}

	// Re-sending the same data is a no-op.
	v := g.Version
	g.Merge(&Upload{RosterScanned: 10, Members: map[string]map[string]any{
		"Bonky": member(map[string]any{"rank": "Deckhand", "dataTime": 60.0,
			"spec": map[string]any{"name": "Retribution"}}),
	}}, now)
	if g.Version != v {
		t.Error("identical upload bumped the version")
	}
}

func TestMergeRejectsFutureTimes(t *testing.T) {
	g := New("G")
	g.Merge(&Upload{Members: map[string]map[string]any{
		"A": {"dataTime": 100.0, "spec": map[string]any{"name": "Holy"}},
	}}, now)
	far := float64(now.Add(48 * time.Hour).Unix())
	g.Merge(&Upload{Members: map[string]map[string]any{
		"A": {"dataTime": far, "spec": map[string]any{"name": "Shadow"}},
	}, Banks: map[string]map[string]any{"Guild Bank": {"time": far}}}, now)
	if g.Members["A"]["spec"].(map[string]any)["name"] != "Holy" {
		t.Error("a far-future dataTime won")
	}
	if len(g.Banks) != 0 {
		t.Error("a far-future bank snapshot was stored")
	}
}

func TestMergeBanks(t *testing.T) {
	g := New("G")
	g.Merge(&Upload{Banks: map[string]map[string]any{"Guild Bank": {"time": 100.0, "money": 5.0}}}, now)
	g.Merge(&Upload{Banks: map[string]map[string]any{"Guild Bank": {"time": 90.0, "money": 1.0}}}, now)
	if g.Banks["Guild Bank"]["money"] != 5.0 {
		t.Error("older bank snapshot replaced a newer one")
	}
	g.Merge(&Upload{Banks: map[string]map[string]any{"Guild Bank": {"time": 110.0, "money": 9.0}}}, now)
	if g.Banks["Guild Bank"]["money"] != 9.0 {
		t.Error("newer bank snapshot was ignored")
	}
}

func TestValidate(t *testing.T) {
	long := make([]byte, MaxStringBytes+1)
	for i := range long {
		long[i] = 'x'
	}
	bad := []Upload{
		{Members: map[string]map[string]any{"": {}}},
		{Members: map[string]map[string]any{"A": {"note": string(long)}}},
	}
	for i, u := range bad {
		if err := u.Validate(); err == nil {
			t.Errorf("case %d: expected an error", i)
		}
	}
	ok := Upload{Members: map[string]map[string]any{"Brother Bonky": {"level": 36.0}}}
	if err := ok.Validate(); err != nil {
		t.Error(err)
	}
}
