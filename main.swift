import Cocoa
import Carbon
import IOKit.ps
import IOKit.pwr_mgt
import ServiceManagement

let d = UserDefaults.standard
let icons = ["cursorarrow", "keyboard", "display", "laptopcomputer", "pencil", "paperclip", "ant",
             "teddybear", "cat", "dog", "car", "umbrella", "figure.walk", "leaf", "tree"]
let hours = (0..<24).map { (String(format: "%02d:00", $0), $0) }

final class App: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    let menu = NSMenu()
    var on = false { didSet { refresh() } }
    var locked = false
    var deadline: Date?
    var lastMove = Date.distantPast
    var userLast = Date()
    var pauseReason: String?
    var sleepID: IOPMAssertionID = 0

    func applicationDidFinishLaunching(_: Notification) {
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

    // MARK: settings helpers
    func int(_ k: String, _ def: Int) -> Int { d.object(forKey: k) == nil ? def : d.integer(forKey: k) }
    func sub(_ m: NSMenu, _ title: String) -> NSMenu { let s = NSMenu(); m.addItem(withTitle: title, action: nil, keyEquivalent: "").submenu = s; return s }
    func pick(_ m: NSMenu, _ title: String, _ key: String, _ value: Any, _ state: Bool) {
        let i = m.addItem(withTitle: title, action: #selector(set), keyEquivalent: "")
        i.target = self; i.representedObject = [key, value]; i.state = state ? .on : .off
    }
    func choice(_ m: NSMenu, _ title: String, _ key: String, _ def: Int, _ opts: [(String, Int)]) {
        let s = sub(m, title), cur = int(key, def)
        for (l, v) in opts { pick(s, l, key, v, v == cur) }
    }
    func check(_ m: NSMenu, _ title: String, _ key: String, _ def: Int) { let cur = int(key, def) != 0; pick(m, title, key, cur ? 0 : 1, cur) }
    @objc func set(_ s: NSMenuItem) { let kv = s.representedObject as! [Any]; d.set(kv[1], forKey: kv[0] as! String); refresh() }
    @objc func flip() { on.toggle() }
    @objc func deactIn(_ s: NSMenuItem) { deadline = (s.representedObject as? Int).map { Date().addingTimeInterval(Double($0)) } }
    @objc func login() { let svc = SMAppService.mainApp; if svc.status == .enabled { try? svc.unregister() } else { try? svc.register() } }

    // MARK: menu (rebuilt each time it opens so check marks reflect current state)
    func menuNeedsUpdate(_ m: NSMenu) {
        m.removeAllItems()
        m.addItem(withTitle: "Mouse Jiggler: " + (on ? pauseReason.map { "Paused (\($0))" } ?? "Active" : "Off"), action: nil, keyEquivalent: "")
        let t = m.addItem(withTitle: on ? "Disable" : "Enable", action: #selector(flip), keyEquivalent: "j")
        t.target = self; t.keyEquivalentModifierMask = [.control, .command]
        m.addItem(.separator())
        choice(m, "Mode", "mode", 0, [("Natural", 0), ("Silent", 1)])
        choice(m, "Start Moving After", "after", 60, [("Immediately", 0), ("1 min", 60), ("5 min", 300), ("10 min", 600)])
        choice(m, "Move Every", "every", 30, [("10 sec", 10), ("30 sec", 30), ("1 min", 60), ("5 min", 300)])
        choice(m, "Movement Range", "range", 2, [("Minimal", 0), ("Small", 1), ("Full", 2)])
        choice(m, "Clicks", "click", 0, [("None", 0), ("Left", 1), ("Right", 2)])
        choice(m, "Scroll", "scroll", 0, [("None", 0), ("Up", 1), ("Down", -1)])
        check(m, "Key Press (Shift)", "key", 0)
        m.addItem(.separator())
        let s = sub(m, "Schedule")
        check(s, "Enabled", "sched", 0)
        choice(s, "From", "from", 9, hours)
        choice(s, "To", "to", 18, hours)
        s.addItem(.separator())
        let days = int("days", 0b0111110)
        for (i, n) in ["Su", "Mo", "Tu", "We", "Th", "Fr", "Sa"].enumerated() { pick(s, n, "days", days ^ (1 << i), days & (1 << i) != 0) }
        let de = sub(m, "Deactivate")
        choice(de, "At", "deactAt", -1, [("Off", -1)] + hours)
        let di = sub(de, "In")
        for (l, v) in [("30 min", 1800), ("1 hour", 3600), ("2 hours", 7200), ("4 hours", 14400), ("8 hours", 28800)] {
            di.addItem(withTitle: l, action: #selector(deactIn), keyEquivalent: "").representedObject = v
        }
        if let dl = deadline { di.addItem(.separator()); di.addItem(withTitle: "Cancel (" + DateFormatter.localizedString(from: dl, dateStyle: .none, timeStyle: .short) + ")", action: #selector(deactIn), keyEquivalent: "") }
        let a = sub(m, "Only While App")
        choice(a, "Condition", "appCond", 0, [("Off", 0), ("Is Running", 1), ("In Front", 2), ("Isn't In Front", 3)])
        let al = sub(a, "App"), cur = d.string(forKey: "appId")
        for r in NSWorkspace.shared.runningApplications where r.activationPolicy == .regular {
            if let id = r.bundleIdentifier { pick(al, r.localizedName ?? id, "appId", id, id == cur) }
        }
        m.addItem(.separator())
        let st = sub(m, "Settings")
        let ic = sub(st, "Menu Bar Icon"), curIcon = d.string(forKey: "icon") ?? icons[0]
        for n in icons { pick(ic, n, "icon", n, n == curIcon); ic.items.last?.image = NSImage(systemSymbolName: n, accessibilityDescription: nil) }
        let li = st.addItem(withTitle: "Launch at Login", action: #selector(login), keyEquivalent: "")
        li.target = self; li.state = SMAppService.mainApp.status == .enabled ? .on : .off
        check(st, "Pause When Screen Is Locked", "lockPause", 1)
        check(st, "Prevent Sleep While Active", "noSleep", 0)
        choice(st, "Deactivate When Battery Is Below", "battery", 0, [("Off", 0), ("5%", 5), ("10%", 10), ("20%", 20), ("30%", 30), ("50%", 50)])
        m.addItem(.separator())
        m.addItem(withTitle: "Quit", action: #selector(NSApp.terminate), keyEquivalent: "q")
    }

    // MARK: state
    func refresh() {
        item.button?.image = NSImage(systemSymbolName: d.string(forKey: "icon") ?? icons[0], accessibilityDescription: "Jiggler")
        item.button?.appearsDisabled = !on || pauseReason != nil
        let keepAwake = on && pauseReason == nil && int("noSleep", 0) != 0
        if keepAwake && sleepID == 0 {
            IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn), "Jiggler active" as CFString, &sleepID)
        } else if !keepAwake && sleepID != 0 { IOPMAssertionRelease(sleepID); sleepID = 0 }
    }

    static func inWindow(_ hour: Int, _ from: Int, _ to: Int) -> Bool { from <= to ? hour >= from && hour < to : hour >= from || hour < to }

    func reason() -> String? {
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
        guard now.timeIntervalSince(userLast) >= Double(int("after", 60)), now.timeIntervalSince(lastMove) >= Double(int("every", 30)) else { return }
        jiggle()
        lastMove = now
    }

    // Needs Accessibility permission (System Settings > Privacy & Security).
    func jiggle() {
        let src = NSEvent.mouseLocation, h0 = NSScreen.screens[0].frame.maxY
        let f = (NSScreen.screens.first { $0.frame.contains(src) } ?? NSScreen.screens[0]).frame
        let box = CGRect(x: f.minX, y: h0 - f.maxY, width: f.width, height: f.height) // Cocoa origin is bottom-left, CG is top-left
        let start = CGPoint(x: src.x, y: h0 - src.y)
        let span: CGFloat = [1, 50, box.width][int("range", 2)]
        let dst = CGPoint(x: min(max(start.x + .random(in: -span...span), box.minX), box.maxX - 1),
                          y: min(max(start.y + .random(in: -span...span), box.minY), box.maxY - 1))
        func post(_ e: CGEvent?) { e?.post(tap: .cghidEventTap) }
        func mouse(_ t: CGEventType, _ p: CGPoint, _ b: CGMouseButton = .left) { post(CGEvent(mouseEventSource: nil, mouseType: t, mouseCursorPosition: p, mouseButton: b)) }
        mouse(.mouseMoved, dst)
        switch int("click", 0) {
        case 1: mouse(.leftMouseDown, dst); mouse(.leftMouseUp, dst)
        case 2: mouse(.rightMouseDown, dst, .right); mouse(.rightMouseUp, dst, .right)
        default: break
        }
        let sc = int("scroll", 0)
        if sc != 0 { post(CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: Int32(sc), wheel2: 0, wheel3: 0)) }
        if int("key", 0) != 0 { post(CGEvent(keyboardEventSource: nil, virtualKey: 56, keyDown: true)); post(CGEvent(keyboardEventSource: nil, virtualKey: 56, keyDown: false)) }
        if int("mode", 0) == 1 { mouse(.mouseMoved, start) } // Silent: return to where the user left the cursor
    }
}

assert(App.inWindow(9, 9, 18) && !App.inWindow(18, 9, 18) && App.inWindow(23, 22, 6) && App.inWindow(3, 22, 6) && !App.inWindow(12, 22, 6))
let app = NSApplication.shared
let delegate = App()
app.delegate = delegate
app.setActivationPolicy(.accessory) // menu bar only, no Dock icon
app.run()
