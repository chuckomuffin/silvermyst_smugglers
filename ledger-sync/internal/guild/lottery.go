package guild

// The weekly guild bank lottery.
//
// Members' addons read the guild bank money log whenever they open the
// vault, and also note their own deposits as they make them. The log only
// says how many hours ago something happened, so each sighting is a time
// window: the deposit happened somewhere between Lo and Hi. Sightings of the
// same deposit from different members are folded into one by matching name
// and amount with overlapping windows, which narrows the window each time.
//
// Once a week (by default Sunday 9 PM Pacific) the week closes. After a
// settle delay, so the last uploads can still arrive, the server draws: every
// character who deposited that week has one entry, the winner is picked at
// random, and the prize is a share (5% by default) of everything deposited.
// The Guild Banker's addon then pays the winner and reports it paid.

import (
	"crypto/rand"
	"errors"
	"fmt"
	"math/big"
	"sort"
	"strconv"
	"strings"
	"time"
)

// Limits for lottery data in one upload and in the stored record.
const (
	MaxDeposits      = 5000
	MaxDepositWindow = 3 * 3600          // seconds; the money log is accurate to the hour
	MaxDepositCopper = 1_000_000 * 10000 // a million gold
	KeepDeposits     = 35 * 24 * time.Hour
	KeepDraws        = 26
	// Weeks that closed while the server was down are still drawn, this far back.
	CatchUpWeeks = 4
)

// Rules are the server's lottery settings (LEDGER_LOTTERY_* variables).
type Rules struct {
	Enabled       bool    `json:"enabled"`
	Percent       float64 `json:"percent"`
	Weekday       string  `json:"weekday"`
	Time          string  `json:"time"`
	TZ            string  `json:"tz"`
	RepeatWinners bool    `json:"repeatWinners"`
	SettleMinutes int     `json:"settleMinutes"`

	day  time.Weekday
	hour int
	min  int
	loc  *time.Location
}

// DefaultRules: 5% of the week's deposits, drawn after the week closes on
// Sunday at 9 PM Pacific, repeat winners allowed.
func DefaultRules() Rules {
	return Rules{Enabled: true, Percent: 5, Weekday: "Sunday", Time: "21:00",
		TZ: "America/Los_Angeles", RepeatWinners: true, SettleMinutes: 60}
}

// Prepare checks the settings and resolves the weekday, time and time zone.
func (r *Rules) Prepare() error {
	if r.Percent <= 0 || r.Percent > 100 {
		return fmt.Errorf("lottery percent must be above 0 and at most 100, not %v", r.Percent)
	}
	found := false
	for d := time.Sunday; d <= time.Saturday; d++ {
		if strings.EqualFold(d.String(), r.Weekday) || strings.EqualFold(d.String()[:3], r.Weekday) {
			r.day, r.Weekday, found = d, d.String(), true
		}
	}
	if !found {
		return fmt.Errorf("lottery day %q is not a weekday name", r.Weekday)
	}
	h, m, ok := strings.Cut(r.Time, ":")
	hour, err1 := strconv.Atoi(h)
	min, err2 := strconv.Atoi(m)
	if !ok || err1 != nil || err2 != nil || hour < 0 || hour > 23 || min < 0 || min > 59 {
		return fmt.Errorf("lottery time %q must be HH:MM, 24-hour", r.Time)
	}
	r.hour, r.min = hour, min
	r.Time = fmt.Sprintf("%02d:%02d", hour, min)
	loc, err := time.LoadLocation(r.TZ)
	if err != nil {
		return fmt.Errorf("lottery time zone %q: %w", r.TZ, err)
	}
	r.loc = loc
	if r.SettleMinutes < 0 || r.SettleMinutes > 24*60 {
		return errors.New("lottery settle delay must be between 0 and 1440 minutes")
	}
	return nil
}

// NextClose is the first weekly close strictly after t.
func (r *Rules) NextClose(t time.Time) time.Time {
	lt := t.In(r.loc)
	c := time.Date(lt.Year(), lt.Month(), lt.Day(), r.hour, r.min, 0, 0, r.loc)
	for c.Weekday() != r.day || !c.After(t) {
		c = c.AddDate(0, 0, 1)
	}
	return c
}

// LastClose is the latest weekly close at or before t.
func (r *Rules) LastClose(t time.Time) time.Time {
	return r.NextClose(t).AddDate(0, 0, -7)
}

