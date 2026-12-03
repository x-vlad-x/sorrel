#!/usr/bin/env bash
# lint.sh — static checks that need neither the Firefox source nor the phone.
#
#   ci/lint.sh
#
# Runs on the WORKSTATION and in the GitHub workflow (.github/workflows/lint.yml):
# shell syntax of every script, the profile-moving launcher's test suite, JavaScript syntax of the
# mobile shell, the autoconfig loader and the test helpers, Python byte-compilation, and the desktop
# entries and AppStream metadata when desktop-file-validate / appstreamcli are installed.
# It does not build anything and does not check the Firefox patches (ci/check-rebase.sh does).
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
fail=0
step() { printf '== %s\n' "$*"; }
run() { "$@" || { printf 'FAILED: %s\n' "$*"; fail=1; }; }

step "shell syntax"
while IFS= read -r -d '' f; do run bash -n "$f"; done < <(git ls-files -z '*.sh' packaging/sorrel-pwa-runtime)
run sh -n packaging/sorrel-launcher

step "launcher migration tests"
run packaging/tests/test-migration.sh >/dev/null

step "JavaScript syntax"
if command -v node >/dev/null; then
  while IFS= read -r -d '' f; do
    case $f in
      *.mjs) run node --check --input-type=module < "$f" ;;
      *) run node --check "$f" ;;
    esac
  done < <(git ls-files -z 'mobile-ui/*.mjs' 'config/autoconfig/mobile-ui-autoconfig.js' 'tests/*.js' 'tools/*.js' 'bench/*.js')
else
  echo "node not installed, skipped"
fi

step "Python"
while IFS= read -r -d '' f; do run python3 -I -c "import ast, sys; ast.parse(open(sys.argv[1]).read(), sys.argv[1])" "$f"; done < <(git ls-files -z '*.py')

step "desktop entries and AppStream"
if command -v desktop-file-validate >/dev/null; then
  for f in packaging/debian/*.desktop; do run desktop-file-validate "$f"; done
else
  echo "desktop-file-validate not installed, skipped"
fi
if command -v appstreamcli >/dev/null; then
  run appstreamcli validate --no-net --strict packaging/debian/io.github.x_vlad_x.Sorrel.metainfo.xml
else
  echo "appstreamcli not installed, skipped"
fi

[ "$fail" = 0 ] && echo "all checks passed"
exit "$fail"
