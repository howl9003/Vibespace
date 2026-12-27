#!/bin/bash
# entrypoint.sh — bring up MariaDB, initialize the Archspace DB on first boot,
# install the runtime layout, and start the game server (+ web tier).
set -e

DB_NAME="${DB_NAME:-Archspace}"
# The game and the web tier use their own database account with a random password
# made on this host. It is stored beside the database, never in the repository.
DB_USER=archspace
DB_PASS_FILE=/var/lib/mysql/.archspace_db_pass
# Volumes created before that change still have a root password: the one given in
# DB_PASS, or the published default. It is only used to get in once and retire it.
OLD_ROOT_PASS="${DB_PASS:-}"
LEGACY_ROOT_PASS=comconq1
SRC="${ARCHSPACE_SRC:-/build/archspace}"

log(){ echo "[entrypoint] $*"; }

# Optional delay before anything starts (STARTUP_DELAY seconds, from
# docker/deploy/.deploy.env). On a host running two editions, delaying one
# keeps their heavy startup I/O apart, and because turn timers are per player
# and start when the engine loads them, it also keeps their per-turn
# news-file write bursts apart afterwards.
if [ "${STARTUP_DELAY:-0}" -gt 0 ] 2>/dev/null; then
    log "STARTUP_DELAY: waiting ${STARTUP_DELAY}s before starting"
    sleep "$STARTUP_DELAY"
fi

# --- 1. MariaDB -------------------------------------------------------------
mkdir -p /run/mysqld && chown -R mysql:mysql /run/mysqld /var/lib/mysql
FIRST_BOOT=0
if [ ! -d /var/lib/mysql/mysql ]; then
    log "initializing MariaDB data dir"
    mariadb-install-db --user=mysql --datadir=/var/lib/mysql --auth-root-authentication-method=normal >/dev/null
    FIRST_BOOT=1
fi

log "starting MariaDB"
mariadbd --user=mysql >/var/log/archspace_mariadb.log 2>&1 &
MARIADB_PID=$!
root_login() {
    for p in "" "$OLD_ROOT_PASS" "$LEGACY_ROOT_PASS"; do
        export MYSQL_PWD="$p"
        mariadb -uroot -e "SELECT 1" >/dev/null 2>&1 && return 0
    done
    return 1
}
for i in $(seq 1 30); do root_login && break; sleep 1; done
root_login || { log "ERROR: cannot log in to MariaDB as root"; exit 1; }
M="mariadb -uroot"

# --- 2. DB init (first boot only) ------------------------------------------

if [ "$FIRST_BOOT" = "1" ] || ! $M -e "USE $DB_NAME" 2>/dev/null; then
    log "creating database + loading schema"
    $M -e "CREATE DATABASE IF NOT EXISTS $DB_NAME CHARACTER SET latin1;"
    $M "$DB_NAME" < "$SRC/src/apps/archspace/DB/all.sql"
    # modern auth tables (new accounts/sessions store; replaces legacy portal)
    [ -f /build/web/auth/schema.sql ] && $M "$DB_NAME" < /build/web/auth/schema.sql || true
fi

# --- 2a. database accounts (idempotent, every boot) -------------------------
# root: only the container's own root user, over the local socket, no password.
# archspace: this one database only.
if [ "$(wc -c 2>/dev/null < "$DB_PASS_FILE")" != 48 ]; then
    log "creating a random database password"
    ( umask 077; od -An -N24 -tx1 /dev/urandom | tr -d ' \n' > "$DB_PASS_FILE" )
