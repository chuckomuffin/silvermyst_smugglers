// Package api is the HTTP side of the guild server.
//
//	GET  /healthz         liveness check, no token
//	GET  /api/v1/guild    the guild's merged record (ETag / If-None-Match)
//	POST /api/v1/upload   a member's SavedVariables guild table, JSON, may be gzip
//
// Both /api routes need "Authorization: Bearer <guild token>".
package api

import (
	"compress/gzip"
	"encoding/json"
	"io"
	"log"
	"net"
	"net/http"
	"strconv"
	"strings"
	"sync"
	"time"

	"github.com/chuckomuffin/silvermyst_smugglers/ledger-sync/internal/guild"
	"github.com/chuckomuffin/silvermyst_smugglers/ledger-sync/internal/store"
)

const (
	maxBody      = 8 << 20  // compressed request size
	maxBodyUnzip = 32 << 20 // after gzip
	failWindow   = time.Minute
	failsPerIP   = 20
)

type server struct {
	st         *store.Store
	trustProxy bool
	now        func() time.Time

	failMu sync.Mutex
	fails  map[string][]time.Time
}

// New returns the server's handler. With trustProxy, the client address
// comes from X-Forwarded-For (only safe behind a reverse proxy).
func New(st *store.Store, trustProxy bool) http.Handler {
	s := &server{st: st, trustProxy: trustProxy, now: time.Now, fails: map[string][]time.Time{}}
	return s.routes()
}

func (s *server) routes() http.Handler {
	mux := http.NewServeMux()
	mux.HandleFunc("GET /healthz", func(w http.ResponseWriter, r *http.Request) {
		w.Write([]byte("ok\n"))
	})
	mux.HandleFunc("GET /api/v1/guild", s.auth(s.getGuild))
	mux.HandleFunc("POST /api/v1/upload", s.auth(s.upload))
	return s.logRequests(mux)
}

func (s *server) clientIP(r *http.Request) string {
	if s.trustProxy {
		if xff := r.Header.Get("X-Forwarded-For"); xff != "" {
			return strings.TrimSpace(strings.Split(xff, ",")[0])
		}
	}
	host, _, err := net.SplitHostPort(r.RemoteAddr)
	if err != nil {
		return r.RemoteAddr
	}
	return host
}

type statusWriter struct {
	http.ResponseWriter
	status int
}

func (w *statusWriter) WriteHeader(code int) {
	w.status = code
	w.ResponseWriter.WriteHeader(code)
}

func (s *server) logRequests(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		sw := &statusWriter{ResponseWriter: w, status: 200}
		start := time.Now()
		next.ServeHTTP(sw, r)
		if r.URL.Path != "/healthz" {
			log.Printf("%s %s %s %d %s", s.clientIP(r), r.Method, r.URL.Path, sw.status, time.Since(start).Round(time.Millisecond))
		}
	})
}

// auth checks the guild token and limits how often one address may guess.
func (s *server) auth(next func(http.ResponseWriter, *http.Request, store.GuildEntry)) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		ip := s.clientIP(r)
		if s.tooManyFails(ip) {
			httpError(w, http.StatusTooManyRequests, "too many failed attempts, try again in a minute")
			return
		}
		token, ok := strings.CutPrefix(r.Header.Get("Authorization"), "Bearer ")
		if !ok {
			s.recordFail(ip)
			w.Header().Set("WWW-Authenticate", `Bearer realm="silvermyst-ledger"`)
			httpError(w, http.StatusUnauthorized, "missing guild token")
			return
		}
		g, ok := s.st.Authenticate(strings.TrimSpace(token))
		if !ok {
			s.recordFail(ip)
			httpError(w, http.StatusUnauthorized, "unknown guild token")
			return
		}
		next(w, r, g)
	}
}

func (s *server) tooManyFails(ip string) bool {
	s.failMu.Lock()
	defer s.failMu.Unlock()
	cutoff := s.now().Add(-failWindow)
	list := s.fails[ip]
	i := 0
	for i < len(list) && list[i].Before(cutoff) {
		i++
	}
	list = list[i:]
	if len(list) == 0 {
		delete(s.fails, ip)
	} else {
		s.fails[ip] = list
	}
	return len(list) >= failsPerIP
}

func (s *server) recordFail(ip string) {
	s.failMu.Lock()
	defer s.failMu.Unlock()
	s.fails[ip] = append(s.fails[ip], s.now())
}

func httpError(w http.ResponseWriter, code int, msg string) {
	writeJSON(w, code, map[string]string{"error": msg})
}

func writeJSON(w http.ResponseWriter, code int, v any) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(code)
	enc := json.NewEncoder(w)
	enc.Encode(v)
}

func (s *server) getGuild(w http.ResponseWriter, r *http.Request, e store.GuildEntry) {
	var body []byte
	var version int64
	err := s.st.View(e, func(g *guild.Guild) error {
		version = g.Version
		etag := `"v` + strconv.FormatInt(g.Version, 10) + `"`
		w.Header().Set("ETag", etag)
		if r.Header.Get("If-None-Match") == etag {
			return nil
		}
		var err error
		body, err = json.Marshal(g.Public())
		return err
	})
	if err != nil {
		log.Printf("read %s: %v", e.ID, err)
		httpError(w, http.StatusInternalServerError, "could not read guild data")
		return
	}
	if body == nil {
		w.WriteHeader(http.StatusNotModified)
		return
	}
	w.Header().Set("Content-Type", "application/json")
	w.Header().Set("X-Guild-Version", strconv.FormatInt(version, 10))
	if strings.Contains(r.Header.Get("Accept-Encoding"), "gzip") {
		w.Header().Set("Content-Encoding", "gzip")
		zw := gzip.NewWriter(w)
		zw.Write(body)
		zw.Close()
		return
	}
	w.Write(body)
}

func (s *server) upload(w http.ResponseWriter, r *http.Request, e store.GuildEntry) {
	var rd io.Reader = http.MaxBytesReader(w, r.Body, maxBody)
	if r.Header.Get("Content-Encoding") == "gzip" {
		zr, err := gzip.NewReader(rd)
		if err != nil {
			httpError(w, http.StatusBadRequest, "bad gzip body")
			return
		}
		defer zr.Close()
		rd = io.LimitReader(zr, maxBodyUnzip)
	}
	var u guild.Upload
	dec := json.NewDecoder(rd)
	if err := dec.Decode(&u); err != nil {
		httpError(w, http.StatusBadRequest, "body is not a guild upload: "+err.Error())
		return
	}
	if err := u.Validate(); err != nil {
		httpError(w, http.StatusUnprocessableEntity, err.Error())
		return
	}
	var res guild.Result
	var version int64
	err := s.st.Update(e, func(g *guild.Guild) (bool, error) {
		res = g.Merge(&u, s.now())
		version = g.Version
		return res.Changed(), nil
	})
	if err != nil {
		log.Printf("save %s: %v", e.ID, err)
		httpError(w, http.StatusInternalServerError, "could not save guild data")
		return
	}
	if res.Changed() {
		log.Printf("%s: +%d members, %d updated, %d banks (v%d)", e.Name, res.MembersAdded, res.MembersUpdated, res.BanksUpdated, version)
	}
	writeJSON(w, http.StatusOK, struct {
		guild.Result
		Version int64 `json:"version"`
	}{res, version})
}
