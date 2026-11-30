import AppKit
import SwiftUI

struct ShortcutRecorder: NSViewRepresentable {
  let code: UInt32?
  let modifiers: UInt32
  let changed: (UInt32?, UInt32) -> Void
  func makeNSView(context: Context) -> RecorderButton {
    let button = RecorderButton()
    button.changed = changed
    button.setAccessibilityLabel("Record shortcut")
    return button
  }
  func updateNSView(_ view: RecorderButton, context: Context) {
    view.display = ShortcutManager.label(code: code, modifiers: modifiers)
    if !view.recording { view.title = view.display }
    view.changed = changed
  }
}
@MainActor final class RecorderButton: NSButton {
  var display = "Disabled"
  var recording = false
  var changed: ((UInt32?, UInt32) -> Void)?
  override var acceptsFirstResponder: Bool { true }
  init() {
    super.init(frame: .zero)
    bezelStyle = .rounded
    target = self
    action = #selector(record)
  }
  required init?(coder: NSCoder) { fatalError() }
  @objc func record() {
    recording = true
    title = "Type shortcut…"
    window?.makeFirstResponder(self)
  }
  override func resignFirstResponder() -> Bool {
    recording = false
    title = display
    return super.resignFirstResponder()
  }
  override func performKeyEquivalent(with event: NSEvent) -> Bool {
    if recording {
      keyDown(with: event)
      return true
    }
    return super.performKeyEquivalent(with: event)
  }
  override func keyDown(with event: NSEvent) {
    guard recording else {
      super.keyDown(with: event)
      return
    }
    if event.keyCode == 53 {
      recording = false
      title = display
      return
    }
    if event.keyCode == 51 || event.keyCode == 117 {
      recording = false
      changed?(nil, 0)
      return
    }
    guard !event.modifierFlags.intersection([.command, .option, .control]).isEmpty else {
      NSSound.beep()
      return
    }
    recording = false
    changed?(UInt32(event.keyCode), ShortcutManager.modifiers(event.modifierFlags))
  }
}
