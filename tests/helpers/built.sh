#!/bin/sh
# platform: host-agnostic
# spec: docs/HOW-IT-WORKS.md "Tests" -- a runtime test builds on any host and runs on 10.9; RINGBUOY_TEST_PHASE says
#       which half (build, run, both) this run does. Unset, both on Darwin 13 and build elsewhere.
if [ -z "${RINGBUOY_TEST_PHASE:-}" ]; then
  if [ "$(uname -s)" = Darwin ] && [ "$(uname -r | cut -d. -f1)" = 13 ]; then
    RINGBUOY_TEST_PHASE=both
  else
    RINGBUOY_TEST_PHASE=build
  fi
fi
case "$RINGBUOY_TEST_PHASE" in
  build|run|both) ;;
  *) echo "RINGBUOY_TEST_PHASE is '$RINGBUOY_TEST_PHASE': want build, run or both"; exit 1 ;;
esac

compiling() {
  [ "$RINGBUOY_TEST_PHASE" != run ]
}

if compiling; then
  . build/lib.sh
  B="$(ringbuoy_build_dir)"
  ringbuoy_tools
  # platform: the SDK reaches clang through SDKROOT, so a path holding a space survives FLAGS being split into words
  SDKROOT="$(sh "$SHIPYARD_SCRIPTS/fetch_sdk.sh")"
  export SDKROOT
  FLAGS="$TARGET_FLAGS -fuse-ld=lld --ld-path=$CL/bin/ld64.lld"
else
  : "${RINGBUOY_BUILD:?the run phase needs RINGBUOY_BUILD, the build tree the build phase made}"
  B="$(cd "$RINGBUOY_BUILD" && pwd -P)"
fi

# spec: docs/HOW-IT-WORKS.md "Tests" -- tbin NAME: where this test's program NAME is built, in test-bin/
tbin() {
  _tb_dir="$B/test-bin/$(basename "$0" .sh)"
  if compiling; then mkdir -p "$_tb_dir"; fi
  printf '%s/%s\n' "$_tb_dir" "$1"
}

# platform: a library stock 10.9 lacks would fail only on the guest, as a dyld abort, so check_loads PROG... fails the
#           build half unless each library is the system's
check_loads() {
  _cl_rc=0
  for _cl_p in "$@"; do
    _cl_bad="$("$OTOOL" -L "$_cl_p" | sed 1d | awk '{ print $1 }' | grep -v -e '^/usr/lib/' -e '^/System/Library/')" || :
    if [ -n "$_cl_bad" ]; then
      echo "FAIL: $_cl_p loads what stock 10.9 does not have: $(printf '%s ' $_cl_bad)"
      _cl_rc=1
    fi
  done
  return $_cl_rc
}

# spec: docs/HOW-IT-WORKS.md "Tests" -- runtime_half: the build half ends here; what follows runs on 10.9
runtime_half() {
  if [ "$RINGBUOY_TEST_PHASE" = build ]; then
    echo "$(basename "$0"): built; its runtime half runs on the 10.9 guest"
    exit 0
  fi
}