// WeekID names the week that closes at c, by its closing date in the
// lottery's time zone, such as "2026-12-06".
func (r *Rules) WeekID(c time.Time) string { return c.In(r.loc).Format("2006-01-02") }

// Deposit is one gold deposit into the guild bank, known to have happened
// between Lo and Hi (Unix seconds). Amount is in copper.
type Deposit struct {
	Name   string `json:"name"`
	Amount int64  `json:"amount"`
	Lo     int64  `json:"lo"`
	Hi     int64  `json:"hi"`
}

// When is the best guess for the deposit's time: the middle of its window.
func (d Deposit) When() int64 { return d.Lo + (d.Hi-d.Lo)/2 }

// Draw is one week's result.
type Draw struct {
	Week      string   `json:"week"`
	Start     int64    `json:"start"`
	End       int64    `json:"end"`
	Deposited int64    `json:"deposited"`
	Percent   float64  `json:"percent"`
	Prize     int64    `json:"prize"`
	Entries   []string `json:"entries"`
	Winner    string   `json:"winner,omitempty"`
	Drawn     int64    `json:"drawn"`
	Paid      int64    `json:"paid,omitempty"`
	PaidBy    string   `json:"paidBy,omitempty"`
}

// Week is the running total for the week that is still open.
type Week struct {
	Week      string   `json:"week"`
	Start     int64    `json:"start"`
	End       int64    `json:"end"`
	DrawAt    int64    `json:"drawAt"`
	Deposited int64    `json:"deposited"`
	Prize     int64    `json:"prize"`
	Entries   []string `json:"entries"`
}

// Banker is the officer character who pays winners. Set in game with /sml
// banker; the newest setting wins.
type Banker struct {
	Name string `json:"name"`
	Time int64  `json:"time"`
	By   string `json:"by,omitempty"`
}

// PaidMark is the Banker's addon reporting that a week's prize was sent.
type PaidMark struct {
	Winner string `json:"winner"`
	Amount int64  `json:"amount"`
	By     string `json:"by"`
	Time   int64  `json:"time"`
}

// Lottery is the lottery part of a guild's record.
type Lottery struct {
	Started  int64     `json:"started"`
	Rules    *Rules    `json:"rules,omitempty"`
	Deposits []Deposit `json:"deposits"`
	Draws    []Draw    `json:"draws"`
	Current  *Week     `json:"current,omitempty"`
	Banker   *Banker   `json:"banker,omitempty"`
}

// LotteryUpload is the lottery table from a member's SavedVariables.
type LotteryUpload struct {
	Deposits []Deposit           `json:"deposits"`
	Banker   *Banker             `json:"banker"`
	Paid     map[string]PaidMark `json:"paid"`
}

// LotteryPublic is what members download: everything but the raw deposits.
type LotteryPublic struct {
	Rules   *Rules  `json:"rules,omitempty"`
	Current *Week   `json:"current,omitempty"`
	Draws   []Draw  `json:"draws"`
	Banker  *Banker `json:"banker,omitempty"`
}

func (l *Lottery) Public() *LotteryPublic {
	if l == nil || l.Rules == nil {
		return nil
	}
	draws := l.Draws
	if draws == nil {
		draws = []Draw{}
	}
	return &LotteryPublic{Rules: l.Rules, Current: l.Current, Draws: draws, Banker: l.Banker}
}

func (u *LotteryUpload) validate() error {
	if u == nil {
		return nil
	}
	if len(u.Deposits) > MaxDeposits {
		return fmt.Errorf("too many deposits (%d)", len(u.Deposits))
	}
	for _, d := range u.Deposits {
		if err := checkName(d.Name); err != nil {
			return fmt.Errorf("deposit: %w", err)
		}
		if d.Amount <= 0 || d.Amount > MaxDepositCopper || d.Lo <= 0 || d.Hi < d.Lo || d.Hi-d.Lo > MaxDepositWindow {
			return fmt.Errorf("deposit by %q is not shaped like a money log entry", d.Name)
		}
	}
	if u.Banker != nil && u.Banker.Name != "" {
		if err := checkName(u.Banker.Name); err != nil {
			return fmt.Errorf("banker: %w", err)
		}
	}
	if len(u.Paid) > 100 {
		return errors.New("too many paid marks")
	}
	for week, p := range u.Paid {
		if len(week) > 16 || checkName(p.Winner) != nil || len(p.By) > 64 {
			return fmt.Errorf("paid mark %q is not valid", week)
		}
	}
	return nil
}

