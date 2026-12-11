import Foundation

// plan.json loading: fields missing from an older plan or one written by hand take defaults instead
// of failing to load, and saving writes the same JSON back. Called from Checks.main; run with macos/test.sh.

func planFileChecks() throws {
  let src = Project.Source(video: "screen.mp4", width: 1920, height: 1080, duration: 30, captureStart: nil, camera: nil)
  var plan = buildPlan(Project(dir: URL(fileURLWithPath: "/tmp/sd-plan-file"), source: src))
  plan.callouts = [Callout(start: 2, end: 3, text: "Hi")]
  plan.captions.style = "bold"
  let enc = JSONEncoder()
  enc.outputFormatting = [.sortedKeys]
  guard let data = try? enc.encode(plan), let full = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
    expect(false, "a plan encodes to a JSON object")
    return
  }
  let roundTrip = try? JSONDecoder().decode(Plan.self, from: data)
  expect(roundTrip == plan, "a plan round-trips through JSON")
  expect(roundTrip.flatMap { try? enc.encode($0) } == data, "defaulted fields encode as plain values, so the file doesn't change")

  // Every field but the recording, the output size and the clips may be missing.
  let required: Set<String> = ["source", "output", "segments"]
  for key in full.keys.sorted() where !required.contains(key) {
    var partial = full
    partial.removeValue(forKey: key)
    let decoded = (try? JSONSerialization.data(withJSONObject: partial)).flatMap { try? JSONDecoder().decode(Plan.self, from: $0) }
    expect(decoded != nil, "a plan without \"\(key)\" still loads")
  }
  for key in required {
    var partial = full
    partial.removeValue(forKey: key)
    let decoded = (try? JSONSerialization.data(withJSONObject: partial)).flatMap { try? JSONDecoder().decode(Plan.self, from: $0) }
    expect(decoded == nil, "a plan without \"\(key)\" doesn't load")
  }

  // The defaults: a plan from before `version` plays in recording order; the rest match a new plan.
  let bare: [String: Any] = ["source": full["source"]!, "output": full["output"]!, "segments": full["segments"]!, "captions": [:] as [String: Any]]
  let minimal = (try? JSONSerialization.data(withJSONObject: bare)).flatMap { try? JSONDecoder().decode(Plan.self, from: $0) }
  expect(minimal?.version == 1, "a plan with no version is a version 1 plan (recording order)")
  expect(minimal?.style == .standard && minimal?.clickRipples == true && minimal?.shortcutChips == true, "missing style and overlays get the built-in defaults")
  expect(minimal?.captions.enabled == false && minimal?.captions.maxWords == 7, "an empty captions object is off, 7 words a page")
  expect(minimal?.zooms == [] && minimal?.layouts == [] && minimal?.callouts == [] && minimal?.defaultLayout == .screen, "missing lists are empty")

  // music.off is optional: an older music object loads without it and saves without the key.
  let oldMusic = try? JSONDecoder().decode(Music.self, from: Data(#"{"file": "music/bed.m4a", "volumeDB": -16}"#.utf8))
  expect(oldMusic == Music(file: "music/bed.m4a", volumeDB: -16, carve: nil), "music without off loads with no off ranges, and keeps plain ducking")
  expect(oldMusic.flatMap { try? enc.encode($0) }.map { String(decoding: $0, as: UTF8.self).contains("off") } == false, "and saves without an off key")
  let offMusic = try? JSONDecoder().decode(Music.self, from: Data(#"{"file": "m.m4a", "off": [{"start": 12.5, "end": 40, "note": "terminal"}]}"#.utf8))
  expect(offMusic?.off == [MusicOff(start: 12.5, end: 40, note: "terminal")], "music.off loads its ranges")

  // Bold and social captions share their big-word rules (Scene, the overlay drawing and the inspector).
  var caps = Plan.Captions(enabled: true, maxWords: 7)
  expect(!caps.isBold, "pill captions aren't bold")
  caps.style = "social"
  expect(caps.isBold, "social captions are bold")

  // Save as Profile keeps the effects and layout, and music, voice and camera only when asked.
  var branded = plan
  branded.camera = Plan.Camera(video: "camera.mp4", offset: 0)
  branded.camera?.bubbleShape = "rounded"
  branded.defaultLayout = .side
  branded.effects = [EffectUse(name: "analog", params: ["bloom": 2])]
  branded.music = Music(file: "/tmp/track.m4a", volumeDB: -20)
  branded.audio = AudioSettings(normalize: true, warm: true)
  let lean = Profile.saved(from: branded, name: "Lean", extras: [])
  expect(lean.effects == branded.effects && lean.defaultLayout == .side, "a saved profile keeps the effects and the default layout")
  expect(lean.music == nil && lean.audio == nil && lean.camera == nil, "music, voice and camera stay out unless asked for")
  let fullProfile = Profile.saved(from: branded, name: "Full", extras: Set(Profile.Extra.allCases))
  var fresh = plan
  fresh.camera = Plan.Camera(video: "camera.mp4", offset: 0)
  fullProfile.apply(to: &fresh)
  expect(fresh.music == branded.music && fresh.audio?.warm == true && fresh.camera?.bubbleShape == "rounded" && fresh.effects == branded.effects,
    "applying a full profile brings back its music, voice, camera and effects")
  // Music off ranges belong to one video: a profile doesn't save them, and applying one keeps the video's.
  var offBranded = branded
  offBranded.music?.off = [MusicOff(start: 4, end: 9)]
  let offProfile = Profile.saved(from: offBranded, name: "Off", extras: [.music])
  expect(offProfile.music?.off == nil, "a saved profile leaves out the music's off ranges")
  var offFresh = offBranded
  offProfile.apply(to: &offFresh)
  expect(offFresh.music?.off == [MusicOff(start: 4, end: 9)], "applying a profile keeps the video's music off ranges")
  expect(Profile.saved(from: plan, name: "Screen", extras: []).defaultLayout == nil, "a screen-only video's profile sets no layout")

  // A clip made from the in/out range: vertical, with the first free "Clip N" name.
  var clipped = plan
  let first = clipped.newClip(over: 2..<9)
  expect(first.name == "Clip 1" && first.start == 2 && first.end == 9 && first.preset?.id == "vertical", "a new clip is a vertical Clip 1 over the range")
  clipped.clipList = [first, Clip(name: "Clip 3", start: 0, end: 1)]
  expect(clipped.newClip(over: 4..<6).name == "Clip 2", "a new clip takes the first free number")

  // Problems that used to vanish: a bad color draws black (describe warns), an unreadable template
  // manifest drops out of the list (now named), a broken logos.json loses every logo (now throws).
  var badLook = Look()
  badLook.accent = "yellow"
  badLook.titleText = "#ffffff"
  expect(badLook.badColors.count == 1 && badLook.badColors[0].contains("look.accent"), "a non-hex accent is reported (\(badLook.badColors))")
  let lib = FileManager.default.temporaryDirectory.appendingPathComponent("sd-broken-lib-\(UUID().uuidString)")
  defer { try? FileManager.default.removeItem(at: lib) }
  try FileManager.default.createDirectory(at: lib.appendingPathComponent("templates"), withIntermediateDirectories: true)
  try FileManager.default.createDirectory(at: lib.appendingPathComponent("logos"), withIntermediateDirectories: true)
  try Data("{ not json".utf8).write(to: lib.appendingPathComponent("templates/broken.json"))
  try Data("[1, 2]".utf8).write(to: lib.appendingPathComponent("logos/logos.json"))
  let broken = AnimationSources(project: nil, builtIn: lib, personal: lib)
  expect(broken.templateProblems().contains { $0.contains("broken.json") }, "an unreadable template manifest is named")
  expect((try? broken.logos()) == nil, "a broken logos.json throws instead of losing every logo")
}
