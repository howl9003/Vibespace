# CLAUDE.md — agent guide for this repo

Shared operating rules for AI coding agents (Claude Code) working on Archspace.
**Both collaborators' agents auto-load this file**, so put durable conventions
here instead of repeating them in every prompt. For architecture/build/deploy
depth see **README.md**; for deferred ideas see **WISHLIST.md**.

## Orientation
Archspace is a ~20-year-old C++ space-strategy game server, modernized to run as
a single Docker image (MariaDB + game server + nginx web tier). It has three
tiers in increasing cost/risk — **always prefer the lowest tier that solves the
task:**

1. **UX tier** — nginx, page templates (`src/web`), `docker/web-overrides`, setup
   scripts. Bind-mounted, so changes ship as a **restart** (seconds). No recompile.
2. **Adapter** — `docker/as-cgi` (the CGI bridge). Recompiled → **rebuild**.
3. **Engine** — C++ under `archspace_source/archspace/src/{libs,apps}` →
   **rebuild** (minutes). Touch only when the behavior genuinely lives here.

Replacing a dead applet or a cosmetic fix is almost never an engine change.

## Two editions (read this first)
The repo maintains **two editions** of the game, both hosted on **one self-hosted
NUC** behind a Cloudflare Tunnel (AWS was retired 2026-09; see
**`docker/deploy-nuc.md`**):

| Edition | Branch(es) | Live site | Deploy |
|---|---|---|---|
| **Faithful original** | `main` → `production` | **archspace.cc** | **manual** — SSH to the NUC, `~/archspace`, run `deploy.sh` |
| **cvs-merge restoration** | `claude/peng-cvs-merge` **only** | **new.archspace.cc** | **manual** — SSH to the NUC, `~/archspace-new`, run `deploy.sh` |

**Authoritative balance reference (precise):** each edition follows a different
build of the game, and that build — not the other — is authoritative for its host:
- **Faithful edition → archspace.cc → the www-new build**: the **original official
  2004–2005 game** (the live `archspace_source/archspace/` engine *as it ships*).
  This is **not** cvsroot.
- **Restoration edition → new.archspace.cc → the cvsroot build**: an **unofficial
  fan update from ~2007** (`archspace_source/CVSRoot/archspace/archspace/`) — newer
  than www-new — that reworked balance and added content (Trabotulin, megaclass
  hulls, an extended tech tree, NPC bots).

The two builds differ in **~80 *engine* balance points** (the `script/*.en` data
tables are byte-identical). The restoration reverts those to the cvsroot values —
but **only on `claude/peng-cvs-merge`**; the cvsroot-reverts (and the restoration
content) must **never** reach `main`/`production`, which keep the www-new balance.
(Full audit + the reverted list: `cvs-audit/` and the cvs-merge branch's README →
"Two builds, two boxes".)

`main` and `production` are the **faithful** edition — the www-new build, no
rule/balance/formula changes away from it. `main` is the mainline; `production` is
its deploy branch.

The **restoration** edition lives **only on `claude/peng-cvs-merge`**. It adds
original content recovered from the game's CVS history — the 11th race
**Trabotulin**, the **4-skill commander** model + per-race commander racial
abilities, megaclass hulls (**Astral Carrier**, **Suncrusher**), an extended tech
tree, tiered NPC bots, and more components/projects/events/spy ops. These are real
gameplay changes, so the "strictly faithful" rule applies to the faithful edition
only.

