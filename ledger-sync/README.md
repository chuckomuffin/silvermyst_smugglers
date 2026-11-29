# Silvermyst Ledger guild server

A small server that keeps one shared copy of the guild's Ledger data (roster, level, class, race, spec, professions and the guild bank), so every member has the whole guild's data even if they never happen to be online at the same time as someone.

## Why there is an uploader

WoW addons cannot make network requests. The only way data leaves the game is the addon's **SavedVariables** file, which the client writes when you log out, `/reload`, or exit. So there are two parts:

```
 WoW client ──logout/reload──▶ SavedVariables/SilvermystLedger.lua
                                        │
                             ledger-uploader (member's PC)
                                 │ upload        ▲ download
                                 ▼               │
                            ledger-server (Docker, home server)

 ledger-uploader ──writes──▶ Interface/AddOns/SilvermystLedger/ServerData.lua
                                 └─ the addon reads it on the next login or /reload
```

- **ledger-server** runs in a container on your home server and merges everyone's uploads.
- **ledger-uploader** runs on each member's PC while they play. It notices when the game writes SavedVariables, uploads it, and downloads the merged guild record into the addon folder.

Data the server sends back reaches the game on the **next** login or `/reload`, never mid-session. In-game addon sync between online members still works as before; the server fills the gaps.

## Running the server

On the home server, from this folder:

```sh
docker compose up -d --build
docker compose exec ledger /ledger-server add-guild "Silvermyst Smugglers"
```

`add-guild` prints the guild token once. Give it to guild members along with the server address. Running `add-guild` again with the same name issues a new token and the old one stops working (use this if the token leaks). `/ledger-server list-guilds` lists registered guilds.

The guild name must match the in-game guild name.

### Making it public

- **Use HTTPS.** Every request carries the guild token, so put the container behind your reverse proxy (Nginx Proxy Manager, Traefik, Caddy, a Cloudflare Tunnel...) and forward to port 8080. Set `LEDGER_TRUST_PROXY: "1"` in `docker-compose.yml` once a proxy is in front, so logs and rate limiting see real client addresses.
- Every API route needs the token; 20 wrong tokens from one address in a minute get that address refused for a minute.
- Officer notes are stripped by both the uploader and the server, since they would otherwise be visible to every member.
- Anyone holding the token can upload. Merging only ever accepts *newer* data and rejects timestamps more than a day in the future, but a member with the token could still upload made-up data. Keep the token inside the guild.

### Weekly lottery

The server runs the guild bank lottery (see the main README for how it plays in game). Once a minute it checks whether a week has closed. After the settle delay, it draws a winner from everyone who deposited gold that week (one entry each) and publishes the result. The Guild Banker's addon pays the winner and reports back. Draw results are in the server log and in the guild record.

Settings, in `docker-compose.yml` under `environment` (restart the container after changing them):

| Variable | Default | |
| --- | --- | --- |
| `LEDGER_LOTTERY` | `1` | `0` turns the lottery off |
| `LEDGER_LOTTERY_PERCENT` | `5` | Prize, as a percent of all gold deposited that week |
| `LEDGER_LOTTERY_DAY` | `Sunday` | The week closes on this day... |
| `LEDGER_LOTTERY_TIME` | `21:00` | ...at this time (24-hour)... |
| `LEDGER_LOTTERY_TZ` | `America/Los_Angeles` | ...in this time zone |
| `LEDGER_LOTTERY_SETTLE_MINUTES` | `60` | Wait this long after the close before drawing, so late uploads still count |
| `LEDGER_LOTTERY_REPEAT_WINNERS` | `1` | `0`: last week's winner can't win again in a row (unless they're the only entry) |

How deposits are counted: the guild bank's money log only says how many hours ago each entry happened, so every sighting is a one-hour window. Sightings of the same deposit (same name and amount, overlapping windows) from different members are merged into one, so a deposit is never counted twice. Deposits are kept for 35 days. A week that closed while the server was off is drawn when it starts again (up to 4 weeks back). Weeks with no deposits have no winner.

### Data and backups

Everything lives in the `ledger-data` Docker volume as plain JSON: `guilds.json` (guild names and token hashes, never the tokens themselves) and one `guild-<id>.json` per guild, with a `.bak` of the previous write. Back it up with:

```sh
docker compose cp ledger:/data ./ledger-backup
```

### API

| Route | |
| --- | --- |
| `GET /healthz` | `ok`, no token needed |
| `GET /api/v1/guild` | The merged guild record as JSON. Supports `ETag`/`If-None-Match` and gzip |
| `POST /api/v1/upload` | The guild's table from SavedVariables as JSON (`members`, `banks`, `rosterScanned`, `lottery`), optionally gzip |

Both `/api` routes need `Authorization: Bearer <guild token>`.

How uploads merge: spec, professions and other addon data follow the record's `dataTime`; rank, level and other roster fields follow when the uploader last scanned the roster; bank snapshots follow their scan time. Newer always wins, so uploads can arrive in any order and re-sending the same file changes nothing.

## Running the uploader (each member)

1. Download `ledger-uploader` for your system (Windows: `ledger-uploader-windows-amd64.exe`).
2. Run it. The first time, it asks for the server address and guild token and remembers them (in `%AppData%\SilvermystLedger\uploader.json` on Windows).
3. Leave it running while you play. To start it with Windows, put a shortcut to it in the Startup folder (`Win+R`, `shell:startup`).

It finds World of Warcraft in the usual install folders. If yours is elsewhere, run it once from a command prompt with `-wow "D:\Games\World of Warcraft"`. Other flags: `-server`, `-token`, `-once` (sync once and exit).

## Building and testing

```sh
go test ./...
go build ./cmd/ledger-server
GOOS=windows GOARCH=amd64 go build -o ledger-uploader.exe ./cmd/ledger-uploader
```

Only the Go standard library is used. `testdata/SilvermystLedger.lua` is a SavedVariables file produced by the addon's fake client (`lua5.1 tests/make_fixture.lua` from the repo root). The uploader tests turn it into `tests/fixtures/ServerData.lua` (`go test ./cmd/ledger-uploader -update` to regenerate), which the addon's Lua tests then load, so both sides are tested against the same file.
