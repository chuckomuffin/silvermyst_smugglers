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
package main

import (
	"context"
	"errors"
	"fmt"
	"log"
	"net/http"
	"os"
	"os/signal"
	"strings"
	"syscall"
	"time"

	"github.com/chuckomuffin/silvermyst_smugglers/ledger-sync/internal/api"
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
		st, err := store.Open(dataDir)
		if err != nil {
			log.Fatal(err)
		}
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
