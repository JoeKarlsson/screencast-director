import AVFoundation
import CoreVideo
import Foundation

// Headless playback check: builds a composition from a synthetic recording and plays it through
// AVPlayer with an AVPlayerItemVideoOutput, the same path the editor preview takes. Proves real,
// non-black frames come out of buildComposition (a mismatched track length renders black).
// Run: macos/playback-test.sh

var failures = 0
func expect(_ ok: Bool, _ what: String, line: Int = #line) {
  if !ok {
    failures += 1
    print("FAIL line \(line): \(what)")
  } else {
    print("ok: \(what)")
  }
}

/// Writes `seconds` of 640x360 H.264 at 30 fps: an orange background with a white bar that grows
/// left to right, so every frame is bright and frames differ over time.
func writeSyntheticVideo(to url: URL, seconds: Int) throws {
  let w = 640, h = 360, fps: Int32 = 30
  try? FileManager.default.removeItem(at: url)
  let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
  let input = AVAssetWriterInput(
    mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: w, AVVideoHeightKey: h])
  input.expectsMediaDataInRealTime = false
  let adaptor = AVAssetWriterInputPixelBufferAdaptor(
    assetWriterInput: input,
    sourcePixelBufferAttributes: [
      kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: w,
      kCVPixelBufferHeightKey as String: h,
    ])
  writer.add(input)
  guard writer.startWriting() else { throw writer.error ?? NSError(domain: "Playback", code: 1) }
  writer.startSession(atSourceTime: .zero)
  let total = seconds * Int(fps)
  for i in 0..<total {
    while !input.isReadyForMoreMediaData { Thread.sleep(forTimeInterval: 0.005) }
    guard let pool = adaptor.pixelBufferPool else { throw NSError(domain: "Playback", code: 2) }
    var pb: CVPixelBuffer?
    CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pb)
    guard let buf = pb else { throw NSError(domain: "Playback", code: 3) }
    CVPixelBufferLockBaseAddress(buf, [])
    let base = CVPixelBufferGetBaseAddress(buf)!.assumingMemoryBound(to: UInt8.self)
    let stride = CVPixelBufferGetBytesPerRow(buf)
    let bar = w * (i + 1) / total
    for y in 0..<h {
      for x in 0..<w {
        let p = base + y * stride + x * 4
        let white = y < 40 && x < bar
        p[0] = white ? 255 : 0x4a  // B
        p[1] = white ? 255 : 0xa0  // G
        p[2] = white ? 255 : 0xe2  // R
        p[3] = 255
      }
    }
    CVPixelBufferUnlockBaseAddress(buf, [])
    adaptor.append(buf, withPresentationTime: CMTime(value: CMTimeValue(i), timescale: fps))
  }
  input.markAsFinished()
  let done = DispatchSemaphore(value: 0)
  writer.finishWriting { done.signal() }
  done.wait()
  if writer.status != .completed { throw writer.error ?? NSError(domain: "Playback", code: 4) }
}

/// Mean luma (0...255) of a BGRA pixel buffer, sampled on a grid.
func meanLuma(_ buf: CVPixelBuffer) -> Double {
  CVPixelBufferLockBaseAddress(buf, .readOnly)
  defer { CVPixelBufferUnlockBaseAddress(buf, .readOnly) }
  let base = CVPixelBufferGetBaseAddress(buf)!.assumingMemoryBound(to: UInt8.self)
  let stride = CVPixelBufferGetBytesPerRow(buf)
  let w = CVPixelBufferGetWidth(buf), h = CVPixelBufferGetHeight(buf)
  var sum = 0.0, n = 0.0
  for y in Swift.stride(from: 0, to: h, by: 8) {
    for x in Swift.stride(from: 0, to: w, by: 8) {
      let p = base + y * stride + x * 4
      sum += 0.114 * Double(p[0]) + 0.587 * Double(p[1]) + 0.299 * Double(p[2])
      n += 1
    }
  }
  return sum / max(n, 1)
}

