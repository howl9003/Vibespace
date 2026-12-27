# Archspace — Build, Run & Deploy

A working, self-hosted revival of **Archspace** — an early-2000s persistent,
browser-based 4X space-strategy game (a C++ engine, ~449 source files). This
repo takes the original 2004–05 source and turns it into a reproducible,
Dockerized, HTTPS-served deployment, while keeping the game itself faithful to
the original.

Live deployments, both on one self-hosted NUC behind a Cloudflare Tunnel (see
[`docker/deploy-nuc.md`](docker/deploy-nuc.md)): **https://archspace.cc**
(faithful, `production`) and **https://new.archspace.cc** (this restoration
edition, `claude/peng-cvs-merge`).

---

## Guiding principle (three tiers)

Every change falls into one of three tiers, with different rules:

| Tier | Rule |
|---|---|
| **Game logic & mechanics** | **Strictly faithful** — no rule, balance, or formula changes. The C++ engine computes the game exactly as the original did. |
| **UX / UI** | **Original look + modern QoL.** Keep the 2004 visual identity and art, but de-frame the shell, make it mobile-friendly, add AJAX/real-time refresh, and replace dead Java applets with HTML5. No "modern reskin." |
| **Backend / plumbing** | **Modernize freely.** Fidelity is *not* a reason to keep old plumbing — hence modern PHP auth, nginx, a CGI adapter, Docker, and CI/CD replace the legacy portal/relay/`mod_as`/multi-daemon stack. |

When in doubt: the engine binary is sacred; everything around it is fair game.

---

## Repository layout

```
.
├── archspace_source/archspace/     # The original game (engine + content)
│   ├── src/                        # Engine source
│   │   ├── libs/                   # Custom libraries -> libarchspace.a
│   │   │   ├── cgi/                #   page/HTTP-ish request + template engine
│   │   │   ├── database/           #   MySQL/MariaDB client wrapper (CMySQL)
│   │   │   ├── net/ frame/ key/    #   sockets, framing, crypto/keys
│   │   │   ├── runtime/ util/      #   zones, lists, CString, scheduler
│   │   │   └── include/            #   shared headers
│   │   ├── apps/archspace/         # The GAME SERVER (~449 files)
│   │   │   ├── *.cc *.h            #   model: player, planet, fleet, council, tech…
│   │   │   ├── page/               #   page handlers (one per *.as URL), grouped:
│   │   │   │   ├── domestic/ diplomacy/ council/ fleet/ war/
│   │   │   │   ├── empire/ blackmarket/ info/ admin/ …
│   │   │   │   └── main.cc menu.cc create2.cc events.cc …
│   │   │   ├── trigger/            #   per-turn crontab processing
│   │   │   ├── Makefile.Linux      #   build (selected by ../set_platform linux)
│   │   │   └── DB/all.sql          #   game database schema
│   │   ├── web/                    # Engine HTML templates ($TOKEN-substituted at runtime)
│   │   ├── form/                   # Encyclopedia + form templates
│   │   ├── script/                 # Game DATA tables (.en): races, tech, ships, projects…
│   │   └── set_platform            # Symlinks Makefile.<Platform> into place
│   ├── etc/                        # archspace.config, banner, ip_ban
│   ├── www-new/                    # Newer web tier (forum/phpMyAdmin) — mostly unused,
│   │                               #   but the only source of planet thumbnails.
│   │                               #   Its binaries were CRLF-mangled (LF→0D0A) on a
│   │                               #   Windows/CVS import; the served tree is repaired
│   │                               #   in place (514 files; see CLAUDE.md image routing)
│   ├── portal/  mod_as-*/          # Legacy auth portal + Apache module — DROPPED
│   └── archspace.tar.gz            # Packaged original `www` tier + content (art,
│                                   #   encyclopedia, static pages) — content source of truth
│
├── archspace_source/CVSRoot/        # The "cvsroot build" — an unofficial ~2007 fan
│   └── archspace/archspace/         #   update; authoritative balance for new.archspace.cc
│                                    #   (cvs-merge). archspace.cc/production follows the
│                                    #   www-new build (original 2004-05). See "Two builds,
│                                    #   two boxes" below.
│
├── docker/                         # The modern deployment
│   ├── Dockerfile                  # Compiles the engine on ubuntu:24.04 / g++ 13
│   ├── docker-compose.yml          # Single-image stack (+ optional `https` profile = Caddy)
│   ├── entrypoint.sh               # Boot orchestration (DB, runtime, web, game server)
│   ├── setup-runtime.sh            # Installs config + game content + templates
│   ├── setup-web.sh                # Assembles the web root (www tier + auth + overrides)
│   ├── nginx.conf                  # Front-end routing (static / PHP / *.as / SSE / healthz)
│   ├── as-cgi/                     # CGI adapter: HTTP *.as  <->  game binary protocol
│   ├── web-overrides/              # De-framed shell, notifications.js, refresh.js, applet replacements
│   ├── caddy/Caddyfile             # HTTPS reverse proxy (apex + www redirect)
│   ├── deploy/
│   │   ├── ec2-bootstrap.sh        #   one-command EC2 setup (Docker, swap, build, run)
│   │   └── deploy.sh               #   pull + rebuild-or-restart (marker-based detection)
│   ├── deploy-nuc.md               # Self-hosted NUC: access, deploys, admin (current)
│   ├── deploy-ec2.md               # Retired AWS EC2 guide (history)
│   └── README.md                   # Docker build/run notes
│
├── web/auth/                       # Modern PHP auth service (served at /auth/)
│   ├── login.php register.php logout.php forgot.php reset.php
│   ├── lib.php                     #   sessions, routing helpers, mail
│   ├── db.php                      #   shared mysqli connection (env-configured)
│   ├── events.php                  #   real-time push bridge (Server-Sent Events)
│   ├── theme.php                   #   original-look styling for the auth pages
│   └── schema.sql                  #   accounts + sessions tables
│
└── .github/workflows/deploy.yml    # Deploy on push to `production` (needs a self-hosted runner; none registered)
```

