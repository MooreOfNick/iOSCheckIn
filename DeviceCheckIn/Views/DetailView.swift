import SwiftUI

/// Everything about one check-in. Identifiers can be corrected by hand.
struct DetailView: View {
    @EnvironmentObject var store: CheckInStore
    @EnvironmentObject var manager: DeviceManager
    let recordID: UUID
    var onDelete: () -> Void
    @State private var lookingUp = false

    private var r: CheckIn { store.record(recordID) ?? CheckIn() }

    private func binding(_ kp: WritableKeyPath<CheckIn, String>) -> Binding<String> {
        Binding(get: { store.record(recordID)?[keyPath: kp] ?? "" },
                set: { v in store.update(recordID) { $0[keyPath: kp] = v } })
    }

    private func bool(_ kp: WritableKeyPath<CheckIn, Bool>) -> Binding<Bool> {
        Binding(get: { store.record(recordID)?[keyPath: kp] ?? false },
                set: { v in store.update(recordID) { $0[keyPath: kp] = v } })
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(r.displayModel).font(.title2.weight(.semibold))
                    Text("Checked in \(r.checkedInAt.formatted(date: .abbreviated, time: .shortened))")
                        .foregroundStyle(.secondary)
                    if !r.sources.isEmpty {
                        Text("From: " + r.sources.joined(separator: ", ")).font(.caption).foregroundStyle(.secondary)
                    }
                    if !r.isComplete {
                        Label("Missing " + r.missing.joined(separator: " and "), systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                    }
                }

                section("Removal") {
                    Toggle("Carrier line cancelled", isOn: bool(\.carrierDone))
                    Toggle("Removed from Jamf", isOn: bool(\.jamfDone))
                    Toggle("Released from Apple Business Manager", isOn: bool(\.abmDone))
                }

                section("Identifiers") {
                    editable("Serial", \.serial)
                    editable("IMEI", \.imei)
                    editable("IMEI 2", \.imei2)
                    editable("Phone", \.phone)
                    editable("Phone 2", \.phone2)
                    editable("ICCID", \.iccid)
                    editable("ICCID 2", \.iccid2)
                }

                section("Device") {
                    info("Model ID", r.productType)
                    info("Name", r.deviceName)
                    info("iOS", r.osVersion)
                    info("UDID", r.udid)
                    info("ECID", r.ecid.isEmpty ? "" : "0x" + r.ecid)
                    info("Supervised", r.supervised.map { $0 ? "Yes" : "No" } ?? "")
                    info("Activation Lock", r.activationLock)
                    info("Assigned user", r.assignedUser)
                    info("Jamf ID", r.jamfID)
                }

                section("Notes") {
                    TextEditor(text: binding(\.notes))
                        .font(.body)
                        .frame(minHeight: 70)
                        .scrollContentBackground(.hidden)
                        .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                }

                HStack {
                    Button {
                        lookingUp = true
                        manager.lookupJamf(recordID) { lookingUp = false }
                    } label: {
                        Label("Look Up in Jamf", systemImage: "magnifyingglass")
                    }
                    .disabled(lookingUp || (r.udid.isEmpty && r.serial.isEmpty))
                    .help("Read-only. Fills in blanks such as the phone number and assigned user.")
                    if lookingUp { ProgressView().controlSize(.small) }
                    Spacer()
                    Button("Delete…", role: .destructive, action: onDelete)
                }
            }
            .padding(16)
        }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.headline)
            VStack(alignment: .leading, spacing: 6) { content() }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
        }
    }

    private func editable(_ label: String, _ kp: WritableKeyPath<CheckIn, String>) -> some View {
        HStack {
            Text(label).foregroundStyle(.secondary).frame(width: 52, alignment: .leading)
            TextField(label, text: binding(kp)).labelsHidden().textFieldStyle(.roundedBorder).font(.body.monospaced())
            copyButton(store.record(recordID)?[keyPath: kp] ?? "")
        }
    }

    @ViewBuilder private func info(_ label: String, _ value: String) -> some View {
        if !value.isEmpty {
            HStack(alignment: .firstTextBaseline) {
                Text(label).foregroundStyle(.secondary).frame(width: 104, alignment: .leading)
                Text(value).textSelection(.enabled).lineLimit(2)
                Spacer(minLength: 4)
                copyButton(value)
            }
        }
    }

    private func copyButton(_ value: String) -> some View {
        Button {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(value, forType: .string)
        } label: { Image(systemName: "doc.on.doc") }
        .buttonStyle(.borderless)
        .disabled(value.isEmpty)
        .help("Copy")
    }
}
