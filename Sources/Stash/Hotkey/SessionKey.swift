import AppKit
import Carbon.HIToolbox

// Each registration owns a single Carbon reference. Never restore a freed
// reference, and never let a delayed retry remove a newer binding.
@MainActor final class SessionKey: NSObject, ObservableObject {
  struct Combo: Equatable {
    let code: Int, mods: Int
    init(_ code: Int, _ mods: Int) {
      self.code = code
      self.mods = mods
    }
  }
  private let signature: OSType
  private var handler: EventHandlerRef?
  private var ref: EventHotKeyRef?
  private var sequence: UInt32 = 0
  private(set) var liveID: UInt32 = 0
  private var desired: Combo?
  private(set) var current: Combo?
  private var retry: DispatchWorkItem?
  private var ticket = 0
  private var lastPress: TimeInterval = -1
  private var held = false
  private var releaseCheck: Timer?
  private var modifierMonitor: Any?
  private var chordCheck: Timer?
  private var lastRecovery: TimeInterval = -1
  @Published private(set) var unavailable = false
  var onTrigger: (() -> Void)?
  var onAuxiliary: ((UInt16) -> Void)?
  init(_ signature: OSType) {
    self.signature = signature
    super.init()
    for name in [
      NSWorkspace.didWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification,
      NSWorkspace.screensDidWakeNotification, NSWorkspace.activeSpaceDidChangeNotification,
    ] {
      NSWorkspace.shared.notificationCenter.addObserver(
        self, selector: #selector(renew), name: name, object: nil)
    }
  }
  private func install() -> Bool {
    if handler != nil { return true }
    var events = [kEventHotKeyPressed, kEventHotKeyReleased].map {
      EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32($0))
    }
    return InstallEventHandler(
      GetApplicationEventTarget(),
      { _, event, ptr in
        var key = EventHotKeyID()
        guard let ptr, let event,
          GetEventParameter(
            event, EventParamName(kEventParamDirectObject),
            EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &key)
            == noErr
        else { return OSStatus(eventNotHandledErr) }
        let owner = Unmanaged<SessionKey>.fromOpaque(ptr).takeUnretainedValue()
        return MainActor.assumeIsolated {
          let press = GetEventKind(event) == UInt32(kEventHotKeyPressed)
          if key.signature == 0x4350_4E50, let auxiliary = owner.onAuxiliary {
            if press { auxiliary(UInt16(truncatingIfNeeded: key.id)) }
            return noErr
          }
          guard key.signature == owner.signature, key.id == owner.liveID, owner.ref != nil else {
            return OSStatus(eventNotHandledErr)
          }
          // A delayed Carbon delivery must not close a bar just opened by the watchdog.
          if !press || GetEventTime(event) > owner.lastRecovery {
            owner.receive(press: press)
          }
          return noErr
        }
      }, 2, &events, Unmanaged.passUnretained(self).toOpaque(), &handler) == noErr
  }
  // When the app already has permission, watch modifier transitions only.
  // While the exact chord is armed, sample only its configured key. No
  // key-down monitor, keystroke history, event posting or idle polling.
  private func watchModifiers() {
    #if !MAS
    guard modifierMonitor == nil, AXIsProcessTrusted() else { return }
    modifierMonitor = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { [weak self] _ in
      MainActor.assumeIsolated { self?.modifiersChanged() }
    }
    #endif
  }
  private func matchesModifiers(_ combo: Combo) -> Bool {
    let flags = NSEvent.modifierFlags
    var mask = 0
    if flags.contains(.command) { mask |= cmdKey }
    if flags.contains(.shift) { mask |= shiftKey }
    if flags.contains(.option) { mask |= optionKey }
    if flags.contains(.control) { mask |= controlKey }
    return mask != 0 && mask == combo.mods
  }
  private func modifiersChanged() {
    chordCheck?.invalidate()
    chordCheck = nil
    guard let combo = current, combo == desired, matchesModifiers(combo),
          !IsSecureEventInputEnabled() else { return }
    let code = CGKeyCode(combo.code)
    var down = CGEventSource.keyState(.combinedSessionState, key: code)
    let clock = Timer(timeInterval: 0.016, repeats: true) { [weak self] clock in
      MainActor.assumeIsolated {
        guard let self, self.current == combo, self.matchesModifiers(combo),
              !IsSecureEventInputEnabled() else { clock.invalidate(); return }
        let pressed = CGEventSource.keyState(.combinedSessionState, key: code)
        if pressed && !down && !self.held { self.checkDelivery() }
        down = pressed
      }
    }
    chordCheck = clock
    RunLoop.main.add(clock, forMode: .common)
  }
  func checkDelivery() {
    let id = liveID, observed = lastPress
    guard id != 0, !held, current == desired else { return }
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.045) { [weak self] in
      guard let self, self.liveID == id, self.lastPress == observed, !self.held,
            self.current == self.desired, !IsSecureEventInputEnabled() else { return }
      self.lastRecovery = GetCurrentEventTime()
      self.receive(press: true)
      self.renew()
    }
  }
  // A menu, focus change or sleep can swallow the Carbon release. Only
  // check the registered key while its chord is down. Never listen to
  // unrelated keystrokes or leave an idle polling timer running.
  private func release() {
    held = false
    releaseCheck?.invalidate()
    releaseCheck = nil
  }
  func receive(press: Bool) {
    guard press else { release(); return }
    guard !held, let combo = current, desired == combo, ref != nil else { return }
    held = true
    lastPress = ProcessInfo.processInfo.systemUptime
    let id = liveID
    let clock = Timer(timeInterval: 0.04, repeats: true) { [weak self] clock in
      MainActor.assumeIsolated {
        guard let self, self.liveID == id else { clock.invalidate(); return }
        let flags = NSEvent.modifierFlags
        if !CGEventSource.keyState(.combinedSessionState, key: CGKeyCode(combo.code))
          || (combo.mods & cmdKey != 0 && !flags.contains(.command))
          || (combo.mods & optionKey != 0 && !flags.contains(.option))
          || (combo.mods & controlKey != 0 && !flags.contains(.control))
          || (combo.mods & shiftKey != 0 && !flags.contains(.shift)) {
          self.release()
        }
      }
    }
    releaseCheck = clock
    RunLoop.main.add(clock, forMode: .common)
    DispatchQueue.main.async { [weak self] in
      guard let self, self.liveID == id, self.desired == combo, self.ref != nil else { return }
      self.onTrigger?()
    }
  }
  private func cancelRetry() {
    ticket &+= 1
    retry?.cancel()
    retry = nil
  }
  private func clear() {
    if let modifierMonitor { NSEvent.removeMonitor(modifierMonitor) }
    modifierMonitor = nil
    chordCheck?.invalidate()
    chordCheck = nil
    if let ref { UnregisterEventHotKey(ref) }
    ref = nil
    current = nil
    liveID = 0
    release()
  }
  private func bind(_ combo: Combo) -> Bool {
    guard install(), let code = UInt32(exactly: combo.code), code <= UInt16.max, let flags = UInt32(exactly: combo.mods)
    else { return false }
    if ref != nil && current == combo { return true }
    sequence &+= 1
    var next: EventHotKeyRef?
    guard
      RegisterEventHotKey(
        code, flags, EventHotKeyID(signature: signature, id: sequence),
        GetApplicationEventTarget(), 0, &next) == noErr, let next
    else { return false }
    clear()
    ref = next
    current = combo
    liveID = sequence
    watchModifiers()
    return true
  }
  // User editing the shortcut: commit only when the new shortcut is free.
  func change(to combo: Combo) -> Bool {
    if combo.code < 0 {
      reset()
      return true
    }
    guard bind(combo) else { return false }
    cancelRetry()
    desired = combo
    unavailable = false
    return true
  }
  func start(_ combo: Combo) {
    cancelRetry()
    desired = combo.code < 0 ? nil : combo
    if desired == nil {
      clear()
      unavailable = false
      return
    }
    attempt(0)
  }
  private func attempt(_ step: Int) {
    guard let desired else { return }
    if bind(desired) {
      retry = nil
      unavailable = false
      return
    }
    unavailable = true
    let stamp = ticket
    let work = DispatchWorkItem { [weak self] in
      guard let self, self.ticket == stamp else { return }
      self.attempt(min(3, step + 1))
    }
    retry = work
    DispatchQueue.main.asyncAfter(
      deadline: .now() + [0.15, 0.4, 1, 3][step], execute: work)
  }
  @objc func renew() {
    guard desired != nil else { return }
    cancelRetry()
    let stamp = ticket
    let observed = lastPress
    // Only renew after a Space/session change or missed delivery. A later press
    // proves the registration survived and must not be interrupted.
    let work = DispatchWorkItem { [weak self] in
      guard let self, self.ticket == stamp else { return }
      self.retry = nil
      if self.ref != nil && self.current == self.desired {
        guard self.lastPress == observed else { return }
        guard !self.held, NSEvent.modifierFlags.intersection([.command,.option,.control,.shift]).isEmpty else {
          self.renew()
          return
        }
        self.clear()
      }
      self.attempt(0)
    }
    retry = work
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.65, execute: work)
  }
  func reset() {
    cancelRetry()
    desired = nil
    clear()
    unavailable = false
    if let handler {
      RemoveEventHandler(handler)
      self.handler = nil
    }
  }
}