fi
DB_PASS="$(cat "$DB_PASS_FILE")"
{
    for h in localhost 127.0.0.1; do
        echo "CREATE USER IF NOT EXISTS '$DB_USER'@'$h' IDENTIFIED BY '$DB_PASS';"
        echo "ALTER USER '$DB_USER'@'$h' IDENTIFIED BY '$DB_PASS';"
        echo "GRANT ALL PRIVILEGES ON \`$DB_NAME\`.* TO '$DB_USER'@'$h';"
    done
    # Accounts mariadb-install-db makes: anonymous users and extra roots.
    $M -N -B -e "SELECT CONCAT('DROP USER IF EXISTS ', QUOTE(User), '@', QUOTE(Host), ';')
                 FROM mysql.user WHERE User='' OR (User='root' AND Host<>'localhost');"
    echo "ALTER USER 'root'@'localhost' IDENTIFIED VIA unix_socket;"
    echo "FLUSH PRIVILEGES;"
} | $M || { log "ERROR: could not set up the database accounts"; exit 1; }
unset MYSQL_PWD
export DB_USER DB_PASS DB_NAME

# ensure non-strict mode for the live connection too
$M -e "SET GLOBAL sql_mode='NO_ENGINE_SUBSTITUTION';" 2>/dev/null || true

# --- 2b. lightweight schema migrations (idempotent, every boot) ------------
# Existing DBs don't re-run all.sql, so widen columns here. Guarded by the
# current type so we don't rebuild the table on every restart. Fresh DBs are
# already created at the new width and skip the ALTER.
PLAYER_NAME_TYPE=$($M -N -B "$DB_NAME" -e "SELECT COLUMN_TYPE FROM information_schema.COLUMNS WHERE TABLE_SCHEMA='$DB_NAME' AND TABLE_NAME='player' AND COLUMN_NAME='name';" 2>/dev/null)
if [ -n "$PLAYER_NAME_TYPE" ] && [ "$PLAYER_NAME_TYPE" != "char(40)" ]; then
    log "migrating: player.name $PLAYER_NAME_TYPE -> char(40)"
    $M "$DB_NAME" -e "ALTER TABLE player MODIFY name char(40) NOT NULL;" || true
fi

# Attack templates (saved offence deployments). Additive only -- existing DBs
# never re-run all.sql, so create these if absent. Mirrors plan/defense_fleet
# but kept in their own tables so they never leak into defender plan scans.
$M "$DB_NAME" -e "CREATE TABLE IF NOT EXISTS attack_plan (
    owner int NOT NULL, id int NOT NULL,
    name char(40) NOT NULL, capital int NOT NULL,
    PRIMARY KEY(owner, id));" || true
$M "$DB_NAME" -e "CREATE TABLE IF NOT EXISTS attack_fleet (
    owner int NOT NULL, plan_id int NOT NULL, fleet_id int NOT NULL,
    command int NOT NULL, x int NOT NULL, y int NOT NULL,
    PRIMARY KEY(owner, plan_id, fleet_id));" || true

# battle_record.result_report: both-sides manifest + ships killed, captured at
# battle time so the report-detail page can show it. Additive trailing column;
# existing DBs never re-run all.sql, so add it if absent. It MUST be the last
# column (the engine reads battle_record via SELECT * by positional index, and
# STORE_RESULT_REPORT is the final index). ADD COLUMN IF NOT EXISTS is idempotent.
$M "$DB_NAME" -e "ALTER TABLE battle_record ADD COLUMN IF NOT EXISTS result_report text;" || true

# class.weapon8..10 / weapon_number8..10: widen ship designs from 7 to 10 weapon
# slots (Astral Carrier uses 8, Suncrusher 10). The engine reads the class table
# via SELECT * by positional index, so these MUST sit contiguously in the weapon
# block -- ADD ... AFTER places them correctly; appending at the table end would
# misalign device/time/cost reads. IF NOT EXISTS keeps it idempotent; fresh DBs
# already have them from all.sql and skip the ALTER.
$M "$DB_NAME" -e "ALTER TABLE class
    ADD COLUMN IF NOT EXISTS weapon8  int NOT NULL DEFAULT 0 AFTER weapon7,
    ADD COLUMN IF NOT EXISTS weapon9  int NOT NULL DEFAULT 0 AFTER weapon8,
    ADD COLUMN IF NOT EXISTS weapon10 int NOT NULL DEFAULT 0 AFTER weapon9,
    ADD COLUMN IF NOT EXISTS weapon_number8  int NOT NULL DEFAULT 0 AFTER weapon_number7,
    ADD COLUMN IF NOT EXISTS weapon_number9  int NOT NULL DEFAULT 0 AFTER weapon_number8,
    ADD COLUMN IF NOT EXISTS weapon_number10 int NOT NULL DEFAULT 0 AFTER weapon_number9;" || true

