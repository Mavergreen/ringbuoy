#!/bin/sh
# platform: host-agnostic -- builds the updater and the pkg, and reads the pkg with shipyard's pkg_read.sh
# spec: docs/HOW-IT-WORKS.md "Installation" -- the pkg installs the kext where 10.9 loads third-party kexts, the LaunchDaemon that
#       loads it, the updater, and nothing else outside its own tree; uninstall knows of each
set -eu
cd "$(dirname "$0")/.."
. build/lib.sh
fail=0
bad() { echo "FAIL: $*"; fail=1; }
tmp="$(mktemp -d "${TMPDIR:-/tmp}/package-pkg.XXXXXX")"   # template: 10.9 BSD mktemp requires one
trap 'rm -rf "$tmp"' EXIT
V=20261005.1
ID=dev.mavergreen.ringbuoy
rc=0; mkdir "$tmp/empty.app"
UPD_APP="$tmp/empty.app" OUT="$tmp/noapp" VERSION=$V sh build/package-pkg.sh > /dev/null 2> "$tmp/noapp.err" || rc=$?
[ "$rc" != 0 ] && grep -q 'not a built updater' "$tmp/noapp.err" \
  || bad "an updater .app with no executable was packaged (rc $rc): $(cat "$tmp/noapp.err")"
app="$(sh build/build-updater.sh $V "$tmp" 2> "$tmp/updater.log")" || { cat "$tmp/updater.log"; echo "FAIL: the updater did not build"; exit 1; }
pkg="$(UPD_APP="$app" OUT="$tmp/out" VERSION=$V sh build/package-pkg.sh 2> "$tmp/pkg.log")" \
  || { cat "$tmp/pkg.log"; echo "FAIL: package-pkg.sh failed"; exit 1; }
[ "$pkg" = "$tmp/out/ringbuoy-$V.pkg" ] && [ -f "$pkg" ] || { echo "FAIL: package-pkg.sh printed '$pkg'"; exit 1; }
[ -s "$tmp/out/build-info-release.txt" ] || bad "no build-info-release.txt beside the pkg"

R="$SHIPYARD_SCRIPTS/pkg_read.sh"
sh "$R" expand "$pkg" "$tmp/x" > /dev/null
sh "$R" facts "$tmp/x" > "$tmp/facts"
for f in 'distribution host-architectures x86_64' 'distribution os-version-min 10.9.5' "component $ID version $V"; do
  grep -qxF "$f" "$tmp/facts" || bad "the pkg does not say '$f': $(cat "$tmp/facts")"
done
sh "$R" list "$tmp/x" $ID > "$tmp/list"
sh "$R" payload "$tmp/x" $ID "$tmp/files"
{ echo ./Library/Extensions/Ringbuoy.kext/Contents/Info.plist
  echo ./Library/Extensions/Ringbuoy.kext/Contents/MacOS/Ringbuoy
  echo ./Library/LaunchAgents/$ID-updatecheck.plist
  echo ./Library/LaunchDaemons/$ID.kext.plist; } > "$tmp/want"
(cd "$tmp/files" && find . \( -type f -o -type l \) -not -path './usr/local/mavergreen/ringbuoy/*' \
  -not -path './Library/Application Support/Mavergreen/ringbuoy-updater.app/*' | LC_ALL=C sort) > "$tmp/got" || exit 1