---

## Two builds, two boxes — www-new (archspace.cc) vs cvsroot (new.archspace.cc)

**Balance is box-specific.** Archspace existed in more than one version, and the
two live servers run two different builds with two different *authoritative*
balances:

| Box | Authoritative balance | Deploy branch |
|---|---|---|
| **archspace.cc** (production) | the **www-new build** — the **original official 2004–2005 game** (the live `archspace_source/archspace/` engine *as it ships*) | `production` |
| **new.archspace.cc** (staging) | the **cvsroot build** — an **unofficial fan update from ~2007** (`archspace_source/CVSRoot/archspace/archspace/`) | `claude/peng-cvs-merge` (cvs-merge) |

(The repo also keeps other historical snapshots — `archspace_source/Old Code/`,
`archspace_source/Older archspace/` — for reference only.)

**Chronology.** *www-new* is the **original official 2004–2005** game; *cvsroot* is
an **unofficial community update from around 2007** — *newer* than www-new — that
reworked the balance and added content (the 11th race *Trabotulin*, the
commander/admiral racial-ability rework, the 7-category tech tree, megaclass hulls
(ship classes 11–12), NPC bots, more components/projects/events/spy-ops).

The modernized `archspace_source/archspace/` tree is built from **www-new**; on the
`cvs-merge` branch it has the **cvsroot** content + balance merged in (plus the
Fleet Academy QoL). On that branch the `script/*.en` data already matches cvsroot,
so the only thing the audit chased is the **engine**: **~80 balance points**
(combat, fleet/NPC-AI, spy, black market, diplomacy, events, `define.h` constants)
where the merged engine had drifted from cvsroot — all reverted on this branch.

### Which authority applies where
- **new.archspace.cc / the `cvs-merge` branch restores the cvsroot balance.** A
  2026-06 audit diffed every engine file, data table, config and the DB schema
  against CVSRoot and reverted all ~80 confirmed differences to the cvsroot values
  *on this branch*. The full, adversarially-verified list is in **`cvs-audit/`**
  (`balance-divergences.md`, `triage.md`, `findings-by-file.json`).
- **archspace.cc / `production` keeps the www-new balance.** ⚠️ **The cvsroot
  reverts are STAGING-ONLY — never fast-forward them onto `production`.** On the
  production line the www-new build *is* the authority.
- **Genuine bugs are box-agnostic** and get fixed on both lines (e.g. the
  `give_level` off-by-one below); only the *balance values* are box-specific.

### Diffing the live engine against the cvsroot build
```sh
diff -w --strip-trailing-cr \
  archspace_source/archspace/src/apps/archspace/<file> \
  archspace_source/CVSRoot/archspace/archspace/src/apps/archspace/<file>
```
**Always use `-w`** (and `--strip-trailing-cr`): the two trees differ heavily in
indentation and line endings, so a raw diff is almost all noise — `-w` exposes the
*real* logic deltas. The data tables are already byte-identical, so balance-via-data
needs no porting.