# admiral 4-skill commander model: the old per-skill columns (siege_planet,
# blockade, raid, privateer, siege_repelling, break_blockade, prevent_raid,
# interpretation -- each with _up_level) were replaced by offense/defense
# (maneuver + detection were already present and are kept). The engine reads
# the admiral table via SELECT * positionally, so existing DBs MUST be
# restructured to the exact new column order or commander loading misaligns.
# Guarded on the presence of the old 'siege_planet' column so it runs once on
# an old-schema DB and is a no-op on fresh/already-migrated DBs. Existing
# admirals keep maneuver/detection and start untrained (-10) in offense/defense,
# matching a freshly generated admiral.
ADMIRAL_OLD_SCHEMA=$($M -N -B "$DB_NAME" -e "SELECT COUNT(*) FROM information_schema.COLUMNS WHERE TABLE_SCHEMA='$DB_NAME' AND TABLE_NAME='admiral' AND COLUMN_NAME='siege_planet';" 2>/dev/null)
if [ "$ADMIRAL_OLD_SCHEMA" = "1" ]; then
    log "migrating: admiral skills -> 4-skill model (offense/defense/maneuver/detection)"
    $M "$DB_NAME" -e "ALTER TABLE admiral
        ADD COLUMN offense          smallint(3) NOT NULL DEFAULT -10 AFTER efficiency,
        ADD COLUMN offense_up_level smallint(3) NOT NULL DEFAULT -10 AFTER offense,
        ADD COLUMN defense          smallint(3) NOT NULL DEFAULT -10 AFTER offense_up_level,
        ADD COLUMN defense_up_level smallint(3) NOT NULL DEFAULT -10 AFTER defense,
        DROP COLUMN siege_planet,    DROP COLUMN siege_planet_up_level,
        DROP COLUMN blockade,        DROP COLUMN blockade_up_level,
        DROP COLUMN raid,            DROP COLUMN raid_up_level,
        DROP COLUMN privateer,       DROP COLUMN privateer_up_level,
        DROP COLUMN siege_repelling, DROP COLUMN siege_repelling_up_level,
        DROP COLUMN break_blockade,  DROP COLUMN break_blockade_up_level,
        DROP COLUMN prevent_raid,    DROP COLUMN prevent_raid_up_level,
        DROP COLUMN interpretation,  DROP COLUMN interpretation_up_level;" || true
fi

# Fleet Academy schema (additive + idempotent, safe on every boot). 'academy' is
# appended LAST on admiral so it can never shift a positional index in the admiral
# SELECT * read. player_pref is read by named columns, so its new columns are
# position-independent. academy_ship mirrors docked_ship. All ADD/CREATE use
# IF NOT EXISTS -> no-op on fresh (all.sql) and already-migrated DBs.
log "migrating: Fleet Academy schema (admiral.academy, player_pref flags, academy_ship)"
$M "$DB_NAME" -e "ALTER TABLE admiral
    ADD COLUMN IF NOT EXISTS academy tinyint(1) NOT NULL DEFAULT 0;" || true
$M "$DB_NAME" -e "ALTER TABLE player_pref
    ADD COLUMN IF NOT EXISTS academy_auto_enroll int(11) NOT NULL DEFAULT 0,
    ADD COLUMN IF NOT EXISTS academy_next_train  int(11) NOT NULL DEFAULT 0;" || true
$M "$DB_NAME" -e "CREATE TABLE IF NOT EXISTS academy_ship (
    owner int NOT NULL, design_id int NOT NULL, number int NOT NULL,
    PRIMARY KEY(owner, design_id));" || true

