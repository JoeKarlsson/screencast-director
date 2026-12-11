#!/usr/bin/env bash
# Checks install.sh (build.sh --install) with pgrep, osascript, sleep, rm and ditto stubbed on PATH,
# so it never quits or replaces the real app: a copy that won't quit or an osascript error stops
# the install before anything in /Applications is removed.
#
#   macos/install-test.sh
set -euo pipefail
cd "$(dirname "$0")"

TMP="$(mktemp -d -t sd-install)"
trap 'rm -rf "$TMP"' EXIT
STUBS="$TMP/bin"
mkdir "$STUBS"
# pgrep: PGREP_MODE=running (never quits), quits (gone once osascript ran) or stopped.
cat >"$STUBS/pgrep" <<'STUB'
#!/bin/sh
case "$PGREP_MODE" in
  running) exit 0 ;;
  quits) [ ! -e "$STUB_STATE/quit" ] ;;
  *) exit 1 ;;
esac
STUB
cat >"$STUBS/osascript" <<'STUB'
#!/bin/sh
echo "osascript $*" >>"$STUB_STATE/calls"
if [ -n "${OSASCRIPT_FAILS:-}" ]; then echo "execution error: stubbed failure (-600)" >&2; exit 1; fi
touch "$STUB_STATE/quit"
STUB
printf '#!/bin/sh\n' >"$STUBS/sleep"
cat >"$STUBS/rm" <<'STUB'
#!/bin/sh
echo "$(basename "$0") $*" >>"$STUB_STATE/calls"
STUB
cp "$STUBS/rm" "$STUBS/ditto"
chmod +x "$STUBS"/*
# The stubs must win: install.sh runs rm -rf on /Applications.
for tool in pgrep osascript rm ditto; do
  [[ "$(PATH="$STUBS:$PATH" command -v $tool)" == "$STUBS/$tool" ]] || { echo "stub $tool not first on PATH" >&2; exit 1; }
done

failures=0
fail() { echo "FAIL: $*" >&2; failures=$((failures + 1)); }
ok() { echo "ok: $*"; }

# install <pgrep mode> [VAR=value...]: runs install.sh; sets status, out (stdout+stderr) and calls.
install() {
  local mode=$1; shift
  local state="$TMP/state-$RANDOM"
  mkdir "$state"
  : >"$state/calls"
  status=0
  out=$(env PATH="$STUBS:$PATH" STUB_STATE="$state" PGREP_MODE="$mode" "$@" ./install.sh "$TMP/Fake.app" 2>&1) || status=$?
  calls=$(cat "$state/calls")
}
replaced() { grep -q "^rm -rf /Applications/Screencast Director.app" <<<"$calls" || grep -q "^ditto" <<<"$calls"; }

install running
if [[ $status == 1 ]] && ! replaced && grep -q "still running 5 s after" <<<"$out"; then
  ok "a copy that won't quit is left alone, with an error"
else
  fail "a copy that won't quit: exit $status, calls: $calls, output: $out"
fi

install running OSASCRIPT_FAILS=1
if [[ $status != 0 ]] && ! replaced && grep -q "stubbed failure" <<<"$out"; then
  ok "an osascript error stops the install and shows"
else
  fail "an osascript error: exit $status, calls: $calls, output: $out"
fi

install quits
if [[ $status == 0 ]] && grep -q "^osascript" <<<"$calls" \
  && grep -qx "ditto $TMP/Fake.app /Applications/Screencast Director.app" <<<"$calls"; then
  ok "a copy that quits is replaced"
else
  fail "a copy that quits: exit $status, calls: $calls, output: $out"
fi

install stopped
if [[ $status == 0 ]] && ! grep -q "^osascript" <<<"$calls" && replaced; then
  ok "installs without quitting when nothing is running"
else
  fail "nothing running: exit $status, calls: $calls, output: $out"
fi

[[ "$failures" == 0 ]] || { echo "$failures install check(s) failed" >&2; exit 1; }
echo "install checks passed"
