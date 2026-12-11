#!/usr/bin/env bash
# UI smoke test: builds dist/Screencast Director.app, launches that copy on a synthetic project in a
# temp folder, and drives it through System Events: the editor opens, pressing a timeline bar
# selects it, the inspector shows the clip, S changes its speed in plan.json, ⌘Z undoes it, moving
# the last clip first reorders it, Publish hides the camera cover picker without a camera, and the
# Audio tab's sound and music pickers add a library sound and set a library track, and the speaker
# button under the preview mutes and unmutes it.
#
#   macos/smoke-test.sh             # build, then test
#   macos/smoke-test.sh --no-build  # test the existing dist build
#
# Safe to run next to your installed copy: it never touches /Applications or your projects folder
# (-projectsFolder points the test instance at the temp folder), finds its own window by PID
# (both copies have the same process name), and stops only the PID it started.
# It ignores saved window state, puts its window at a fixed spot on the main screen and finds the
# editor as the last pane, so a closed, moved or maximized window or a hidden
# sidebar in your installed copy (AppKit keeps those under the app's own name) doesn't break it.
# Its app settings and recent projects go to a throwaway SD_DEFAULTS_DOMAIN, deleted afterward.
# Needs: a logged-in GUI session, Accessibility permission for your terminal, ffmpeg (for the
# fixture). It sends two key presses, so don't type while it runs.
set -euo pipefail
cd "$(dirname "$0")"
ROOT="$(cd .. && pwd)"
APP="$ROOT/dist/Screencast Director.app"

[[ "${1:-}" == "--no-build" ]] || ./build.sh

TMP="$(mktemp -d -t sd-smoke)"
# A path as the domain keeps its plist in TMP: a named one leaves an empty file in ~/Library/Preferences.
export SD_DEFAULTS_DOMAIN="$TMP/defaults"
PROJECT="$TMP/fixture"
PID=""
cleanup() {
  if [[ -n "$PID" ]] && kill -0 "$PID" 2>/dev/null; then
    kill "$PID" 2>/dev/null || true
    for _ in $(seq 1 50); do kill -0 "$PID" 2>/dev/null || break; sleep 0.1; done
  fi
  rm -rf "$TMP"
}
trap cleanup EXIT

fail() {
  echo "FAIL: $*" >&2
  exit 1
}

"$ROOT/test/make-fixture.sh" "$PROJECT" >/dev/null
AXPRESS="$TMP/axpress"
swiftc -suppress-warnings Tests/AXPress.swift -o "$AXPRESS"
"$APP/Contents/MacOS/director" plan "$PROJECT" >/dev/null
# The fixture's plan ends with a 1x clip at 10.5-13.1 s; the test changes its speed and undoes it.
segments() { python3 -c 'import json,sys; print(json.dumps(json.load(open(sys.argv[1]))["segments"], sort_keys=True))' "$PROJECT/plan.json"; }
last_speed() { python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["segments"][-1]["speed"])' "$PROJECT/plan.json"; }
original="$(segments)"
[[ "$(last_speed)" == 1 ]] || fail "fixture plan changed: expected the last clip at 1x"

# A stand-in Claude for the AI edit steps: "fail" exits with an error the way a signed-out Claude does,
# "hang" keeps editing until it's stopped.
cat >"$TMP/claude" <<SH
#!/bin/bash
case "\$(cat "$TMP/claude-mode")" in
  fail) echo "Not signed in. Run claude to log in." >&2; exit 1 ;;
  hang) echo \$\$ >"$TMP/claude.pid"; exec sleep 60 ;;
esac
SH
chmod +x "$TMP/claude"
echo fail >"$TMP/claude-mode"

"$APP/Contents/MacOS/ScreencastDirector" -projectsFolder "$TMP" -openProject "$PROJECT" -claudePath "$TMP/claude" -ai.provider claudeCode -previewMuted NO -ApplePersistenceIgnoreState YES \
  -"NSWindow Frame main" "120 60 1400 860 0 0 1512 982" \
  >"$TMP/app.log" 2>&1 &
