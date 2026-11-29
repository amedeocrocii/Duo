import AppKit
import Combine

/// The brain. Decides which device is driving, parks the other device's cursor,
/// and jumps the real cursor when you switch.
///
/// macOS has one real pointer. Duo keeps one *virtual* position per device:
/// whichever device you touch gets the real pointer, the other is drawn as a ghost.
@MainActor
final class Engine: NSObject {
    private let settings: Settings
    private let status: Status
    private let hid = DeviceMonitor()
    private let overlay = OverlayController()

    private var mainTap: CFMachPort?
    private var mainSource: CFRunLoopSource?
    private var gestureTap: CFMachPort?
    private var gestureSource: CFRunLoopSource?
    private var permissionTimer: Timer?
    private var cancellables = Set<AnyCancellable>()

    // Who is driving and where each device's cursor is parked (Quartz global coordinates).
    private var owner: DeviceKind?
    private var parked: [DeviceKind: CGPoint] = [:]
    private var homeParked: [DeviceKind: CGPoint] = [:]
    /// Latest position not yet committed. Positions are committed one event late, so an
    /// event that briefly gets credited to the wrong device never sticks.
    private var pending: [DeviceKind: CGPoint] = [:]

    // Input signals
    private var lastGesture: TimeInterval = -10
    private var gesturesWork = false
    private var guessStreak = 0
    private var guessStart: TimeInterval = 0
    private var buttonsDown = 0

    // Right after a jump, a few events already in flight still carry the old position.
    // They're recognised by where they are (near the old spot), never by delta maths.
    private var jumpFrom: CGPoint?
    private var jumpTo: CGPoint = .zero
    private var jumpUntil: TimeInterval = 0
    /// No switching back for a moment after a switch, so the cursor can't ping-pong.
    private var holdUntil: TimeInterval = 0
    /// Safety net: if switches ever come in a burst, stop switching for a few seconds.
    private var recentSwitches: [TimeInterval] = []
    private var pausedUntil: TimeInterval = 0

    private var displays: [Display] = []
    private var homes: [DeviceKind: Display]?

    private let signalWindow: TimeInterval = 0.08

    init(settings: Settings, status: Status) {
        self.settings = settings
        self.status = status
        super.init()
    }

    // MARK: Lifecycle

    func start() {
        Log.write("---- Duo started ----")
        refreshDisplays()
        for d in displays {
            Log.write("display \(d.id) builtIn=\(d.isBuiltIn) bounds=\(Int(d.bounds.minX)),\(Int(d.bounds.minY)) \(Int(d.bounds.width))x\(Int(d.bounds.height))")
        }
        hid.onDevicesChanged = { [weak self] in self?.devicesChanged() }

        settings.objectWillChange
            .sink { [weak self] _ in Task { @MainActor in self?.apply() } }
            .store(in: &cancellables)

        NotificationCenter.default.addObserver(
            self, selector: #selector(screensChanged),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(didWake),
            name: NSWorkspace.didWakeNotification, object: nil)

        checkPermissions(prompt: true)
        let timer = Timer(timeInterval: 0.5, target: self, selector: #selector(pollPermissions), userInfo: nil, repeats: true)
        RunLoop.main.add(timer, forMode: .common)
        permissionTimer = timer

        apply()
    }

    @objc private func pollPermissions() { checkPermissions(prompt: false) }
    @objc private func screensChanged() { apply() }

    @objc private func didWake() {
        if let mainTap { CGEvent.tapEnable(tap: mainTap, enable: true) }
        if let gestureTap { CGEvent.tapEnable(tap: gestureTap, enable: true) }
        apply()
    }

    private func checkPermissions(prompt: Bool) {
        let ax = Permissions.accessibility(prompt: prompt)
        let im = Permissions.inputMonitoring(request: prompt)
        if status.accessibility != ax { status.accessibility = ax; Log.write("accessibility: \(ax)") }
        if status.inputMonitoring != im { status.inputMonitoring = im; Log.write("input monitoring: \(im)") }

        // Safety: without Accessibility an active tap can lock up the mouse. Let go immediately.
        if !ax {
            if mainTap != nil || gestureTap != nil { removeTaps() }
            return
        }
        if mainTap == nil { installMainTap() }
        if mainTap != nil && gestureTap == nil { installGestureTap() }
        if im && !hid.isOpen { hid.restart() }
    }

    // MARK: Event taps

    private func installMainTap() {
        let types: [CGEventType] = [
            .mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged,
            .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp,
            .otherMouseDown, .otherMouseUp, .scrollWheel,
        ]
        var mask: CGEventMask = 0
        for t in types { mask |= CGEventMask(1) << CGEventMask(t.rawValue) }

        let ctx = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreate(
            tap: .cghidEventTap, place: .headInsertEventTap, options: .defaultTap,
            eventsOfInterest: mask, callback: duoMainTapCallback, userInfo: ctx
        ) else { return }

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        mainTap = tap
        mainSource = source
    }

    /// Trackpad touches arrive as gesture events (type 29) even before the finger moves.
    /// That's what lets the cursor jump the moment you touch the trackpad.
    private func installGestureTap() {
        let mask: CGEventMask = CGEventMask(1) << 29
        let ctx = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .tailAppendEventTap, options: .listenOnly,
            eventsOfInterest: mask, callback: duoGestureTapCallback, userInfo: ctx
        ) else { return }

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        gestureTap = tap
        gestureSource = source
    }

