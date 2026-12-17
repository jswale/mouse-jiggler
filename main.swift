import Cocoa
import SwiftUI
import Carbon
import IOKit.ps
import IOKit.pwr_mgt

let d = UserDefaults.standard

final class App: NSObject, NSApplicationDelegate, NSMenuDelegate, ObservableObject {
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    let menu = NSMenu()
    @Published var on = d.bool(forKey: "on") { didSet { d.set(on, forKey: "on"); refresh() } }
    @Published var pauseReason: String?
    @Published var deadline: Date?
    var locked = false
    var lastMove = Date.distantPast
    var userLast = Date()
    var sleepID: IOPMAssertionID = 0
    var window: NSWindow?

    func applicationDidFinishLaunching(_: Notification) {
        // Without this grant CGEvent.post is dropped silently; the prompt opens System Settings for the user.
        AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue(): true] as CFDictionary)
        menu.delegate = self
        item.menu = menu
        let dc = DistributedNotificationCenter.default()
        dc.addObserver(forName: .init("com.apple.screenIsLocked"), object: nil, queue: .main) { _ in self.locked = true }
        dc.addObserver(forName: .init("com.apple.screenIsUnlocked"), object: nil, queue: .main) { _ in self.locked = false }
        // Global ⌃⌘J hotkey (menu key equivalents only work while the menu is open).
        var ref: EventHotKeyRef?
        RegisterEventHotKey(UInt32(kVK_ANSI_J), UInt32(controlKey | cmdKey), EventHotKeyID(signature: 0x4A49, id: 1),
                            GetApplicationEventTarget(), 0, &ref)
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in (NSApp.delegate as! App).on.toggle(); return noErr }, 1, &spec, nil, nil)
        Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in self.tick() }
        refresh()
    }

    func int(_ k: String, _ def: Int) -> Int { d.object(forKey: k) == nil ? def : d.integer(forKey: k) }
    @objc func flip() { on.toggle() }

    @objc func openSettings() {
        if window == nil {
            let w = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(app: self)))
            w.title = "Mouse Jiggler"
            w.styleMask = [.titled, .closable]
            w.isReleasedWhenClosed = false
            w.center()
            window = w
        }
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func menuNeedsUpdate(_ m: NSMenu) {
        m.removeAllItems()
        m.addItem(withTitle: "Mouse Jiggler: " + (on ? pauseReason.map { "Paused (\($0))" } ?? "Active" : "Off"), action: nil, keyEquivalent: "")
        let t = m.addItem(withTitle: on ? "Disable" : "Enable", action: #selector(flip), keyEquivalent: "j")
        t.target = self; t.keyEquivalentModifierMask = [.control, .command]
        m.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: ",").target = self
        m.addItem(.separator())
        m.addItem(withTitle: "Quit", action: #selector(NSApp.terminate), keyEquivalent: "q")
    }

    func refresh() {
        item.button?.image = iconImage(d.string(forKey: "icon") ?? icons[0])
        item.button?.appearsDisabled = !on || pauseReason != nil
        item.button?.imagePosition = .imageLeading
        item.button?.font = .monospacedDigitSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
        badge(nil)
        let keepAwake = on && pauseReason == nil && int("noSleep", 0) != 0
        if keepAwake && sleepID == 0 {
            IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn), "Jiggler active" as CFString, &sleepID)
        } else if !keepAwake && sleepID != 0 { IOPMAssertionRelease(sleepID); sleepID = 0 }
    }

    func badge(_ seconds: Int?) { item.button?.title = seconds.map { " \($0)s" } ?? "" }

    static func inWindow(_ hour: Int, _ from: Int, _ to: Int) -> Bool { from <= to ? hour >= from && hour < to : hour >= from || hour < to }

    func reason() -> String? {
        if !AXIsProcessTrusted() { return "Accessibility not granted" }
        if locked && int("lockPause", 1) != 0 { return "screen locked" }
        let cal = Calendar.current, now = Date()
        if int("sched", 0) != 0 {
            let wd = cal.component(.weekday, from: now) - 1
            if int("days", 0b0111110) & (1 << wd) == 0 || !Self.inWindow(cal.component(.hour, from: now), int("from", 9), int("to", 18)) { return "outside schedule" }
        }
        let b = int("battery", 0)
        if b > 0, let pct = batteryPct(), pct < b { return "battery \(pct)%" }
        let id = d.string(forKey: "appId"), front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier == id
        switch int("appCond", 0) {
        case 1 where !NSWorkspace.shared.runningApplications.contains { $0.bundleIdentifier == id }: return "app not running"
        case 2 where !front: return "app not in front"
        case 3 where front: return "app in front"
        default: return nil
        }
    }

    // Percentage only while discharging, so a plugged-in Mac is never deactivated.
    func batteryPct() -> Int? {
        let snap = IOPSCopyPowerSourcesInfo().takeRetainedValue()
        for s in IOPSCopyPowerSourcesList(snap).takeRetainedValue() as [CFTypeRef] {
            guard let p = IOPSGetPowerSourceDescription(snap, s).takeUnretainedValue() as? [String: Any],
                  p[kIOPSPowerSourceStateKey] as? String == kIOPSBatteryPowerValue else { continue }
            return p[kIOPSCurrentCapacityKey] as? Int
        }
        return nil
    }

    func tick() {
        guard on else { return }
        let now = Date(), cal = Calendar.current
        if let dl = deadline, now >= dl { deadline = nil; on = false; return }
        if int("deactAt", -1) == cal.component(.hour, from: now) && cal.component(.minute, from: now) == 0 { on = false; return }
        let r = reason()
        if r != pauseReason { pauseReason = r; refresh() }
        guard r == nil else { return }
        // Our own synthetic events reset the system idle counter, so ignore activity right after a jiggle.
        let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
        if idle < 1.5 && now.timeIntervalSince(lastMove) > 1.5 { userLast = now }
        // Any user input restarts the interval; the idle delay applies on top of it.
        let wait = max(Double(int("after", 60)) - now.timeIntervalSince(userLast), Double(int("every", 30)) - now.timeIntervalSince(max(lastMove, userLast)))
        badge(Int(wait.rounded(.up)))
        guard wait <= 0 else { return }
        jiggle()
        lastMove = now
    }

    // Needs Accessibility permission (System Settings > Privacy & Security).
    func jiggle() {
        let src = NSEvent.mouseLocation, h0 = NSScreen.screens[0].frame.maxY
        let f = (NSScreen.screens.first { $0.frame.contains(src) } ?? NSScreen.screens[0]).frame
        let box = CGRect(x: f.minX, y: h0 - f.maxY, width: f.width, height: f.height) // Cocoa origin is bottom-left, CG is top-left
        let start = CGPoint(x: src.x, y: h0 - src.y)
        let span: CGFloat = [1, 100, box.width][int("range", 2)]
        let dst = CGPoint(x: min(max(start.x + .random(in: -span...span), box.minX), box.maxX - 1),
                          y: min(max(start.y + .random(in: -span...span), box.minY), box.maxY - 1))
        if int("mode", 0) == 1 { mouse(.mouseMoved, dst); actions(at: dst); mouse(.mouseMoved, start); return } // Silent: instant, then back where the user left the cursor
        // Natural: glide along an ease-in-out path. Must finish within the 1.5 s window tick() ignores after lastMove.
        let steps = 40
        var i = 0
        Timer.scheduledTimer(withTimeInterval: 1.0 / 60, repeats: true) { t in
            i += 1
            let p = CGFloat(i) / CGFloat(steps), e = p < 0.5 ? 2 * p * p : 1 - pow(-2 * p + 2, 2) / 2
            self.mouse(.mouseMoved, CGPoint(x: start.x + (dst.x - start.x) * e, y: start.y + (dst.y - start.y) * e))
            if i >= steps { t.invalidate(); self.actions(at: dst) }
        }
    }

    func post(_ e: CGEvent?) { e?.post(tap: .cghidEventTap) }
    func mouse(_ t: CGEventType, _ p: CGPoint, _ b: CGMouseButton = .left) { post(CGEvent(mouseEventSource: nil, mouseType: t, mouseCursorPosition: p, mouseButton: b)) }

    func actions(at dst: CGPoint) {
        switch int("click", 0) {
        case 1: mouse(.leftMouseDown, dst); mouse(.leftMouseUp, dst)
        case 2: mouse(.rightMouseDown, dst, .right); mouse(.rightMouseUp, dst, .right)
        default: break
        }
        let sc = int("scroll", 0)
        if sc != 0 { post(CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: Int32(sc), wheel2: 0, wheel3: 0)) }
        if int("key", 0) != 0 { post(CGEvent(keyboardEventSource: nil, virtualKey: 56, keyDown: true)); post(CGEvent(keyboardEventSource: nil, virtualKey: 56, keyDown: false)) }
    }
}

assert(App.inWindow(9, 9, 18) && !App.inWindow(18, 9, 18) && App.inWindow(23, 22, 6) && App.inWindow(3, 22, 6) && !App.inWindow(12, 22, 6))
let app = NSApplication.shared
let delegate = App()
app.delegate = delegate
app.setActivationPolicy(.accessory) // menu bar only, no Dock icon
app.run()
