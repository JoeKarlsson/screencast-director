# DESIGN.md

How the Screencast Director app looks, as built. Every value below is read from the code and names its file. If this file and the code disagree, the code wins and this file gets fixed in the same commit. There is no DECISIONS.md yet; the rules in `CLAUDE.md` and `.claude/rules/` outrank this file.

This covers the app's own interface. How a finished video looks (backgrounds, brackets, fonts, captions, cards) is set per video by a profile (`macos/Sources/DirectorCore/Look.swift`, `docs/app.md` "Profiles and formats"), not by the app.

## 1. Overview

A native SwiftUI Mac editor in the shape of Final Cut or Screen Studio: a recordings sidebar, a dark preview stage, a transport bar, a color-coded multi-track timeline, an AI prompt box under it, and an inspector on the right. Chrome is Apple's: system toolbar, `NavigationSplitView`, `.inspector`, grouped Forms, SF Symbols, semantic colors and the user's accent color. Liquid Glass (macOS 26) is used for floating pieces only: the AI prompt box, notice banners, status pills and the recording widget.

It is not a web app in a window: no custom title bar, no hamburger, no hero, no gradients. Color is spent on meaning (one hue per timeline track, green/orange/red for status), never on decoration.

## 2. Colors

All app colors are system colors, collected in one place: `macos/Sources/ScreencastDirector/Theme.swift`. Each one adapts to light, dark and Increase Contrast because it is a SwiftUI system color.