# Follow CVS: the known-tech store keeps the 3 advanced categories (upgrade /
# schematics / amatter) so acquired Upgrade/Schematics/Advanced-Matter techs
# persist. Additive char(10) columns (empty = none known); existing players keep
# their info/life/matter/social and start untrained in the advanced categories.
# IF NOT EXISTS -> no-op on fresh (all.sql) and already-migrated DBs.
log "migrating: tech table -> 7 categories (upgrade, schematics, amatter)"
$M "$DB_NAME" -e "ALTER TABLE tech
    ADD COLUMN IF NOT EXISTS upgrade    char(10) NOT NULL DEFAULT '',
    ADD COLUMN IF NOT EXISTS schematics char(10) NOT NULL DEFAULT '',
    ADD COLUMN IF NOT EXISTS amatter    char(10) NOT NULL DEFAULT '';" || true

# --- 3. runtime layout ------------------------------------------------------
# Invoke via `sh` (not as an executable) so these still run when the scripts are
# bind-mounted from a host checkout that didn't preserve the +x bit.
log "installing runtime layout + game content"
ARCHSPACE_SRC="$SRC" sh /usr/local/bin/setup-runtime.sh

# --- 4. web tier (assemble web root, php-fpm, fcgiwrap, nginx) --------------
log "assembling web root"
ARCHSPACE_TARBALL=/build/archspace.tar.gz AUTH_SRC=/build/web/auth \
    sh /usr/local/bin/setup-web.sh || true

# Enable our nginx site
if [ -f /etc/nginx/sites-available/archspace ]; then
    ln -sfn /etc/nginx/sites-available/archspace /etc/nginx/sites-enabled/default
fi

# php-fpm: pass DB_* env to workers (clear_env=no) and expose a stable socket.
PHP_FPM_BIN="$(command -v php-fpm8.3 || command -v php-fpm || true)"
PHP_POOL="$(ls /etc/php/*/fpm/pool.d/www.conf 2>/dev/null | head -1)"
if [ -n "$PHP_POOL" ]; then
    sed -i 's#^;\?listen = .*#listen = /run/php/php-fpm.sock#' "$PHP_POOL"
    sed -i 's#^;\?clear_env = .*#clear_env = no#' "$PHP_POOL"
    grep -q '^clear_env' "$PHP_POOL" || echo 'clear_env = no' >> "$PHP_POOL"
    # The SSE push bridge (events.php) holds one worker per connected player for
    # up to ~55s, so give the pool plenty of headroom beyond the default 5.
    PHP_FPM_MAX_CHILDREN="${PHP_FPM_MAX_CHILDREN:-50}"
    sed -i "s#^;\?pm.max_children = .*#pm.max_children = ${PHP_FPM_MAX_CHILDREN}#" "$PHP_POOL"
    sed -i 's#^;\?pm = .*#pm = dynamic#' "$PHP_POOL"
    sed -i 's#^;\?pm.start_servers = .*#pm.start_servers = 8#' "$PHP_POOL"
    sed -i 's#^;\?pm.min_spare_servers = .*#pm.min_spare_servers = 4#' "$PHP_POOL"
    sed -i 's#^;\?pm.max_spare_servers = .*#pm.max_spare_servers = 16#' "$PHP_POOL"
    # Allow the legacy logout shims (/game_logout.phtml, /logout.phtml) to run.
    # PHP-FPM's security.limit_extensions defaults to ".php", so a .phtml script
    # is refused with "Access denied" even after nginx routes it here.
    sed -i 's#^;\?security.limit_extensions = .*#security.limit_extensions = .php .phtml#' "$PHP_POOL"
    grep -q '^security.limit_extensions' "$PHP_POOL" || echo 'security.limit_extensions = .php .phtml' >> "$PHP_POOL"
fi
mkdir -p /run/php
export DB_HOST="${DB_HOST:-127.0.0.1}" DB_USER \
       DB_PASS DB_NAME="${DB_NAME:-Archspace}" \
       SMTP_HOST="${SMTP_HOST:-}" SMTP_PORT="${SMTP_PORT:-}" \
       SMTP_USER="${SMTP_USER:-}" SMTP_PASS="${SMTP_PASS:-}" SMTP_FROM="${SMTP_FROM:-}"
