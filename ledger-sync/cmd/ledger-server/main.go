// ledger-server is the Silvermyst Ledger guild data API.
//
//	ledger-server [serve]            run the API (default)
//	ledger-server add-guild <name>   register a guild and print its token
//	                                 (run again to replace a leaked token)
//	ledger-server list-guilds        list registered guilds
//	ledger-server healthcheck        exit 0 if the local server answers
//
// Settings come from the environment: LEDGER_ADDR (default ":8080"),
// LEDGER_DATA (default "./data"), LEDGER_TRUST_PROXY=1 to log and rate limit
// by X-Forwarded-For when running behind a reverse proxy.
//
// The weekly lottery (see internal/guild/lottery.go):
//
//	LEDGER_LOTTERY=0                    turn it off (on by default)
//	LEDGER_LOTTERY_PERCENT=5            prize, as a percent of the week's deposits
//	LEDGER_LOTTERY_DAY=Sunday           the week closes on this day...
//	LEDGER_LOTTERY_TIME=21:00           ...at this time (24-hour)...
//	LEDGER_LOTTERY_TZ=America/Los_Angeles  ...in this time zone
//	LEDGER_LOTTERY_SETTLE_MINUTES=60    wait this long after the close before drawing
//	LEDGER_LOTTERY_REPEAT_WINNERS=1     0: last week's winner can't win again in a row
package main

import (
	"context"
	"errors"
	"fmt"
	"log"
	"net/http"
	"os"
	"os/signal"
	"strconv"
	"strings"
	"syscall"
	"time"

	_ "time/tzdata" // the container image has no time zone files

	"github.com/chuckomuffin/silvermyst_smugglers/ledger-sync/internal/api"
	"github.com/chuckomuffin/silvermyst_smugglers/ledger-sync/internal/guild"
	"github.com/chuckomuffin/silvermyst_smugglers/ledger-sync/internal/store"
)

const (
	maxBody      = 8 << 20  // compressed request size
	maxBodyUnzip = 32 << 20 // after gzip
	failWindow   = time.Minute
	failsPerIP   = 20
)

func env(key, def string) string {
	if v := os.Getenv(key); v != "" {
		return v
	}
	return def
}

func main() {
	log.SetFlags(log.LstdFlags | log.LUTC)
	addr := env("LEDGER_ADDR", ":8080")
	dataDir := env("LEDGER_DATA", "./data")

	cmd := "serve"
	if len(os.Args) > 1 {
		cmd = os.Args[1]
	}
	switch cmd {
	case "serve":
		rules, err := lotteryRules(os.Getenv)
		if err != nil {
			log.Fatal(err)
		}
		st, err := store.Open(dataDir)
		if err != nil {
			log.Fatal(err)
		}
		go runLottery(st, rules)
		serve(addr, st)
	case "add-guild":
		if len(os.Args) < 3 {
			fmt.Fprintln(os.Stderr, `usage: ledger-server add-guild "Guild Name"`)
			os.Exit(2)
		}
		st, err := store.Open(dataDir)
		if err != nil {
			log.Fatal(err)
		}
		name := strings.Join(os.Args[2:], " ")
		token, rotated, err := st.AddGuild(name)
		if err != nil {
			log.Fatal(err)
		}
		if rotated {
			fmt.Printf("Replaced the token for %q. The old token no longer works.\n", name)
		} else {
			fmt.Printf("Registered %q.\n", name)
		}
		fmt.Printf("Guild token (shown once, share it only with guild members):\n\n  %s\n\n", token)
	case "list-guilds":
		st, err := store.Open(dataDir)
		if err != nil {
			log.Fatal(err)
		}
		for _, g := range st.Guilds() {
			fmt.Printf("%s\t%s\tcreated %s\n", g.ID, g.Name, time.Unix(g.Created, 0).UTC().Format(time.RFC3339))
		}
	case "healthcheck":
		port := addr
		if strings.HasPrefix(port, ":") {
			port = "127.0.0.1" + port
		}
		c := http.Client{Timeout: 3 * time.Second}
		resp, err := c.Get("http://" + port + "/healthz")
		if err != nil || resp.StatusCode != 200 {
			os.Exit(1)
		}
	default:
		fmt.Fprintf(os.Stderr, "unknown command %q (serve, add-guild, list-guilds, healthcheck)\n", cmd)
		os.Exit(2)
	}
}

