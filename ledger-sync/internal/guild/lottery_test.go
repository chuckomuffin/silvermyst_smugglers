package guild

import (
	"testing"
	"time"
)

func rules(t *testing.T) Rules {
	r := DefaultRules()
	if err := r.Prepare(); err != nil {
		t.Fatal(err)
	}
	return r
}

func pacific(t *testing.T, s string) time.Time {
	loc, _ := time.LoadLocation("America/Los_Angeles")
	v, err := time.ParseInLocation("2006-01-02 15:04", s, loc)
	if err != nil {
		t.Fatal(err)
	}
	return v
}

func TestWeekBoundaries(t *testing.T) {
	r := rules(t)
	// Wednesday 2 Dec 2026: the week closes Sunday 6 Dec at 9 PM Pacific.
	c := r.NextClose(pacific(t, "2026-12-02 10:00"))
	if !c.Equal(pacific(t, "2026-12-06 21:00")) || r.WeekID(c) != "2026-12-06" {
		t.Errorf("next close %v", c)
	}
	// Exactly at the close, the next week has begun.
	if c2 := r.NextClose(c); !c2.Equal(pacific(t, "2026-12-13 21:00")) {
		t.Errorf("close after close %v", c2)
	}
	if l := r.LastClose(pacific(t, "2026-12-06 20:59")); !l.Equal(pacific(t, "2026-11-29 21:00")) {
		t.Errorf("last close %v", l)
	}
	// Across the March DST change the close stays at 9 PM local time.
	if c := r.NextClose(pacific(t, "2027-03-10 12:00")); c.In(c.Location()).Hour() != 21 || r.WeekID(c) != "2027-03-14" {
		t.Errorf("DST close %v", c)
	}
	bad := DefaultRules()
	bad.Weekday = "Caturday"
	if bad.Prepare() == nil {
		t.Error("bad weekday accepted")
	}
}

func TestDepositSightingsMerge(t *testing.T) {
	// The log says "2 hours ago" at 10:30 and "1 hour ago" at 11:15.
	base := int64(1_800_000_000)
	a := Deposit{Name: "Bonky", Amount: 50000, Lo: base - 3*3600, Hi: base - 2*3600}
	b := Deposit{Name: "bonky", Amount: 50000, Lo: base - 2*3600 - 600, Hi: base - 3600 - 600}
	known, changed := mergeDeposits(nil, []Deposit{a}, base)
	if !changed || len(known) != 1 {
		t.Fatalf("first: %v", known)
	}
	known, changed = mergeDeposits(known, []Deposit{b}, base)
	if !changed || len(known) != 1 || known[0].Lo != b.Lo || known[0].Hi != a.Hi {
		t.Errorf("sightings of one deposit did not narrow into one: %v", known)
	}
	// Each upload lists distinct deposits (the addon merges its own sightings
	// the same way), so re-sending one, or the merged list, changes nothing.
	again := append([]Deposit(nil), known...)
	if _, changed = mergeDeposits(known, again, base); changed {
		t.Error("re-sending the merged list changed something")
	}
	if _, changed = mergeDeposits(known, []Deposit{a}, base); changed {
		t.Error("re-sending an older sighting changed something")
	}
	// Two equal deposits in the same hour, both in one log scan, stay two.
	known, _ = mergeDeposits(known, []Deposit{a, a}, base)
	if len(known) != 2 {
		t.Errorf("two equal deposits: %d", len(known))
	}
	// Different amount or a far-away time is a different deposit.
	known, _ = mergeDeposits(known, []Deposit{{Name: "Bonky", Amount: 1, Lo: a.Lo, Hi: a.Hi},
		{Name: "Bonky", Amount: 50000, Lo: base - 30*3600, Hi: base - 29*3600}}, base)
	if len(known) != 4 {
		t.Errorf("distinct deposits: %d", len(known))
	}
	// Far-future times are ignored.
	known, _ = mergeDeposits(known, []Deposit{{Name: "X", Amount: 1, Lo: base + 10, Hi: base + 20}}, base)
	if len(known) != 4 {
		t.Error("future deposit stored")
	}
}

func dep(name string, gold int64, at time.Time) Deposit {
	return Deposit{Name: name, Amount: gold * 10000, Lo: at.Unix() - 3600, Hi: at.Unix()}
}