func overlap(a, b Deposit) int64 {
	lo, hi := max(a.Lo, b.Lo), min(a.Hi, b.Hi)
	return hi - lo
}

// mergeDeposits folds one member's sightings into the known deposits. A
// sighting matches a known deposit with the same name and amount whose time
// window overlaps; each known deposit can match only one sighting from the
// same upload, so two equal deposits in the same hour stay two. A match
// narrows the window, anything unmatched is a new deposit. Merging the same
// sightings again changes nothing.
func mergeDeposits(known []Deposit, in []Deposit, limit int64) ([]Deposit, bool) {
	changed := false
	used := make([]bool, len(known))
	// Narrowest windows first: exact sightings pin down which deposit is which.
	in = append([]Deposit(nil), in...)
	sort.SliceStable(in, func(i, j int) bool { return in[i].Hi-in[i].Lo < in[j].Hi-in[j].Lo })
	for _, d := range in {
		if d.Hi > limit {
			continue
		}
		best, bestOverlap := -1, int64(-1)
		for i, k := range known {
			if i >= len(used) || used[i] || k.Amount != d.Amount || !strings.EqualFold(k.Name, d.Name) {
				continue
			}
			if o := overlap(k, d); o >= 0 && o > bestOverlap {
				best, bestOverlap = i, o
			}
		}
		if best >= 0 {
			used[best] = true
			k := &known[best]
			lo, hi := max(k.Lo, d.Lo), min(k.Hi, d.Hi)
			if lo != k.Lo || hi != k.Hi {
				k.Lo, k.Hi = lo, hi
				changed = true
			}
			continue
		}
		if len(known) >= MaxDeposits {
			continue
		}
		known = append(known, d)
		used = append(used, true)
		changed = true
	}
	return known, changed
}

// mergeLottery folds an upload's lottery table in. It reports whether
// anything changed.
func (g *Guild) mergeLottery(u *LotteryUpload, now time.Time) bool {
	if u == nil {
		return false
	}
	if g.Lottery == nil {
		g.Lottery = &Lottery{}
	}
	l := g.Lottery
	limit := now.Add(FutureSlack).Unix()
	var changed bool
	l.Deposits, changed = mergeDeposits(l.Deposits, u.Deposits, limit)

	if b := u.Banker; b != nil && b.Time > 0 && b.Time <= limit && (l.Banker == nil || b.Time > l.Banker.Time) {
		l.Banker = &Banker{Name: b.Name, Time: b.Time, By: b.By}
		changed = true
	}
	for week, p := range u.Paid {
		for i := range l.Draws {
			d := &l.Draws[i]
			if d.Week == week && d.Paid == 0 && d.Winner != "" && strings.EqualFold(d.Winner, p.Winner) {
				d.Paid = p.Time
				if d.Paid <= 0 || d.Paid > limit {
					d.Paid = now.Unix()
				}
				d.PaidBy = p.By
				changed = true
			}
		}
	}
	if changed && l.Rules != nil && l.Rules.loc != nil {
		l.Current = l.summarize(now)
	}
	return changed
}

// window returns the deposits in [start, end), the unique depositors in the
// order of their first deposit, and the total.
func (l *Lottery) window(start, end int64) (names []string, total int64) {
	var in []Deposit
	for _, d := range l.Deposits {
		if w := d.When(); w >= start && w < end {
			in = append(in, d)
		}
	}
	sort.SliceStable(in, func(i, j int) bool { return in[i].When() < in[j].When() })
	seen := map[string]bool{}
	for _, d := range in {
		total += d.Amount
		key := strings.ToLower(d.Name)
		if !seen[key] {
			seen[key] = true
			names = append(names, d.Name)
		}
	}
	return names, total
}

func (l *Lottery) prize(total int64) int64 {
	return int64(float64(total) * l.Rules.Percent / 100)
}

func (l *Lottery) summarize(now time.Time) *Week {
	r := l.Rules
	end := r.NextClose(now)
	start := end.AddDate(0, 0, -7)
	names, total := l.window(start.Unix(), end.Unix())
	if names == nil {
		names = []string{}
	}
	return &Week{
		Week: r.WeekID(end), Start: start.Unix(), End: end.Unix(),
		DrawAt:    end.Add(time.Duration(r.SettleMinutes) * time.Minute).Unix(),
		Deposited: total, Prize: l.prize(total), Entries: names,
	}
}

