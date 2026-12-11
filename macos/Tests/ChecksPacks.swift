import Foundation

// Packs (install, conflicts, refusals, remove, export), animation themes (lookup, freeze, digest)
// and mark sets. Called from Checks.main; run with macos/test.sh.

func packChecks() throws {
  let fm = FileManager.default
  let tmp = fm.temporaryDirectory.appendingPathComponent("sd-packs-\(UUID().uuidString)")
  defer { try? fm.removeItem(at: tmp) }
  func write(_ text: String, _ rel: String, in dir: URL) throws {
    let url = dir.appendingPathComponent(rel)
    try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try text.write(to: url, atomically: true, encoding: .utf8)
  }
  func read(_ rel: String, in dir: URL) -> String? { try? String(contentsOf: dir.appendingPathComponent(rel), encoding: .utf8) }
  func throwsMessage(_ body: () throws -> Void) -> String? {
    do { try body(); return nil } catch { return error.localizedDescription }
  }

  let style = ##""style": {"background": ["#000000"], "padding": 0, "radius": 4, "transition": 0.8}"##
  // A pack with a profile (its font beside it), a theme, an effect and a README.
  let pack = tmp.appendingPathComponent("My Look")
  try write(##"{"name": "My Look", "version": "1.0"}"##, "pack.json", in: pack)
  try write("read me", "README.md", in: pack)
  try write(##"{"name": "Mine", \##(style), "look": {"fontFiles": ["fonts/A.ttf"], "animationTheme": "mine"}}"##, "Profiles/Mine/profile.json", in: pack)
  try write("font", "Profiles/Mine/fonts/A.ttf", in: pack)
  try write(##"{"title": "Mine", "css": "theme.css", "scripts": ["theme.js"], "marks": "marks.json", "coverMarks": true}"##, "Animations/themes/mine/theme.json", in: pack)
  try write("html.theme-mine { --paper: #000; }", "Animations/themes/mine/theme.css", in: pack)
  try write("THEMES.mine = {};", "Animations/themes/mine/theme.js", in: pack)
  try write(##"{"oval": {"viewBox": "0 0 10 10", "path": "M0,0 L10,10"}}"##, "Animations/themes/mine/marks.json", in: pack)
  try write("ignored", ".git/HEAD", in: pack)

  let support = tmp.appendingPathComponent("support")
  try fm.createDirectory(at: support, withIntermediateDirectories: true)
  let (manifest, plan) = (try? Packs.install(pack, into: support)) ?? (Packs.Manifest(name: "?"), Packs.Plan())
  expect(manifest.name == "My Look" && plan.new.count == 6 && plan.conflicts.isEmpty, "a pack installs its files (\(plan))")
  expect(read("Profiles/Mine/fonts/A.ttf", in: support) == "font" && read("README.md", in: support) == nil && read(".git/HEAD", in: support) == nil,
    "into the support folder, without its README or dot files")
  expect(Packs.installed(in: support).map(\.name) == ["My Look"], "and is listed as installed")
  expect((try? ProfileLibrary(root: support.appendingPathComponent("Profiles")).names())?.contains("Mine") == true, "its profile shows up")

  // Installing again changes nothing; a changed file is a conflict until replace.
  let again = try? Packs.install(pack, into: support)
  expect(again?.1.same.count == 6 && again?.1.new.isEmpty == true, "the same pack again skips its identical files")
  try write("my edit", "Animations/themes/mine/theme.css", in: support)
  let conflict = throwsMessage { try Packs.install(pack, into: support) }
  expect(conflict?.contains("Animations/themes/mine/theme.css") == true && read("Animations/themes/mine/theme.css", in: support) == "my edit",
    "a file that differs stops the install, named, and stays as it was (\(conflict ?? "no error"))")
  _ = try? Packs.install(pack, into: support, replace: true)
  expect(read("Animations/themes/mine/theme.css", in: support) == "html.theme-mine { --paper: #000; }", "replace overwrites it")

  // Refused: a symlink, something unknown at the top, no pack.json.
  let linked = tmp.appendingPathComponent("linked")
  try write(##"{"name": "Linked"}"##, "pack.json", in: linked)
  try fm.createDirectory(at: linked.appendingPathComponent("Music"), withIntermediateDirectories: true)
  try? fm.createSymbolicLink(at: linked.appendingPathComponent("Music/secret.m4a"), withDestinationURL: URL(fileURLWithPath: "/etc/hosts"))
  expect(throwsMessage { try Packs.install(linked, into: support) }?.contains("symlink") == true, "a pack with a symlink is refused")
  let odd = tmp.appendingPathComponent("odd")
  try write(##"{"name": "Odd"}"##, "pack.json", in: odd)
  try write("x", "Library/evil.plist", in: odd)
  expect(throwsMessage { try Packs.install(odd, into: support) }?.contains("Library") == true, "a pack with an unknown top folder is refused")
  expect(read("Library/evil.plist", in: support) == nil, "and copies nothing")
  let bare = tmp.appendingPathComponent("bare")
  try write("x", "Music/a.m4a", in: bare)
  expect(throwsMessage { try Packs.install(bare, into: support) }?.contains("pack.json") == true, "a folder with no pack.json isn't a pack")

  // A zip whose listing leaves the pack is refused before anything unpacks.
  let slip = tmp.appendingPathComponent("slip")
  try write("x", "inner/evil.txt", in: slip)
  let slipZip = tmp.appendingPathComponent("slip.sdpack")
  let zip = Process()
  zip.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
  zip.currentDirectoryURL = slip.appendingPathComponent("inner")
  zip.arguments = ["-q", slipZip.path, "../inner/evil.txt"]
  try? zip.run()
  zip.waitUntilExit()
  expect(throwsMessage { try Packs.install(slipZip, into: support) }?.contains("leaves the pack") == true, "a zip with a ../ path is refused")
  // The same from a zip made on Windows, whose listing has other columns.
  let fatZip = tmp.appendingPathComponent("fat.sdpack")
  let py = Process()
  py.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
  py.arguments = ["-c", """
    import sys, zipfile
    z = zipfile.ZipFile(sys.argv[1], "w")
    i = zipfile.ZipInfo("../evil.txt"); i.create_system = 0
    z.writestr(i, "x"); z.close()
    """, fatZip.path]
  try? py.run()
  py.waitUntilExit()
  expect(throwsMessage { try Packs.install(fatZip, into: support) }?.contains("leaves the pack") == true, "so is one made on Windows")

  // A pack's file where you have a folder, or under a file of yours, is refused, not replaced.
  let clash = tmp.appendingPathComponent("clash")
  try write(##"{"name": "Clash"}"##, "pack.json", in: clash)
  try write("one file", "Sounds/Meme", in: clash)
  try write("mine", "Sounds/Meme/oof.wav", in: support)
  expect(throwsMessage { try Packs.install(clash, into: support, replace: true) }?.contains("where you have a folder") == true
    && read("Sounds/Meme/oof.wav", in: support) == "mine", "a file where you have a folder is refused, even with replace, and your folder stays")
  let under = tmp.appendingPathComponent("under")
  try write(##"{"name": "Under"}"##, "pack.json", in: under)
  try write("x", "Music/track/a.m4a", in: under)
  try write("my track", "Music/track", in: support)
  expect(throwsMessage { try Packs.install(under, into: support) }?.contains("where you have a file") == true, "so is a file under one of your files")

  // A pack's profile can't name files outside its folder.
  let reach = tmp.appendingPathComponent("reach")
  try write(##"{"name": "Reach"}"##, "pack.json", in: reach)
  try write(##"{"name": "Reach", \##(style), "look": {}, "music": {"file": "/Users/someone/private.m4a"}}"##, "Profiles/Reach/profile.json", in: reach)
  expect(throwsMessage { try Packs.install(reach, into: support) }?.contains("outside its folder") == true, "a pack's profile naming a file elsewhere is refused")

  // Themes: found in the support folder, frozen into a video, hashed the same before and after.
  let project = tmp.appendingPathComponent("video")
  try fm.createDirectory(at: project, withIntermediateDirectories: true)
  let themes = ThemeSources(project: project, personal: support.appendingPathComponent("Animations/themes"))
  expect(themes.available().map(\.name) == ["", "terminal", "mine"], "the theme list is paper, terminal, then installed ones (\(themes.available().map(\.name)))")
  let before = themes.digest("mine")
  expect(!before.isEmpty && themes.digest("terminal").isEmpty && themes.digest(nil).isEmpty, "a pack theme has a digest; built-in ones don't")
  expect((try? themes.freeze("mine")) == true && read("animations/themes/mine/theme.js", in: project) == "THEMES.mine = {};", "a theme freezes into the video")
  expect(themes.digest("mine") == before, "with the same digest as the library's")
  try write("THEMES.mine = { tick() {} };", "Animations/themes/mine/theme.js", in: support)
  expect(themes.digest("mine") == before && (try? themes.load("mine"))?.scripts.first?.source == "THEMES.mine = {};",
    "a library change after that doesn't touch the video's copy")
  expect((try? themes.load("terminal")) == nil, "a built-in theme has nothing to load")
  expect(throwsMessage { _ = try themes.load("gone") }?.contains("isn't installed") == true, "a theme that isn't anywhere says so")
  expect((try? themes.marks(for: "gone")) == .builtIn, "and native drawing uses the app's marks for it")
  try write(##"{"title": "Escape", "css": "../../../../secret.css"}"##, "Animations/themes/escape/theme.json", in: support)
  expect(throwsMessage { _ = try themes.load("escape") }?.contains("isn't a file") == true, "a theme file outside its folder is refused")
  let linkedTheme = tmp.appendingPathComponent("video2")
  try fm.createDirectory(at: linkedTheme.appendingPathComponent("animations"), withIntermediateDirectories: true)
  try? fm.createSymbolicLink(at: linkedTheme.appendingPathComponent("animations/themes"), withDestinationURL: tmp)
  expect(throwsMessage { _ = try ThemeSources(project: linkedTheme, personal: support.appendingPathComponent("Animations/themes")).freeze("mine") }?.contains("symlink") == true,
    "freezing never writes through a symlinked themes folder")

  // Marks: a theme's replace the app's by name; the rest stay the app's; bad ones are named.
  let marks = (try? themes.marks(for: "mine")) ?? .builtIn
  expect(marks["oval"].size == CGSize(width: 10, height: 10) && marks["coil"].strokes == MarkSet.builtIn["coil"].strokes, "a theme's oval replaces the app's, the coil stays")
  expect(MarkSet.builtIn["burstDense"].strokes == MarkSet.builtIn["burst"].strokes, "burstDense (frozen templates' name) is the burst")
  expect(marks.json["oval"]?["viewBox"] == "0 0 10 10" && marks.json["burstDense"] != nil, "the page gets every mark, burstDense included")
  for name in ["oval", "burst", "coil", "rays", "underline", "asterisk"] {
    let s = MarkSet.builtIn[name], xs = s.strokes.flatMap { $0 }.map(\.x), ys = s.strokes.flatMap { $0 }.map(\.y)
    expect(!s.strokes.isEmpty && (xs.min() ?? -1) >= -2 && (xs.max() ?? .infinity) <= s.size.width + 2 && (ys.min() ?? -1) >= -2 && (ys.max() ?? .infinity) <= s.size.height + 2,
      "the app's \(name) parses and stays in its box")
  }
  try write(##"{"oval": {"viewBox": "0 0 0 10", "path": "M0,0 L1,1"}}"##, "bad/marks.json", in: tmp)
  expect(throwsMessage { _ = try MarkSet.load(tmp.appendingPathComponent("bad/marks.json")) }?.contains("\"oval\"") == true, "a bad mark is named")

  // A file you already had, byte for byte, isn't the pack's: removing the pack leaves it.
  let mineAlready = tmp.appendingPathComponent("already")
  try write(##"{"name": "Already"}"##, "pack.json", in: mineAlready)
  try write("same bytes", "Sounds/ui/click.wav", in: mineAlready)
  try write("only in the pack", "Sounds/ui/new.wav", in: mineAlready)
  try write("same bytes", "Sounds/ui/click.wav", in: support)
  _ = try? Packs.install(mineAlready, into: support)
  expect(Packs.installed(in: support).first { $0.name == "Already" }?.files.keys.sorted() == ["Sounds/ui/new.wav"], "a pack records only the files it copied")
  _ = try? Packs.remove("Already", from: support)
  expect(read("Sounds/ui/click.wav", in: support) == "same bytes", "removing a pack leaves a file you had before it")
  expect(read("Sounds/ui/new.wav", in: support) == nil, "and takes the file it brought")
  // Two packs that both brought a file: removing one leaves it for the other.
  let sharing = tmp.appendingPathComponent("sharing")
  try write(##"{"name": "Sharing"}"##, "pack.json", in: sharing)
  try write("only in the pack", "Sounds/ui/new.wav", in: sharing)
  _ = try? Packs.install(mineAlready, into: support)
  try? fm.removeItem(at: support.appendingPathComponent("Sounds/ui/new.wav"))
  _ = try? Packs.install(sharing, into: support)
  let recorders = Packs.installed(in: support).filter { $0.files["Sounds/ui/new.wav"] != nil }.map(\.name)
  expect(recorders == ["Already", "Sharing"], "both packs record the file they brought (\(recorders))")
  _ = try? Packs.remove("Already", from: support)
  expect(read("Sounds/ui/new.wav", in: support) == "only in the pack", "removing one pack leaves a file the other also brought")
  _ = try? Packs.remove("Sharing", from: support)
  expect(read("Sounds/ui/new.wav", in: support) == nil, "and removing the other then takes it")

  // Remove takes away what it installed, except files changed since.
  try write("changed by me", "Profiles/Mine/fonts/A.ttf", in: support)
  let kept = (try? Packs.remove("My Look", from: support)) ?? []
  let removedTheme = read("Animations/themes/mine/theme.css", in: support) == nil
  expect(kept == ["Animations/themes/mine/theme.js", "Profiles/Mine/fonts/A.ttf"] && removedTheme && Packs.installed(in: support).isEmpty,
    "removing a pack deletes its files, keeps ones you changed (\(kept))")

  // Export: a profile whose files live elsewhere comes out with them beside it, and installs.
  try write(##"{"name": "Here", \##(style), "look": {"fontFiles": ["fonts/B.ttf"]}}"##, "Profiles/Here/profile.json", in: support)
  try write("font", "Profiles/Here/fonts/B.ttf", in: support)
  let herePack = tmp.appendingPathComponent("Here Pack")
  _ = try? Packs.export(profiles: ["Here"], work: false, to: herePack, from: support)
  let here = try? JSONDecoder().decode(Profile.self, from: Data(contentsOf: herePack.appendingPathComponent("Profiles/Here/profile.json")))
  let sameJSON = read("Profiles/Here/profile.json", in: herePack) == read("Profiles/Here/profile.json", in: support)
  let fonts = try? fm.contentsOfDirectory(atPath: herePack.appendingPathComponent("Profiles/Here/fonts").path)
  expect(here?.look.fontFiles == ["fonts/B.ttf"] && sameJSON && fonts == ["B.ttf"],
    "a profile whose files are already beside it exports as it is, nothing copied twice (\(here?.look.fontFiles ?? []))")
  let elsewhere = tmp.appendingPathComponent("elsewhere")
  try write("lut", "grade.cube", in: elsewhere)
  try write(##"{"name": "Away", \##(style), "look": {}, "camera": {"grade": {"lut": "\##(elsewhere.path)/grade.cube"}}}"##,
    "Profiles/Away/profile.json", in: support)
  let out = tmp.appendingPathComponent("Away Pack.sdpack")
  let exported = throwsMessage { try Packs.export(profiles: ["Away"], work: false, to: out, from: support) }
  expect(exported == nil && fm.fileExists(atPath: out.path), "a profile exports to a .sdpack (\(exported ?? ""))")
  let fresh = tmp.appendingPathComponent("fresh")
  try fm.createDirectory(at: fresh, withIntermediateDirectories: true)
  let installedAway = try? Packs.install(out, into: fresh)
  let away = try? Profile.load(fresh.appendingPathComponent("Profiles/Away"))
  expect(installedAway?.0.name == "Away Pack" && away?.camera?.grade?.lut == fresh.appendingPathComponent("Profiles/Away/luts/grade.cube").path
    && read("Profiles/Away/luts/grade.cube", in: fresh) == "lut", "and installs on another Mac with its LUT beside it (\(away?.camera?.grade?.lut ?? "none"))")
}