/// Spins the main run loop (AVPlayer delivers on it) until `done` or the timeout.
func spin(_ seconds: Double, until done: () -> Bool = { false }) {
  let end = Date().addingTimeInterval(seconds)
  while Date() < end, !done() { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
}

@main
struct Playback {
  static func main() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("sd-playback-\(getpid())")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }

    var built: BuiltComposition?
    do {
      try writeSyntheticVideo(to: dir.appendingPathComponent("screen.mp4"), seconds: 4)
      let source = Project.Source(video: "screen.mp4", width: 640, height: 360, duration: 4, captureStart: nil, camera: nil)
      try JSONEncoder().encode(source).write(to: dir.appendingPathComponent("source.json"))
      let project = try Project.load(dir)
      var plan = buildPlan(project)
      // A crossfade cut, a speed change and a zoom, so the timeline mapping, the camera and the
      // crossfade handle track (an extra video track, which must end with the others) all run.
      plan.segments = [Segment(start: 0, end: 1.5, speed: 1), Segment(start: 2, end: 4, speed: 2, transition: "crossfade")]
      plan.zooms = [Zoom(start: 0.5, end: 1.4, x: 0.3, y: 0.3, scale: 2)]
      // A B-roll clip (the recording itself) adds another video track that has to end with the rest.
      plan.inserts = [Insert(start: 0.6, end: 1.2, file: "screen.mp4", placement: "full")]
      // A sound effect adds an audio track that ends long before the video and must be padded.
      let beepFormat = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 1)!
      let beep = AVAudioPCMBuffer(pcmFormat: beepFormat, frameCapacity: 8820)!
      beep.frameLength = 8820
      for i in 0..<8820 { beep.floatChannelData![0][i] = Float(sin(Double(i) * 2 * .pi * 1000 / 44100) * 0.5) }
      try AVAudioFile(forWriting: dir.appendingPathComponent("beep.caf"), settings: beepFormat.settings).write(from: beep)
      plan.sfx = [SoundEffect(t: 1, file: "beep.caf"), SoundEffect(t: 3, file: "beep.caf", gainDB: -6)]
      // A sound attached to a title plays when the title appears, on the same track.
      var titled = Callout(start: 0.25, end: 0.9, text: "Step 1", style: "chapter")
      titled.sound = Sound(file: "beep.caf")
      plan.callouts = [titled]
      built = try composition(project, plan)
    } catch {
      print("FAIL: couldn't build the fixture or composition: \(error)")
      exit(1)
    }
    guard let built else { exit(1) }

    // 1.5 s at 1x + 2 s at 2x = 2.5 s = 75 frames.
    expect(built.scene.frameCount == 75, "composition is 75 frames (got \(built.scene.frameCount))")
    expect(abs(built.asset.duration.seconds - 2.5) < 0.05, "asset duration matches the plan (\(built.asset.duration.seconds)s)")
    expect(built.asset.tracks(withMediaType: .audio).count == 1, "the sound effects get one audio track (the synthetic video is silent)")
    expect(built.asset.tracks.allSatisfy { $0.timeRange.end == built.asset.duration }, "every track, sound effects included, ends with the video")
    // Effects at source 1 s and 3 s land at 1 s and 2 s of output (after a 2x cut); the title's at 0.25 s.
    let soundStarts = (built.asset.tracks(withMediaType: .audio).first?.segments ?? []).filter { !$0.isEmpty }
      .map { ($0.timeMapping.target.start.seconds * 100).rounded() / 100 }
    for at in [0.25, 1.0, 2.0] {
      expect(soundStarts.contains { abs($0 - at) < 0.04 }, "a sound starts at \(at)s of output (starts: \(soundStarts))")
    }

    let item = built.playerItem()
    let output = AVPlayerItemVideoOutput(pixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
    item.add(output)
    let player = AVPlayer(playerItem: item)
    player.isMuted = true
    spin(10) { item.status != .unknown }
    expect(item.status == .readyToPlay, "player item is ready (status \(item.status.rawValue), \(item.error?.localizedDescription ?? "no error"))")
    player.play()

    var frames = 0
    var lumas: [Double] = []
    var size = (0, 0)
    let start = Date()
    while Date().timeIntervalSince(start) < 6, player.currentTime().seconds < 2.4 || frames == 0 {
      RunLoop.main.run(until: Date().addingTimeInterval(1.0 / 60))
      let now = output.itemTime(forHostTime: CACurrentMediaTime())
      if output.hasNewPixelBuffer(forItemTime: now), let pb = output.copyPixelBuffer(forItemTime: now, itemTimeForDisplay: nil) {
        frames += 1
        lumas.append(meanLuma(pb))
        size = (CVPixelBufferGetWidth(pb), CVPixelBufferGetHeight(pb))
      }
    }
    player.pause()
    let minLuma = lumas.min() ?? 0
    let maxLuma = lumas.max() ?? 0
    print(
      String(
        format: "frames=%d size=%dx%d luma min=%.1f max=%.1f played to %.2fs", frames, size.0, size.1, minLuma, maxLuma,
        player.currentTime().seconds))
    // The bug this guards against plays nothing at all (black and silent). How many frames arrive in
    // real time depends on the machine, so this only asks that frames arrive and playback reaches the end.
    expect(frames > 0, "playback delivered frames")
    expect(player.currentTime().seconds >= 2.3, "playback reached the end (\(player.currentTime().seconds)s)")
    expect(size.0 == Int(built.videoComposition.renderSize.width), "frames are the render size")
    expect(minLuma > 30, "no black frames (darkest mean luma \(String(format: "%.1f", minLuma)))")

    // Intro and outro cards add time with no source video: every track must still end exactly
    // where the instruction does, and playback must run through the outro.
    do {
      let project = try Project.load(dir)
      var plan = built.scene.plan
      plan.intro = Card(duration: 1, title: "Intro")
      plan.outro = Card(duration: 1, title: "Outro")
      let carded = try composition(project, plan)
      expect(carded.scene.frameCount == 135, "cards add 30 frames each (got \(carded.scene.frameCount))")
      let end = carded.videoComposition.instructions.last!.timeRange.end
      for t in carded.asset.tracks {
        expect(t.timeRange.end == end, "\(t.mediaType.rawValue) track \(t.trackID) ends at the instruction end (\(t.timeRange.end.seconds)s vs \(end.seconds)s)")
      }
      let item = carded.playerItem()
      let out = AVPlayerItemVideoOutput(pixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
      item.add(out)
      let player = AVPlayer(playerItem: item)
      player.isMuted = true
      spin(10) { item.status != .unknown }
      expect(item.status == .readyToPlay, "carded player item is ready")
      player.play()
      var cardFrames = 0
      let t0 = Date()
      while Date().timeIntervalSince(t0) < 8, player.currentTime().seconds < 4.4 {
        RunLoop.main.run(until: Date().addingTimeInterval(1.0 / 60))
        let now = out.itemTime(forHostTime: CACurrentMediaTime())
        if out.hasNewPixelBuffer(forItemTime: now), out.copyPixelBuffer(forItemTime: now, itemTimeForDisplay: nil) != nil,
          now.seconds < 1 || now.seconds >= 3.5 {
          cardFrames += 1
        }
      }
      player.pause()
      expect(cardFrames >= 20, "intro and outro frames played (\(cardFrames)), reached \(String(format: "%.2f", player.currentTime().seconds))s")
    } catch {
      expect(false, "carded composition: \(error)")
    }

    // Camera sync: clips whose lengths aren't whole frames must not push the camera track later
    // at each cut. Every camera clip has to start on the same frame grid as the screen and audio.
    do {
      let project = try Project.load(dir)
      var plan = built.scene.plan
      plan.camera = Plan.Camera(video: "screen.mp4", offset: -0.064)
      plan.intro = nil
      plan.outro = nil
      plan.inserts = nil
      plan.segments = [0.1, 0.7, 1.3, 1.9, 2.5, 3.1].map { Segment(start: $0, end: $0 + 0.51, speed: 1) }
      let synced = try composition(project, plan)
      let fps = Double(plan.output.fps)
      let starts = synced.scene.mapped.map { Double($0.outStart) / fps }
      let cam = synced.asset.tracks(withMediaType: .video).last!
      let camStarts = cam.segments.filter { !$0.isEmpty }.map(\.timeMapping.target.start.seconds)
      for (i, s) in starts.enumerated() where i < camStarts.count {
        expect(abs(camStarts[i] - s) < 0.001, "camera clip \(i) starts with its screen clip (\(camStarts[i])s vs \(s)s)")
      }
    } catch {
      expect(false, "camera sync composition: \(error)")
    }

    // A repeat plays the same stretch of the recording twice: every track carries it both times and
    // still ends with the video.
    do {
      let project = try Project.load(dir)
      var plan = built.scene.plan
      plan.intro = nil
      plan.outro = nil
      plan.inserts = nil
      plan.segments = [Segment(start: 2, end: 3, speed: 1, repeats: true), Segment(start: 0, end: 4, speed: 1)]
      let twice = try composition(project, plan)
      expect(twice.scene.frameCount == 150, "a 1 s repeat before 4 s makes 5 s (got \(twice.scene.frameCount) frames)")
      expect(twice.asset.tracks.allSatisfy { $0.timeRange.end == twice.asset.duration }, "every track ends with the repeated video")
      let screen = twice.asset.tracks(withMediaType: .video).first!
      let sources = screen.segments.filter { !$0.isEmpty }.map(\.timeMapping.source.start.seconds)
      expect(sources.first.map { abs($0 - 2) < 0.01 } == true && sources.contains { abs($0) < 0.01 }, "the screen plays src 2 s first, then from 0 (\(sources))")
    } catch {
      expect(false, "repeat composition: \(error)")
    }

    // The recording's own camera as B-roll starts at `from` on the recording's clock, so the camera's
    // offset is added; asking for its sound when the recording has none fails, naming the file.
    do {
      let project = try Project.load(dir)
      let cameraFile = dir.appendingPathComponent("camera.mp4")
      try? FileManager.default.removeItem(at: cameraFile)
      try FileManager.default.copyItem(at: dir.appendingPathComponent("screen.mp4"), to: cameraFile)
      var plan = built.scene.plan
      plan.intro = nil
      plan.outro = nil
      plan.sfx = nil
      plan.callouts = []
      plan.segments = [Segment(start: 0, end: 4, speed: 1)]
      plan.camera = Plan.Camera(video: "camera.mp4", offset: 0.25)
      plan.inserts = [Insert(start: 0.5, end: 1.5, file: "camera.mp4", from: 2, placement: "replace")]
      let swapped = try composition(project, plan)
      let video = swapped.asset.tracks(withMediaType: .video)
      let starts = video.last!.segments.filter { !$0.isEmpty }.map(\.timeMapping.source.start.seconds)
      expect(abs((starts.first ?? 0) - 2.25) < 0.01, "the camera B-roll plays from 2 s plus the 0.25 s offset (\(starts))")
      expect(swapped.asset.tracks.allSatisfy { $0.timeRange.end == swapped.asset.duration }, "the camera B-roll track ends with the video")
      plan.inserts?[0].volume = 1
      do {
        _ = try composition(project, plan)
        expect(false, "a B-roll volume on a silent recording fails the composition")
      } catch {
        expect("\(error.localizedDescription)".contains("camera.mp4"), "the silent clip is named (\(error.localizedDescription))")
      }
      // A clip with sound and a volume gets its own audio track, ending with the video.
      let voiced = dir.appendingPathComponent("voiced.mov")
      try writeVideoWithSound(video: dir.appendingPathComponent("screen.mp4"), sound: dir.appendingPathComponent("beep.caf"), to: voiced)
      plan.camera = nil
      plan.inserts = [Insert(start: 0.5, end: 1.5, file: "voiced.mov", placement: "full")]
      plan.inserts?[0].volume = 0.5
      let loud = try composition(project, plan)
      let sound = loud.asset.tracks(withMediaType: .audio)
      expect(sound.count == 1, "a B-roll clip with a volume gets an audio track (\(sound.count))")
      expect(sound.first?.segments.first { !$0.isEmpty }.map { abs($0.timeMapping.target.start.seconds - 0.5) < 0.01 } == true, "its sound starts with the clip")
      expect(loud.asset.tracks.allSatisfy { $0.timeRange.end == loud.asset.duration }, "the B-roll sound track ends with the video")
      plan.inserts?[0].volume = nil
      expect(try composition(project, plan).asset.tracks(withMediaType: .audio).isEmpty, "without a volume B-roll stays muted")
    } catch {
      expect(false, "recording B-roll compositions: \(error)")
    }

    // A B-roll file or music track that's missing fails the build with its name, instead of
    // quietly leaving it out of the video.
    do {
      let project = try Project.load(dir)
      var plan = built.scene.plan
      plan.inserts = [Insert(start: 0.2, end: 0.8, file: "broll/gone.mp4")]
      do {
        _ = try composition(project, plan)
        expect(false, "a missing B-roll file fails the composition")
      } catch {
        expect("\(error.localizedDescription)".contains("broll/gone.mp4"), "the missing B-roll is named (\(error.localizedDescription))")
      }
      plan.inserts = nil
      plan.music = Music(file: "music/gone.m4a")
      expect((try? composition(project, plan)) == nil, "a missing music track fails the composition")
    } catch {
      expect(false, "missing-file compositions: \(error)")
    }

    if failures > 0 {
      print("\(failures) playback check(s) failed")
      exit(1)
    }
    print("playback checks passed")
  }
}