// lotteryRules reads the LEDGER_LOTTERY_* settings.
func lotteryRules(getenv func(string) string) (guild.Rules, error) {
	r := guild.DefaultRules()
	flag := func(key string, dst *bool) error {
		switch strings.ToLower(getenv(key)) {
		case "":
		case "1", "true", "yes", "on":
			*dst = true
		case "0", "false", "no", "off":
			*dst = false
		default:
			return fmt.Errorf("%s must be 1 or 0", key)
		}
		return nil
	}
	if err := flag("LEDGER_LOTTERY", &r.Enabled); err != nil {
		return r, err
	}
	if err := flag("LEDGER_LOTTERY_REPEAT_WINNERS", &r.RepeatWinners); err != nil {
		return r, err
	}
	if v := getenv("LEDGER_LOTTERY_PERCENT"); v != "" {
		p, err := strconv.ParseFloat(strings.TrimSuffix(v, "%"), 64)
		if err != nil {
			return r, fmt.Errorf("LEDGER_LOTTERY_PERCENT: %w", err)
		}
		r.Percent = p
	}
	if v := getenv("LEDGER_LOTTERY_SETTLE_MINUTES"); v != "" {
		m, err := strconv.Atoi(v)
		if err != nil {
			return r, fmt.Errorf("LEDGER_LOTTERY_SETTLE_MINUTES: %w", err)
		}
		r.SettleMinutes = m
	}
	if v := getenv("LEDGER_LOTTERY_DAY"); v != "" {
		r.Weekday = v
	}
	if v := getenv("LEDGER_LOTTERY_TIME"); v != "" {
		r.Time = v
	}
	if v := getenv("LEDGER_LOTTERY_TZ"); v != "" {
		r.TZ = v
	}
	if err := r.Prepare(); err != nil {
		return r, err
	}
	return r, nil
}

// runLottery checks every guild once a minute and draws weeks that closed.
func runLottery(st *store.Store, rules guild.Rules) {
	if rules.Enabled {
		log.Printf("Lottery: %g%% of each week's deposits, week closes %s %s %s, draw %d minutes later",
			rules.Percent, rules.Weekday, rules.Time, rules.TZ, rules.SettleMinutes)
	}
	for {
		for _, e := range st.Guilds() {
			err := st.Update(e, func(g *guild.Guild) (bool, error) {
				before := 0
				if g.Lottery != nil {
					before = len(g.Lottery.Draws)
				}
				changed := g.RunLottery(rules, time.Now())
				if g.Lottery != nil && len(g.Lottery.Draws) > before {
					for _, d := range g.Lottery.Draws[before:] {
						log.Printf("%s: lottery for week %s: %d entries, %d copper deposited, winner %q wins %d copper",
							e.Name, d.Week, len(d.Entries), d.Deposited, d.Winner, d.Prize)
					}
				}
				return changed, nil
			})
			if err != nil {
				log.Printf("lottery %s: %v", e.ID, err)
			}
		}
		time.Sleep(time.Minute)
	}
}

func serve(addr string, st *store.Store) {
	srv := &http.Server{
		Addr: addr, Handler: api.New(st, os.Getenv("LEDGER_TRUST_PROXY") == "1"),
		ReadHeaderTimeout: 10 * time.Second, ReadTimeout: 60 * time.Second,
		WriteTimeout: 60 * time.Second, IdleTimeout: 120 * time.Second,
	}
	go func() {
		stop := make(chan os.Signal, 1)
		signal.Notify(stop, syscall.SIGINT, syscall.SIGTERM)
		<-stop
		ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
		defer cancel()
		srv.Shutdown(ctx)
	}()
	log.Printf("Silvermyst Ledger server listening on %s, %d guild(s) registered", addr, len(st.Guilds()))
	if len(st.Guilds()) == 0 {
		log.Printf(`No guilds yet. Register one with: ledger-server add-guild "Guild Name"`)
	}
	if err := srv.ListenAndServe(); err != nil && !errors.Is(err, http.ErrServerClosed) {
		log.Fatal(err)
	}
}
