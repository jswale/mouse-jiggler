import SwiftUI
import ServiceManagement

// "mouse" is the bundled mouse.svg; the rest are SF Symbols. Falls back to a symbol if the SVG is missing.
let icons = ["mouse", "cursorarrow", "keyboard", "display", "laptopcomputer", "pencil", "paperclip", "ant",
             "teddybear", "cat", "dog", "car", "umbrella", "figure.walk", "leaf", "tree"]
func iconImage(_ n: String) -> NSImage {
    if n == "mouse", let u = Bundle.main.url(forResource: "mouse", withExtension: "svg"), let i = NSImage(contentsOf: u) {
        i.isTemplate = true // tinted by macOS for light/dark menu bar and dimmed when disabled
        i.size = NSSize(width: 18, height: 18)
        return i
    }
    return NSImage(systemSymbolName: n == "mouse" ? "computermouse" : n, accessibilityDescription: "Jiggler")!
}
let dayNames = ["Su", "Mo", "Tu", "We", "Th", "Fr", "Sa"]
func hh(_ h: Int) -> String { String(format: "%02d:00", h) }

// Every @AppStorage key and default matches what App reads in main.swift.
struct SettingsView: View {
    @ObservedObject var app: App
    @AppStorage("mode") var mode = 0
    @AppStorage("after") var after = 60
    @AppStorage("every") var every = 30
    @AppStorage("range") var range = 2
    @AppStorage("click") var click = 0
    @AppStorage("scroll") var scroll = 0
    @AppStorage("key") var key = false
    @AppStorage("sched") var sched = false
    @AppStorage("from") var from = 9
    @AppStorage("to") var to = 18
    @AppStorage("days") var days = 0b0111110
    @AppStorage("deactAt") var deactAt = -1
    @AppStorage("appCond") var appCond = 0
    @AppStorage("appId") var appId = ""
    @AppStorage("icon") var icon = "mouse"
    @AppStorage("lockPause") var lockPause = true
    @AppStorage("noSleep") var noSleep = false
    @AppStorage("battery") var battery = 0
    @State var login = SMAppService.mainApp.status == .enabled

    var apps: [(String, String)] {
        NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
            .compactMap { a in a.bundleIdentifier.map { ($0, a.localizedName ?? $0) } }
    }

    var body: some View {
        Form {
            Section {
                HStack(spacing: 12) {
                    Image(nsImage: iconImage(icon)).frame(width: 36, height: 36)
                        .background(Color.accentColor.opacity(0.2), in: RoundedRectangle(cornerRadius: 8))
                    VStack(alignment: .leading) {
                        Text("Mouse Jiggler").font(.headline)
                        Text(app.on ? app.pauseReason.map { "Paused: \($0)" } ?? "● Active" : "Off")
                            .font(.caption).foregroundStyle(app.on && app.pauseReason == nil ? .green : .secondary)
                    }
                    Spacer()
                    Text("⌃⌘J").font(.caption.monospaced()).foregroundStyle(.secondary)
                    Toggle("", isOn: $app.on).toggleStyle(.switch).labelsHidden()
                }
            }
            Section("Movement") {
                Picker("Mode", selection: $mode) { Text("Natural").tag(0); Text("Silent").tag(1) }.pickerStyle(.segmented)
                Picker("Start Moving After", selection: $after) { Text("Immediately").tag(0); Text("1 min").tag(60); Text("5 min").tag(300); Text("10 min").tag(600) }
                Picker("Move Every", selection: $every) { Text("10 sec").tag(10); Text("30 sec").tag(30); Text("1 min").tag(60); Text("5 min").tag(300) }
                Picker("Movement Range", selection: $range) { Text("Minimal").tag(0); Text("Small").tag(1); Text("Full").tag(2) }
                Picker("Clicks", selection: $click) { Text("None").tag(0); Text("Left").tag(1); Text("Right").tag(2) }
                Picker("Scroll", selection: $scroll) { Text("None").tag(0); Text("Up").tag(1); Text("Down").tag(-1) }
                Toggle("Key Press (Shift)", isOn: $key)
            }
            Section {
                Toggle("Schedule", isOn: $sched)
                if sched {
                    Picker("From", selection: $from) { ForEach(0..<24, id: \.self) { Text(hh($0)).tag($0) } }
                    Picker("To", selection: $to) { ForEach(0..<24, id: \.self) { Text(hh($0)).tag($0) } }
                    HStack {
                        Text("Repeat"); Spacer()
                        ForEach(0..<7, id: \.self) { i in
                            Toggle(dayNames[i], isOn: Binding(get: { days & (1 << i) != 0 }, set: { _ in days ^= 1 << i })).toggleStyle(.button)
                        }
                    }
                }
            }
            Section("Deactivate") {
                Picker("At", selection: $deactAt) { Text("Off").tag(-1); ForEach(0..<24, id: \.self) { Text(hh($0)).tag($0) } }
                HStack {
                    Text("In"); Spacer()
                    ForEach([("30 min", 1800), ("1 h", 3600), ("2 h", 7200), ("4 h", 14400), ("8 h", 28800)], id: \.1) { l, v in
                        Button(l) { app.deadline = Date().addingTimeInterval(Double(v)) }
                    }
                }
                if let dl = app.deadline {
                    HStack { Text("Deactivates at \(dl, style: .time)").foregroundStyle(.secondary); Spacer(); Button("Cancel") { app.deadline = nil } }
                }
            }
            Section("Only While App") {
                Picker("Condition", selection: $appCond) { Text("Off").tag(0); Text("Is Running").tag(1); Text("In Front").tag(2); Text("Isn't In Front").tag(3) }
                if appCond != 0 {
                    Picker("App", selection: $appId) { Text("Choose…").tag(""); ForEach(apps, id: \.0) { Text($0.1).tag($0.0) } }
                }
            }
            Section("System") {
                Toggle("Launch at Login", isOn: Binding(get: { login }, set: { v in
                    let s = SMAppService.mainApp
                    if v { try? s.register() } else { try? s.unregister() }
                    login = s.status == .enabled
                }))
                Toggle("Pause When Screen Is Locked", isOn: $lockPause)
                Toggle("Prevent Sleep While Active", isOn: $noSleep)
                HStack {
                    Text("Deactivate When Battery Is Below")
                    Slider(value: Binding(get: { Double(battery) }, set: { battery = Int($0) }), in: 0...50, step: 5)
                    Text(battery == 0 ? "Off" : "\(battery)%").frame(width: 36, alignment: .trailing).foregroundStyle(.secondary)
                }
            }
            Section("Menu Bar Icon") {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 5)) {
                    ForEach(icons, id: \.self) { n in
                        Button { icon = n } label: { Image(nsImage: iconImage(n)).frame(maxWidth: .infinity).frame(height: 28) }
                            .buttonStyle(.bordered).tint(icon == n ? Color.accentColor : Color.secondary)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 480, height: 700)
        .onChange(of: icon) { app.refresh() }
        .onChange(of: noSleep) { app.refresh() }
    }
}