func TestWeeklyDraw(t *testing.T) {
	r := rules(t)
	g := New("Silvermyst Smugglers")
	start := pacific(t, "2026-11-30 12:00") // Monday
	g.RunLottery(r, start)
	if g.Lottery.Current.Week != "2026-12-06" || len(g.Lottery.Draws) != 0 {
		t.Fatalf("current %+v draws %v", g.Lottery.Current, g.Lottery.Draws)
	}
	v := g.Version
	res := g.Merge(&Upload{Lottery: &LotteryUpload{Deposits: []Deposit{
		dep("Brother Bonky", 100, pacific(t, "2026-12-01 18:00")),
		dep("Lil Glen", 20, pacific(t, "2026-12-03 18:00")),
		dep("Brother Bonky", 80, pacific(t, "2026-12-05 18:00")),
		dep("Orsten", 7, pacific(t, "2026-12-06 23:00")), // next week
	}}}, pacific(t, "2026-12-07 00:00"))
	if !res.LotteryUpdated || g.Version != v+1 {
		t.Fatalf("deposit upload: %+v", res)
	}

	// Before the week closes and settles, no draw.
	g.RunLottery(r, pacific(t, "2026-12-06 21:30"))
	if len(g.Lottery.Draws) != 0 {
		t.Fatal("drew before the settle delay")
	}
	Pick = func(n int) int { return n - 1 }
	defer func() { Pick = func(n int) int { return 0 } }()
	g.RunLottery(r, pacific(t, "2026-12-06 22:01"))
	if len(g.Lottery.Draws) != 1 {
		t.Fatalf("draws %v", g.Lottery.Draws)
	}
	d := g.Lottery.Draws[0]
	if d.Week != "2026-12-06" || d.Deposited != 200*10000 || d.Prize != 10*10000 {
		t.Errorf("draw totals: %+v", d)
	}
	if len(d.Entries) != 2 || d.Entries[0] != "Brother Bonky" || d.Entries[1] != "Lil Glen" || d.Winner != "Lil Glen" {
		t.Errorf("one entry per character: %+v", d)
	}
	if c := g.Lottery.Current; c.Week != "2026-12-13" || c.Deposited != 7*10000 || len(c.Entries) != 1 {
		t.Errorf("next week: %+v", c)
	}
	// Drawing again does nothing.
	v = g.Version
	if g.RunLottery(r, pacific(t, "2026-12-06 22:02")) || g.Version != v {
		t.Error("second tick changed the record")
	}

	// The Banker sets themself, then reports the prize paid.
	g.Merge(&Upload{Lottery: &LotteryUpload{
		Banker: &Banker{Name: "Orsten", Time: pacific(t, "2026-12-07 08:00").Unix()},
		Paid:   map[string]PaidMark{"2026-12-06": {Winner: "Lil Glen", Amount: 100000, By: "Orsten", Time: pacific(t, "2026-12-07 09:00").Unix()}},
	}}, pacific(t, "2026-12-07 10:00"))
	if g.Lottery.Draws[0].Paid == 0 || g.Lottery.Banker.Name != "Orsten" {
		t.Errorf("paid/banker: %+v %+v", g.Lottery.Draws[0], g.Lottery.Banker)
	}
	// A paid mark for the wrong winner is ignored; an older banker setting loses.
	g.Merge(&Upload{Lottery: &LotteryUpload{Banker: &Banker{Name: "Lil Glen", Time: 1}}}, pacific(t, "2026-12-07 10:00"))
	if g.Lottery.Banker.Name != "Orsten" {
		t.Error("older banker setting won")
	}
	pub := g.Public()
	if pub.Lottery == nil || len(pub.Lottery.Draws) != 1 || pub.Lottery.Current == nil {
		t.Errorf("public lottery: %+v", pub.Lottery)
	}
}

func TestNoRepeatWinners(t *testing.T) {
	r := rules(t)
	r.RepeatWinners = false
	g := New("G")
	g.RunLottery(r, pacific(t, "2026-11-30 12:00"))
	Pick = func(n int) int { return 0 }
	week := func(day string) {
		g.Merge(&Upload{Lottery: &LotteryUpload{Deposits: []Deposit{
			dep("Aria", 10, pacific(t, day+" 10:00")), dep("Bram", 10, pacific(t, day+" 11:00")),
		}}}, pacific(t, day+" 12:00"))
	}
	week("2026-12-02")
	g.RunLottery(r, pacific(t, "2026-12-06 23:00"))
	week("2026-12-09")
	g.RunLottery(r, pacific(t, "2026-12-13 23:00"))
	if len(g.Lottery.Draws) != 2 || g.Lottery.Draws[0].Winner != "Aria" || g.Lottery.Draws[1].Winner != "Bram" {
		t.Errorf("draws: %+v", g.Lottery.Draws)
	}
}

func TestEmptyWeekAndCatchUp(t *testing.T) {
	r := rules(t)
	g := New("G")
	g.RunLottery(r, pacific(t, "2026-11-30 12:00"))
	// The server was off for two weeks.
	g.RunLottery(r, pacific(t, "2026-12-15 12:00"))
	if len(g.Lottery.Draws) != 2 || g.Lottery.Draws[0].Week != "2026-12-06" || g.Lottery.Draws[1].Winner != "" {
		t.Errorf("catch-up draws: %+v", g.Lottery.Draws)
	}
}

func TestBadLotteryUpload(t *testing.T) {
	for _, d := range []Deposit{
		{Name: "", Amount: 1, Lo: 10, Hi: 20},
		{Name: "A", Amount: -5, Lo: 10, Hi: 20},
		{Name: "A", Amount: 5, Lo: 10, Hi: 10 + 5*3600},
	} {
		u := Upload{Lottery: &LotteryUpload{Deposits: []Deposit{d}}}
		if u.Validate() == nil {
			t.Errorf("accepted %+v", d)
		}
	}
}