PID=$!
echo "launched test instance, PID $PID"

# Runs AppleScript against the test instance's process. $1 is the body, inside
# `tell process`; EDITOR, TIMELINE and INSPECTOR are spelled out in it.
ax() {
  osascript - "$PID" <<OSA
on run argv
  set pid to (item 1 of argv) as integer
  with timeout of 30 seconds
    tell application "System Events"
      tell (first process whose unix id is pid)
        $1
      end tell
    end tell
  end timeout
end run
OSA
}
EDITOR='last group of splitter group 1 of group 1 of window 1'
TIMELINE="scroll area 1 of group 1 of splitter group 1 of $EDITOR"
INSPECTOR="scroll area 1 of group 2 of splitter group 1 of $EDITOR"

# Key presses go to the frontmost app, so bring the test instance forward and check it got there.
front() {
  for _ in 1 2 3; do
    [[ "$(ax 'set frontmost to true
        delay 0.4
        return frontmost')" == true ]] && return 0
  done
  fail "couldn't bring the test instance to the front"
}

# 1. The editor appears with the project's timeline: two clips and the click zoom (the typing zoom falls in the
# opening 2.5 s, which stays wide).
bars=0
for _ in $(seq 1 60); do
  bars="$(ax "if (count of windows) = 0 then return 0
      try
        return count of buttons of $TIMELINE
      on error
        return 0
      end try" 2>/dev/null || echo 0)"
  [[ "$bars" -ge 3 ]] && break
  sleep 0.5
done
[[ "$bars" -ge 3 ]] || fail "editor didn't show the timeline (found $bars bars)"
echo "ok: editor open, $bars timeline bars"

# 2. Pressing the 10.5-13.1 s clip selects it and the inspector shows it. Bars have no AX labels and
# their order shifts as rows are added, so press each until the inspector shows that clip.
inspector=""
for i in $(seq 1 "$bars"); do
  inspector="$(ax "perform action \"AXPress\" of button $i of $TIMELINE
      delay 0.6
      set AppleScript's text item delimiters to \" / \"
      return (value of static texts of $INSPECTOR) as text")"
  [[ "$inspector" == Clip* && "$inspector" == *"0:10.5–"* ]] && break
done
[[ "$inspector" == Clip* && "$inspector" == *"0:10.5–"* ]] || fail "inspector doesn't show the clip: $inspector"
clip_bar=$i
echo "ok: inspector shows: $inspector"
[[ "$(segments)" == "$original" ]] || fail "selecting a clip changed plan.json"

# 3. S changes the selected clip's speed, and it's saved.
press_s() {
  front
  "$AXPRESS" "$PID" key 1 >/dev/null # S
  for _ in $(seq 1 20); do [[ "$(last_speed)" != 1 ]] && return 0; sleep 0.2; done
  return 1
}
if ! press_s; then
  # The key went somewhere else (a text field had focus, or another app took the front). Say where,
  # then try once more, so a lost key press shows up in the log instead of failing the run unexplained.
  echo "S was lost (front: $(osascript -e 'tell application "System Events" to name of first process whose frontmost is true'), focused: $("$AXPRESS" "$PID" focused), Claude box: \"$("$AXPRESS" "$PID" field-value "Ask *")\"); pressing again"
  press_s || fail "S didn't change the clip's speed in plan.json (twice)"
fi
speed="$(last_speed)"
echo "ok: S set the clip to ${speed}x in plan.json"

# 4. ⌘Z undoes it.
front
"$AXPRESS" "$PID" key 6 cmd >/dev/null # ⌘Z
for _ in $(seq 1 20); do [[ "$(segments)" == "$original" ]] && break; sleep 0.2; done
[[ "$(segments)" == "$original" ]] || fail "⌘Z didn't restore plan.json (last clip at $(last_speed)x)"
echo "ok: ⌘Z restored the original plan"

# 4b. Clicking outside the Claude box gives the shortcuts back: with the box focused, a click on the
# title bar takes focus out of it, so S speeds up the selected clip instead of typing an s.
[[ "$("$AXPRESS" "$PID" focus-field "Ask *")" == focused ]] || fail "no Claude box to focus"
sleep 0.5
front
[[ "$("$AXPRESS" "$PID" click-title)" == clicked ]] || fail "couldn't click the title bar"
sleep 0.5
ax "perform action \"AXPress\" of button $clip_bar of $TIMELINE" >/dev/null
sleep 0.6
front
"$AXPRESS" "$PID" key 1 >/dev/null # S
for _ in $(seq 1 20); do [[ "$(last_speed)" != 1 ]] && break; sleep 0.2; done
[[ "$(last_speed)" != 1 ]] || fail "after clicking outside the Claude box, S still went to the box (it holds \"$("$AXPRESS" "$PID" field-value "Ask *")\")"
[[ -z "$("$AXPRESS" "$PID" field-value "Ask *")" ]] || fail "S typed into the Claude box after clicking outside it (it holds \"$("$AXPRESS" "$PID" field-value "Ask *")\")"
echo "ok: clicking outside the Claude box gave S back to the timeline"
front
"$AXPRESS" "$PID" key 6 cmd >/dev/null # ⌘Z
for _ in $(seq 1 20); do [[ "$(segments)" == "$original" ]] && break; sleep 0.2; done
[[ "$(segments)" == "$original" ]] || fail "⌘Z didn't restore plan.json after the Claude box step"

# 4c. Moving the last clip to the front makes it play first (a cold open), and ⌘Z puts it back.
# Through the inspector's Order buttons by Accessibility, so the test never moves the real pointer
# (a posted mouse drag did, and missed whenever the pointer was in use).
first_start() { python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["segments"][0]["start"])' "$PROJECT/plan.json"; }
ax "perform action \"AXPress\" of button $clip_bar of $TIMELINE" >/dev/null
sleep 0.6
[[ "$("$AXPRESS" "$PID" help "Play this clip first")" == pressed ]] || fail "no First button in the clip's Order section"
for _ in $(seq 1 20); do [[ "$(first_start)" == 10.5 ]] && break; sleep 0.2; done
[[ "$(first_start)" == 10.5 ]] || fail "moving the 10.5 s clip first didn't make it play first (first clip starts at $(first_start))"
echo "ok: moving the last clip first made it play first"
front
"$AXPRESS" "$PID" key 6 cmd >/dev/null # ⌘Z
for _ in $(seq 1 20); do [[ "$(segments)" == "$original" ]] && break; sleep 0.2; done
[[ "$(segments)" == "$original" ]] || fail "⌘Z didn't undo the clip move"
echo "ok: ⌘Z put the clip back"

# 4d. Publish hides the cover picker for a recording with no camera (covers are camera frames).
[[ "$("$AXPRESS" "$PID" help "Captions (SRT)*")" == pressed ]] || fail "no Publish button"
sleep 1
[[ "$("$AXPRESS" "$PID" help "Make a cover from the camera frame*")" == missing ]] || fail "Publish offers camera covers with no camera"
echo "ok: Publish has no cover picker without a camera"
[[ "$("$AXPRESS" "$PID" help "Close Publish")" == pressed ]] || fail "no Done button in Publish"
sleep 0.5

# 5. The Audio tab's sound picker adds a library sound: plan.json names it and the project gets a copy.
# SwiftUI buttons here have no AX title, so they're found by their help text.
# Buttons are found through the test instance's PID (Tests/AXPress.swift): AppleScript's
# `entire contents` references name the process, so they'd reach the installed copy when it's running.
press_help() { "$AXPRESS" "$PID" help "$1"; }
[[ "$(press_help "Audio")" == pressed ]] || fail "no Audio tab in the inspector"
sleep 1
[[ "$(press_help "Pick a sound effect to add at the playhead")" == pressed ]] || fail "no Add Sound Effect button in the Audio tab"
# The picker lists the personal library too (it's the real one: the test instance shares the app's
# support folder), which can take a few seconds to fill in, so wait for the button.
picked=""
for _ in $(seq 1 20); do
  picked="$(press_help "Add pop at the playhead")"
  [[ "$picked" == pressed ]] && break
  sleep 0.5
done
[[ "$picked" == pressed ]] || fail "the sound picker didn't list pop within 10 s"
sounds() { python3 -c 'import json,sys; print(" ".join(e["file"] for e in json.load(open(sys.argv[1])).get("sfx") or []))' "$PROJECT/plan.json"; }
for _ in $(seq 1 20); do [[ "$(sounds)" == *sfx/pop.m4a* ]] && break; sleep 0.2; done
[[ "$(sounds)" == *sfx/pop.m4a* ]] || fail "adding pop didn't reach plan.json (sfx: $(sounds))"
[[ -s "$PROJECT/sfx/pop.m4a" ]] || fail "adding pop didn't copy it into the project's sfx folder"
echo "ok: the sound picker added pop to plan.json and copied it into the project"

# 6. The sound shows on the Sound FX row: pressing its chip selects it, the inspector's volume slider
# sets its level, ⌫ removes it, and ⌘Z brings it back.
chip="$("$AXPRESS" "$PID" description "Sound effect pop*")"
[[ "$chip" == pressed ]] || fail "no pop chip on the Sound FX row"
sleep 1
gain() { python3 -c 'import json,sys; s=json.load(open(sys.argv[1])).get("sfx") or []; print(s[0].get("gainDB", 0) if s else "none")' "$PROJECT/plan.json"; }
before_gain="$(gain)"
ax "perform action \"AXIncrement\" of slider 1 of $INSPECTOR" >/dev/null || fail "no volume slider for the selected sound"
for _ in $(seq 1 20); do [[ "$(gain)" != "$before_gain" ]] && break; sleep 0.2; done
[[ "$(gain)" != "$before_gain" ]] || fail "the volume slider didn't change the sound's level (gainDB $(gain))"
echo "ok: the volume slider set the sound to $(gain) dB"
front
"$AXPRESS" "$PID" key 51 >/dev/null # ⌫
for _ in $(seq 1 20); do [[ -z "$(sounds)" ]] && break; sleep 0.2; done
[[ -z "$(sounds)" ]] || fail "⌫ didn't remove the selected sound (sfx: $(sounds))"
echo "ok: ⌫ removed the sound"
front
"$AXPRESS" "$PID" key 6 cmd >/dev/null # ⌘Z
for _ in $(seq 1 20); do [[ "$(sounds)" == *sfx/pop.m4a* ]] && break; sleep 0.2; done
[[ "$(sounds)" == *sfx/pop.m4a* ]] || fail "⌘Z didn't bring the sound back"
echo "ok: ⌘Z brought the sound back"

# 7. The Music library sets the video's music to a built-in track, copied into the project. Selecting the
# sound showed the Selection tab, so go back to Audio first.
[[ "$(press_help "Audio")" == pressed ]] || fail "no Audio tab in the inspector"
sleep 1
[[ "$(press_help "Pick background music from the library")" == pressed ]] || fail "no Music Library button in the Audio tab"
# Like the sound picker, it lists the personal library too, which can take a few seconds to fill in.
picked=""
for _ in $(seq 1 20); do
  picked="$(press_help "Use Advertime as the music")"
  [[ "$picked" == pressed ]] && break
  sleep 0.5
done
[[ "$picked" == pressed ]] || fail "the music picker didn't list Advertime within 10 s"
music_file() { python3 -c 'import json,sys; print((json.load(open(sys.argv[1])).get("music") or {}).get("file", ""))' "$PROJECT/plan.json"; }
for _ in $(seq 1 20); do [[ "$(music_file)" == music/advertime.m4a ]] && break; sleep 0.2; done
[[ "$(music_file)" == music/advertime.m4a ]] || fail "choosing Advertime didn't reach plan.json (music: $(music_file))"
[[ -s "$PROJECT/music/advertime.m4a" ]] || fail "choosing Advertime didn't copy it into the project's music folder"
echo "ok: the music picker set Advertime as the music and copied it into the project"

# 8. An AI edit where Claude fails before saying anything closes out with its error, not "editing…".
ask() {
  [[ "$("$AXPRESS" "$PID" focus-field "Ask *")" == focused ]] || fail "no Claude box to type in"
  front
  "$AXPRESS" "$PID" type "$1" >/dev/null
  [[ "$("$AXPRESS" "$PID" description "Ask *")" == pressed ]] || fail "no send button in the Claude box"
}
# No asks.json until the app saves the first ask; the app writes it atomically, so a read that fails is a real error.
last_reply() { [[ -f "$PROJECT/.history/asks.json" ]] || return 0; python3 -c 'import json,sys; a=json.load(open(sys.argv[1])); print(a[-1]["reply"] if a else "")' "$PROJECT/.history/asks.json"; }
echo fail >"$TMP/claude-mode"
ask "zoom in"
for _ in $(seq 1 150); do [[ "$(last_reply)" == *"Not signed in"* ]] && break; sleep 0.2; done
[[ "$(last_reply)" == *"exit status 1"*"Not signed in"* ]] || fail "a failed edit didn't close out with Claude's error (reply: $(last_reply))"
echo "ok: a failed edit closed out with Claude's error"

# 8a. Rewind: the plan changes after that ask, ↺ beside it (confirmed in its sheet) puts plan.json
# back to the copy saved when the ask started, and the ask is marked rewound.
ask_id="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))[-1]["id"])' "$PROJECT/.history/asks.json")"
checkpoint_segments() { python3 -c 'import json,sys; print(json.dumps(json.load(open(sys.argv[1]))["segments"], sort_keys=True))' "$PROJECT/.history/asks/$ask_id.json"; }
saved="$(checkpoint_segments)" || fail "no rewind point saved for the ask"
python3 -c 'import json,sys; p=json.load(open(sys.argv[1])); p["segments"][-1]["speed"]=2; json.dump(p,open(sys.argv[1],"w"),indent=2)' "$PROJECT/plan.json"
[[ "$(segments)" != "$saved" ]] || fail "changing plan.json after the ask didn't change it"
# The app reads plan.json once a second: give it time to pick up that edit, then wait for the ↺.
sleep 1.5
rewound=""
for i in $(seq 1 50); do rewound="$(press_help "Rewind to before this ask")"; [[ "$rewound" == pressed ]] && break; sleep 0.2; done
[[ "$rewound" == pressed ]] || fail "no rewind button beside the finished ask within 10 s"
for _ in $(seq 1 25); do [[ "$(ax 'exists sheet 1 of window 1')" == true ]] && break; sleep 0.2; done
ax 'click button "Rewind" of sheet 1 of window 1' >/dev/null || fail "no Rewind button in the confirmation sheet"
for _ in $(seq 1 25); do [[ "$(segments)" == "$saved" ]] && break; sleep 0.2; done
[[ "$(segments)" == "$saved" ]] || fail "rewinding didn't put plan.json back to the plan from before the ask"
[[ "$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))[-1].get("rewound"))' "$PROJECT/.history/asks.json")" == True ]] ||
  fail "the rewound ask isn't marked rewound"
echo "ok: rewinding to before an ask restored its saved plan and marked it rewound"

# 8b. The transport bar's speaker button mutes the preview and unmutes it again (it starts unmuted:
# -previewMuted NO).
[[ "$(press_help "Mute the preview (the export isn't affected)")" == pressed ]] || fail "no mute button under the preview"
sleep 0.5
[[ "$(press_help "Unmute the preview")" == pressed ]] || fail "the mute button didn't mute the preview"
sleep 0.5
# Still muted would find (and press) the Unmute button again; unmuted finds none.
[[ "$(press_help "Unmute the preview")" == missing ]] || fail "the second press didn't unmute the preview"
echo "ok: the preview's mute button mutes and unmutes"

# 8c. Background & Frame: "Titles & chips" starts folded and its header opens it.
[[ "$(press_help "Background & Frame")" == pressed ]] || fail "no Background & Frame tab in the inspector"
sleep 1
[[ "$(press_help "Show Titles & chips")" == pressed ]] || fail "Titles & chips didn't start folded"
sleep 0.5
[[ "$(press_help "Hide Titles & chips")" == pressed ]] || fail "opening Titles & chips didn't give it a fold button"
echo "ok: Titles & chips folds and opens"

# 8d. A choice row sets its setting: the frame style's Window cell (found by its help) writes look.frame.
frame_style() { python3 -c 'import json,sys; print((json.load(open(sys.argv[1])).get("look") or {}).get("frame", ""))' "$PROJECT/plan.json"; }
[[ "$(press_help "Window gives the screen a title bar")" == pressed ]] || fail "no Window choice for the frame style"
for _ in $(seq 1 25); do [[ "$(frame_style)" == window ]] && break; sleep 0.2; done
[[ "$(frame_style)" == window ]] || fail "choosing Window didn't set look.frame (it's \"$(frame_style)\")"
echo "ok: the frame style's Window choice set look.frame"

# 8e. Clicking into a title's Start and Length fields and out again changes nothing: the fields show
# rounded times, and committing those used to nudge the title. It's added now, as an outside edit the
# app picks up, with times that don't round to what the fields show (its start is in a cut).
python3 - "$PROJECT/plan.json" <<'PY'
import json, sys
p = sys.argv[1]
plan = json.load(open(p))
plan["callouts"] = [{"start": 3.33, "end": 5.07, "text": "Timing"}]
json.dump(plan, open(p, "w"), indent=2)
PY
callouts() { python3 -c 'import json,sys; print(json.dumps(json.load(open(sys.argv[1]))["callouts"], sort_keys=True))' "$PROJECT/plan.json"; }
sleep 2
title_before="$(callouts)"
for i in $(seq 1 "$(ax "return count of buttons of $TIMELINE")"); do
  inspector="$(ax "perform action \"AXPress\" of button $i of $TIMELINE
      delay 0.5
      set AppleScript's text item delimiters to \" / \"
      return (value of static texts of $INSPECTOR) as text")"
  [[ "$inspector" == Title*Timing* ]] && break
done
[[ "$inspector" == Title*Timing* ]] || fail "no title with a Timing section in the inspector: $inspector"
for f in Start Length Start; do [[ "$("$AXPRESS" "$PID" focus-field "$f")" == focused ]] || fail "no $f field"; sleep 0.4; done
sleep 1
[[ "$(callouts)" == "$title_before" ]] || fail "clicking through the Timing fields moved the title: $(callouts)"
echo "ok: clicking through a title's Timing fields leaves it where it was"

# 9. Quitting while Claude is still editing stops it and records that, then the test instance quits.
echo hang >"$TMP/claude-mode"
ask "tighten the intro"
for _ in $(seq 1 150); do [[ -s "$TMP/claude.pid" ]] && break; sleep 0.2; done
claude_pid="$(cat "$TMP/claude.pid" 2>/dev/null)" || fail "the stand-in Claude never started"
kill -0 "$claude_pid" 2>/dev/null || fail "the stand-in Claude isn't running"
front
"$AXPRESS" "$PID" key 12 cmd >/dev/null # ⌘Q
for _ in $(seq 1 50); do kill -0 "$PID" 2>/dev/null || break; sleep 0.1; done
kill -0 "$PID" 2>/dev/null && fail "test instance didn't quit on ⌘Q"
PID=""
sleep 0.5
kill -0 "$claude_pid" 2>/dev/null && { kill "$claude_pid"; fail "quitting left Claude running"; }
[[ "$(last_reply)" == *"Stopped when the app quit"* ]] || fail "the stopped edit wasn't recorded (reply: $(last_reply))"
echo "ok: quitting stopped Claude, recorded it, and the test instance quit"
echo "smoke test passed"
