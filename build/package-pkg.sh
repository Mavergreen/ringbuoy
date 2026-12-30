#!/bin/sh
# platform: host-agnostic
#   usage: UPD_APP=<ringbuoy-updater.app> VERSION=<version> sh build/package-pkg.sh     prints OUT/ringbuoy-VERSION.pkg
#          (OUT defaults to the build directory's out/), and writes OUT/build-info-release.txt, the pins it was built with
set -eu
MAVERICKS_ROOT="$(cd "$(dirname "$0")/.." && pwd)"; export MAVERICKS_ROOT
. "$MAVERICKS_ROOT/build/lib.sh"
: "${UPD_APP:?package-pkg: UPD_APP (built updater .app) required}"
: "${VERSION:?package-pkg: VERSION (full version) required}"
[ -x "$UPD_APP/Contents/MacOS/ringbuoy-updater" ] \
  || { echo "package-pkg: $UPD_APP has no executable Contents/MacOS/ringbuoy-updater -- not a built updater; run build/build-updater.sh" >&2; exit 1; }
. "$MAVERICKS_ROOT/build/provider.sh"
set --
if [ "${RECAULK_PINNED:-}" = 1 ]; then
  provider="$RECAULK_PREFIX/.."
  . "$MAVERICKS_ROOT/build/check-provider.sh"
  check_provider "$MAVERICKS_ROOT/build/recaulk.pin" "$provider/provider.pkg"
  url="https://github.com/Mavergreen/recaulk/releases/download/$rc/recaulk-$rc.pkg"
  [ "$rc" = "$version" ] && [ "$digest" = "$(cat "$provider/provider.sha256")" ] && [ "$url" = "$(cat "$provider/provider.url")" ] || {
    echo "Recaulk package metadata changed" >&2; exit 1
  }
  set -- "recaulk-pkg-sha256=$digest" "recaulk-url=$url"
fi
OUT="${OUT:-$(ringbuoy_build_dir)/out}"
ID=dev.mavergreen.ringbuoy
STAGE="$OUT/pkg-root"
SCR="$OUT/pkg-scripts"
mkdir -p "$OUT"
rm -rf "${STAGE:?}" "${SCR:?}" "$OUT/kext" "$OUT/component"
rm -f "$OUT"/ringbuoy-*.pkg "$OUT"/build-info-*.txt

sh "$MAVERICKS_ROOT/build/build-kext.sh" "$OUT/kext" >&2
K="$STAGE/Library/Extensions/Ringbuoy.kext"
mkdir -p "$STAGE/Library/Extensions" "$STAGE/Library/LaunchDaemons"
cp -R "$OUT/kext/Ringbuoy.kext" "$K"
sed "s/@PROVIDER_VERSION@/$rc/g" "$MAVERICKS_ROOT/packaging/loader.plist" > "$STAGE/Library/LaunchDaemons/$ID.kext.plist"
# platform: kextd refuses a kext writable by anyone but root (kext_tools 10.9, checkFileOwnership), and launchd such a plist
find "$K" -type d -exec chmod 755 {} +
find "$K" -type f -exec chmod 644 {} +
chmod 755 "$K/Contents/MacOS/Ringbuoy"
chmod 644 "$STAGE/Library/LaunchDaemons/$ID.kext.plist"

sh "$SHIPYARD_SCRIPTS/stage_product.sh" --stage "$STAGE" --product ringbuoy \
  --name "Ringbuoy for Mavericks" --version "$VERSION" --updater-app "$UPD_APP" \
  --postinstall-hook "$MAVERICKS_ROOT/packaging/postinstall-hook.sh" --scripts-out "$SCR" \
  --requires "recaulk>=$rc" --boot-kext $ID.kext >&2
mkdir "$OUT/component"
sh "$SHIPYARD_SCRIPTS/build_component_pkg.sh" --root "$STAGE" --identifier $ID --version "$VERSION" --scripts "$SCR" \
  --install-location / --out "$OUT/component/ringbuoy-component.pkg" >&2
final="$OUT/ringbuoy-$VERSION.pkg"
sh "$SHIPYARD_SCRIPTS/set_install_floor.sh" --identifier $ID --title "Ringbuoy for Mavericks $VERSION" \
  --component "$OUT/component/ringbuoy-component.pkg" --out "$final" --host-arch x86_64 --require-scripts >&2

pin() { tr -d ' \t\n' < "$MAVERICKS_ROOT/components/$1/version"; }
sh "$SHIPYARD_SCRIPTS/build-info.sh" "$OUT/build-info-release.txt" variant=release arch=x86_64 \
  prefix=/usr/local/mavergreen/ringbuoy pkg="ringbuoy-$VERSION.pkg" identifier=$ID \
  recaulk="$rc" recaulk-header-sha256="$rc_header" clang22="$(pin clang22)" cctools="$(pin cctools)" "$@"
printf '%s\n' "$final"
