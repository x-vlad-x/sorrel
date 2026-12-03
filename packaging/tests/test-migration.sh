#!/bin/bash
# test-migration.sh — local test of the profile migration in packaging/sorrel-launcher (WORKSTATION,
# no root, nothing outside a temporary directory is touched). Every case builds a fake HOME with
# a Furifox profile root (legacy ~/.mozilla/furifox or XDG ~/.config/mozilla/furifox), runs the
# launcher with a stub browser binary (SORREL_APP_BIN) and checks the result.
#   packaging/tests/test-migration.sh [SHELL]     SHELL runs the launcher (default: sh; e.g. dash,
#                                                 "busybox sh", "bash --posix")
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
LAUNCHER="$HERE/../sorrel-launcher"
RUNSH="${1:-sh}"
T=$(mktemp -d "${TMPDIR:-/tmp}/sorrel migration.XXXXXX")   # a space on purpose
trap 'kill $SLEEPER 2>/dev/null; rm -rf "$T"' EXIT
SLEEPER=""
fails=0
pass() { echo "PASS $*"; }
fail() { echo "FAIL $*"; fails=$((fails + 1)); }
check() { local name="$1"; shift; if "$@"; then pass "$name"; else fail "$name"; fi; }

# stub application dir: the "browser" records its arguments
APPDIR="$T/usr lib/sorrel"
mkdir -p "$APPDIR" "$T/bin"
cat > "$APPDIR/sorrel" <<'EOF'
#!/bin/sh
printf '%s\n' "$@" > "$STUB_ARGS"
EOF
chmod +x "$APPDIR/sorrel"
cp "$HERE/../sorrel-pwa-runtime" "$APPDIR/sorrel-pwa-runtime"
# notify-send stub (never show a real notification)
cat > "$T/bin/notify-send" <<'EOF'
#!/bin/sh
printf '%s\n' "$*" >> "$STUB_NOTIFY"
EOF
chmod +x "$T/bin/notify-send"

HASH_OLD=4F96D1932A9F858E   # [Install<hash>] of /usr/lib/furifox (value does not matter here)
# make_root DIR: Furifox root with two profiles; the dedicated default of the Furifox install is
# "xyz.default-release", while the legacy Default=1 is on "abc.default"
make_root() {
  local r="$1"
  mkdir -p "$r/abc.default" "$r/xyz.default-release/storage"
  cat > "$r/profiles.ini" <<EOF
[Install$HASH_OLD]
Default=xyz.default-release
Locked=1

[Profile1]
Name=default-release
IsRelative=1
Path=xyz.default-release

[Profile0]
Name=default
IsRelative=1
Path=abc.default
Default=1

[General]
StartWithLastProfile=1
Version=2

EOF
  printf '[%s]\nDefault=xyz.default-release\nLocked=1\n\n' "$HASH_OLD" > "$r/installs.ini"
  printf '[Compatibility]\nLastVersion=161.0_20261130000000/20261130000000\nLastOSABI=Linux_aarch64-gcc3\nLastPlatformDir=/usr/lib/furifox\nLastAppDir=/usr/lib/furifox/browser\n\n' \
    > "$r/xyz.default-release/compatibility.ini"
  printf '[Compatibility]\nLastVersion=128.0_20240101000000/20240101000000\nLastPlatformDir=/usr/lib/firefox\nLastAppDir=/usr/lib/firefox/browser\n' \
    > "$r/abc.default/compatibility.ini"
  echo "user data" > "$r/xyz.default-release/storage/data.txt"
  echo "places" > "$r/xyz.default-release/places.sqlite"
}

# new_home NAME: empty fake home; sets H
new_home() {
  H="$T/$1/home dir"
  mkdir -p "$H/.local/share"
  export STUB_ARGS="$T/$1/args" STUB_NOTIFY="$T/$1/notify"
}