    /// Fully detaches Duo from the input stream.
    func removeTaps() {
        if let tap = mainTap {
            CGEvent.tapEnable(tap: tap, enable: false)
            if let src = mainSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), src, .commonModes) }
            CFMachPortInvalidate(tap)
        }
        if let tap = gestureTap {
            CGEvent.tapEnable(tap: tap, enable: false)
            if let src = gestureSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), src, .commonModes) }
            CFMachPortInvalidate(tap)
        }
        mainTap = nil; mainSource = nil
        gestureTap = nil; gestureSource = nil
        buttonsDown = 0
        overlay.hideGhost()
    }

    fileprivate func reenableTaps() {
        if let mainTap { CGEvent.tapEnable(tap: mainTap, enable: true) }
        if let gestureTap { CGEvent.tapEnable(tap: gestureTap, enable: true) }
    }

    // MARK: Event handling

    /// Returns false to swallow the event (never used right now, events are rewritten instead).
    fileprivate func handle(type: CGEventType, event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            reenableTaps()
            return true
        }
        guard settings.enabled else { return true }
        let now = ProcessInfo.processInfo.systemUptime

        switch type {
        case .mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged:
            return handleMove(event, now: now)
        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            if buttonsDown == 0, now >= holdUntil, let source = positiveSource(now), source != owner,
               let landed = switchOwner(to: source, from: event.location, now: now, reason: "click") {
                event.location = landed // click lands where the cursor now is
            }
            buttonsDown += 1
        case .leftMouseUp, .rightMouseUp, .otherMouseUp:
            buttonsDown = max(0, buttonsDown - 1)
        case .scrollWheel:
            if buttonsDown == 0, now >= holdUntil, let source = positiveSource(now), source != owner,
               let landed = switchOwner(to: source, from: event.location, now: now, reason: "scroll") {
                event.location = landed
            }
        default:
            break
        }
        return true
    }

    fileprivate func handleGesture() {
        let now = ProcessInfo.processInfo.systemUptime
        lastGesture = now
        if !gesturesWork { Log.write("trackpad touch events are arriving") }
        gesturesWork = true
        guard settings.enabled, settings.switchOnTouch, buttonsDown == 0, owner != .trackpad, now >= holdUntil else { return }
        // Don't steal the cursor while the mouse is actively moving.
        if !recent(.mouse, now, within: 0.25) {
            switchOwner(to: .trackpad, from: currentCursor(), now: now, reason: "touch")
        }
    }

    /// Returns false to drop the event. Move events are never rewritten: macOS treats a
    /// rewritten position as extra motion and flings the cursor. We warp and drop instead.
    private func handleMove(_ event: CGEvent, now: TimeInterval) -> Bool {
        let loc = event.location

        // 1. A stale event from before the jump (still near the old spot): drop it, stay put.
        if let from = jumpFrom {
            if now < jumpUntil, dist(from, jumpTo) > 60, dist(loc, from) < dist(loc, jumpTo) {
                warp(jumpTo)
                return false
            }
            if now >= jumpUntil { jumpFrom = nil }
        }

        if buttonsDown > 0 && NSEvent.pressedMouseButtons == 0 { buttonsDown = 0 }

        // 2. Did the other device take over?
        let source = attribute(now)
        if let source, source != owner, buttonsDown == 0, now >= holdUntil {
            let why = positiveSource(now) != nil ? "move" : "move (inferred)"
            if switchOwner(to: source, from: loc, now: now, reason: why) != nil { return false }
            return true
        }
        guard let o = owner else { return true }

        // 3. Lock: keep the cursor on its own screen.
        if settings.mode == .home && settings.lockToScreen, let home = homes?[o], !home.bounds.contains(loc) {
            let clamped = Screens.clamp(loc, to: home.bounds)
            warp(clamped)
            pending[o] = clamped
            overlay.cursorMoved(to: clamped)
            return false
        }

        // 4. Remember where this device's cursor is.
        if let previous = pending[o] { commit(previous, for: o) }
        pending[o] = loc
        overlay.cursorMoved(to: loc)
        return true
    }

    // MARK: Who is moving?

    private func recent(_ kind: DeviceKind, _ now: TimeInterval, within window: TimeInterval? = nil) -> Bool {
        let w = window ?? signalWindow
        switch kind {
        case .mouse:
            return now - (hid.lastActivity[.mouse] ?? -10) < w
        case .trackpad:
            return now - max(hid.lastActivity[.trackpad] ?? -10, lastGesture) < w
        }
    }

    /// Only direct evidence: HID input from a device, or a trackpad touch.
    private func positiveSource(_ now: TimeInterval) -> DeviceKind? {
        let m = recent(.mouse, now), t = recent(.trackpad, now)
        if m == t { return nil }
        return m ? .mouse : .trackpad
    }

    private var mouseHIDWorks: Bool {
        hid.isOpen && hid.has(.mouse) && hid.deliveredInput.contains(.mouse)
    }

    /// Direct evidence first. If there's none, work it out by elimination, but only after
    /// a short streak, so a late HID report can never cause a false jump.
    private func attribute(_ now: TimeInterval) -> DeviceKind? {
        if let direct = positiveSource(now) {
            guessStreak = 0
            return direct
        }
        if recent(.mouse, now) && recent(.trackpad, now) {
            guessStreak = 0
            return nil // both at once: keep whoever is driving
        }
        let guess: DeviceKind?
        if mouseHIDWorks {
            guess = .trackpad   // the mouse always reports itself, so silent movement is the trackpad
        } else if gesturesWork {
            guess = .mouse      // the trackpad always reports touches, so untouched movement is the mouse
        } else {
            guess = nil
        }
        guard let guess else {
            guessStreak = 0
            return nil
        }
        if guessStreak == 0 { guessStart = now }
        guessStreak += 1
        return (guessStreak >= 4 && now - guessStart > 0.03) ? guess : nil
    }

    // MARK: Switching

    /// Hands the cursor to `kind`. Returns where it jumped to, or nil if it stayed put.
    @discardableResult
    private func switchOwner(to kind: DeviceKind, from here: CGPoint, now: TimeInterval, reason: String) -> CGPoint? {
        guard now >= pausedUntil else { return nil }
        recentSwitches = recentSwitches.filter { now - $0 < 1.5 } + [now]
        if recentSwitches.count >= 4 {
            pausedUntil = now + 3
            recentSwitches.removeAll()
            Log.write("SAFETY: \(4) switches in 1.5 s, pausing switching for 3 s")
            return nil
        }
        let previous = owner
        if let previous {
            pending[previous] = nil // drop the last, possibly misattributed sample
            if parked[previous] == nil { commit(here, for: previous) }
        }

        owner = kind
        guessStreak = 0
        holdUntil = now + 0.3
        if status.owner != kind { status.owner = kind }

        guard let target = landing(for: kind, current: here), dist(target, here) > 2,
              Screens.display(containing: target, in: displays) != nil else {
            Log.write("switch \(previous?.rawValue ?? "none") -> \(kind.rawValue) [\(reason)] stays at \(Log.point(here))")
            pending[kind] = here
            refreshGhost(cursor: here)
            return nil
        }
        Log.write("switch \(previous?.rawValue ?? "none") -> \(kind.rawValue) [\(reason)] \(Log.point(here)) => \(Log.point(target))")
        warp(target)
        jumpFrom = here
        jumpTo = target
        jumpUntil = now + 0.1
        pending[kind] = target
        if settings.landingPulse && dist(target, here) > 80 {
            overlay.pulse(at: target)
        }
        refreshGhost(cursor: target)
        return target
    }

    /// Where a device's cursor should appear when it takes over. Nil = stay where the cursor is.
    private func landing(for kind: DeviceKind, current: CGPoint?) -> CGPoint? {
        if settings.mode != .free, let home = homes?[kind] {
            if let p = homeParked[kind] { return p }
            if let c = current, home.bounds.contains(c) { return nil }
            return home.center
        }
        return parked[kind]
    }

    /// Where to draw the parked device's ghost (= where it will come back to).
    private func ghostPoint(for kind: DeviceKind) -> CGPoint? {
        if settings.mode != .free, let home = homes?[kind] {
            if let p = homeParked[kind] { return p }
            return parked[kind] != nil ? home.center : nil
        }
        return parked[kind]
    }

    private func commit(_ p: CGPoint, for kind: DeviceKind) {
        guard Screens.display(containing: p, in: displays) != nil else { return }
        parked[kind] = p
        if let home = homes?[kind], home.bounds.contains(p) { homeParked[kind] = p }
    }

    private func warp(_ p: CGPoint) {
        _ = CGWarpMouseCursorPosition(p)
        _ = CGAssociateMouseAndMouseCursorPosition(1) // no freeze after the jump
    }

    /// Current pointer position in Quartz coordinates (top-left origin).
    private func currentCursor() -> CGPoint {
        let m = NSEvent.mouseLocation
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        return CGPoint(x: m.x, y: primaryHeight - m.y)
    }

    // MARK: State refresh

    private func apply() {
        refreshDisplays()
        let available = homes != nil
        if status.homesAvailable != available { status.homesAvailable = available }

        guard settings.enabled else {
            overlay.hideGhost()
            return
        }

        // Switching into Home screens: bring the active cursor home.
        if settings.mode != .free, let o = owner, let home = homes?[o] {
            let here = currentCursor()
            if !home.bounds.contains(here) {
                let target = homeParked[o] ?? home.center
                warp(target)
                pending[o] = target
            }
        }
        refreshGhost()
    }

    private func refreshDisplays() {
        displays = Screens.all()
        homes = Screens.homes(displays)
        for kind in DeviceKind.allCases {
            if let p = parked[kind], Screens.display(containing: p, in: displays) == nil { parked[kind] = nil }
            if let p = homeParked[kind], !(homes?[kind]?.bounds.contains(p) ?? false) { homeParked[kind] = nil }
        }
    }

    private func refreshGhost(cursor: CGPoint? = nil) {
        guard settings.enabled, settings.showGhost, let o = owner else {
            overlay.hideGhost()
            return
        }
        let other = o.other
        guard isAvailable(other), let p = ghostPoint(for: other) else {
            overlay.hideGhost()
            return
        }
        overlay.showGhost(at: p, opacity: CGFloat(settings.ghostOpacity))
        overlay.cursorMoved(to: cursor ?? currentCursor())
    }

    private func isAvailable(_ kind: DeviceKind) -> Bool {
        switch kind {
        case .trackpad: return true
        case .mouse: return hid.isOpen ? hid.has(.mouse) : true
        }
    }

    private func devicesChanged() {
        var names: [DeviceKind: String] = [:]
        for kind in DeviceKind.allCases {
            if let n = hid.name(of: kind) { names[kind] = n }
        }
        if status.deviceNames != names { status.deviceNames = names }
        refreshGhost()
    }
}

// MARK: - Tap callbacks (run on the main run loop)

private func duoMainTapCallback(proxy: CGEventTapProxy, type: CGEventType, event: CGEvent, refcon: UnsafeMutableRawPointer?) -> Unmanaged<CGEvent>? {
    guard let refcon else { return Unmanaged.passUnretained(event) }
    let engine = Unmanaged<Engine>.fromOpaque(refcon).takeUnretainedValue()
    let pass = MainActor.assumeIsolated { engine.handle(type: type, event: event) }
    return pass ? Unmanaged.passUnretained(event) : nil
}

private func duoGestureTapCallback(proxy: CGEventTapProxy, type: CGEventType, event: CGEvent, refcon: UnsafeMutableRawPointer?) -> Unmanaged<CGEvent>? {
    if let refcon {
        let engine = Unmanaged<Engine>.fromOpaque(refcon).takeUnretainedValue()
        let raw = type.rawValue
        MainActor.assumeIsolated {
            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                engine.reenableTaps()
            } else if raw == 29 {
                engine.handleGesture()
            }
        }
    }
    return Unmanaged.passUnretained(event)
}
