#!/bin/sh
# platform: host-agnostic -- reads the tracked files' text
# spec: docs/HOW-IT-WORKS.md "The kext" -- every name this product installs, logs or reads is its own; another product is named
#       only where a file credits it, copies from it, documents or verifies a dependency, or tests that nothing of it got in
set -eu
cd "$(dirname "$0")/.."
fail=0
for f in $(git grep -Iil recaulk || :); do
  case "$f" in
    src/kext/*|src/kfix/apply.c|packaging/postinstall-hook.sh|tests/kfix-engine-test.sh|src/kfix/NOTICE.md|INGREDIENTS.md|README.md|docs/FIXES.md|docs/HOW-IT-WORKS.md|tests/names-test.sh) ;;
    tests/fixtures/kpi-10.9/PROVENANCE.md|tests/kfix-runtime-test.sh|tests/c/kfix_stayqueued_drop.c) ;;
    tests/guest-lib-test.sh|tests/guest/install-twice.sh|tests/guest/state-lib.sh|release-notes/next/changes/recaulkpatch) ;;
    build/provider.sh|build/check-provider.sh|build/stage-provider.sh|tests/guest/provider.sh|.github/workflows/release.yml|tests/provider-package-test.sh|tests/provider-test.sh|build/package-pkg.sh|tests/kfix-build-test.sh|tests/package-pkg.sh|tests/loader-test.sh|packaging/loader.plist|src/kfix/Info.plist.in|tests/guest/preflight.sh) ;;
    *) echo "FAIL: $f names Recaulk: $(git grep -Iin recaulk -- "$f" | head -2)"; fail=1 ;;
  esac
done
old="$(git grep -IniE 'recaulk_?kfix|kernelfixes' -- ':!tests/names-test.sh' ':!tests/guest/preflight.sh' || :)"
[ -z "$old" ] || { echo "FAIL: names from before the kext was its own product: $old"; fail=1; }
private="$(git grep -In -e '\.superpowers/' -e 'final review #' -e 'spec: "Escape hatch"' -- ':!.gitignore' ':!tests/names-test.sh' || :)"
[ -z "$private" ] || { echo "FAIL: a reader of this repo cannot follow these to anything: $private"; fail=1; }
[ "$fail" = 0 ] && echo "names OK"
exit $fail
