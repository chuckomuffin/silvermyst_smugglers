package main

import "testing"

func TestLotteryRulesFromEnv(t *testing.T) {
	env := func(m map[string]string) func(string) string { return func(k string) string { return m[k] } }
	r, err := lotteryRules(env(nil))
	if err != nil || !r.Enabled || r.Percent != 5 || r.Weekday != "Sunday" || r.Time != "21:00" || !r.RepeatWinners {
		t.Fatalf("defaults: %+v %v", r, err)
	}
	r, err = lotteryRules(env(map[string]string{
		"LEDGER_LOTTERY_PERCENT": "10%", "LEDGER_LOTTERY_DAY": "sat", "LEDGER_LOTTERY_TIME": "8:30",
		"LEDGER_LOTTERY_TZ": "America/New_York", "LEDGER_LOTTERY_REPEAT_WINNERS": "0",
	}))
	if err != nil || r.Percent != 10 || r.Weekday != "Saturday" || r.Time != "08:30" || r.RepeatWinners {
		t.Fatalf("custom: %+v %v", r, err)
	}
	for _, bad := range []map[string]string{
		{"LEDGER_LOTTERY_PERCENT": "0"}, {"LEDGER_LOTTERY_TIME": "25:00"},
		{"LEDGER_LOTTERY_TZ": "Mars/Olympus"}, {"LEDGER_LOTTERY": "maybe"},
	} {
		if _, err := lotteryRules(env(bad)); err == nil {
			t.Errorf("accepted %v", bad)
		}
	}
}