**Never merge the restoration into `main`/`production` (a real incident).** It was
once merged into `main` and shipped to `production`, which **took prod down** — the
faithful engine can't read the migrated 4-skill / wide-class DB and crashes on
load. `production` was reverted to the pre-cvs-merge snapshot (`ba279d38`) and the
restoration was reverted out of `main` (`6cf95cb9`, `715d4070`), so both are
faithful again. The restoration is a **separate edition on its own branch** —
develop it on `claude/peng-cvs-merge` and deploy it **manually** to new.archspace.cc;
do not integrate it into `main`. (`production` still carries incident-recovery
DB-reversal hotfixes in `entrypoint.sh` that `main` lacks, so the two faithful
trees aren't byte-identical — reconcile by cherry-pick, not a blind fast-forward.)

## Branches & deploying
- Develop on your **own** feature branch, namespaced per collaborator:
  `claude/<handle>-<topic>` (e.g. `claude/howe-expeditions`). **Do not share a
  feature branch** between collaborators.
- `main` = mainline; `production` = **deploy branch** for the faithful edition.
  `main` is protected: land changes through a pull request and let the required
  `build` and `parser` checks pass before merging. Then fast-forward
  `production` to the merged `main` commit. Never force-push either branch.
- **Deploys are manual over SSH to the NUC** (full guide:
  **`docker/deploy-nuc.md`**). There is **no GitHub deploy workflow or
  self-hosted runner**; CI uses GitHub-hosted runners only. After merging, run the edition's
  `deploy.sh` from its own checkout:
  `ssh archspace-nuc 'cd ~/archspace && bash docker/deploy/deploy.sh'` (faithful,
  syncs to `production`) or `... 'cd ~/archspace-new && ...'` (restoration,
  syncs to `claude/peng-cvs-merge`). `deploy.sh` rebuilds for image-baked changes
  and restarts otherwise, via a host-local marker (`FORCE_REBUILD=1` forces it).
- **Access:** SSH goes through Cloudflare Tunnel (`ssh.archspace.cc`) behind a
  Cloudflare Access login. A contributor sends howl their **SSH public key** and
  **Access email**. Never ask anyone for a private key.
- Ship **faithful** fixes through `main` → `production` (archspace.cc); ship
  **restoration** work to `claude/peng-cvs-merge` (new.archspace.cc). **Never merge
  the restoration edition into `main`/`production`** — that is the prod-down
  incident (see *Two editions*). Genuine bugs are fixed on both (cherry-pick).
- **Always confirm the deploy live** (`curl localhost:8080/healthz` /
  `:8081` on the NUC, then the public site) before calling it done.

## Working alongside the other collaborator (important)
`main`/`production` **move without warning** because the other collaborator's
agent deploys too. So:

- **`git fetch` before every push.** Never assume your local view of
  `main`/`production` is current.
- If the remote moved, **rebase your feature branch onto `origin/main`** and
  re-verify. Do not merge-commit, and **never discard or force past their
  commits** — their work must survive.
- **Never force-push `main` or `production`.** Use `git push --force-with-lease`
  only on your *own* `claude/*` branch, and only right after a rebase.
- When you build on top of something the other collaborator pushed, **say so**
  and keep their commit intact.
- If their change conflicts with your task, **surface it to your human** instead
  of silently resolving it.

## Verify before you push (a failed build = a failed, slow production deploy)
- **Engine / as-cgi (C++): compile to object files, not just `-fsyntax-only`.**
  Macros like `ITEM(...)` expand to brace blocks, so `-fsyntax-only` can miss real
  errors (e.g. `if/else` around `ITEM(...)` → *"else without a previous if"*).
  Build the changed `.o` with the project include flags
  (`-I../../libs/include -I/usr/include/pth -I/usr/include/mariadb ...`) or run a
  local `docker compose -f docker/docker-compose.yml up --build`.
- **Web/JS:** `node --check` any changed JS override; eyeball the template.

## Web assets & image routing (read before touching `/image/...`)
The web root is assembled at boot by `docker/setup-web.sh`, in this order:
1. **The original `www` tarball** (`archspace.tar.gz`) is the **canonical, complete,
   known-good** asset tier — unpacked first. It already contains almost every
   `/image/...` the game and encyclopedia reference.
2. **`www-new/`** is a **supplemental** tree, overlaid *only to fill genuine gaps*
   the tarball lacks (e.g. planet thumbnails). It is overlaid with **`cp -n`
   (no-clobber)** so it can **never overwrite a good tarball image**.

**Why no-clobber matters (a real incident):** `www-new/image/**` had 900+
byte-corrupted GIFs. Root cause: a Windows/CVS **text-mode import rewrote every
`0x0A` byte to `0x0D0A`** inside the binaries (an LF→CRLF mangle). The overlay
used to `cp -f` them *over* the good tarball images, so the encyclopedia,
deploy-board ship icons, etc. rendered broken. Dual-present images were first
masked by switching the overlay to `cp -n` (tarball wins); the corrupt binaries
were then **repaired in place by reversing the mangle** (`0x0D0A`→`0x0A`) across
the served tree and the archival `CVSRoot/` snapshot, proven byte-exact (every
repaired file that also exists in the tarball matches it). **Rules:**
- The **tarball wins**; `www-new` only fills gaps. Don't change the overlays back
  to `cp -f`.
- A broken in-game image is almost always a *missing/corrupt asset in the web
  root*, **not** an engine bug. The image-server prefix is blanked at boot, so
  paths are same-origin `/image/...`; a broken image is a 404 or a corrupt file,
  not a bad URL.
- `.gitattributes` marks `*.gif/*.png/...` as `binary` so checkouts can't
  re-corrupt them. **Keep it.** When adding image assets, verify they decode
  (`file x.gif` / open them) before committing.
- The `www-new`-exclusive assets with **no tarball fallback** (the
  `image/as_game/planets/` thumbnails and the `encyclopedia/special_ops/*` icons)
  were CRLF-corrupted and are **now repaired** in the served tree.
- A legacy Korean "under construction" placeholder was served for 35 unfinished
  art slots (the black market, 17 diplomacy spy-op icons, 13 fleet-action
  buttons, `ending_score` / `retire` / `event/meeting` / `result/new_player_assign`).
  `setup-web.sh` now swaps every served copy (matched by content hash) for a clean
  English `placeholder_en.gif`; the black-market no-item/error/bid-result slots
  instead reuse the existing `title_black_market.gif` banner.

## Gotchas
- `CString → char*` now returns `""` (not `NULL`) for empty strings. Old
  `if (x != NULL)` checks can emit empty UI elements; guard at the source with
  `if (!x || !*x)`.
- The UI font is normalized to **Times New Roman** at web-root assembly
  (`docker/setup-web.sh`) — keep it; that sed is idempotent and bounded.
- Race ids `1..10` map to image folders under `/image/as_game/race/<name>/` in
  `src/script/race.en` order (Human … Xesperados).
- **Hosting box:** the NUC's NVMe drive drops out under heavy disk I/O
  (replacement pending), and the box then **reboots itself** (`errors=panic` +
  `kernel.panic=10`). A 2–3 minute outage of both sites plus a fresh uptime
  means exactly that, not your deploy. The kernel's last words are in
  `/var/lib/systemd/pstore/`. Details and the settings not to remove:
  `docker/deploy-nuc.md` → *Box notes*.
