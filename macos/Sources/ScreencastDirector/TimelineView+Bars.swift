import AppKit
import DirectorCore
import SwiftUI

// Item bars: hover, drag, trim handles, filmstrips and snapping.

extension TimelineView {
  /// Whether a label on `tint` drawn at `alpha` over the window reads better in black than white.
  func prefersDarkLabel(on tint: Color, alpha: Double, scheme: ColorScheme) -> Bool {
    var dark = false
    NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)?.performAsCurrentDrawingAppearance {
      guard let t = NSColor(tint).usingColorSpace(.sRGB), let w = NSColor.windowBackgroundColor.usingColorSpace(.sRGB) else { return }
      dark = TextContrast.prefersDarkText(
        on: [t.redComponent, t.greenComponent, t.blueComponent].map(Double.init), alpha: alpha,
        over: [w.redComponent, w.greenComponent, w.blueComponent].map(Double.init))
    }
    return dark
  }

  func setHover(_ sel: Selection, _ inside: Bool) {
    if inside { ui.hover = sel } else if ui.hover == sel { ui.hover = nil }
  }

  /// Where a dragged clip would drop: a line at the edge between the clips of `slot`.
  func clipDropMarker(slot: Int) -> some View {
    let mapped = project.mapped
    let frame = slot < mapped.count ? mapped[slot].outStart : mapped.last.map { $0.outStart + $0.frames } ?? 0
    let px = CGFloat(Double(frame) / Double(project.fps) * ui.pxPerSec)
    return Capsule().fill(Color.white)
      .frame(width: 3, height: Track.clips.height + 8)
      .shadow(color: .black.opacity(0.5), radius: 2)
      .allowsHitTesting(false)
      .offset(x: px - 1.5, y: rows.y(.clips) - 4)
  }

  /// A selectable bar with drag handles on both edges; `movable` bars can also be dragged whole.
  /// `badge` is a capsule before the label (a clip's speed); `striped` hatches it (sped-up clips).
  /// `reorder` is a clip's index: in output time, dragging its body moves it to play elsewhere.
  func bar(
    sel: Selection, start: Double, end: Double, track: Track, color: Color, label: String,
    badge: String? = nil, striped: Bool = false, movable: Bool, bounds: ClosedRange<Double>? = nil,
    reorder: Int? = nil, commit: @escaping (Double, Double) -> Void
  ) -> some View {
    let selected = project.isSelected(sel)
    // Trim handles only when this is the one selected item.
    let trimmable = project.selection == sel && project.multi.isEmpty
    let hovered = ui.hover == sel
    let w = max(3, xEnd(end) - x(start))
    let limits = bounds ?? 0...(project.plan?.source.duration ?? 0)
    let shape = RoundedRectangle(cornerRadius: Theme.corner, style: .continuous)
    let base = selected || contrast == .increased ? 1 : hovered ? 0.85 : 0.7
    let film = track == .clips ? filmstrip(start: start, end: end, barX: x(start), barW: w) : nil
    return shape
      .fill(color.opacity(striped ? base * 0.6 : base))
      .overlay {
        // Frames under a tint of the track color, so the bar still reads as a clip.
        if let film {
          ZStack {
            film
            shape.fill(color.opacity(selected ? 0.3 : hovered ? 0.4 : 0.5))
          }
        }
      }
      .overlay {
        if striped { Hatch(spacing: 7).stroke(Color.white.opacity(0.22), lineWidth: 2).clipShape(shape) }
      }
      .overlay(shape.strokeBorder(Color.white.opacity(selected ? 0 : hovered ? 0.35 : 0.12), lineWidth: 0.5))
      .overlay(alignment: .leading) {
        HStack(spacing: Theme.Space.xs) {
          if let badge, w > 30 {
            Text(badge).font(Theme.font(.label, .bold, mono: true))
              .lineLimit(1).fixedSize()
              .padding(.horizontal, Theme.Space.xs).padding(.vertical, 1)
              .background(Capsule().fill(Color.black.opacity(0.25)))
          }
          if w > 24 && !label.isEmpty {
            Text(label).font(Theme.font(.label, .medium)).lineLimit(1)
          }
        }
        // Over frames, white with a shadow; on a plain fill, whichever of black or white reads better.
        .foregroundStyle(film != nil || !prefersDarkLabel(on: color, alpha: striped ? base * 0.6 : base, scheme: colorScheme) ? Color.white : Color.black.opacity(0.85))
        .shadow(color: .black.opacity(film == nil ? 0 : 0.6), radius: 1.5)
        .padding(.horizontal, Theme.Space.s)
      }
      .clipShape(shape)
      .overlay {
        // Selected: a halo, a gap in the window's color and then a ring in the bar's own color.
        if selected {
          shape.inset(by: -2).strokeBorder(Color(nsColor: .windowBackgroundColor), lineWidth: 2)
          shape.inset(by: -3.5).strokeBorder(color, lineWidth: 1.5)
        }
      }
      .shadow(color: .black.opacity(hovered && !selected ? 0.15 : 0), radius: 2, y: 1)
      .frame(width: w, height: track.height)
      .background(alignment: .leading) {
        // Trimming a clip: a dashed outline of how far it can grow (in recording time; in output time
        // the cut it would grow into has no width).
        if track == .clips, !ui.outputTime, trimmable, ui.drag?.sel == sel {
          RoundedRectangle(cornerRadius: Theme.corner, style: .continuous)
            .strokeBorder(color.opacity(0.7), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
            .frame(width: max(0, x(limits.upperBound) - x(limits.lowerBound)), height: track.height)
            .offset(x: x(limits.lowerBound) - x(start))
            .allowsHitTesting(false)
        }
      }
      .contentShape(Rectangle())
      .accessibilityElement(children: .ignore)
      .accessibilityLabel("\(track.label) \([badge, label].compactMap { $0 }.joined(separator: " ")) at \(fmtTime(start))")
      .accessibilityAddTraits(.isButton)
      .accessibilityAction {
        project.select(sel, adding: false)
        project.seek(src: start)
      }
      .onTapGesture(coordinateSpace: .local) { loc in
        let add = adding
        project.select(sel, adding: add)
        if !add { project.seek(src: time(atX: x(start) + loc.x)) }
      }
      .onHover { setHover(sel, $0) }
      .simultaneousGesture(
        DragGesture(minimumDistance: 3)
          .onChanged { v in
            if let clip = reorder {
              // Recording order (source time) has no play order to drop into, so clips stay put there.
              guard ui.outputTime else { return }
              if project.selection != sel || !project.multi.isEmpty { project.select(sel, adding: false) }
              let frame = Double(x(start) + v.location.x) / ui.pxPerSec * Double(project.fps)
              ui.clipDrop = clipDrop(moving: clip, atFrame: frame, mapped: project.mapped).map { (clip, $0.slot, $0.target) }
              return
            }
            guard movable else { return }
            if project.isSelected(sel), !project.multi.isEmpty {
              // Several items selected: they all move together, snapping on this bar's edges.
              var shift = time(atX: x(start) + v.translation.width) - start
              shift += snapShift([start + shift, end + shift], start: start, end: end)
              ui.groupShift = shift
              return
            }
            if !project.isSelected(sel) { project.select(sel, adding: false) }
            let len = end - start
            let clamp = { (s: Double) in min(max(limits.lowerBound, s), limits.upperBound - len) }
            var s = clamp(time(atX: x(start) + v.translation.width))
            s = clamp(s + snapShift([s, s + len], start: start, end: end))
            ui.drag = (sel, s, s + len)
          }
          .onEnded { _ in
            if let clip = reorder {
              guard let d = ui.clipDrop, d.clip == clip else { return }
              ui.clipDrop = nil
              project.moveSelectedClip(to: d.target)
              return
            }
            ui.snap = nil
            if let shift = ui.groupShift {
              ui.groupShift = nil
              project.moveSelected(by: shift)
              return
            }
            guard movable, let d = ui.drag, d.sel == sel else { return }
            ui.drag = nil
            commit(d.start, d.end)
          }
      )
      .overlay(alignment: .leading) {
        if trimmable { handle(sel: sel, start: start, end: end, left: true, limits: limits, commit: commit) }
      }
      .overlay(alignment: .trailing) {
        if trimmable { handle(sel: sel, start: start, end: end, left: false, limits: limits, commit: commit) }
      }
      .offset(x: x(start), y: rows.y(track))
  }

  /// The source recording's frames for a clip bar, or nil without a plan.
  func filmstrip(start: Double, end: Double, barX: CGFloat, barW: CGFloat) -> EquatableView<Filmstrip>? {
    guard let src = project.plan?.source, src.height > 0 else { return nil }
    let cache = FilmstripCache.shared(dir: project.dir, video: src.video, duration: src.duration)
    return Filmstrip(
      cache: cache, viewport: ui.viewport, start: start, end: end, barX: barX, barW: barW, height: Track.clips.height,
      aspect: src.width / src.height
    ).equatable()
  }

  func handle(
    sel: Selection, start: Double, end: Double, left: Bool, limits: ClosedRange<Double>,
    commit: @escaping (Double, Double) -> Void
  ) -> some View {
    return Capsule().fill(Color.white)
      .frame(width: 4)
      .padding(.vertical, Theme.Space.s)
      .padding(.horizontal, 2)
      .shadow(color: .black.opacity(0.3), radius: 1)
      .contentShape(Rectangle().inset(by: -3))
      // A pointer style, not push/pop: a handle that vanishes under the pointer can't leave it stuck.
      .pointerStyle(.columnResize)
      .highPriorityGesture(
        DragGesture(minimumDistance: 1)
          .onChanged { v in
            var t = time(atX: x(left ? start : end) + v.translation.width)
            t += snapShift([t], start: start, end: end)
            ui.drag =
              left
              ? (sel, min(max(limits.lowerBound, t), end - 0.1), end)
              : (sel, start, max(min(limits.upperBound, t), start + 0.1))
          }
          .onEnded { _ in
            ui.snap = nil
            guard let d = ui.drag, d.sel == sel else { return }
            ui.drag = nil
            commit(d.start, d.end)
          }
      )
  }

  // MARK: Snapping

  /// Edges a dragged item can snap to: the playhead, the ends of the recording, the in/out points,
  /// and every item's start and end (the dragged item's saved edges excluded).
  func snapTargets(start: Double, end: Double) -> [Double] {
    guard let p = project.plan else { return [] }
    var ts = [project.playheadSrc, 0, p.source.duration] + [project.inPoint, project.outPoint].compactMap { $0 }
    for s in p.allItems { if let (a, b) = p.timeRange(of: s) { ts += [a, b] } }
    return ts.filter { abs($0 - start) > 1e-9 && abs($0 - end) > 1e-9 || $0 == project.playheadSrc }
  }

  /// The shift that lands the nearest of `edges` on a target within `snapDistance` points (0 when
  /// none is close, or while ⌘ is held). Sets or clears the guide line.
  func snapShift(_ edges: [Double], start: Double, end: Double) -> Double {
    guard !NSEvent.modifierFlags.contains(.command) else {
      ui.snap = nil
      return 0
    }
    let tolerance = Double(Self.snapDistance) / ui.pxPerSec
    var best: (shift: Double, at: Double)?
    for t in snapTargets(start: start, end: end) {
      for e in edges where abs(t - e) <= tolerance && abs(t - e) < abs(best?.shift ?? .infinity) {
        best = (t - e, t)
      }
    }
    if ui.snap != best?.at { ui.snap = best?.at }
    return best?.shift ?? 0
  }
}
