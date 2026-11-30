#!/bin/bash
# launch_test_profile.sh — run ON THE PHONE. Launches a Firefox/Furifox binary with a
# throwaway profile inside the user's live Phosh/Wayland session environment, with
# Marionette enabled, and prints "<pid> <seconds-until-marionette-port-open>".
#
# Usage: launch_test_profile.sh [BINARY] [PROFILE_DIR] [BASE_DIR] [PORT] [URL]
#   BINARY      default /usr/lib/firefox/firefox   (Furifox: e.g. /opt/furifox/furifox)
#   PROFILE_DIR default /tmp/furifox-baseline/profile
#   BASE_DIR    default /tmp/furifox-baseline       (logs: stdout.log, moz.log)
#   PORT        default 2828                        (Marionette)
#   URL         default about:blank
# Env overrides: MOZ_LOG_MODULES (default "PlatformDecoderModule:3"), EXTRA_ARGS.
#
# Safety: never touches ~/.config/mozilla; always --new-instance --no-remote; refuses to
# start if a firefox process is already running that does NOT belong to BASE_DIR.
set -u
BINARY="${1:-/usr/lib/firefox/firefox}"
PROFILE="${2:-/tmp/furifox-baseline/profile}"
BASE="${3:-/tmp/furifox-baseline}"
PORT="${4:-2828}"
URL="${5:-about:blank}"
MOZ_LOG_MODULES="${MOZ_LOG_MODULES:-PlatformDecoderModule:3}"
EXTRA_ARGS="${EXTRA_ARGS:-}"

mkdir -p "$PROFILE" "$BASE"

# Refuse if some other firefox/furifox (user profile / PWA runtime) is running: Marionette could
# talk to it, and it would disturb measurements.
# Includes the installed furifox (process name; its paths contain "furifox" everywhere, hence -x).
other=$({ pgrep -fa 'firefox'; pgrep -xa 'furifox'; } | sort -u | grep -v "$BASE" | grep -v "$0" | grep -vE 'pgrep|bash -c' || true)
if [ -n "$other" ]; then
  echo "REFUSE: another firefox is running:" >&2; echo "$other" >&2; exit 2
fi

# Session env from the compositor (phoc) — fall back to systemd user env.
PHOC=$(pgrep -x phoc | head -1)
getenv() { tr '\0' '\n' < /proc/"$PHOC"/environ 2>/dev/null | grep -m1 "^$1=" | cut -d= -f2-; }
WAYLAND_DISPLAY_V=$(getenv WAYLAND_DISPLAY); [ -z "$WAYLAND_DISPLAY_V" ] && WAYLAND_DISPLAY_V=$(systemctl --user show-environment | grep -m1 '^WAYLAND_DISPLAY=' | cut -d= -f2-)
XDG_RUNTIME_DIR_V=$(getenv XDG_RUNTIME_DIR); [ -z "$XDG_RUNTIME_DIR_V" ] && XDG_RUNTIME_DIR_V=$(systemctl --user show-environment | grep -m1 '^XDG_RUNTIME_DIR=' | cut -d= -f2-)
DBUS_V=$(getenv DBUS_SESSION_BUS_ADDRESS); [ -z "$DBUS_V" ] && DBUS_V=$(systemctl --user show-environment | grep -m1 '^DBUS_SESSION_BUS_ADDRESS=' | cut -d= -f2-)
[ -z "$WAYLAND_DISPLAY_V" ] && WAYLAND_DISPLAY_V=wayland-0

# Startup-cache state before launch (mobile-config autoconfig sets InvalidateCaches=1)
if [ -f "$PROFILE/compatibility.ini" ]; then
  echo "compatibility.ini before: $(grep -E 'InvalidateCaches|LastVersion' "$PROFILE/compatibility.ini" | tr '\n' ' ')" >&2
  echo "startupCache before: $(ls "$PROFILE/startupCache" 2>/dev/null | wc -l) files" >&2
fi

# Firefox >= ~160 no longer understands --marionette-port / --remote-allow-system-access on the
# command line (prints "unrecognized command line flag" and listens on the default 2828): the port
# is set as a pref in the throwaway profile and chrome-context access (needed for about:support
# snapshots) is granted with MOZ_REMOTE_ALLOW_SYSTEM_ACCESS=1 (remote/components/RemoteAgent.sys.mjs
# in 161). The old flags are kept for FF151 (baseline); on newer builds they only produce a warning.
{
  echo "user_pref(\"marionette.port\", $PORT);"
} > "$PROFILE/user.js.furifox-launcher"
if [ -f "$PROFILE/user.js" ] && ! grep -q 'marionette.port' "$PROFILE/user.js"; then
  cat "$PROFILE/user.js.furifox-launcher" >> "$PROFILE/user.js"
elif [ ! -f "$PROFILE/user.js" ]; then
  cp "$PROFILE/user.js.furifox-launcher" "$PROFILE/user.js"
fi

cd "$BASE" || exit 1
T0=$(date +%s.%N)
nohup env \
  WAYLAND_DISPLAY="$WAYLAND_DISPLAY_V" XDG_RUNTIME_DIR="$XDG_RUNTIME_DIR_V" \
  DBUS_SESSION_BUS_ADDRESS="$DBUS_V" XDG_SESSION_TYPE=wayland XDG_CURRENT_DESKTOP=Phosh:GNOME \
  MOZ_ENABLE_WAYLAND=1 EGL_PLATFORM=wayland GDK_GL=gles GSK_RENDERER=gl \
  __EGL_VENDOR_LIBRARY_FILENAMES=/usr/share/glvnd/egl_vendor.d/10_libhybris.json \
  LD_PRELOAD=libglesshadercache.so MOZ_CRASHREPORTER_DISABLE=1 MOZ_REMOTE_ALLOW_SYSTEM_ACCESS=1 \
  MOZ_LOG="$MOZ_LOG_MODULES" MOZ_LOG_FILE="$BASE/moz.log" \
  "$BINARY" --new-instance --no-remote --profile "$PROFILE" \
  --marionette --marionette-port "$PORT" --remote-allow-system-access $EXTRA_ARGS "$URL" \
  > "$BASE/stdout.log" 2>&1 &
PID=$!

# Wait for the Marionette port (max 120 s)
for i in $(seq 1 1200); do
  if (exec 3<>/dev/tcp/127.0.0.1/"$PORT") 2>/dev/null; then exec 3>&-; break; fi
  if ! kill -0 "$PID" 2>/dev/null; then echo "$PID DIED" ; exit 3; fi
  sleep 0.1
done
T1=$(date +%s.%N)
echo "$PID $(echo "$T1 - $T0" | bc)"
