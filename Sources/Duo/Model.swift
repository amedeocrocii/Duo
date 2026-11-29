import Foundation
import CoreGraphics
import Combine

enum DeviceKind: String, CaseIterable, Hashable {
    case trackpad, mouse

    var other: DeviceKind { self == .trackpad ? .mouse : .trackpad }
    var label: String { self == .trackpad ? "Trackpad" : "Mouse" }
    var symbol: String { self == .trackpad ? "rectangle.and.hand.point.up.left" : "computermouse" }
}

enum Mode: String, CaseIterable, Identifiable {
    case free, home

    var id: String { rawValue }

    var title: String {
        switch self {
        case .free: return "Free"
        case .home: return "Home screens"
        }
    }

    var detail: String {
        switch self {
        case .free: return "Mouse and trackpad each keep their own cursor, anywhere."
        case .home: return "Trackpad cursor belongs to the MacBook screen, mouse cursor to the monitor."
        }
    }

    var symbol: String {
        switch self {
        case .free: return "cursorarrow.motionlines"
        case .home: return "display.2"
        }
    }
}

/// How the cursor travels when you switch devices.
enum Motion: String, CaseIterable, Identifiable {
    case instant, quick, smooth

    var id: String { rawValue }

    var title: String {
        switch self {
        case .instant: return "Instant"
        case .quick: return "Quick"
        case .smooth: return "Smooth"
        }
    }

    /// Glide duration for a jump of the given length (points). Zero = teleport.
    func duration(for distance: CGFloat) -> TimeInterval {
        let d = Double(distance)
        switch self {
        case .instant: return 0
        case .quick: return min(0.16, max(0.09, 0.07 + d / 14000))
        case .smooth: return min(0.28, max(0.15, 0.11 + d / 8000))
        }
    }
}

/// User settings, persisted in UserDefaults.
@MainActor
final class Settings: ObservableObject {
    static let shared = Settings()

    private let defaults = UserDefaults.standard

    @Published var enabled: Bool { didSet { defaults.set(enabled, forKey: "enabled") } }
    @Published var mode: Mode { didSet { defaults.set(mode.rawValue, forKey: "mode") } }
    @Published var showGhost: Bool { didSet { defaults.set(showGhost, forKey: "showGhost") } }
    @Published var ghostOpacity: Double { didSet { defaults.set(ghostOpacity, forKey: "ghostOpacity") } }
    @Published var landingPulse: Bool { didSet { defaults.set(landingPulse, forKey: "landingPulse") } }
    @Published var switchOnTouch: Bool { didSet { defaults.set(switchOnTouch, forKey: "switchOnTouch") } }
    @Published var motion: Motion { didSet { defaults.set(motion.rawValue, forKey: "motion") } }
    /// Home screens only: neither cursor can leave its own screen.
    @Published var lockToScreen: Bool { didSet { defaults.set(lockToScreen, forKey: "lockToScreen") } }

    private init() {
        defaults.register(defaults: [
            "enabled": true,
            "mode": Mode.free.rawValue,
            "showGhost": true,
            "ghostOpacity": 0.45,
            "landingPulse": true,
            "switchOnTouch": true,
            "lockToScreen": false,
            "motion": Motion.smooth.rawValue,
        ])
        // Older builds had a separate "locked" mode: it is now Home screens + lock.
        if defaults.string(forKey: "mode") == "locked" {
            defaults.set(Mode.home.rawValue, forKey: "mode")
            defaults.set(true, forKey: "lockToScreen")
        }
        _enabled = Published(initialValue: defaults.bool(forKey: "enabled"))
        _mode = Published(initialValue: Mode(rawValue: defaults.string(forKey: "mode") ?? "") ?? .free)
        _showGhost = Published(initialValue: defaults.bool(forKey: "showGhost"))
        _ghostOpacity = Published(initialValue: defaults.double(forKey: "ghostOpacity"))
        _landingPulse = Published(initialValue: defaults.bool(forKey: "landingPulse"))
        _switchOnTouch = Published(initialValue: defaults.bool(forKey: "switchOnTouch"))
        _lockToScreen = Published(initialValue: defaults.bool(forKey: "lockToScreen"))
        _motion = Published(initialValue: Motion(rawValue: defaults.string(forKey: "motion") ?? "") ?? .smooth)
    }
}

/// Live state shown in the popover.
@MainActor
final class Status: ObservableObject {
    @Published var accessibility = false
    @Published var inputMonitoring = false
    @Published var deviceNames: [DeviceKind: String] = [:]
    @Published var owner: DeviceKind?
    @Published var homesAvailable = false
    @Published var launchAtLogin = false
}