[ -n "$PHP_FPM_BIN" ] && { log "starting php-fpm"; "$PHP_FPM_BIN" -D 2>/dev/null || true; }

# fcgiwrap: runs the as-cgi adapter for *.as requests
if command -v fcgiwrap >/dev/null 2>&1 && [ -x /usr/local/bin/as-cgi ]; then
    log "starting fcgiwrap (as-cgi adapter)"
    rm -f /run/fcgiwrap.sock
    # Unprivileged, and only nginx's own user may connect.
    install -d -o www-data -g www-data -m 0750 /run/fcgiwrap
    rm -f /run/fcgiwrap/fcgiwrap.sock
    setpriv --reuid=www-data --regid=www-data --clear-groups --no-new-privs \
        env -u DB_USER -u DB_PASS -u SMTP_USER -u SMTP_PASS \
        fcgiwrap -s unix:/run/fcgiwrap/fcgiwrap.sock >/var/log/archspace/fcgiwrap.log 2>&1 &
    sleep 1
fi

log "starting nginx"
nginx 2>/dev/null || nginx -g 'daemon on;' 2>/dev/null || true

# --- 5. game server ---------------------------------------------------------
log "starting Archspace game server (listens on 12350, localhost)"
trap 'kill -TERM "$GAME_PID" "$MARIADB_PID" 2>/dev/null; wait' TERM INT
# The engine parses untrusted input, so it does not run as root. Existing volumes
# were written by root: hand them over once (the top directory is changed last,
# so an interrupted run is repeated).
id archspace >/dev/null 2>&1 || useradd --uid 1500 --user-group --no-create-home --shell /usr/sbin/nologin archspace
for d in /var/archspace /var/log/archspace /var/www/localhost/htdocs/encyclopedia; do
    if [ "$(stat -c %U "$d")" != archspace ]; then
        log "giving $d to the archspace user"
        find "$d" -mindepth 1 ! -user archspace -exec chown -h archspace:archspace {} +
        chown archspace:archspace "$d"
    fi
done
# setup-web/setup-runtime write a few files here as root on every boot
find /var/archspace /var/www/localhost/htdocs/encyclopedia -user root -exec chown -h archspace:archspace {} +
chown root:archspace /etc/archspace/archspace.config && chmod 640 /etc/archspace/archspace.config
setpriv --reuid=archspace --regid=archspace --init-groups --no-new-privs \
    env -u DB_USER -u DB_PASS -u SMTP_USER -u SMTP_PASS /usr/sbin/archspace &
GAME_PID=$!

# wait for the game to listen, then report
for i in $(seq 1 20); do
    if ss -ltn 2>/dev/null | grep -q ':12350'; then log "game server is LISTENING on 12350"; break; fi
    sleep 1
done

# --- 6. static encyclopedia: same-origin image paths -----------------------
# The engine regenerates the login encyclopedia under $WWW/encyclopedia during
# game load() -- which runs HERE, after setup-web.sh (step 4) assembled the web
# root -- emitting the literal, unsubstituted $IMAGE_SERVER_URL token into every
# <IMG SRC>/preload. That token is only blanked at request time for dynamic *.as
# pages; these files are served statically by nginx (location / -> try_files), so
# the token leaks verbatim and every encyclopedia image 404s. mImageServerURL is
# "" by design (same-origin), so blank the leftover token now that generation is
# done -> paths become same-origin /image/.... Bounded to the generated tree and
# idempotent (re-running on already-blanked files is a no-op). This MUST live
# here, not in setup-web.sh: the engine rewrites these files on every boot AFTER
# setup-web.sh runs, so a sed there would be clobbered ~1s later.
WWW=/var/www/localhost/htdocs
if [ -d "$WWW/encyclopedia" ]; then
    log "blanking leftover \$IMAGE_SERVER_URL token in static encyclopedia HTML"
    find "$WWW/encyclopedia" -name '*.html' -print0 \
        | xargs -0 -r sed -i 's/\$IMAGE_SERVER_URL//g'
fi

wait "$GAME_PID"
