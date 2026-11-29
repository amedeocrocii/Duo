import SwiftUI

struct PopoverView: View {
    @ObservedObject var settings: Settings
    @ObservedObject var status: Status

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            header

            if !status.accessibility || !status.inputMonitoring {
                permissionsCard
            }

            section("Mode") {
                VStack(spacing: 6) {
                    ForEach(Mode.allCases) { modeCard($0) }
                    if status.homesAvailable {
                        lockRow
                            .disabled(settings.mode != .home)
                            .opacity(settings.mode == .home ? 1 : 0.45)
                    }
                }
            }

            section("Switching") {
                VStack(spacing: 9) {
                    toggleRow("Jump as soon as a finger touches the trackpad", isOn: $settings.switchOnTouch)
                    toggleRow("Pulse where the cursor lands", isOn: $settings.landingPulse)
                }
            }

            section("Ghost cursor") {
                VStack(spacing: 9) {
                    toggleRow("Show where the other cursor is parked", isOn: $settings.showGhost)
                    Group {
                        HStack(spacing: 10) {
                            Text("Opacity")
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                            Slider(value: $settings.ghostOpacity, in: 0.15...0.9)
                                .controlSize(.small)
                            Text("\(Int((settings.ghostOpacity * 100).rounded()))%")
                                .font(.system(size: 11, weight: .medium))
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                                .frame(width: 34, alignment: .trailing)
                        }
                        .disabled(!settings.showGhost)
                        .opacity(settings.showGhost ? 1 : 0.45)
                    }
                }
            }

            section("Devices") {
                VStack(spacing: 6) {
                    ForEach(DeviceKind.allCases, id: \.self) { deviceRow($0) }
                }
            }

            Divider()

            HStack {
                Toggle("Open at login", isOn: Binding(
                    get: { status.launchAtLogin },
                    set: { newValue in
                        LoginItem.set(newValue)
                        status.launchAtLogin = LoginItem.isEnabled
                    }
                ))
                .toggleStyle(.checkbox)
                .font(.system(size: 12))
                Spacer()
                Button("Quit Duo") {
                    NSApp.terminate(nil)
                }
                    .buttonStyle(.borderless)
                    .font(.system(size: 12))
            }
        }
        .padding(16)
        .frame(width: 340)
    }

    // MARK: Pieces

    private var header: some View {
        HStack(spacing: 11) {
            ZStack {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(LinearGradient(
                        colors: [Color(red: 0.36, green: 0.46, blue: 1.0), Color(red: 0.56, green: 0.27, blue: 0.95)],
                        startPoint: .topLeading, endPoint: .bottomTrailing))
                Image(systemName: "cursorarrow.rays")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .frame(width: 34, height: 34)
            .opacity(settings.enabled ? 1 : 0.45)

            VStack(alignment: .leading, spacing: 1) {
                Text("Duo").font(.system(size: 15, weight: .semibold))
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Toggle("", isOn: $settings.enabled)
                .toggleStyle(.switch)
                .labelsHidden()
                .controlSize(.small)
        }
    }

    private var subtitle: String {
        guard settings.enabled else { return "Paused" }
        if let owner = status.owner { return "\(owner.label) is driving" }
        return "One cursor per device"
    }

    private var permissionsCard: some View {
        VStack(alignment: .leading, spacing: 9) {
            Label("Duo needs two permissions", systemImage: "exclamationmark.shield.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.orange)
            permissionRow("Accessibility", "Moves the cursor between devices", granted: status.accessibility) {
                Permissions.openAccessibilitySettings()
            }
            permissionRow("Input Monitoring", "Tells the trackpad and the mouse apart", granted: status.inputMonitoring) {
                Permissions.openInputMonitoringSettings()
            }
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.orange.opacity(0.1)))
    }

    private func permissionRow(_ title: String, _ detail: String, granted: Bool, open: @escaping () -> Void) -> some View {
        HStack(spacing: 9) {
            Image(systemName: granted ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(granted ? Color.green : Color.secondary)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 12, weight: .medium))
                Text(detail).font(.system(size: 10.5)).foregroundStyle(.secondary)
            }
            Spacer()
            if !granted {
                Button("Open", action: open)
                    .controlSize(.small)
            }
        }
    }

    private func modeCard(_ mode: Mode) -> some View {
        let selected = settings.mode == mode
        let unavailable = mode != .free && !status.homesAvailable
        return Button {
            settings.mode = mode
        } label: {
            HStack(spacing: 10) {
                Image(systemName: mode.symbol)
                    .font(.system(size: 14, weight: .medium))
                    .frame(width: 22)
                    .foregroundStyle(selected ? Color.accentColor : Color.secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(mode.title).font(.system(size: 12.5, weight: .semibold))
                    Text(unavailable ? "Needs the MacBook screen plus an external display." : mode.detail)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                if selected {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(Color.accentColor)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(selected ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.045))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(selected ? Color.accentColor.opacity(0.55) : Color.clear, lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(unavailable && !selected ? 0.6 : 1)
    }

    private var lockRow: some View {
        HStack(spacing: 10) {
            Image(systemName: settings.lockToScreen ? "lock.fill" : "lock.open")
                .font(.system(size: 12, weight: .medium))
                .frame(width: 22)
                .foregroundStyle(settings.lockToScreen ? Color.accentColor : Color.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text("Keep each cursor on its own screen")
                    .font(.system(size: 12, weight: .medium))
                Text(settings.lockToScreen
                     ? "The mouse can't reach the MacBook screen, the trackpad can't reach the monitor."
                     : "Off: cursors can still wander across, they just start from home.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Toggle("", isOn: $settings.lockToScreen)
                .toggleStyle(.switch)
                .labelsHidden()
                .controlSize(.mini)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.primary.opacity(0.045)))
        .padding(.leading, 16)
    }

    private func deviceRow(_ kind: DeviceKind) -> some View {
        HStack(spacing: 10) {
            Image(systemName: kind.symbol)
                .font(.system(size: 13))
                .frame(width: 22)
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 1) {
                Text(kind.label).font(.system(size: 12.5, weight: .semibold))
                Text(deviceDetail(kind))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            Spacer()
            if status.owner == kind && settings.enabled {
                Text("Active")
                    .font(.system(size: 10.5, weight: .semibold))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(Color.green.opacity(0.18)))
                    .foregroundStyle(.green)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.primary.opacity(0.045)))
    }

    private func deviceDetail(_ kind: DeviceKind) -> String {
        if let name = status.deviceNames[kind] { return name }
        if !status.inputMonitoring { return "Waiting for Input Monitoring" }
        return kind == .mouse ? "No mouse connected" : "Built-in trackpad"
    }

    private func toggleRow(_ title: String, isOn: Binding<Bool>) -> some View {
        HStack {
            Text(title).font(.system(size: 12))
            Spacer()
            Toggle("", isOn: isOn)
                .toggleStyle(.switch)
                .labelsHidden()
                .controlSize(.mini)
        }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title.uppercased())
                .font(.system(size: 10, weight: .semibold))
                .tracking(0.6)
                .foregroundStyle(.secondary)
            content()
        }
    }
}