# run_launcher [ENV=VAL...]: launcher with the fake home; output in $OUT, status in $RC
run_launcher() {
  OUT=$(env -i PATH="$T/bin:/usr/bin:/bin" HOME="$H" SORREL_APP_BIN="$APPDIR/sorrel" \
        STUB_ARGS="$STUB_ARGS" STUB_NOTIFY="$STUB_NOTIFY" "$@" \
        $RUNSH "$LAUNCHER" --new-window "https://example.org/a b" 2>&1)
  RC=$?
}

profile_section_default() {   # prints the Path of every [Profile*] with Default=1
  awk '/^\[/{if (d) print path; p=($0 ~ /^\[Profile/); path=""; d=0; next}
       p && /^Path=/{path=substr($0,6)} p && /^Default=1$/{d=1} END{if (d) print path}' "$1/profiles.ini"
}

echo "--- 1. legacy layout (~/.mozilla/furifox, system firefox data next to it)"
new_home legacy
mkdir -p "$H/.mozilla/firefox"; echo keep > "$H/.mozilla/firefox/profiles.ini"
make_root "$H/.mozilla/furifox"
mkdir -p "$H/.cache/mozilla/furifox/xyz.default-release"; echo c > "$H/.cache/mozilla/furifox/xyz.default-release/cache2"
run_launcher
NEW="$H/.config/sorrel/sorrel"
check "browser started" test "$RC" = 0 -a -f "$STUB_ARGS"
check "arguments passed unchanged" test "$(cat "$STUB_ARGS" 2>/dev/null)" = "$(printf '%s\n' --new-window 'https://example.org/a b')"
check "data moved to new root" test -f "$NEW/xyz.default-release/storage/data.txt"
check "old root is a symlink to the new root" test -L "$H/.mozilla/furifox" -a "$(readlink "$H/.mozilla/furifox")" = "$NEW"
check "system firefox data untouched" test "$(cat "$H/.mozilla/firefox/profiles.ini")" = keep
check "Default=1 only on the dedicated default" test "$(profile_section_default "$NEW")" = xyz.default-release
check "no [Install*] section left" bash -c '! grep -q "^\[Install" "$1"' _ "$NEW/profiles.ini"
check "other sections kept" grep -q '^StartWithLastProfile=1' "$NEW/profiles.ini"
check "installs.ini moved to backup" test ! -e "$NEW/installs.ini" -a -f "$NEW/installs.ini.furifox-migration.bak"
check "profiles.ini backup has the old content" grep -q "^\[Install$HASH_OLD\]" "$NEW/profiles.ini.furifox-migration.bak"
check "LastPlatformDir rewritten" grep -qx "LastPlatformDir=$APPDIR" "$NEW/xyz.default-release/compatibility.ini"
check "LastAppDir rewritten" grep -qx "LastAppDir=$APPDIR/browser" "$NEW/xyz.default-release/compatibility.ini"
check "other compat values kept" grep -q '^LastVersion=161.0_' "$NEW/xyz.default-release/compatibility.ini"
check "foreign LastPlatformDir untouched" grep -qx 'LastPlatformDir=/usr/lib/firefox' "$NEW/abc.default/compatibility.ini"
check "stamp written" test -f "$NEW/.migrated-from-furifox"
check "no pending marker" test ! -e "$NEW/.furifox-migration-pending"
check "cache moved" test -f "$H/.cache/sorrel/sorrel/xyz.default-release/cache2" -a ! -e "$H/.cache/mozilla/furifox"
check "one log line" test "$(printf '%s\n' "$OUT" | grep -c 'sorrel:')" = 1
snap() { (cd "$H" && find . -printf '%p %y %s %l\n' | sort; cat "$NEW/profiles.ini" "$NEW"/*/compatibility.ini) | sha256sum; }
before=$(snap)
rm -f "$STUB_ARGS"
run_launcher
check "second run: browser started" test "$RC" = 0 -a -f "$STUB_ARGS"
check "second run: no change" test "$before" = "$(snap)"
check "second run: silent" test -z "$OUT"

echo "--- 2. XDG layout (~/.config/mozilla/furifox, XDG_CONFIG_HOME unset)"
new_home xdg
make_root "$H/.config/mozilla/furifox"
run_launcher
NEW="$H/.config/sorrel/sorrel"
check "browser started" test "$RC" = 0 -a -f "$STUB_ARGS"
check "data moved" test -f "$NEW/xyz.default-release/places.sqlite"
check "old root is a symlink" test -L "$H/.config/mozilla/furifox"
check "Default=1 on the dedicated default" test "$(profile_section_default "$NEW")" = xyz.default-release
check "LastPlatformDir rewritten" grep -qx "LastPlatformDir=$APPDIR" "$NEW/xyz.default-release/compatibility.ini"

echo "--- 3. custom XDG_CONFIG_HOME, no install section (only Default=1)"
new_home xdgcustom
CFG="$T/xdgcustom/my config"
make_root "$CFG/mozilla/furifox"
sed -i '/^\[Install/,/^$/d' "$CFG/mozilla/furifox/profiles.ini"; rm "$CFG/mozilla/furifox/installs.ini"
run_launcher XDG_CONFIG_HOME="$CFG"
NEW="$CFG/sorrel/sorrel"
check "browser started" test "$RC" = 0 -a -f "$STUB_ARGS"
check "data moved under XDG_CONFIG_HOME" test -f "$NEW/xyz.default-release/storage/data.txt"
check "fallback Default=1 kept" test "$(profile_section_default "$NEW")" = abc.default

echo "--- 4. SORREL_NO_MIGRATE=1"
new_home nomigrate
make_root "$H/.mozilla/furifox"
run_launcher SORREL_NO_MIGRATE=1
check "browser started" test "$RC" = 0 -a -f "$STUB_ARGS"
check "nothing moved" test -d "$H/.mozilla/furifox" -a ! -L "$H/.mozilla/furifox" -a ! -e "$H/.config/sorrel"
check "profiles.ini untouched" grep -q '^\[Install' "$H/.mozilla/furifox/profiles.ini"

echo "--- 5. Furifox running (process named furifox)"
new_home running
make_root "$H/.mozilla/furifox"
cp "$(command -v sleep)" "$T/furifox"
"$T/furifox" 30 & SLEEPER=$!
sleep 0.2
run_launcher
check "browser not started" test "$RC" != 0 -a ! -e "$STUB_ARGS"
check "nothing moved" test -d "$H/.mozilla/furifox" -a ! -L "$H/.mozilla/furifox" -a ! -e "$H/.config/sorrel/sorrel"
check "user told" grep -q 'still running' "$STUB_NOTIFY"
kill "$SLEEPER" 2>/dev/null; wait "$SLEEPER" 2>/dev/null; SLEEPER=""

echo "--- 6. live profile lock (process with another name)"
new_home locked
make_root "$H/.mozilla/furifox"
sleep 30 & SLEEPER=$!
ln -s "127.0.1.1:+$SLEEPER" "$H/.mozilla/furifox/xyz.default-release/lock"
run_launcher
check "browser not started" test "$RC" != 0 -a ! -e "$STUB_ARGS"
check "nothing moved" test -d "$H/.mozilla/furifox" -a ! -L "$H/.mozilla/furifox"
kill "$SLEEPER" 2>/dev/null; wait "$SLEEPER" 2>/dev/null
echo "--- 7. same lock, process gone (stale lock after a crash)"
run_launcher
check "browser started" test "$RC" = 0 -a -f "$STUB_ARGS"
check "data moved" test -f "$H/.config/sorrel/sorrel/xyz.default-release/storage/data.txt"
SLEEPER=""

echo "--- 8. Sorrel root already exists: no migration"
new_home both
make_root "$H/.mozilla/furifox"
mkdir -p "$H/.config/sorrel/sorrel"; echo mine > "$H/.config/sorrel/sorrel/profiles.ini"
run_launcher
check "browser started" test "$RC" = 0 -a -f "$STUB_ARGS"
check "old root untouched" test -d "$H/.mozilla/furifox" -a ! -L "$H/.mozilla/furifox"
check "new root untouched" test "$(cat "$H/.config/sorrel/sorrel/profiles.ini")" = mine

echo "--- 8b. unused Sorrel root (created by a -profile run, no profiles.ini): set aside, then moved"
new_home stray
make_root "$H/.config/mozilla/furifox"
mkdir -p "$H/.config/sorrel/sorrel/Profile Groups" "$H/.cache/sorrel/sorrel" "$H/.cache/mozilla/furifox"
echo stray > "$H/.config/sorrel/sorrel/Profile Groups/x"; echo c > "$H/.cache/mozilla/furifox/c"
run_launcher
check "browser started" test "$RC" = 0 -a -f "$STUB_ARGS"
check "Furifox data moved" test -f "$H/.config/sorrel/sorrel/profiles.ini" -a -L "$H/.config/mozilla/furifox"
check "cache moved past an empty cache dir" test -f "$H/.cache/sorrel/sorrel/c"
check "unused root kept aside" test "$(cat "$H/.config/sorrel/sorrel.unused-before-migration/Profile Groups/x")" = stray
run_launcher
check "second run: no change" test -d "$H/.config/sorrel/sorrel.unused-before-migration" -a ! -e "$H/.config/sorrel/sorrel.unused-before-migration.1"

echo "--- 9. interrupted after the move (pending marker): finished on the next start"
new_home resume
make_root "$H/.config/mozilla/furifox"
mkdir -p "$H/.config/sorrel"
echo "$H/.config/mozilla/furifox" > "$H/.config/mozilla/furifox/.furifox-migration-pending"
mv "$H/.config/mozilla/furifox" "$H/.config/sorrel/sorrel"
run_launcher
NEW="$H/.config/sorrel/sorrel"
check "browser started" test "$RC" = 0 -a -f "$STUB_ARGS"
check "Default=1 set" test "$(profile_section_default "$NEW")" = xyz.default-release
check "stamp written, marker gone" test -f "$NEW/.migrated-from-furifox" -a ! -e "$NEW/.furifox-migration-pending"

echo "--- 10. web app runtime linked by Furifox is re-pointed to Sorrel"
new_home pwa
RT="$H/.local/share/firefoxpwa/runtime"
mkdir -p "$RT/defaults/pref" "$H/.local/share/firefoxpwa/runtime.before-furifox"
ln -s /usr/lib/furifox/furifox "$RT/firefox"; ln -s /usr/lib/furifox/furifox "$RT/firefox-bin"
ln -s /usr/lib/furifox/application.ini "$RT/application.ini"
echo old > "$RT/.furifox-runtime"; echo cfg > "$RT/_autoconfig.cfg"; echo js > "$RT/defaults/pref/autoconfig.js"
run_launcher
check "browser started" test "$RC" = 0 -a -f "$STUB_ARGS"
check "runtime points to Sorrel" test "$(readlink "$RT/firefox")" = "$APPDIR/sorrel" -a "$(readlink "$RT/application.ini")" = "$APPDIR/application.ini"
check "new marker, old marker gone" test -f "$RT/.sorrel-runtime" -a ! -e "$RT/.furifox-runtime"
check "patched files kept" test -f "$RT/_autoconfig.cfg" -a -f "$RT/defaults/pref/autoconfig.js"
check "backup renamed" test -d "$H/.local/share/firefoxpwa/runtime.before-sorrel" -a ! -e "$H/.local/share/firefoxpwa/runtime.before-furifox"
PWA_OUT=$(env -i PATH=/usr/bin:/bin HOME="$H" SORREL_APP_DIR="$APPDIR" bash "$APPDIR/sorrel-pwa-runtime" unlink 2>&1)
check "unlink restores the previous runtime" test "$PWA_OUT" = "previous runtime restored" -a -d "$RT" -a ! -e "$RT/firefox"

echo "---"
if [ "$fails" = 0 ]; then echo "all passed"; else echo "$fails failed"; fi
[ "$fails" = 0 ]
