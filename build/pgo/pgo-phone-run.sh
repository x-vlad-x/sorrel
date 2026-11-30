#!/bin/bash
# pgo-phone-run.sh — run ON THE PHONE (copied by build/scripts/pgo.sh). One PGO training run of the
# INSTRUMENTED Furifox build in the live Phosh/Wayland session: fresh throw-away profile prepared by
# pgo_server.py, no Marionette, the corpus page quits the browser itself (Quitter add-on) so every
# process exits normally and writes its *.profraw.
#
# Usage: pgo-phone-run.sh BINARY PROFILE PROFRAW_DIR TIMEOUT_S URL [JARLOG]
# Prints "EXIT=<code>" (124 = timeout; the browser is then terminated, its data is incomplete).
# Never touches the user's profiles: PROFILE must be below /tmp/furifox-test/.
set -u
BIN="$1"; PROFILE="$2"; RAW="$3"; TMO="$4"; URL="$5"; JARLOG="${6:-}"
case "$PROFILE" in /tmp/furifox-test/*) ;; *) echo "refusing profile outside /tmp/furifox-test: $PROFILE" >&2; exit 2;; esac
mkdir -p "$RAW"

PHOC=$(pgrep -x phoc | head -1)
getenv() { tr '\0' '\n' < /proc/"$PHOC"/environ 2>/dev/null | grep -m1 "^$1=" | cut -d= -f2-; }
WAYLAND_DISPLAY_V=$(getenv WAYLAND_DISPLAY); WAYLAND_DISPLAY_V=${WAYLAND_DISPLAY_V:-wayland-0}
XDG_RUNTIME_DIR_V=$(getenv XDG_RUNTIME_DIR); XDG_RUNTIME_DIR_V=${XDG_RUNTIME_DIR_V:-/run/user/$(id -u)}
DBUS_V=$(getenv DBUS_SESSION_BUS_ADDRESS)

cd "$RAW" || exit 1
# The absolute LLVM_PROFILE_FILE directory is what the content/RDD/utility sandboxes open for
# writing in instrumented builds (security/sandbox/linux/broker/SandboxBrokerPolicyFactory.cpp).
timeout -k 30 "$TMO" env \
  WAYLAND_DISPLAY="$WAYLAND_DISPLAY_V" XDG_RUNTIME_DIR="$XDG_RUNTIME_DIR_V" \
  DBUS_SESSION_BUS_ADDRESS="$DBUS_V" XDG_SESSION_TYPE=wayland XDG_CURRENT_DESKTOP=Phosh:GNOME \
  MOZ_ENABLE_WAYLAND=1 EGL_PLATFORM=wayland GDK_GL=gles GSK_RENDERER=gl \
  __EGL_VENDOR_LIBRARY_FILENAMES=/usr/share/glvnd/egl_vendor.d/10_libhybris.json \
  LD_PRELOAD=libglesshadercache.so MOZ_CRASHREPORTER_DISABLE=1 XPCOM_DEBUG_BREAK=warn \
  LLVM_PROFILE_FILE="$RAW/default_%p_random_%m.profraw" ${JARLOG:+MOZ_JAR_LOG_FILE="$JARLOG"} \
  "$BIN" --new-instance --no-remote --profile "$PROFILE" "$URL" \
  >> "$RAW/run.log" 2>&1 < /dev/null
echo "EXIT=$?"