diff "$tmp/want" "$tmp/got" > "$tmp/diff" || bad "outside the tree and the updater, the pkg installs (< missing, > extra): $(cat "$tmp/diff")"
# platform: kextd refuses a kext that anyone but root owns or can write (kext_tools 10.9, checkFileOwnership), and
#           launchd refuses such a plist
grep -e 'Extensions/Ringbuoy.kext' -e "LaunchDaemons/$ID.kext.plist" "$tmp/list" > "$tmp/ours"
awk -F '\t' '$3 != 0 || $4 != 0 || $2 !~ /[0145][0145]$/' "$tmp/ours" > "$tmp/writable"
[ ! -s "$tmp/writable" ] || bad "not root:wheel, or writable by others: $(cat "$tmp/writable")"
[ "$(wc -l < "$tmp/ours")" -ge 6 ] || bad "the pkg's list lacks the kext or its daemon: $(cat "$tmp/ours")"
grep -q "MacOS/Ringbuoy$(printf '\t')100755" "$tmp/ours" || bad "the kext's binary is not 0755"
v="$(sed -n '/<key>CFBundleVersion<\/key>/{n;s/.*<string>\(.*\)<\/string>.*/\1/p;}' "$tmp/files/Library/Extensions/Ringbuoy.kext/Contents/Info.plist")"
[ "$v" = 2610.5.1 ] || bad "the packaged kext's CFBundleVersion is '$v', not 2610.5.1"
P="$tmp/files/usr/local/mavergreen/ringbuoy"
for o in Library/Extensions/Ringbuoy.kext Library/LaunchDaemons/$ID.kext.plist; do
  grep -q "$o" "$P/mavergreen.plist" || bad "the manifest's outside list lacks $o, so uninstall would leave it"
done
rc="$(cat "${RECAULK_PREFIX:?set RECAULK_PREFIX}/share/recaulk/version")"
loader="$tmp/files/Library/LaunchDaemons/$ID.kext.plist"
grep -qF "Recaulk $rc or newer" "$loader" || bad "loader has no minimum version"
grep -qF '@PROVIDER_VERSION@' "$loader" && bad "unexpanded loader token"
# spec: docs/HOW-IT-WORKS.md "Installation" -- refusal must precede unlink and cleanup.
preinstall="$tmp/x/ringbuoy-component.pkg/Scripts/preinstall"
grep -qxF "component $ID script preinstall" "$tmp/facts"
cmp "$preinstall" "$tmp/out/pkg-scripts/preinstall"
volume="$tmp/update volume"
tree="$volume/usr/local/mavergreen"
mkdir -p "$tree/recaulk" "$volume/usr/local/bin"
export CALL_LOG="$tmp/helper.calls"
cat > "$volume/usr/local/bin/mavergreen" <<'HELPER'
#!/bin/sh
printf '%s\n' "$@" >> "$CALL_LOG"
HELPER
printf '%s\n' --root "$volume/" unlink ringbuoy > "$tmp/expected-call"
chmod +x "$volume/usr/local/bin/mavergreen"
# platform: Linux has no PlistBuddy and the cached Stevedore may be outside PATH.
STEVEDORE="$(sh "$SHIPYARD_SCRIPTS/fetch_stevedore.sh")"
export STEVEDORE
preflight() { sh "$preinstall" /test.pkg "$volume/" "$volume/" 2>"$tmp/err"; }
receipt() {
  printf '<plist version="1.0"><dict><key>version</key><string>%s</string></dict></plist>\n' "$1" > "$tree/recaulk/mavergreen.plist"
}
for scenario in fresh update; do
  if [ "$scenario" = update ]; then
    cp -R "$tmp/files/." "$volume/"
  fi
  for installed in missing 20000101.1 invalid; do
    if [ "$installed" = missing ]; then
      rm -f "$tree/recaulk/mavergreen.plist"
    else
      receipt "$installed"
    fi
    if preflight; then bad "$scenario accepted $installed"; fi
    grep -q 'needs recaulk' "$tmp/err" || bad "unexpected refusal for $installed"
    [ ! -s "$CALL_LOG" ] || { echo "FAIL: $scenario called helper before rejecting $installed"; exit 1; }
    if [ "$scenario" = update ]; then
      for file in usr/local/mavergreen/ringbuoy/mavergreen.plist Library/Extensions/Ringbuoy.kext/Contents/MacOS/Ringbuoy \
        "Library/LaunchDaemons/$ID.kext.plist" "Library/Application Support/Mavergreen/ringbuoy-updater.app/Contents/MacOS/ringbuoy-updater"; do
        cmp "$tmp/files/$file" "$volume/$file"
      done
    else
      [ ! -e "$tree/ringbuoy" ] || bad "fresh refusal left a partial installation"
    fi
  done
done
newer="$(printf '%s\n' "$rc" | awk -F. '{print $1 "." ($2+1)}')"
for installed in "$rc" "$newer"; do
  cp -R "$tmp/files/." "$volume/"
  : > "$CALL_LOG"
  receipt "$installed"
  preflight || bad "dependency $installed rejected: $(cat "$tmp/err")"
  cmp "$tmp/expected-call" "$CALL_LOG" || bad "accepted install did not invoke unlink correctly"
  [ ! -e "$tree/ringbuoy" ] || bad "accepted update did not clear the old product tree"
