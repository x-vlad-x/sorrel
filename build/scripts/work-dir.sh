# work-dir.sh — sets SORREL_WORK (the space-free work directory on the workstation) without any
# other side effect. Source it from workstation scripts that need the work dir but not the full
# build environment of env.sh (which also creates the mozconfig symlink and changes PATH):
#   . "$ROOT/build/scripts/work-dir.sh"
#
# Environment:
#   SORREL_WORK   used as is when set, otherwise ~/sorrel-work (the same choice as in env.sh)
# shellcheck shell=bash
SORREL_WORK="${SORREL_WORK:-$HOME/sorrel-work}"
export SORREL_WORK