/// Writes `video` with `sound` under it as one .mov (a B-roll clip that has its own sound).
func writeVideoWithSound(video: URL, sound: URL, to url: URL) throws {
  try? FileManager.default.removeItem(at: url)
  let box = ResultBox<Bool>()
  let sem = DispatchSemaphore(value: 0)
  Task.detached {
    do {
      let comp = AVMutableComposition()
      let v = AVURLAsset(url: video), a = AVURLAsset(url: sound)
      let vt = try await v.loadTracks(withMediaType: .video).first!, at = try await a.loadTracks(withMediaType: .audio).first!
      try comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)!
        .insertTimeRange(try await vt.load(.timeRange), of: vt, at: .zero)
      try comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)!
        .insertTimeRange(try await at.load(.timeRange), of: at, at: .zero)
      let session = AVAssetExportSession(asset: comp, presetName: AVAssetExportPresetPassthrough)!
      try await session.export(to: url, as: .mov)
      box.value = true
    } catch { box.error = error }
    sem.signal()
  }
  while sem.wait(timeout: .now()) == .timedOut { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
  if let e = box.error { throw e }
}

/// Builds a composition off the main thread, running the main run loop while it works (AVFoundation
/// calls back on it).
func composition(_ project: Project, _ plan: Plan) throws -> BuiltComposition {
  let box = ResultBox<BuiltComposition>()
  let sem = DispatchSemaphore(value: 0)
  Task.detached {
    do { box.value = try await buildComposition(project: project, plan: plan) } catch { box.error = error }
    sem.signal()
  }
  while sem.wait(timeout: .now()) == .timedOut { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
  if let e = box.error { throw e }
  return box.value!
}

final class ResultBox<T>: @unchecked Sendable {
  var value: T?
  var error: Error?
}
