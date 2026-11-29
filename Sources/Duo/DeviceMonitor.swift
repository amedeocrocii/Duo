import Foundation
import IOKit
import IOKit.hid

/// Watches every pointing device through IOKit HID so we know *which* device just moved.
/// The system cursor events don't say where they came from; this does.
@MainActor
final class DeviceMonitor {
    private struct Entry {
        let kind: DeviceKind
        let name: String
    }

    private var manager: IOHIDManager?
    private var devices: [ObjectIdentifier: Entry] = [:]

    private(set) var lastActivity: [DeviceKind: TimeInterval] = [:]
    private(set) var deliveredInput: Set<DeviceKind> = []
    private(set) var isOpen = false

    var onDevicesChanged: (() -> Void)?

    // HID usage numbers
    private let pageGenericDesktop = 0x01
    private let pageButton = 0x09
    private let usageX = 0x30, usageY = 0x31, usageWheel = 0x38

    func start() {
        guard manager == nil else { return }
        let m = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(0))
        let matching: [[String: Int]] = [
            ["DeviceUsagePage": 0x01, "DeviceUsage": 0x02], // mouse
            ["DeviceUsagePage": 0x01, "DeviceUsage": 0x01], // pointer
        ]
        IOHIDManagerSetDeviceMatchingMultiple(m, matching as CFArray)

        let ctx = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterDeviceMatchingCallback(m, hidDeviceAdded, ctx)
        IOHIDManagerRegisterDeviceRemovalCallback(m, hidDeviceRemoved, ctx)
        IOHIDManagerRegisterInputValueCallback(m, hidInputValue, ctx)
        IOHIDManagerScheduleWithRunLoop(m, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)

        isOpen = IOHIDManagerOpen(m, IOOptionBits(0)) == 0
        manager = m
    }

    func stop() {
        guard let m = manager else { return }
        IOHIDManagerUnscheduleFromRunLoop(m, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        IOHIDManagerClose(m, IOOptionBits(0))
        manager = nil
        devices.removeAll()
        isOpen = false
    }

    func restart() {
        stop()
        start()
        onDevicesChanged?()
    }

    func has(_ kind: DeviceKind) -> Bool {
        devices.values.contains { $0.kind == kind }
    }

    func name(of kind: DeviceKind) -> String? {
        devices.values.filter { $0.kind == kind }.map(\.name).sorted().first
    }

    // MARK: Callbacks (called on the main run loop)

    fileprivate func added(_ device: IOHIDDevice) {
        let name = (IOHIDDeviceGetProperty(device, "Product" as CFString) as? String) ?? "Pointing device"
        let transport = (IOHIDDeviceGetProperty(device, "Transport" as CFString) as? String) ?? ""
        // Virtual devices (drivers, remapping tools) would only echo real input.
        if transport.caseInsensitiveCompare("Virtual") == .orderedSame || name.localizedCaseInsensitiveContains("virtual") {
            Log.write("device ignored (virtual): \(name)")
            return
        }
        let kind = Self.classify(device, name: name, transport: transport)
        let builtIn = (IOHIDDeviceGetProperty(device, "Built-In" as CFString) as? NSNumber)?.boolValue ?? false
        Log.write("device + \(name) | transport=\(transport.isEmpty ? "?" : transport) builtIn=\(builtIn) -> \(kind.rawValue)")
        devices[ObjectIdentifier(device)] = Entry(kind: kind, name: name)
        onDevicesChanged?()
    }

    fileprivate func removed(_ device: IOHIDDevice) {
        if devices.removeValue(forKey: ObjectIdentifier(device)) != nil {
            onDevicesChanged?()
        }
    }

    fileprivate func input(_ value: IOHIDValue) {
        let element = IOHIDValueGetElement(value)
        let device = IOHIDElementGetDevice(element)
        guard let entry = devices[ObjectIdentifier(device)] else { return }

        let page = Int(IOHIDElementGetUsagePage(element))
        let usage = Int(IOHIDElementGetUsage(element))
        let v = IOHIDValueGetIntegerValue(value)

        let relevant: Bool
        if page == pageGenericDesktop && (usage == usageX || usage == usageY || usage == usageWheel) {
            relevant = v != 0
        } else if page == pageButton {
            relevant = true
        } else {
            relevant = false
        }
        guard relevant else { return }

        lastActivity[entry.kind] = ProcessInfo.processInfo.systemUptime
        if !deliveredInput.contains(entry.kind) {
            Log.write("first input from \(entry.name) as \(entry.kind.rawValue)")
        }
        deliveredInput.insert(entry.kind)
    }

    /// Only devices on an external bus (USB, Bluetooth) count as "mouse". Anything built in
    /// or on an internal bus (SPI, FIFO, AID, I2C, unknown) is the MacBook's own trackpad.
    /// Erring this way matters: a trackpad mistaken for a mouse makes the cursor jump around.
    private static func classify(_ device: IOHIDDevice, name: String, transport: String) -> DeviceKind {
        if let builtIn = IOHIDDeviceGetProperty(device, "Built-In" as CFString) as? NSNumber, builtIn.boolValue {
            return .trackpad
        }
        let t = transport.lowercased()
        if t.contains("usb") || t.contains("bluetooth") || t == "bt" || t.contains("ble") {
            return .mouse
        }
        return .trackpad
    }
}

// MARK: - C callbacks

private func hidDeviceAdded(_ ctx: UnsafeMutableRawPointer?, _ result: IOReturn, _ sender: UnsafeMutableRawPointer?, _ device: IOHIDDevice) {
    guard let ctx else { return }
    let monitor = Unmanaged<DeviceMonitor>.fromOpaque(ctx).takeUnretainedValue()
    MainActor.assumeIsolated { monitor.added(device) }
}

private func hidDeviceRemoved(_ ctx: UnsafeMutableRawPointer?, _ result: IOReturn, _ sender: UnsafeMutableRawPointer?, _ device: IOHIDDevice) {
    guard let ctx else { return }
    let monitor = Unmanaged<DeviceMonitor>.fromOpaque(ctx).takeUnretainedValue()
    MainActor.assumeIsolated { monitor.removed(device) }
}

private func hidInputValue(_ ctx: UnsafeMutableRawPointer?, _ result: IOReturn, _ sender: UnsafeMutableRawPointer?, _ value: IOHIDValue) {
    guard let ctx else { return }
    let monitor = Unmanaged<DeviceMonitor>.fromOpaque(ctx).takeUnretainedValue()
    MainActor.assumeIsolated { monitor.input(value) }
}
