# work-dir.sh — sets SORREL_WORK (the space-free work directory on the workstation) without any
# other side effect. Source it from workstation scripts that need the work dir but not the full
# build environment of env.sh (which also creates the mozconfig symlink and changes PATH):
#   . "$ROOT/build/scripts/work-dir.sh"
#
# Environment:
#   SORREL_WORK   used as is when set
#   FURIFOX_WORK  old name, still read for one release cycle
# Otherwise ~/sorrel-work, except that an existing ~/furifox-work is kept while ~/sorrel-work does
# not exist yet, so that the checkout, objdirs and caches do not have to move for the rename.
# Keep this in step with the same choice in env.sh.
# shellcheck shell=bash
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
