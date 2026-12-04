import AppKit
import SwiftUI

/// The open project's commands in the menu bar, so every toolbar button and editor key is also a
/// menu item. Items stay listed and are disabled with no project open. Single-letter editor keys
/// (C, Z, T...) get no key equivalent here: the key monitor dispatches them, and a bare-key menu
/// equivalent would fire while typing in a text field.
enum ProjectMenu { case file, view, clip }

struct ProjectMenuItems: View {
  let menu: ProjectMenu
  @ObservedObject var library: Library
  let editor: EditorUI

  var body: some View {
    if let project = library.current {
      ObservedProjectItems(menu: menu, project: project, editor: editor)
    } else {
      ProjectItems(menu: menu, project: nil, editor: editor)
    }
  }
}

/// Redraws the items when the project's state (plan, busy) changes.
private struct ObservedProjectItems: View {
  let menu: ProjectMenu
  @ObservedObject var project: ProjectModel
  let editor: EditorUI

  var body: some View { ProjectItems(menu: menu, project: project, editor: editor) }
}

private struct ProjectItems: View {
  let menu: ProjectMenu
  let project: ProjectModel?
  @ObservedObject var editor: EditorUI

  private var editable: Bool { project?.hasPlan == true }
  private var idle: Bool { editable && project?.busy == false }

  /// Runs the editor shortcut with these keys, so a menu item does exactly what its key does.
  private func run(_ keys: String) {
    guard let project, let shortcut = Shortcut.all.first(where: { $0.keys == keys }) else { return }
    shortcut.action(project, editor)
  }

  var body: some View {
    switch menu {
    case .file:
      Button("Export") { project?.export() }.keyboardShortcut("e", modifiers: [.command, .shift]).disabled(!idle)
      Button("Publish…") { project?.openPublish() }.disabled(!idle)
      Divider()
      Button("Re-analyze (Keep My Edits)") { project?.analyzeAndPlan() }.disabled(project == nil || project?.busy == true)
      Button("Start Over from a Fresh Draft") { project?.analyzeAndPlan(force: true) }.disabled(!idle)
      Button("Check Edit") { project?.checkEdit() }.disabled(!editable)
      Button("Version History…") { project?.showHistory = true }.disabled(!editable)
      Button("Show in Finder") { run("⌘⇧O") }.keyboardShortcut("o", modifiers: [.command, .shift]).disabled(project == nil)
    case .view:
      Button(editor.showTranscript ? "Hide Transcript" : "Show Transcript") { run("⌥⌘T") }
        .keyboardShortcut("t", modifiers: [.command, .option]).disabled(!editable)
      Button("Zoom Timeline In") { run("⌘=") }.keyboardShortcut("=").disabled(!editable)
      Button("Zoom Timeline Out") { run("⌘-") }.keyboardShortcut("-").disabled(!editable)
    case .clip:
      Button("Play / Pause (Space)") { run("Space") }.disabled(!editable)
      Button("Split at Playhead (C)") { run("C") }.disabled(!editable)
      Button("Change Clip Speed (S)") { run("S") }.disabled(!editable)
      Divider()
      Button("Add Zoom (Z)") { run("Z") }.disabled(!editable)
      Button("Add Title (T)") { run("T") }.disabled(!editable)
      Button("Add Box (A)") { run("A") }.disabled(!editable)
      Button("Add Marker (M)") { run("M") }.disabled(!editable)
      Divider()
      Button("Mark In (I)") { run("I") }.disabled(!editable)
      Button("Mark Out (O)") { run("O") }.disabled(!editable)
    }
  }
}
