import SwiftUI

/// The strip at the top: one card per device that's plugged in (or restarting).
struct ConnectedDevicesView: View {
    @EnvironmentObject var manager: DeviceManager

    var body: some View {
        Group {
            if manager.devices.isEmpty {
                HStack(spacing: 14) {
                    Image(systemName: "cable.connector")
                        .font(.system(size: 30))
                        .foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Plug in an iPhone or iPad").font(.title3.weight(.semibold))
                        Text("One at a time or several on a USB hub. Locked and managed devices are fine - nothing is erased.")
                            .foregroundStyle(.secondary)
                        Text("Plugged in but not showing? A device that's been locked for over an hour turns off its USB "
                             + "connection until it's unlocked (USB Restricted Mode). Put it in recovery mode instead: press "
                             + "Volume Up, then Volume Down, then hold the Side button until the computer-and-cable screen "
                             + "appears (iPads with a Home button: hold Home + Top). Also check the cable carries data.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, 4)
                    }
                    Spacer()
                }
                .padding(20)
            } else {
                ScrollView(.horizontal) {
                    HStack(alignment: .top, spacing: 12) {
                        ForEach(manager.devices) { DeviceCard(device: $0) }
                    }
                    .padding(12)
                }
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

struct DeviceCard: View {
    @EnvironmentObject var manager: DeviceManager
    @EnvironmentObject var store: CheckInStore
    let device: ConnectedDevice
    @State private var confirmRecovery = false

    private var record: CheckIn? { device.checkInID.flatMap { store.record($0) } }

    private var tint: Color {
        switch device.state {
        case .done: return .green
        case .needsRecovery, .attention: return .orange
        case .inRecovery: return .blue
        default: return .secondary
        }
    }

    private var icon: String {
        let model = record?.displayModel ?? device.title
        if device.mode != .normal { return "exclamationmark.arrow.trianglehead.2.clockwise.rotate.90" }
        return model.localizedCaseInsensitiveContains("iPad") ? "ipad" : "iphone"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top) {
                Image(systemName: icon).font(.title2).frame(width: 26)
                VStack(alignment: .leading, spacing: 1) {
                    Text(record?.displayModel ?? device.title).font(.headline).lineLimit(1)
                    Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                stateBadge
            }

            Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 2) {
                field("Serial", record?.serial)
                field("IMEI", record?.imei)
                field("Phone", record?.phone)
            }

            Text(device.message)
                .font(.callout)
                .foregroundStyle(device.state == .attention || device.state == .needsRecovery ? .orange : .primary)
                .fixedSize(horizontal: false, vertical: true)

            actions
        }
        .padding(12)
        .frame(width: 310, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(tint.opacity(0.6), lineWidth: device.state == .done ? 2 : 1))
        .confirmationDialog("Read this device in recovery mode?", isPresented: $confirmRecovery) {
            Button("Restart into Recovery Mode") { manager.readViaRecovery(device.id) }
        } message: {
            Text("The device restarts into recovery mode, the app reads its serial number and IMEI, then restarts it "
                 + "normally. Nothing is erased. Takes about a minute. Leave it plugged in.\n\n"
                 + "Tip: turn on “Use recovery mode automatically” in Settings to skip this question.")
        }
    }

    private var subtitle: String {
        var parts = [device.registryID == nil ? "Restarting…" : device.mode.rawValue]
        if let r = record, !r.osVersion.isEmpty { parts.append("iOS \(r.osVersion)") }
        if let r = record, !r.deviceName.isEmpty, r.deviceName != r.displayModel { parts.append(r.deviceName) }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder private var stateBadge: some View {
        if device.state.busy {
            ProgressView().controlSize(.small)
        } else {
            switch device.state {
            case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).font(.title2)
            case .inRecovery: Image(systemName: "arrow.clockwise.circle.fill").foregroundStyle(.blue).font(.title2)
            default: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).font(.title2)
            }
        }
    }

    @ViewBuilder private func field(_ label: String, _ value: String?) -> some View {
        GridRow {
            Text(label).foregroundStyle(.secondary).gridColumnAlignment(.trailing)
            if let v = value, !v.isEmpty {
                Text(v).font(.body.monospaced()).textSelection(.enabled)
            } else {
                Text("—").foregroundStyle(.tertiary)
            }
        }
        .font(.callout)
    }

    @ViewBuilder private var actions: some View {
        HStack {
            switch device.state {
            case .needsRecovery:
                Button("Read via Recovery Mode") {
                    if Pref.bool(Pref.autoRecovery) { manager.readViaRecovery(device.id) } else { confirmRecovery = true }
                }
                .buttonStyle(.borderedProminent)
                Button("Read Again") { manager.retry(device.id) }
                    .help("After unlocking the device and tapping Trust")
            case .inRecovery:
                Button("Restart Normally") { manager.restartNormally(device.id) }.buttonStyle(.borderedProminent)
            case .attention:
                if device.registryID == nil {
                    Button("Dismiss") { manager.dismiss(device.id) }
                } else if device.mode == .recovery {
                    Button("Restart Normally") { manager.restartNormally(device.id) }.buttonStyle(.borderedProminent)
                } else if device.mode == .normal {
                    Button("Try Again") { manager.retry(device.id) }
                    if let r = record, !r.isComplete, !device.weStartedRecovery {
                        Button("Read via Recovery Mode") { confirmRecovery = true }
                    }
                }
            default:
                EmptyView()
            }
        }
        .controlSize(.small)
    }
}
