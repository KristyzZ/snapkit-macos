import AppKit
import Carbon
import OSLog

@MainActor final class ShortcutManager {
  private var refs: [EventHotKeyRef] = []
  private var handler: EventHandlerRef?
  private(set) var installStatus: OSStatus = noErr
  var actions: [UInt32: () -> Void] = [:]
  var conflicts: [String] = []
  init() {
    installStatus = InstallEventHandler(
      GetApplicationEventTarget(),
      { _, event, context in
        guard let event, let context else { return OSStatus(eventNotHandledErr) }
        var id = EventHotKeyID()
        guard
          GetEventParameter(
            event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
            MemoryLayout<EventHotKeyID>.size, nil, &id) == noErr, id.signature == 0x534E_4150
        else { return OSStatus(eventNotHandledErr) }
        Logger(subsystem: Brand.identifier, category: "Shortcuts").debug(
          "Received native hotkey event: \(id.id,privacy:.public)")
        let manager = Unmanaged<ShortcutManager>.fromOpaque(context).takeUnretainedValue()
        MainActor.assumeIsolated { manager.actions[id.id]?() }
        return noErr
      }, 1,
      [
        EventTypeSpec(
          eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
      ], Unmanaged.passUnretained(self).toOpaque(), &handler)
  }
  func register(_ bindings: [(String, UInt32, UInt32, () -> Void)]) {
    refs.forEach { UnregisterEventHotKey($0) }
    refs = []
    actions = [:]
    conflicts = []
    for (index, binding) in bindings.enumerated() {
      let id = UInt32(index + 1)
      var ref: EventHotKeyRef?
      let status = RegisterEventHotKey(
        binding.1, binding.2, EventHotKeyID(signature: 0x534E_4150, id: id),
        GetApplicationEventTarget(), 0, &ref)
      if status == noErr, let ref {
        refs.append(ref)
        actions[id] = binding.3
      } else {
        conflicts.append(binding.0)
      }
    }
  }
}

extension ShortcutManager {
  nonisolated static let defaultModifiers = UInt32(cmdKey | shiftKey | optionKey)
  static func modifiers(_ flags: NSEvent.ModifierFlags) -> UInt32 {
    var value: UInt32 = 0
    if flags.contains(.command) { value |= UInt32(cmdKey) }
    if flags.contains(.shift) { value |= UInt32(shiftKey) }
    if flags.contains(.option) { value |= UInt32(optionKey) }
    if flags.contains(.control) { value |= UInt32(controlKey) }
    return value
  }
  static func label(code: UInt32?, modifiers: UInt32) -> String {
    guard let code else { return "Disabled" }
    let symbols =
      (modifiers & UInt32(controlKey) != 0 ? "⌃" : "")
      + (modifiers & UInt32(optionKey) != 0 ? "⌥" : "")
      + (modifiers & UInt32(shiftKey) != 0 ? "⇧" : "")
      + (modifiers & UInt32(cmdKey) != 0 ? "⌘" : "")
    return symbols + key(code).uppercased()
  }
  static func key(_ code: UInt32) -> String {
    let keys: [UInt32: String] = [
      0: "a", 1: "s", 2: "d", 3: "f", 4: "h", 5: "g", 6: "z", 7: "x", 8: "c", 9: "v", 11: "b",
      12: "q", 13: "w", 14: "e", 15: "r", 16: "y", 17: "t", 18: "1", 19: "2", 20: "3", 21: "4",
      22: "6", 23: "5", 24: "=", 25: "9", 26: "7", 27: "-", 28: "8", 29: "0", 30: "]", 31: "o",
      32: "u", 33: "[", 34: "i", 35: "p", 37: "l", 38: "j", 39: "'", 40: "k", 41: ";", 42: "\\",
      43: ",", 44: "/", 45: "n", 46: "m", 47: ".", 49: " ",
    ]
    return keys[code] ?? "Key \(code)"
  }
}
