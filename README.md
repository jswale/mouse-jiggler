# Mouse Jiggler

A tiny macOS menu bar app that keeps your Mac awake and your status "active" by moving the mouse when you are idle. Two Swift files, no dependencies, no Xcode project.

## Features

- **Two modes**: *Natural* glides the cursor along an eased path; *Silent* jumps and returns the cursor instantly.
- **Timing**: start after 0 s / 1 / 5 / 10 min of inactivity, then move every 10 s / 30 s / 1 / 5 min. Any real input restarts the countdown, shown next to the menu bar icon.
- **Range**: minimal, small or full screen (stays on the current display).
- **Extra actions** after each move: left or right click, scroll up or down, Shift key press.
- **Schedule**: only run between two hours on chosen weekdays (overnight windows supported).
- **Auto-deactivate** at a given hour, or in 30 min / 1 h / 2 h / 4 h / 8 h.
- **App condition**: only while an app is running, in front, or not in front.
- **System**: launch at login, pause when the screen is locked, prevent display sleep while active, stop when the battery drops below a threshold (only on battery power).
- **Global hotkey** `⌃⌘J` to toggle, and a choice of 16 menu bar icons.

## Requirements

- macOS 14 or later
- Xcode Command Line Tools (`xcode-select --install`) for `swiftc`

## Download

Grab `Jiggler.zip` from the [latest release](https://github.com/jswale/mouse-jiggler/releases/latest), unzip it and move `Jiggler.app` to `/Applications`.

The app is not notarized by Apple, so macOS blocks the first launch. Right-click the app and choose **Open**, or run `xattr -dr com.apple.quarantine /Applications/Jiggler.app`.

## Build and install

```sh
./build.sh
cp -r Jiggler.app /Applications
open /Applications/Jiggler.app
```

`build.sh` compiles the Swift files into a universal binary (Apple Silicon + Intel), turns `mouse.svg` into the app icon, writes `Info.plist` and code-signs the bundle.

### Accessibility permission

macOS drops synthetic mouse events unless the app is allowed in **System Settings > Privacy & Security > Accessibility**. The app asks on first launch and shows "Paused (Accessibility not granted)" until it is enabled.

With ad-hoc signing, macOS sees every rebuild as a new app and the permission must be granted again. To avoid that, create a self-signed code-signing certificate named **`Jiggler Dev`** in Keychain Access (*Certificate Assistant > Create a Certificate…*, type *Code Signing*); `build.sh` uses it automatically when present.

## Files

| File | Purpose |
|------|---------|
| `main.swift` | Menu bar item, hotkey, pause rules, idle detection and mouse movement |
| `Settings.swift` | SwiftUI settings window and icon list |
| `build.sh` | Builds and signs `Jiggler.app` |
| `mouse.svg` | App and menu bar icon ([SVG Repo](https://www.svgrepo.com/svg/345009/mouse)) |

Settings are stored in `UserDefaults` under the bundle id `local.jiggler`.
