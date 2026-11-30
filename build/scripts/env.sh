#!/usr/bin/env bash
# Source this file before any Furifox build command on the workstation:
#   source build/scripts/env.sh
# It only sets environment variables; it does not install anything.

# Works when sourced from bash and from zsh (zsh has no BASH_SOURCE; %x is the sourced file).
if [ -n "${BASH_VERSION:-}" ]; then
  _furifox_env="${BASH_SOURCE[0]}"
elif [ -n "${ZSH_VERSION:-}" ]; then
  eval '_furifox_env="${(%):-%x}"'
else
  _furifox_env="$0"
fi
FURIFOX_ROOT="$(cd "$(dirname "$_furifox_env")/../.." && pwd)"
unset _furifox_env
export FURIFOX_ROOT

# mach refuses any topsrcdir/objdir path containing a space ("VSCode Projects" does). Therefore the
# checkout and the objdir live in a space-free work dir, and src/firefox is only a symlink to it.
# realpath is what mach sees, so resolve the symlink here.
export FURIFOX_WORK="${FURIFOX_WORK:-$HOME/furifox-work}"

# Firefox source checkout (partial clone of mozilla-firefox/firefox), gitignored; symlink src/firefox -> $FURIFOX_WORK/firefox
export FURIFOX_SRC="${FURIFOX_SRC:-$(readlink -f "$FURIFOX_ROOT/src/firefox" 2>/dev/null || echo "$FURIFOX_WORK/firefox")}"

# Build outputs (outside the repo because of the space in its path)
export FURIFOX_OBJDIR="${FURIFOX_OBJDIR:-$FURIFOX_WORK/obj-aarch64-furifox}"

# Debian forky arm64 sysroot (built by build/sysroot/build-sysroot.sh, then extracted)
export FURIFOX_SYSROOT="${FURIFOX_SYSROOT:-$HOME/.mozbuild/sysroot-aarch64-linux-gnu}"

# The canonical mozconfig stays in the repo; mach gets a space-free symlink to it.
mkdir -p "$FURIFOX_WORK"
ln -sfn "$FURIFOX_ROOT/build/mozconfigs/furifox-aarch64.mozconfig" "$FURIFOX_WORK/mozconfig"
export MOZCONFIG="${MOZCONFIG:-$FURIFOX_WORK/mozconfig}"
export MOZBUILD_STATE_PATH="${MOZBUILD_STATE_PATH:-$HOME/.mozbuild}"

# rustup/cargo installed in user space without editing rc files
case ":$PATH:" in
  *":$HOME/.cargo/bin:"*) ;;
  *) export PATH="$HOME/.cargo/bin:$PATH" ;;
esac

# User-space extracted Arch packages (zip, nasm), so that no root is needed
for _p in zip nasm; do
  _d="$HOME/.local/opt/arch-userspace/$_p/usr/bin"
  if [ -d "$_d" ]; then
    case ":$PATH:" in *":$_d:"*) ;; *) export PATH="$_d:$PATH" ;; esac
  fi
done
unset _p _d

# An editor's Python venv may shadow /usr/bin/python3 in PATH; mach must use the system python.
export FURIFOX_PYTHON="${FURIFOX_PYTHON:-/usr/bin/python3}"

# sccache (if installed): local disk cache under build/cache (gitignored)
export SCCACHE_DIR="${SCCACHE_DIR:-$FURIFOX_ROOT/build/cache/sccache}"
export SCCACHE_CACHE_SIZE="${SCCACHE_CACHE_SIZE:-60G}"

# Phone access
export FURIFOX_PHONE_SSH="${FURIFOX_PHONE_SSH:-furios}"

mach() { (cd "$FURIFOX_SRC" && "$FURIFOX_PYTHON" ./mach "$@"); }
if [ -n "${BASH_VERSION:-}" ]; then export -f mach; fi