func (l *Lottery) hasDraw(week string) bool {
	for _, d := range l.Draws {
		if d.Week == week {
			return true
		}
	}
	return false
}

// Pick chooses a winner. Tests replace it to get a known result.
var Pick = func(n int) int {
	v, err := rand.Int(rand.Reader, big.NewInt(int64(n)))
	if err != nil {
		panic(err)
	}
	return int(v.Int64())
}

func (l *Lottery) draw(r *Rules, end time.Time, now time.Time) Draw {
	start := end.AddDate(0, 0, -7)
	names, total := l.window(start.Unix(), end.Unix())
	d := Draw{
		Week: r.WeekID(end), Start: start.Unix(), End: end.Unix(), Deposited: total,
		Percent: r.Percent, Prize: l.prize(total), Entries: names, Drawn: now.Unix(),
	}
	if d.Entries == nil {
		d.Entries = []string{}
	}
	pool := names
	if !r.RepeatWinners && len(l.Draws) > 0 && len(names) > 1 {
		last := l.Draws[len(l.Draws)-1].Winner
		pool = nil
		for _, n := range names {
			if !strings.EqualFold(n, last) {
				pool = append(pool, n)
			}
		}
	}
	if len(pool) > 0 && d.Prize > 0 {
		d.Winner = pool[Pick(len(pool))]
	}
	return d
}

// RunLottery brings the lottery up to date at time now: it records the
// rules, draws any week that has closed and settled, refreshes the running
// total and forgets old deposits. It reports whether the record changed.
func (g *Guild) RunLottery(r Rules, now time.Time) bool {
	if !r.Enabled {
		if g.Lottery != nil && g.Lottery.Rules != nil && g.Lottery.Rules.Enabled {
			g.Lottery.Rules.Enabled = false
			g.Lottery.Current = nil
			g.bump(now)
			return true
		}
		return false
	}
	if g.Lottery == nil {
		g.Lottery = &Lottery{}
	}
	l := g.Lottery
	changed := false
	if l.Started == 0 {
		l.Started = now.Unix()
		changed = true
	}
	if l.Rules == nil || !sameRules(*l.Rules, r) {
		changed = true
	}
	rc := r
	l.Rules = &rc

	settle := time.Duration(r.SettleMinutes) * time.Minute
	last := r.LastClose(now.Add(-settle))
	var due []time.Time
	for c, i := last, 0; i < CatchUpWeeks && c.Unix() > l.Started; c, i = c.AddDate(0, 0, -7), i+1 {
		if !l.hasDraw(r.WeekID(c)) {
			due = append([]time.Time{c}, due...)
		}
	}
	for _, c := range due {
		l.Draws = append(l.Draws, l.draw(&rc, c, now))
		changed = true
	}
	if len(l.Draws) > KeepDraws {
		l.Draws = append([]Draw(nil), l.Draws[len(l.Draws)-KeepDraws:]...)
	}

	cutoff := now.Add(-KeepDeposits).Unix()
	kept := l.Deposits[:0]
	for _, d := range l.Deposits {
		if d.Hi >= cutoff {
			kept = append(kept, d)
		}
	}
	if len(kept) != len(l.Deposits) {
		changed = true
	}
	l.Deposits = kept

	cur := l.summarize(now)
	if l.Current == nil || !sameWeek(*l.Current, *cur) {
		changed = true
	}
	l.Current = cur
	if changed {
		g.bump(now)
	}
	return changed
}

func (g *Guild) bump(now time.Time) {
	g.Version++
	g.Updated = now.Unix()
}

func sameRules(a, b Rules) bool {
	return a.Enabled == b.Enabled && a.Percent == b.Percent && a.Weekday == b.Weekday &&
		a.Time == b.Time && a.TZ == b.TZ && a.RepeatWinners == b.RepeatWinners && a.SettleMinutes == b.SettleMinutes
}

func sameWeek(a, b Week) bool {
	return a.Week == b.Week && a.Start == b.Start && a.End == b.End && a.DrawAt == b.DrawAt &&
		a.Deposited == b.Deposited && a.Prize == b.Prize && strings.Join(a.Entries, "\x00") == strings.Join(b.Entries, "\x00")
}

// RestoreRules resolves the stored rules after loading the record from disk,
// so merges can refresh the running total before the next lottery tick.
func (l *Lottery) RestoreRules() {
	if l != nil && l.Rules != nil && l.Rules.loc == nil {
		if err := l.Rules.Prepare(); err != nil {
			l.Rules.loc = nil
		}
	}
}
