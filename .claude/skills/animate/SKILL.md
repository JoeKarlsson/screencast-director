---
name: animate
description: Add a Vox-style motion-graphics explainer (real logos, sticker pop-ins, hand-drawn lines, highlighter) to a recording by adding an `animations` entry to its plan.json, timed to the spoken words, or write a new animation template for one video. Use when the user says "animate the part where I...", "make a diagram for...", "add an explainer/animation", or names a template (storyboard, sprawl, hub).
---

# Animate a stretch of a recording

An animation is a template filled with data and cued to spoken words. It lives in the plan's `animations` list and plays full frame over the video (captions stay on top). `director animate` renders each one with the macOS web view to `.animations/<template>-<hash>.mp4`; the app renders new or changed ones on its own.

With `"overlay": true` it floats over the whole video instead (screen recording, face camera and all, captions still on top): the page paints nothing behind the template (no paper, grain or vignette, in any theme) and the clip is HEVC with alpha, `.animations/<template>-<hash>.mov`, at the frame's size even in a vertical video, which it doesn't split. Use it for lower thirds, callouts and titles over the demo. `"place": {"x", "y", "w", "rotation"}` moves, scales and turns the whole overlay layer without re-rendering it (scaled by `w` and turned `rotation` degrees clockwise about the frame's center, which lands on `x`, `y`); the app's preview handles write it when the user drags an overlay. In an overlay the storyboard's camera stays still, so each node's `x`/`y` is where it lands on the video; keep pieces out of the captions (about 62-78% down a vertical video) and inside the frame, which `director animate` warns about. Headings, hand labels and tally rows get the theme's paper behind them in an overlay; other text needs a card, chip or tag behind it, since dark ink straight on a screen recording disappears, and `director animate` warns about any that sits straight on the video (and, in any animation, text under WCAG contrast).

## Where templates live

First match wins:
1. **The video:** `<project>/animations/templates/<name>.js` + `.json`, and `<project>/animations/logos/`.
2. **The personal library:** `~/Library/Application Support/Screencast Director/Animations/` (same layout; installed packs put theirs here too).
3. **Built into the app:** `macos/Resources/animations/` in this repo.

A video freezes every template it uses: the first render (or adding one in the app) copies the template into the video's folder, so changing a template in the library never changes a finished video. The clip's name includes the frozen copy's contents, so editing the video's copy re-renders it. In the app, the inspector offers Update Template (take the library's latest) and Save to My Templates (copy the video's version to the personal library).

## 1. Find the stretch and its words

Run `bin/sd describe <name>` (or `bin/director describe <dir>`) and read `transcript.json` (`segments[].words[]` with `word`, `start`, `end` in source seconds). The animation's `start` is the first word's start and its `end` is where the speaker moves on. Check that the stretch is kept in the edit (inside `segments`). Don't cover a camera punch-in (`camera.punchIns`) or a moment where the screen matters.

## 2. Pick a template

Read the manifests (`templates/*.json`: `summary`, `fields`, `cues`, starting `data`) in all three folders.

- **storyboard** is the default for anything specific to this video. Its `steps` build a diagram on cue: `show` a node (`kind` dot, sticker, card or label; `logo`, or `icon` for a hand-drawn line icon when there's no logo: laptop, prompter, camera, mic, phone, server, database, cloud, user, doc, chart, bolt; `label`, optional `x`/`y` in % of the frame, else laid out around the board's first node), `connect` two nodes (`label`, `dashed`), `note`, `count` (a tally row counting up to `value`), `highlight`, `dim`, `hide` a node by `target` id, `tangle` the lines, `circle` the board, `clear` to a new board. Every step has a `cue` key whose time goes in `cues`.
- The storyboard does its own flourishes, so the steps only say what and when: the heading rises a word at a time, every node slams in with squash and stretch and a scribble burst behind it, icons draw themselves, packets run along finished lines, and the camera starts close on the first node and pulls back on a spring as each new one appears, so give nodes room rather than packing them in. Animations should look alive: if a test sheet looks static, add motion instead of toning it down.
- **sprawl** and **hub** are fixed stories (wiring apps up one at a time until it's a mess; one hub that fans out). Use them when the narration is that story.
- **chart** builds a bar chart (`kind` "bars") or a line chart ("line") from `values` and `labels`, values counting up as each bar rises or the line reaches them, then calls one out (`emphasize`, default the largest) with the accent and a counting tag, and an optional `note`. Cues: `chart`, `callout`. Use it whenever the narration gives numbers that compare.
- **note** is a pop-up over the video, shown as a sticker exactly like a meme sticker: give it `"sticker": {"x": 0.28, "y": 0.2, "w": 0.42}` (center and width as shares of the frame, kept inside it; `rotation` tilts it). Data: `big` (a word or number; the crayon `mark`, "oval" by default, or "underline", "burst", "none", draws itself around it once the sticker lands), `text` beside it, `small` under it, `logo` above it, `dark` for a black card with the text in the accent (for a white logo). The clip is the card's own size, so there's no empty paper. Start it on the spoken word and keep it up 3 s at least (0.3 s a word plus half a second when that's longer; `validate` fails on a shorter one), and keep it in a top corner, clear of the face and the captions. Every pop-up over the video should be a sticker (a note, or a meme GIF insert), so they all enter, sit and leave the same way.
- **lottie** plays a Lottie animation frame-exact, as a transparent overlay (`overlay: true`, which a new one from the app gets), boiling like the hand-drawn marks: name it in `data.lottie`, with `x`, `y` (center) and `width` in % of the frame, `speed` and `loop` (default: the file's top-level `"loop"`, else true). `bin/director lottie <dir> list` shows the ones on offer with what each is for, its length and whether it plays once. Built in (drawn by `macos/make-lotties.py`, hot pink with a black shadow, drawn in with hand-drawn pen curves): hand-drawn marks that draw on and hold (circle, underline, box, arrow-left/right/up/down, check, cross, burst), pop-ins (heart, star, exclaim, question), confetti, and loops (sparkle, click, spinner, pulse). For your own (an After Effects export, e.g. from LottieFiles; check its license), `bin/director lottie <dir> add <file.json>` (`--library` for every video). It's copied into the video on first render like a template, and editing the video's copy re-renders it. Time a mark to the spoken word, around or beside what it points at.
- **Nothing fits?** Write a new template for this video (below). A template can also animate with CSS `@keyframes` or `element.animate()`: the engine pauses every web animation and sets it to the frame's time on each seek, so they render frame-exact like everything else.

Logos come from each folder's `logos/logos.json` (display name → file in that folder). A name with no logo shows as text. To add a logo for one video, put the SVG in `<project>/animations/logos/` and a line in that folder's `logos.json`; Simple Icons (CC0) SVGs need `fill="#brandhex"` on the root `<svg>`. For a company with a website, `bin/director capture <dir> <url> [--name "Name"]` does it for you: it saves the site's own logo (the inline SVG or image in its header, else its touch icon) to `<project>/animations/logos/` under that name, a screenshot of the page to `broll/<name>-site.png`, and prints its theme color. Look at the saved logo before using it: a site can put something else in its header.

## 3. Cue the beats to words

`cues` maps each beat (or storyboard step's `cue`) to a source time, usually the start of the word that names it. Give a beat a few tenths of a second before the word if it should be on screen as the word lands. In a film with no speech to cue on (`sd new`), cue pop-ins on the music: `bin/director beats <dir>` prints its beats in output seconds (with no intro card or cuts, also source seconds).

How a hand-made build reads, and how a template gives itself away:

- **One idea per animation.** If the sentence describing it needs an "and", it's two animations, or one of them goes.
- **Build up from empty, one piece at a time.** The biggest structural piece first (the hub, the board's first node), the decisive detail second to last, the label or payoff last. Pieces arrive 0.35 to 0.6 s apart, unevenly: the same gap between every beat is a template's tell. Nothing drifts or slowly zooms while it builds; the motion is the pieces landing.
- **Land just before the word.** A piece should be on screen a frame or two (about 0.07 s) before its word, and its whole entrance done before the next cue.
- **Hold the finished picture** for 1.2 s or more before the animation ends, so the viewer can take it in.
- **Keep overshoot for the moment that matters.** The engine's pop-ins already spring; don't add bounce on top of it, and don't make every piece the loudest thing on screen.
- **Pause before the payoff.** Leave 0.3 to 0.75 s between the action and its result (the last connection drawing, then the total counting up): a build that jumps straight from cause to result loses the beat.

## Motion between beats

Rules for how pieces and boards move, adapted from HyperFrames' motion doctrine. They apply to storyboard `clear` steps, the camera, and any template you write.

- **How a board leaves decides how the next one enters.** Same axis, same direction, the cut landing while both are still moving. Never mirror it: a board that shrinks away is answered by one that is already big and settling, not one growing from a dot (the most common miss, since growing from small is the default pop-in).
- **One main direction per video.** Ordinary "next" moves all go the same way (left, by default). Other directions mean something: up is a conclusion rising, pushing in is going deeper into the same idea, pulling back is something bigger arriving. Don't alternate directions between consecutive moves without a visible cause (a click, an impact) or a new section.
- **Something causes each move.** A packet arrives, then the node lights; a connection lands, then the label appears. Start the reaction on the frame the cause lands, not a few frames later. Big pieces recover slower than small ones.
- **Every second performs.** Once a build is done and held (1.2 s or more), the next thing on screen should be new information: another piece, the camera traveling to a subject, a count ticking. The boil, grain and shimmer are texture and stay (the look must feel alive); a slow float, drift or pulse added to fill time is not, so add a beat to the narration's story instead, or end the animation.
- **Timings.** One entrance takes 0.8 s at most; a longer build is several pieces, not one slow one. Exits run about three quarters of the entrance's time. Pieces of the same kind share one ease and duration. No bounce or elastic eases; a small overshoot on an entrance is fine.

When you write a template that moves a group or swaps one board for another:

- **Swap boards mid-motion** (HyperFrames' cut-the-curve): the outgoing board accelerates about 12% of the frame's width toward the main direction (230 design px; never fully off screen) over 0.2 to 0.4 s, fading out over the first two thirds of that; the incoming one starts the same distance behind, already moving and partly visible, and decelerates in the same time or a little longer. Use the two halves of one curve (a hard ease-in out, the matching ease-out in) so the speed is the same either side of the cut. `spring` and `easeOut` from the kit work for the incoming half.
- **Slide a group to make room in three phases**: a slow ramp (about 10% of the distance in 20% of the time), a fast linear burst (65% in 18%), then a long settle (25% in 62%). A single ease-in-out stops with a smack. Reveal the new piece during the burst.
- **A cascade of words or pieces** comes from one direction, each starting before the last has settled, with the gaps shrinking and the heaviest piece traveling furthest. At the hand-drawn 12 fps a piece needs at least 2 frames (0.17 s) to read as moving, so cascade at 12 fps in pairs or set the template's `fps` to 30.
- **Blur at a swap**: the renderer's motion blur covers ordinary moves. If a swap needs a blur to hide it, blur the whole board (about 10 px for text, 18 to 20 px for a full-frame picture), never the pieces one by one, and swap at the peak.

## 4. Add it, render, check

```json
"animations": [{
  "start": 420.4, "end": 436.0, "template": "storyboard", "note": "Two apps, one answer",
  "data": { "title": "Two apps, one answer", "highlight": "one answer", "steps": [
    { "cue": "s1", "do": "show", "id": "agent", "kind": "dot", "logo": "OpenAI", "label": "your dot", "x": 24, "y": 55 },
    { "cue": "s2", "do": "show", "id": "hub", "kind": "card", "logo": "Slack", "label": "Slack", "x": 52, "y": 55 },
    { "cue": "s3", "do": "connect", "from": "agent", "to": "hub", "label": "1 plugin" }
  ] },
  "cues": { "s1": 420.6, "s2": 421.6, "s3": 422.4 }
}]
```

Run `bin/director animate <dir>` (one to two minutes per 20 s of animation). It prints a warning for each pair of pieces that overlap on any frame, mid-move included, and for anything that lands in the caption band; fix each by moving a piece (`x`/`y`) or spacing the cues. Then look at the contact sheet, which has a frame after each cue: `director contact-sheet <dir> <dir>/.checks/sheet.png`. Look closer with `director still <dir> <frame> /tmp/a.png`. Check that nothing overlaps, nothing runs off the frame, the bottom ~150 px stays clear for captions, and each beat lands on its word. A `pops for one frame` WARNING means something is on screen for a single frame (drawn a frame before its cue, or a start state showing): look at that moment with `animate-test` and fix it.

## Writing a template for one video

When the narration needs a shape the storyboard can't make (a map, a chart, a timeline, a before/after split), write a template into the video's own folder: `<project>/animations/templates/<name>.js` and `<name>.json`. Start from a built-in one.

Write the template's `.js` and run its test loop in a subagent on Fable (Agent tool, `model: "fable"`): give it the template's job, the cues, this section and the kit list below. Fable is the strongest model for motion, but it's slow, costly and unreliable at SVGs and layout, so logos, the manifest, data and cues stay on the session model ([model per task](~/.claude/knowledge/model-per-task.md)). Read its diff and the contact sheet yourself before calling the template done.

Test the hardest beat first: once the template draws, render one second of it before the whole animation, `bin/director animate-test <dir> <index> <source-second>` (index in the plan's `animations`, the second where the tricky move starts). It writes `.checks/animation-<index>-test.mp4` and a contact sheet of its 12 frames beside it (`.png`, labeled with source times). Read the sheet, fix the movement and texture, and test again; render the full animation only once that second looks right.

- The `.js` registers `TEMPLATES.<name> = function (data, cues, duration) { ...; return t => { /* draw time t */ } }`. Build it from the kit in `engine.js` so it shares the look: `el` (stickers, dots, tags, hands, rows), `logoHTML`/`LOGOS[name]`, `popScale` (pop-ins that spring a little past full size), `spring(x, zeta)` and `easeOut` (closed-form springs for any other move), `land` (a slam-in with squash and stretch), `burstMark`/`drawBurst` (the scribble burst behind a landing), `iconHTML`/`drawIcons` (self-drawing line icons), `revealHeading` (words rising out of a mask); packets run along every finished `drawPath` line on their own, `path`/`handCurve`/`drawPath` (lines that draw on and boil), `heading`/`setHL` (highlighter), `tally`/`showTally`, `camera`, `grain`, `cue(cues, name, fallback)`. The stage is 1920×1080 design pixels; the accent is `var(--accent)`. Motion blur is automatic: the renderer averages snapshots across each frame wherever something moves, so don't add blur filters to fake it. Draw everything from `t` alone (no timers or state carried between calls), since a frame is drawn at several nearby times.
- The video's look picks the theme (`look.animationTheme`, set by its profile): unset is the paper collage and `terminal` a 90s screen; those two are built in. Any other theme comes from an installed pack (`Animations/themes/<name>/` in the personal library, see `docs/packs.md`), and can restyle lines, highlights and marks with its own CSS and script. The kit's helpers draw each theme's version (`path` adds the crayon, `handCurve` squiggles or runs at right angles, `setHL` highlights or inverts the words, `popScale` flickers on in terminal), so build from them and color with `var(--paper)` (the background), `var(--ink)` and `var(--accent)` instead of fixed colors, and a template works in every theme. Check stills in the theme the video uses.
- The `.json` is what the app's editor shows: `name`, `title`, `summary`, `length`, `fields` (dotted `key` into `data`; `type` text, texts, logo, logos, number or steps; optional `max`, `help`), `cues` (`key`, `label`, default `at` seconds for `length`), starting `data`, optional `steps` on a steps field (its kinds of step, each `do`, `label` and `fields` with `key`, `label`, `type` text/number/logo and a starting `value`, so the inspector edits them; without it the inspector shows the storyboard's steps), and optional `fps` (1 to 60; unset is the hand-drawn 12, and 30 suits a template whose camera glides, which judders at 12).
- Render and check stills as above. Iterate on the video's copy; each edit re-renders.
- If the user likes it and wants it again, copy both files into the personal library folder (or have them press Save to My Templates in the app).

Templates that should ship with the app go in `macos/Resources/animations/templates/` in this repo, with their manifest; the app picks them up with no other changes. Bump `Animation.engineVersion` in `DirectorCore/Animation.swift` only when `engine.js` changes how existing clips look.
