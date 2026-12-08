# screencast-director

Record the screen, then edit by changing a JSON plan. Everything runs on the Swift engine in `macos/` (the app and the `director` CLI). Claude's job is usually to edit `projects/<name>/plan.json` from the user's instructions (use the `/edit-screencast` skill).

Read DESIGN.md before any visual change; update it in the same commit.

- `bin/sd`: the CLI (import, new, analyze, plan, describe, render, auto). `sd new` makes a project with no recording, for a film made of animations. The app records; analyze/plan/describe/render run `bin/director`, which rebuilds `macos/.build/release/director` when its sources changed; agents call `bin/director` for every other command too, never the build path, which can be stale.

- Build with `macos/build.sh` (version from `VERSION`, build number from the commit count); release with `macos/release.sh` after adding a CHANGELOG.md section. Add user-facing changes to CHANGELOG.md under Unreleased.

Area detail loads from `.claude/rules/` when you touch matching files (`macos.md` for the Swift engine and app, `recording.md` for `bin/` and ffmpeg); plan rules and verification live in the `/edit-screencast` skill.