### What differs between the two builds (reverted to cvsroot on the cvs-merge line only)
- **Combat** (`battle.cc`/`battle.h`): morale-break thresholds, retreat behaviour,
  the **research weapon-upgrade effect block** (researched weapon upgrades did
  *nothing*), corrosivity, `prepare_turn` magnitudes, focus-fire / XP / detection /
  PSI math, `MaxBattleFleet` / `EMPIRE_FLEET_MAX_SHIP`.
- **Fleet / NPC-AI** (`fleet.cc`): the `get_power` formula, empire/magistrate
  defender scaling, the admiral-level divisor.
- **Spy** (`spy.cc`/`spy.en`): sabotage percentages, EMP-storm duration, the
  three-tier tech-steal (two ops were dead), per-op race restrictions.
- **Black market**: `classDayTable` (class 11–12 fleets never auctioned),
  auction-planet rolls, leasing cost.
- **Diplomacy / events**: war never auto-truced; honor math; per-turn event rate.
- **Globals** (`define.h`): `DEVICE_MAX_NUMBER`, `INIT_ADMIRAL_NUMBER`,
  `PROTECTION_MODE_TURNS`, `MAX_COUNCIL_MEMBER`, attack-power ranges, cluster caps.

### On the cvs-merge line, deliberately KEPT (not reverted to cvsroot)
- **Fleet Academy** (auto-train pool commanders) — additive QoL. Its **24-turn
  training cadence is kept** because that *is* the faithful-to-original value
  (CVSRoot's config has `TrainMissionTime = 1`, a dev/test artifact whose own
  comment reads "Original 24 turns").
- **Modern plumbing / UX** — the `CString → ""` fix, NULL/return-type fixes, the
  4-skill admiral model, SSE live-news, saved attack templates, Docker/nginx/auth/
  CGI. Fidelity applies to *game math*, not plumbing.
- **`CGameStatus` downtime subsystem** — CVSRoot compensates mission/event/penalty
  timers across a server outage; the modern build dropped it. Left **unported** (it
  only matters after a restart; a contained subsystem to revisit if wanted).

### CVSRoot has its own latent bugs — port the *intent*, not the bug
When "matching CVSRoot," reproduce the **intended** effect, not a clear original
bug (each such call is logged in the commit that made it):
- **Armada Synergy** — CVSRoot's `give_level` adds a loop `break` that would stop
  those commanders gaining any skills/efficiency. Ported the +fleet-commanding
  intent, dropped the break.
- **Tactical Genius** — CVSRoot keys its +25 battle morale on
  `get_special_ability()` compared against a *racial*-ability enum value, so it
  **never actually fired**. Re-keyed to `get_racial_ability()`.
- **`give_level` over-20 guard** — CVSRoot clips via `i < 21`; the modern build's
  active `if (mLevel+aLevel > 20) return;` *bails*. This guard, combined with the
  level-taking `CAdmiral(int aLevel,…)` ctor calling `give_level(aLevel)` from
  `mLevel=1` (it should be `give_level(aLevel-1)`), left **every level-20 bot/NPC
  admiral stuck at level 1 with a ~7-ship fleet** — a latent bug on *both* the
  production and cvs-merge lines (fixed 2026-06; see the `give_level` gotcha in
  CLAUDE.md).

---

## Runtime architecture

Everything runs in **one container** (the engine assumes localhost throughout).
The entrypoint brings the pieces up in order:

```
                         ┌─────────────────────────── container ───────────────────────────┐
  browser ── HTTPS ──►  Caddy (:80/:443, optional)  ──►  nginx (:80)
                                                          │
                          ┌───────────────────────────────┼────────────────────────────────┐
                          ▼                                ▼                                 ▼
                   /auth/*.php                          *.as                        /image, /encyclopedia,
                   /*.php (www tier)              fcgiwrap → as-cgi                  static html, /healthz
                          │                              │  (binary protocol)              │
                          ▼                              ▼                                 ▼
                     php-fpm  ◄── DB_*            game server  (TCP 12350, localhost)   filesystem
                          │                              │
                          └──────────────┬───────────────┘
                                         ▼
                                  MariaDB (localhost)
                                  DB `Archspace`: game tables + accounts/sessions
```

**Processes (started by `docker/entrypoint.sh`):**
1. **MariaDB** — initializes on first boot, loads `all.sql` + `web/auth/schema.sql`.
2. **setup-runtime.sh** — installs `/etc/archspace/*`, game scripts, and HTML
   templates into the paths the engine reads; rewrites the `$IMAGE_SERVER_URL`
   token to same-origin `/image`.