done
py="$(command -v python3 || command -v python2.7)"
"$py" - "$P/mavergreen.plist" "$rc" <<'PYTHON'
import plistlib, sys
with open(sys.argv[1], 'rb') as f:
    manifest = plistlib.load(f) if hasattr(plistlib, "load") else plistlib.readPlist(f)
    if manifest.get("requires") != ["recaulk>=" + sys.argv[2]]:
        raise SystemExit("missing or incorrect Recaulk requirement")
PYTHON
info="$tmp/out/build-info-release.txt"
grep -qxF "recaulk=$rc" "$info" || bad "Recaulk version missing from build info"
if [ "${RECAULK_PINNED:-}" = 1 ]; then
  read -r version digest < build/recaulk.pin
  grep -qxF "recaulk-pkg-sha256=$digest" "$info" || bad "wrong provider digest"
  grep -qxF "recaulk-url=https://github.com/Mavergreen/recaulk/releases/download/$version/recaulk-$version.pkg" "$info" || bad "wrong provider URL"
  # spec: docs/HOW-IT-WORKS.md "Installation" -- test the delivered helper with
  #       both real manifests, without running hooks or touching host package receipts.
  sh "$R" payload "$pkg" dev.mavergreen.base "$tmp/base"
  set -- "$tmp/base/usr/local/mavergreen/.base/"*/mavergreen
  [ "$#" = 1 ] && [ -f "$1" ] || { echo "FAIL: missing or ambiguous package helper"; exit 1; }
  helper="$1"
  isolated="$(cd -P "$tmp" && pwd)/isolated"
  products="$isolated/usr/local/mavergreen"
  mkdir -p "$products/recaulk" "$products/ringbuoy" "$tmp/stub"
  cp "$RECAULK_PREFIX/mavergreen.plist" "$products/recaulk/"
  cp "$P/mavergreen.plist" "$products/ringbuoy/"
  printf '#!/bin/sh\nexit 0\n' > "$tmp/stub/pkgutil"
  chmod +x "$tmp/stub/pkgutil"
  remove_staged() {
    PATH="$tmp/stub:$PATH" sh "$helper" --root "$isolated" uninstall "$1"
  }
  status=0
  remove_staged recaulk > "$tmp/guard" 2>&1 || status=$?
  if [ "$status" != 1 ] || ! grep -qF 'ringbuoy requires recaulk' "$tmp/guard"; then
    cat "$tmp/guard"
    echo "FAIL: the packaged helper must refuse provider removal (Shipyard >= 1.0.1287)"
    exit 1
  fi
  cmp "$RECAULK_PREFIX/mavergreen.plist" "$products/recaulk/mavergreen.plist"
  cmp "$P/mavergreen.plist" "$products/ringbuoy/mavergreen.plist"
  remove_staged ringbuoy
  [ ! -e "$products/ringbuoy" ] && [ -f "$products/recaulk/mavergreen.plist" ] || exit 1
  remove_staged recaulk
  [ ! -e "$products/recaulk" ] || exit 1
  mkdir "$tmp/changed"
  cp -R "$RECAULK_PREFIX" "$tmp/changed/product"
  cp "$RECAULK_PREFIX"/../provider.* "$tmp/changed/"
  printf 'changed' >> "$tmp/changed/provider.pkg"
  if RECAULK_PREFIX="$tmp/changed/product" OUT="$tmp/out" VERSION=$V UPD_APP="$app" sh build/package-pkg.sh >"$tmp/log" 2>&1; then
    bad "accepted changed provider package"
  fi
  grep -q 'digest mismatch' "$tmp/log" || bad "missing digest diagnostic"
  [ -s "$pkg" ] || bad "lost previous build"
fi
for f in pre-uninstall kext-sig-exception; do [ -x "$P/libexec/mavergreen/$f" ] || bad "the pkg has no libexec/mavergreen/$f"; done
[ "$fail" = 0 ] && echo "package-pkg OK"
exit $fail
