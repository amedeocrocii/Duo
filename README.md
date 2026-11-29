# Duo

One cursor per pointing device on a Mac. The mouse and the MacBook trackpad each keep their own cursor position: touch one and the pointer jumps to where that device left it, while the other is shown as a faded ghost.

Useful with an external monitor: leave the trackpad cursor on the laptop screen and the mouse cursor on the monitor, and stop dragging the pointer across both.

![Swift](https://img.shields.io/badge/Swift-5.9-orange) ![macOS](https://img.shields.io/badge/macOS-14%2B-black) ![IOKit](https://img.shields.io/badge/IOKit-HID-blue)

## Features

- **Free mode** (default): each device keeps its own cursor anywhere on any screen.
- **Home screens mode**: the trackpad cursor lives on the MacBook display, the mouse cursor on the external monitor.
- Instant jump on switch, with a short landing pulse so you can see where the pointer went.
- Ghost cursor marking where the inactive device is parked.
- Only the device you're touching can click, and a drag never switches devices midway.
- Menu bar popover with mode, status and permission shortcuts.

## How it works

macOS has a single system pointer and doesn't say which device moved it. Duo works around that:

1. **Device identification:** `IOHIDManager` watches every pointing device and uses HID properties (built-in flag, transport, product) to tell the internal trackpad apart from external mice.
2. **Event attribution:** a `CGEvent` tap sees every mouse event; trackpad gesture events and per-device HID input decide which device produced it.
3. **Virtual positions:** Duo stores one parked position per device. When the other device starts moving, it warps the real pointer with `CGWarpMouseCursorPosition` and draws the ghost in a click-through overlay window.
4. **Stability:** positions are committed one event late, in-flight events right after a jump are recognised by location rather than delta maths, and a short hold plus a burst limiter prevent the cursor from bouncing between devices.

## Requirements

- macOS 14 or later, Apple Silicon
- Xcode Command Line Tools (`xcode-select --install`)
- Accessibility and Input Monitoring permissions (the popover has buttons that open both settings pages)

## Build and run

```bash
git clone https://github.com/amedeocrocii/Duo.git
cd Duo
bash build.sh
```

Builds a release binary, generates the app icon, signs the bundle, installs it to `/Applications/Duo.app` and launches it.

With ad hoc signing macOS may forget the permissions after a rebuild. If Duo stops reacting, remove it from both permission lists and add it back.

## Project structure

```
Sources/Duo/
├── DuoApp.swift         app entry and menu bar item
├── Engine.swift         switching logic, event taps, cursor jumps
├── DeviceMonitor.swift  IOKit HID: trackpad vs mouse
├── Overlay.swift        ghost cursor and landing pulse
├── Screens.swift        display geometry
├── PopoverView.swift    menu bar panel
├── Permissions.swift    Accessibility and Input Monitoring checks
└── Model.swift          modes and settings
Scripts/MakeIcon.swift   draws the app icon
```

## License

MIT
