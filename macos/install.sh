#!/usr/bin/env bash
# Copy a built app to /Applications, quitting the running copy first. build.sh --install runs it;
# install-test.sh runs it with pgrep, osascript, rm and ditto stubbed.
#
#   macos/install.sh "dist/Screencast Director.app"
set -euo pipefail
APP="${1:?usage: macos/install.sh <path to Screencast Director.app>}"

if pgrep -xq ScreencastDirector; then
  osascript -e 'tell application "Screencast Director" to quit'
  for _ in $(seq 1 50); do pgrep -xq ScreencastDirector || break; sleep 0.1; done
  if pgrep -xq ScreencastDirector; then
    echo "Screencast Director is still running 5 s after being asked to quit; not replacing it" >&2
    exit 1
  fi
fi
rm -rf "/Applications/Screencast Director.app"
ditto "$APP" "/Applications/Screencast Director.app"
echo "Installed /Applications/Screencast Director.app"
