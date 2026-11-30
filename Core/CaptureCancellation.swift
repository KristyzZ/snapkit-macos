import AppKit
import ApplicationServices
import Carbon

/// Escape is registered only for the lifetime of an explicit capture session.
/// A local monitor also covers responder changes inside SnapKit. The temporary
/// native hotkey handles scrolling while the captured application retains focus.
@MainActor final class CaptureCancellation {
  private static let signature: OSType = 0x534B_4553
  private var action: (() -> Void)?
  private var localMonitor: Any?
  private var globalMonitor: Any?
  private var hotKey: EventHotKeyRef?
  private var handler: EventHandlerRef?

  init(onCancel: @escaping () -> Void) { action = onCancel }

  func start() {
    guard action != nil, localMonitor == nil else { return }
    localMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
      let code = event.keyCode
      let handled = MainActor.assumeIsolated { self?.handle(keyCode: code) == true }
      return handled ? nil : event
    }
    let status = InstallEventHandler(
      GetApplicationEventTarget(),
      { _, event, context in
        guard let event, let context else { return OSStatus(eventNotHandledErr) }
        var id = EventHotKeyID()
        guard
          GetEventParameter(
            event, EventParamName(kEventParamDirectObject),
            EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
            == noErr,
          id.signature == 0x534B_4553
        else { return OSStatus(eventNotHandledErr) }
        let cancellation = Unmanaged<CaptureCancellation>.fromOpaque(context).takeUnretainedValue()
        return MainActor.assumeIsolated {
          cancellation.handle(keyCode: 53) ? noErr : OSStatus(eventNotHandledErr)
        }
      }, 1,
      [
        EventTypeSpec(
          eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
      ],
      Unmanaged.passUnretained(self).toOpaque(), &handler)
    if status == noErr {
      let registration = RegisterEventHotKey(
        53, 0,
        EventHotKeyID(signature: Self.signature, id: 1), GetApplicationEventTarget(), 0, &hotKey)
      if registration == noErr { return }
    }
    // Observing keys in other apps is optional and never prompts for access.
    if AXIsProcessTrusted() {
      globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
        let code = event.keyCode
        Task { @MainActor in _ = self?.handle(keyCode: code) }
      }
    }
  }

  @discardableResult func handle(keyCode: UInt16) -> Bool {
    guard keyCode == 53, let action else { return false }
    stop()
    action()
    return true
  }

  func stop() {
    action = nil
    if let hotKey {
      UnregisterEventHotKey(hotKey)
      self.hotKey = nil
    }
    if let handler {
      RemoveEventHandler(handler)
      self.handler = nil
    }
    if let localMonitor {
      NSEvent.removeMonitor(localMonitor)
      self.localMonitor = nil
    }
    if let globalMonitor {
      NSEvent.removeMonitor(globalMonitor)
      self.globalMonitor = nil
    }
  }
}