| Name | Value | Role | Source |
| --- | --- | --- | --- |
| `Theme.accent` | `Color.accentColor` (the user's System Settings accent) | Selection, chosen tiles, hovered recording card border, timeline markers | `Theme.swift` |
| `Theme.ai` | `Color.accentColor` | Sparkles glyph, Ask button, AI change icons | `Theme.swift` |
| `Theme.clip` | `.blue` | Clips track, real-time segments in the output map | `Theme.swift` |
| `Theme.audio` | `.green` | Audio track | `Theme.swift` |
| `Theme.words` | `.secondary` | Words track | `Theme.swift` |
| `Theme.zoom` | `.purple` | Zoom track, zoom underlines in the output map | `Theme.swift` |
| `Theme.layout` | `.teal` | Layout track | `Theme.swift` |
| `Theme.title` | `.brown` | Titles track, title ticks in the output map | `Theme.swift` |
| `Theme.mark` | `.pink` | Marks (annotations) track | `Theme.swift` |
| `Theme.broll` | `.indigo` | B-roll track | `Theme.swift` |
| `Theme.animation` | dark mode sRGB (1, 0.72, 0.2) ≈ `#FFB833`; light mode (0.8, 0.52, 0) ≈ `#CC8500` | Animations track (the only custom color: amber a shade darker in light mode so it holds on white) | `Theme.swift` |
| `Theme.sfx` | `.mint` | Sound FX track | `Theme.swift` |
| `Theme.effect` | `.cyan` | Effects track | `Theme.swift` |
| `Theme.punchIn` | `.yellow` | Punch-in track | `Theme.swift` |
| `Theme.fast` | `.yellow` | Sped-up clips and words | `Theme.swift` |
| `Theme.cut` | `.gray` | Cut parts of the recording | `Theme.swift` |
| `Theme.recording` | `.red` | Record/stop buttons, recording widget stop | `Theme.swift`, `Views.swift`, `RecordingHUD.swift` |
| `Theme.ok` / `.warning` / `.error` | `.green` / `.orange` / `.red` | Status: all set, needs attention, failed | `Theme.swift`, `Notices.swift`, `ClaudeBar.swift` |
| Preview stage | `Color(white: 0.08)` | Behind the player, both appearances | `EditorView.swift` `stage` |
| Loading cover | `Color.black`, poster blurred 28pt at 0.55 opacity | First load of a project's preview | `EditorView.swift` `loadingCover` |
| Scrims | `.black.opacity(0.6)` capsule, white text | Duration and stage badges on thumbnails | `Home.swift` |
| Faint fills | `Color.primary.opacity(0.02…0.08)` | Cards, tiles, transcript pane, keycaps | `Theme.swift`, `EditorView.swift`, `Shortcuts.swift` |
| Window background | `NSColor.windowBackgroundColor` | Gap ring around a selected timeline bar | `TimelineView+Bars.swift` |
| Separator | `NSColor.separatorColor` | Outline added to faint boxes under Increase Contrast | `Theme.swift` `ContrastOutline`, `SelectableTile` |

**Accent rationing:** the accent marks what is selected or chosen and the AI. Track hues mark *kind*, and the same hue is used for that kind on its timeline bar, its inspector icon and header, and the output map under the scrubber. White and black are used only over video frames and colored fills, where a label must read whatever is underneath; bar labels pick black or white by measured contrast (`TimelineView+Bars.swift` `prefersDarkLabel`, `DirectorCore/TextContrast.swift`).

The app icon's indigo stays on the icon; it is not an app color (`Theme.swift` comment).

## 3. Typography

SF Pro throughout, through text styles or the `Theme` scale. No brand fonts in the app UI. The SwiftLint `Font tokens` rule (`.swiftlint.yml`) rejects `.system(size:` outside `Theme`.

| Role | Font | Size | Weight | Where |
| --- | --- | --- | --- | --- |
| Timeline bar and ruler labels | `Theme.font(.label)` | 10pt (macOS minimum) | medium; badges bold mono-digit | `Theme.swift` `TextSize`, `TimelineView+Bars.swift` |
| Caption | `Theme.font(.caption)` | 11pt | | `Theme.swift` |
| Small | `Theme.font(.small)` | 12pt | | `Theme.swift` |
| Body | `Theme.font(.body)` | 13pt | | `Theme.swift` |
| Title | `Theme.font(.title)` | 16pt | | `Theme.swift` |
| Timecodes, durations, sizes | any of the above with `mono: true` (`.monospacedDigit()`) | | | `Theme.swift`, `EditorView.swift` |
| Transport bar | `.system(.callout, design: .rounded)` | callout | | `EditorView.swift` `TransportBar` |
| Inspector section header | `.subheadline` | | semibold | `InspectorParts.swift` `InspectorSection` |
| Inspector row label | `.callout`, `.secondary`, 78pt wide column | | | `InspectorParts.swift` `InspectorRowStyle` |
| Recording card title / date | `.body` medium, 2 lines reserved / `.caption` `.secondary` | | | `Home.swift` |
| Status pill / loading | `.callout` / `.headline` | | | `EditorView.swift` |
| AI model line | `.caption2` `.secondary` | | | `ClaudeBar.swift` |
| Glyphs (symbols, display numerals) | `Theme.glyph(size)`: play 15 semibold, transport icons 11, AI send 22, chevrons 10 semibold, countdown 84 bold rounded | | | `Theme.swift`, call sites |

## 4. Layout

| Piece | Size | Source |
| --- | --- | --- |
| Main window | `Window` "Screencast Director", default 1440x920, resizable | `App.swift` |
| Sidebar (recordings) | `NavigationSplitView` column, min 220, ideal 260, max 360 | `Views.swift` `MainView` |
| Editor detail | min width 560 | `EditorView.swift` |
| Inspector | `.inspector`, column min 280, ideal 320, max 420 | `Inspector.swift` |
| Transcript pane | 360pt wide, slides in from the leading edge beside the preview | `EditorView.swift` |
| Preview | player at the output's aspect ratio, `.fit`, 20pt padding inside the stage, 8pt corner | `EditorView.swift` `stage` |
| Transport bar | 16pt horizontal, 8pt vertical padding; 12pt spacing; clock labels 56pt wide | `EditorView.swift` |
| Timeline + AI box | 12pt padding, 10pt between them | `EditorView.swift` |
| Timeline rows | ruler 22, clips 34, audio 30, words 18, every other track 24pt | `DirectorCore/TimelineRows.swift` |
| Home grid | adaptive columns 230 to 340pt, 18pt column / 22pt row spacing | `Home.swift` |
| Notice banner | top of the detail, max 560pt wide, 14x10 padding | `Notices.swift` |
| Settings | SwiftUI `Settings` scene with tabs: General, Recording, AI, Sharing, Stock | `App.swift`, `SettingsView.swift` |

**Spacing scale** (`Theme.Space`): xs 4, s 8, m 12, l 16, xl 24.

## 5. Responsive behavior

A native Mac app with no CSS and no breakpoints: panes have fixed or min/ideal/max widths and SwiftUI lays the rest out. Read from code only; window resizing was not run for this file.

- **Window minimum:** no explicit window minimum or `windowResizability`; the main `Window` opens at 1440x920 (`macos/Sources/ScreencastDirector/App.swift:18`) and its minimum comes from its content: editor detail `minWidth: 560` (`EditorView.swift:59`), plus the sidebar's min 220 (`Views.swift:44`) and the inspector's min 280 (`Inspector.swift:108`) when they are shown, plus the 360pt transcript pane when it is open (`EditorView.swift:42`).
- **Shrinking:** the inspector and transcript hide from toolbar buttons (`EditorToolbar.swift:54`, `:56`) or ⌥⌘I / ⌥⌘T, the sidebar collapses like any `NavigationSplitView`, and the preview has `layoutPriority(1)` (`EditorView.swift:107`) so it keeps the most room. The preview always shows the whole frame at the output's aspect ratio (`.aspectRatio(aspect, contentMode: .fit)`, `EditorView.swift:78`) on a dark `white: 0.08` stage, so a vertical 9:16 output pillarboxes and a wide one letterboxes. The timeline is a horizontal `ScrollView` at least as wide as its pane (`TimelineView.swift:28-29`) and scrolls sideways when zoomed in. The home grid reflows its adaptive 230 to 340pt columns (`Home.swift:87`).
- **Large displays (2560 px and up):** no max content width. The preview grows with the window; the timeline stretches to the pane width; sidebar and inspector stop at their max 360 and 420.
- **Full screen and split view:** the main window takes the system's default full-screen and Split View behavior (nothing in code opts out). The recording HUD is a `FloatingPanel` at `.statusBar` level with `.fullScreenAuxiliary` and `.canJoinAllSpaces` (`RecordingHUD.swift:19-20`), so Stop stays in reach over a full-screen app. The tour window is resizable and locked to 16:9 (`AppDelegate.swift:364`, `contentAspectRatio`); Keyboard Shortcuts is a fixed 560x600, not resizable (`AppDelegate.swift:382`); Settings sizes to its content.
- **Touch and pointer:** pointer only. The timeline zooms with a trackpad pinch (`MagnifyGesture`, `TimelineView.swift:36`). Small icon buttons are 24x24pt hit areas (`EditorView.swift:228`, `Notices.swift:59`), standard for a Mac pointer UI.

## 6. Shapes and depth

Radii nest (`Theme.swift`): `corner` 6 (timeline bars, buttons inside controls), `controlCorner` 8 (tiles, controls), `cardCorner` 12 (cards, recording thumbnails), `panelCorner` 16 (panels). All `RoundedRectangle(style: .continuous)`.

Other radii in use outside that scale: 1 (output map segments), 3 and 4 (word highlights, keycaps), 5 (sidebar thumbnails, timeline row chips, ruler controls), 7 (timeline toolbar groups, transcript fields), 10 and 11 (AI history, inspector parts), 14 (notice banner), 16 and 18 (status pill, loading card), 20 (AI prompt box), 30 (recording widget), 85 (round countdown).

**Shadows:** one named shadow, `floatingShadow()` = black 22%, radius 14, y 8, for things that float over the rest (the notice banner) (`Theme.swift`). Small functional shadows: hovered timeline bar black 15% radius 2 y 1, drag handles black 40% radius 2, drop marker black 50% radius 2, label shadow over filmstrip frames (`TimelineView+Bars.swift`, `PreviewHandles.swift`).

**Glass:** `glassCard()` is Liquid Glass on macOS 26 and `.regularMaterial` before it (`Theme.swift`). Used on the AI prompt box, notice banner, status pill and loading card over the preview, recording widget and countdown.

**Increase Contrast:** faint fills get a `separatorColor` outline (`ContrastOutline`, `SelectableTile`); unselected timeline bars go to full opacity (`TimelineView+Bars.swift`).

## 7. Components

### Toolbar and menus

| Item | Rest | Hover | Pressed | Keyboard | Disabled |
| --- | --- | --- | --- | --- | --- |
| Record (navigation placement) | `record.circle.fill`, palette white on red, "Record" | system | system | ⌘N (New Recording…), ⌃⌥⌘R from any app | n/a; becomes "Stop" with `stop.circle.fill` while recording |
| Undo / Redo `ControlGroup` | `arrow.uturn.backward/forward` | system | system | ⌘Z / ⇧⌘Z | when nothing to undo/redo |
| Publish | `paperplane` | system | system | menu | while busy |
| Export (split `Menu`) | `square.and.arrow.up`; primary action exports the current format, arrow lists presets, clips, GIF, upload | system | system | ⌘⇧E | upload greyed until Sharing is set up |
| Analyze (no plan yet) | `wand.and.stars`, title and icon | system | system | menu | while busy |
| Transcript / Inspector | `text.quote` / `sidebar.right` | system | system | ⌥⌘T / ⌥⌘I | Inspector menu item greyed with no project |

Menu bar (`App.swift` `AppCommands`, `ProjectMenus.swift`): File (New Recording… ⌘N, Import Video… ⌘I, Join Recordings…, Install Pack…, Refresh Library, project items), Edit (Undo, Redo), View (sidebar, project view items, Sort Recordings By, Show/Hide Inspector ⌥⌘I), Record (Start/Stop ⌃⌥⌘R, Pause/Resume, Mark Retake ⌃⌥⌘M, Record B-roll…), Clip, Help (Getting Started, Watch the Tour, Keyboard Shortcuts ⌘/, Privacy). A `MenuBarExtra` (`record.circle`, or the clock with stop/pause while recording) repeats recording controls, recent projects and Settings….

### Timeline bars (`TimelineView+Bars.swift`)

| State | Look |
| --- | --- |
| Rest | track color at 70% opacity, 6pt continuous corner, 0.5pt white 12% border, label 10pt medium black or white by contrast |
| Hover | 85% opacity, border white 35%, shadow black 15% radius 2 y 1 |
| Selected | 100% opacity, no border, a 2pt ring in the window background color then a 1.5pt ring in the track color; trim handles appear when it is the only selection |
| Sped-up | 60% of the base opacity plus white 22% diagonal hatching (`Hatch`, spacing 7), speed badge in a black 25% capsule |
| Clip with filmstrip | frames under a track-color tint (50% rest, 40% hover, 30% selected), white label with a shadow |
| Trimming | dashed (4, 3) outline in the track color at 70% showing how far it can grow |
| Increase Contrast | always 100% opacity |
| Keyboard focus | not styled and not in the Tab order; bars are accessibility buttons with a label (track, badge, label, start time) and an accessibility action, and the editor shortcuts in `Shortcuts.swift` act on the playhead and selection |
| Disabled | n/a |

### Tiles and cards (`Theme.swift`)

| Variant | Rest | Chosen | Increase Contrast |
| --- | --- | --- | --- |
| `selectableTile` (layouts, motion styles, presets) | `primary` 4% fill, `primary` 8% 1pt border, 8pt corner | accent 14% fill, 1.5pt accent border, accent foreground | rest border becomes `separatorColor` |
| `card()` (inspector sections, setup rows) | `primary` 4.5% fill, 12pt corner, 12pt padding | n/a | `separatorColor` outline |
| `InspectorSection` header | `.subheadline` semibold; foldable ones add a 10pt chevron that rotates 90° when open (`Theme.Motion.move`) | | |

### Recording cards (`Home.swift`)

| State | Look |
| --- | --- |
| Rest | thumbnail with 12pt corner, `primary` 10% 1pt border; duration and New/Exported badges on black 60% capsules |
| Hover | 2pt accent border, thumbnail turns into a montage of frames |
| Pressed | not styled |
| Keyboard focus | a plain-style `Button` labelled with the recording's name, so Full Keyboard Access reaches it (system focus ring) and VoiceOver announces it |
| Context menu | Open, Rename, Suggest a Name with the AI, and more |

The Publish sheet's thumbnails (`PublishView.swift`) are plain-style Buttons too: 220pt tall, 8pt corner, labelled "Show <file> in Finder".

### AI prompt box (`ClaudeBar.swift`)

| State | Look |
| --- | --- |
| Rest | glass card, 20pt corner; accent `sparkles` glyph 15 semibold; plain `TextField` "Ask <provider> to edit…", 1 to 4 lines |
| Empty | send button `arrow.up.circle.fill` 22pt at `secondary` 50% |
| Ready | send button in the accent color; Return sends |
| Running | small `ProgressView` and a `stop.circle.fill` Stop button |
| Disabled | send disabled while busy, without a plan, or with no text |
| Provider line | 6pt dot green (ready) or orange (needs setup), `.caption2` model name, "Set up…" link |

### Notices (`Notices.swift`)

A banner at the top of the main window: glass card, 14pt corner, floating shadow, `checkmark.circle.fill` in `Theme.ok` green for information, `exclamationmark.triangle.fill` in `Theme.warning` orange for warnings, `xmark.octagon.fill` in `Theme.error` red for errors (errors stay until dismissed), the icon labelled Done, Warning or Error for VoiceOver, selectable text up to 3 lines, an optional `.borderedProminent` small action button, and a 24x24 Dismiss `xmark` with an accessibility label. Errors and confirmations always go here; prompts use `presentAlert` as a sheet on the main window.

### Transport bar (`EditorView.swift`)

Go to start (⌘←), Play/Pause (34x28 target, Space, J/K/L shuttle), Go to end (⌘→) as plain SF Symbol buttons in `.secondary`; a small `Slider` scrubber labelled "Playhead" over the 4pt output map (intro/outro cards gray 60%, real-time clips blue 60%, sped-up yellow 75%, title ticks brown, zoom underlines purple); total time in `.secondary`; a preview volume speaker button and mini slider 72pt wide.

### Recording widget and countdown (`RecordingHUD.swift`)

A floating panel (`sharingType = .none`, never in the recording): glass card with 30pt corner, clock, mic meter, round 34pt camera preview with a white 25% ring, retake count, controls, a 34pt red circle Stop button and a chevron that shrinks it to clock and Stop. The countdown is a 170pt glass circle with an 84pt bold rounded numeral that counts down with `.numericText(countsDown: true)` and a caption "⌃⌥⌘R to cancel".

### Settings (`SettingsView.swift`)

The SwiftUI `Settings` scene (⌘,), tabs General (`gearshape`), Recording (`record.circle`), AI (`sparkles`), Sharing (`link.icloud`), Stock (`photo.stack`), each a `.formStyle(.grouped)` Form.

## 8. Motion

All UI motion comes from `Theme.Motion` (`Theme.swift`); the SwiftLint `Motion tokens` rule (`.swiftlint.yml`) rejects raw `withAnimation`/`.animation(.…)`, springs, `.snappy` and `.bouncy`.

| Token | Curve | Duration | Used for |
| --- | --- | --- | --- |
| `enter` | `timingCurve(0.22, 1, 0.36, 1)` (decelerate) | 0.22 s | things arriving: notice banner in, recording card hover, countdown digits |
| `exit` | `timingCurve(0.3, 0, 0.6, 0.6)` (accelerate away) | 0.175 s | things leaving: notice banner out, loading cover lifting |
| `move` | `easeInOut` | 0.22 s | things that stay but move: inspector and transcript panes, section folds, library/editor switch, widget layout changes |

No springs and no overshoot anywhere. **Reduce Motion:** every token returns `nil`, so changes are instant (`Theme.Motion.reduce` reads `accessibilityDisplayShouldReduceMotion`). Two deliberate exceptions bypass the tokens: the AI-change flash on the timeline fades over `easeOut(duration: 2)` because it is opacity-only and would otherwise vanish unseen (`TimelineView.swift`, with a lint waiver), and the recording widget's mic meter eases `linear(0.08)` (`RecordingHUD.swift`). The loading cover lifts 0.35 s after the first preview is ready (`EditorView.swift` `revealWhenReady`).

## 9. Do's and don'ts

There is no DECISIONS.md. These come from `CLAUDE.md`, `.claude/rules/` and the code:

- **Do** follow Apple's Human Interface Guidelines for every UI change, and run a design review with before and after shots from `macos/app-shot.sh` in both appearances (`.claude/rules/macos-app.md`).
- **Do** take colors, radii, spacing, type and motion from `Theme.swift`. Fonts and motion are lint-enforced (`.swiftlint.yml`).
- **Do** give a track's hue to everything about that kind of item (bar, inspector icon and header, output map).
- **Do** keep view state in `ObservableObject`s; no `@State` (Command Line Tools have no Swift macros) (`.claude/rules/macos.md`).
- **Do** send errors and confirmations through `Notices.shared` and prompts through `presentAlert` as a sheet. **Don't** add `runModal()` alerts (`.claude/rules/macos-app.md`).
- **Do** keep recording panels out of recordings (`sharingType = .none`) (`.claude/rules/macos-app.md`).
- **Do** keep editor shortcuts matching Screen Studio's defaults (`Shortcuts.swift`, `.claude/rules/macos-app.md`).
- **Do** make every app action doable by an agent through `director` or the plan (`.claude/rules/macos.md`, "Agent parity").
- **Don't** use springs or bouncy motion; nothing in the editor overshoots (`Theme.swift`).
- **Don't** hard-code RGB for UI chrome; the one custom color (`Theme.animation`) has its own light and dark values.
- **Don't** give a SwiftUI `Form` in an `NSWindow` a `.zero` content rect: it collapses to its title bar (`.claude/rules/macos-app.md`).

## 10. Example prompts

1. "Add a 'Chapters' track to the timeline: add a case to `TimelineTrack` in `DirectorCore/TimelineRows.swift` (24pt like the other optional tracks), give it a label, an SF Symbol (`list.bullet.rectangle`) and a system color in `TimelineParts.swift` and `Theme.swift`, and draw its bars with the existing `bar(...)` helper so it gets the 70% / 85% / 100% opacity states and the selection ring."
2. "Add a 'Loudness' section to the inspector's Audio tab in `InspectorAudio.swift`: an `InspectorSection` (`.subheadline` semibold header, `card()` box with 12pt corner) with `LabeledContent` rows in `InspectorRowStyle` (78pt `.callout` `.secondary` labels) and a slider; animate the fold with `Theme.Motion.move`, and add a menu item and a `director` command for the same action."
3. "Show a notice after an export finishes: call `Notices.shared.show(...)` with an action label 'Show in Finder'. It must use the existing glass banner (14pt corner, `floatingShadow()`, green check), arrive with `Theme.Motion.enter` and leave with `Theme.Motion.exit`, and add nothing to the window chrome."

## 11. Known gaps

- **Icon-only buttons** each carry an `accessibilityLabel` (audited 2026-12-08 by scanning every `Button` and `Menu` whose label is only an SF Symbol). A new one needs a label as well as `.help`; nothing enforces it yet.
- **Pressed states** are the system's for standard buttons and **not styled** for the plain-style icon buttons, tiles and cards.
- **Keyboard focus** is the system ring on standard controls; custom tiles and timeline bars don't draw one; recording cards and Publish thumbnails are plain-style Buttons and get the system ring.
- **Radii outside the `Theme` scale** (1, 3, 4, 5, 7, 10, 11, 14, 18, 20, 30, 85) are used directly at call sites (see Shapes); they aren't tokens and aren't lint-checked.
- **Hard-coded black and white** are used over video (stage `white: 0.08`, scrims, drag handles); intended, but the stage stays near-black in light mode.
- **Glass on content:** the status pill and loading card float over the preview, which is content, not the control layer.
- The finished video's look (profiles, cards, captions, effects) is out of scope here; see `DirectorCore/Look.swift` and `docs/app.md`. The default accent for a new profile is `#FFE500` (`Look.swift` `defaultAccent`).
- Not checked in a running app for this file: light mode, Increase Contrast, Reduce Transparency and Reduce Motion renders. Values are read from the code.