3. **setup-web.sh** — assembles the web root from the `www` tarball + the modern
   auth service + `web-overrides`.
4. **php-fpm** — runs the auth service and the SSE bridge.
5. **fcgiwrap + as-cgi** — bridges `*.as` requests to the game server.
6. **nginx** — the public web front.
7. **game server** (`/usr/sbin/archspace`) — listens on **12350** (localhost),
   speaks a binary message protocol, renders HTML from templates.

### Request flow & the de-framed shell

The game is reached through the de-framed shell at **`/archspace/index.html`**
(`docker/web-overrides/archspace/index.html`): a CSS grid with two named
iframes — `menu.as` (left navigation) and `main.as` (the dashboard/content). The
original obsolete `<frameset>` is gone; the look is unchanged and it works on
mobile.

- A `*.as` request → nginx → fcgiwrap → **as-cgi** → game server (binary
  protocol) → HTML back to the browser. as-cgi forwards the `as_session` cookie
  so the engine resolves the logged-in player.
- Static assets (`/image/...`, `/encyclopedia/...`) are served directly by nginx
  from the unpacked `www` tier.

### Authentication (modern, replaces the legacy portal)

`web/auth/` is a small PHP service: email/password with Argon2id hashing,
DB-backed sessions (`as_session` cookie), and password reset (SMTP if
configured, otherwise reset links are logged). The game keys a player by
`player.portal_id == accounts.id`. Routing: a logged-in account with a character
goes to the shell; without one, to the standalone create-character page.

### Real-time push (Server-Sent Events)

Diplomatic/council messages and hostile actions (siege/blockade/raid/spy)
resolve immediately in the engine. `web/auth/events.php` holds a browser
`EventSource` open and drains a lightweight engine fingerprint
(`/archspace/events.as` — turn + unread counts + pending events). When it
advances, it pushes an `update` and the dashboard refreshes its news feed in
place — so events appear without a manual reload. Content and appearance are the
original feed; only the *timing* changes.

---

## Build

The image compiles the ~20-year-old engine on a modern toolchain
(`ubuntu:24.04`, g++ 13) with a small, tracked set of portability fixes
(`-fpermissive`, GNU Pth via `libpth-dev`, MariaDB client via `libmariadb-dev`
with a `/usr/include/mysql → mariadb` symlink, a handful of `NULL`/return-type
fixes). `set_platform linux` selects the Linux Makefiles; `libs/` builds
`libarchspace.a`, then `apps/archspace/` links the server. The **as-cgi** adapter
(replacing the original Apache `mod_as`) is built in the same image.

```sh
# Local build + run (plain HTTP on :8080)
docker compose -f docker/docker-compose.yml up --build
# → http://localhost:8080/
```

State persists in named volumes: `db_data` (MariaDB), `game_state`
(`/var/archspace/data` — news, battles, messages, audit), `logs`.

### Fast iteration vs. full rebuild

`docker-compose.yml` **bind-mounts** the web tier, page templates, nginx config,
and setup scripts, and the entrypoint re-assembles them on every start. So:

- **Web / UI / template / config change** → `restart` re-applies it in seconds.
- **C++ engine / as-cgi / Dockerfile change** → full image rebuild (minutes).

`docker/deploy/deploy.sh` decides automatically (see below).

---

## Database

Single MariaDB instance, DB `Archspace`, non-strict `sql_mode`
(`NO_ENGINE_SUBSTITUTION`) to match 2004 MySQL behavior. Schemas:
- `archspace_source/archspace/src/apps/archspace/DB/all.sql` — the game.
- `web/auth/schema.sql` — `accounts` + `sessions` (modern auth).

The game and the web tier share one database account, `archspace`, limited to that
database. The entrypoint generates its password on each host's first start and
keeps it in the database volume. MariaDB `root` has no password and is reachable
only by the container's own root user (`docker compose exec archspace mariadb`).

---

## Deployment & CI/CD

### Branch model

| Branch | Role |
|---|---|
| `main` | canonical mainline (faithful edition) |
| `production` | deploy branch for the faithful edition — what `~/archspace` on the NUC runs |
| `claude/peng-cvs-merge` | this restoration edition — what `~/archspace-new` on the NUC runs |
| feature branches (e.g. `claude/*`) | active development; do **not** deploy |

Ship faithful work by fast-forwarding `main` and `production` to your feature
tip; ship restoration work to `claude/peng-cvs-merge`. Then deploy over SSH
(below).

