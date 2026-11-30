#!/usr/bin/env bash
# Source this file before any Sorrel build command on the workstation:
#   source build/scripts/env.sh
# It only sets environment variables; it does not install anything.
#
# Variables are named SORREL_*. Until the 162 rebase, each one still falls back to the same
# variable under its old FURIFOX_* name, so existing shell setups keep working for one cycle.

# Works when sourced from bash and from zsh (zsh has no BASH_SOURCE; %x is the sourced file).
if [ -n "${BASH_VERSION:-}" ]; then
  _sorrel_env="${BASH_SOURCE[0]}"
elif [ -n "${ZSH_VERSION:-}" ]; then
  eval '_sorrel_env="${(%):-%x}"'
else
  _sorrel_env="$0"
fi
SORREL_ROOT="$(cd "$(dirname "$_sorrel_env")/../.." && pwd)"
unset _sorrel_env
export SORREL_ROOT

# mach refuses any topsrcdir/objdir path containing a space ("VSCode Projects" does). Therefore the
# checkout and the objdir live in a space-free work dir, and src/firefox is only a symlink to it.
# realpath is what mach sees, so resolve the symlink here. An existing ~/furifox-work is used when
# ~/sorrel-work does not exist yet, so that the checkout and the caches do not have to move.
if [ -z "${SORREL_WORK:-}" ]; then
  if [ -n "${FURIFOX_WORK:-}" ]; then
    SORREL_WORK="$FURIFOX_WORK"
  elif [ ! -d "$HOME/sorrel-work" ] && [ -d "$HOME/furifox-work" ]; then
    SORREL_WORK="$HOME/furifox-work"
  else
    SORREL_WORK="$HOME/sorrel-work"
  fi
fi
export SORREL_WORK

# Firefox source checkout (partial clone of mozilla-firefox/firefox), gitignored; symlink src/firefox -> $SORREL_WORK/firefox
export SORREL_SRC="${SORREL_SRC:-${FURIFOX_SRC:-$(readlink -f "$SORREL_ROOT/src/firefox" 2>/dev/null || echo "$SORREL_WORK/firefox")}}"

# Build outputs (outside the repo because of the space in its path)
export SORREL_OBJDIR="${SORREL_OBJDIR:-$SORREL_WORK/obj-aarch64-sorrel}"

# Debian forky arm64 sysroot (built by build/sysroot/build-sysroot.sh, then extracted)
export SORREL_SYSROOT="${SORREL_SYSROOT:-${FURIFOX_SYSROOT:-$HOME/.mozbuild/sysroot-aarch64-linux-gnu}}"

# The canonical mozconfig stays in the repo; mach gets a space-free symlink to it.
mkdir -p "$SORREL_WORK"
ln -sfn "$SORREL_ROOT/build/mozconfigs/sorrel-aarch64.mozconfig" "$SORREL_WORK/mozconfig"
export MOZCONFIG="${MOZCONFIG:-$SORREL_WORK/mozconfig}"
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
export SORREL_PYTHON="${SORREL_PYTHON:-${FURIFOX_PYTHON:-/usr/bin/python3}}"

# sccache (if installed): local disk cache under build/cache (gitignored)
export SCCACHE_DIR="${SCCACHE_DIR:-$SORREL_ROOT/build/cache/sccache}"
export SCCACHE_CACHE_SIZE="${SCCACHE_CACHE_SIZE:-60G}"

# Phone access
export SORREL_PHONE_SSH="${SORREL_PHONE_SSH:-${FURIFOX_PHONE_SSH:-furios}}"

mach() { (cd "$SORREL_SRC" && "$SORREL_PYTHON" ./mach "$@"); }
if [ -n "${BASH_VERSION:-}" ]; then export -f mach; fi