> **Multiple contributors:** `main`/`production` can move because another
> collaborator's agent deploys too. Always `git fetch` before pushing; if the
> remote moved, **rebase your feature branch onto `origin/main`** and re-verify —
> never force-push the shared branches or discard the other's commits. Agent
> conventions live in **[`CLAUDE.md`](CLAUDE.md)** (auto-loaded by Claude Code).

### Hosting: one self-hosted NUC behind Cloudflare Tunnel

Since 2026-09 both editions run on a single self-hosted box (an Intel NUC). The
AWS account that hosted them is gone. Cloudflare Tunnel carries `archspace.cc`
/ `www` → `127.0.0.1:8080` (`~/archspace`, `production`), `new.archspace.cc` →
`127.0.0.1:8081` (`~/archspace-new`, this branch), and admin SSH
(`ssh.archspace.cc`, behind a Cloudflare Access login). **Access for
contributors, the deploy commands and admin tasks are all in
[`docker/deploy-nuc.md`](docker/deploy-nuc.md).** In short: send howl your SSH
**public** key and your Access email, then after pushing run the edition's
`deploy.sh` on the NUC over SSH.

There is currently **no auto-deploy**: `.github/workflows/deploy.yml` needs a
self-hosted runner, and none is registered (the old one lived on AWS).

### What `deploy.sh` does

Run on the box from an edition's checkout, `docker/deploy/deploy.sh`:

1. Pulls the new commit (the branch pinned by that checkout's `.deploy.env`).
2. Diffs it against the **last-deployed marker** (`docker/deploy/.last_deployed`,
   host-local) — *not* git HEAD.
3. **Rebuilds** if anything baked into the image changed (engine, as-cgi,
   `src/script` data tables, www tarball / `www-new`, Dockerfile); otherwise
   **restarts** (web/template/config). `FORCE_REBUILD=1` overrides.
4. Records the new commit in the marker.

The DB and game-state volumes survive; only a brief blip at the container swap.
The retired AWS setup is documented in `docker/deploy-ec2.md` for history. On
the NUC, HTTPS is terminated by Cloudflare, so the compose `https` profile
stays off.

---

## Engine concepts worth knowing

- **`game_id`** — a player's in-game number, assigned at character creation as
  `max(existing)+1` (starts at 1; the Empire is `0`). Pages resolve players via
  `PLAYER_TABLE->get_by_game_id()`.
- **News system** — the main page shows a turn summary (`news_turn → turn`
  range) plus itemized tech/planet/project/admiral news and time-stamped events.
  Rendering is **read-only and accumulates across the per-turn auto-refresh**;
  the feed is *consumed* (baselines advanced, lists cleared) only when the player
  **navigates away** from the dashboard (`CPlayer::acknowledge_news`). This is
  what makes building counts and deltas sum over unseen turns instead of resetting.
- **Encyclopedia** — generated at boot into `/encyclopedia/*` from
  `form/encyclopedia/*` templates + the `script/*` data tables.
- **Game balancing** — two layers: per-entity declarative data in `script/*.en`
  (e.g. `<Tech>{ Number(), Level(), Cost(), <Prerequisite>, <Effect> }`) and
  global knobs in `etc/archspace.config`. Both are data, not code.
- **Turn speed** — `mSecondPerTurn`, set by `SecondPerTurn` in `etc/archspace.config`
  (shipped 60s; the original servers ran 300–900s). Override per host with
  `SECOND_PER_TURN=<seconds>` in `docker/deploy/.deploy.env`; applied at
  container start (restart, no rebuild). `TurnOffset` / `TURN_OFFSET=<seconds>`
  (default -1 = off) puts turns on fixed clock boundaries instead of "now + one
  turn", so the schedule never drifts. The self-hosted NUC runs 120s turns at
  offsets 0 and 60 for its two editions.

### A recurring gotcha

The engine's `CString → char*` conversion was changed to return `""` (not
`NULL`) for an empty string, to fix `(null)` appearing in image URLs. Several
old call sites used `if (x != NULL)` to mean "has content," so they can emit
empty UI elements after the change. Two were found and guarded (empty planet
reports; blank per-turn time-news rows). If a stray "empty but present" element
appears, suspect this pattern and add an `if (!x || !*x)` guard at the source.

---

## Local development

- Edit web/UI/templates → `docker compose ... restart` (seconds).
- Edit engine C++ → `docker compose ... up --build` (recompiles).
- The auth pages, page templates (`src/web`), and overrides are bind-mounted, so
  most UI work doesn't need a rebuild.
- Logs: `docker compose -f docker/docker-compose.yml logs -f`.
- Health: `curl http://localhost:8080/healthz` → `ok`.
