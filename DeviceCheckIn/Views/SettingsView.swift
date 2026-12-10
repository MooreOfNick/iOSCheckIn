import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @EnvironmentObject var store: CheckInStore
    @AppStorage(Pref.autoRecovery) private var autoRecovery = false
    @AppStorage(Pref.useConfigurator) private var useConfigurator = true
    @AppStorage(Pref.supervisionCert) private var cert = ""
    @AppStorage(Pref.supervisionKey) private var key = ""
    @AppStorage(Pref.useJamf) private var useJamf = false
    @AppStorage(Pref.sounds) private var sounds = true

    var body: some View {
        Form {
            Section("Locked devices") {
                Toggle("Use recovery mode automatically", isOn: $autoRecovery)
                Text("When a locked device won't give its serial or IMEI, restart it into recovery mode, read them, and "
                     + "restart it normally - without asking first. Nothing is erased. Handy when checking in a stack of devices on a hub.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Apple Configurator") {
                Toggle("Ask the device through Apple Configurator", isOn: $useConfigurator)
                Text(Configurator.isInstalled
                     ? "Gets the phone number and ICCID too, when the device trusts this Mac or when the supervision identity below is set."
                     : "Apple Configurator isn't installed in /Applications.")
                    .font(.caption).foregroundStyle(.secondary)
                fileRow("Supervision certificate", $cert)
                fileRow("Supervision private key", $key)
                Text("Optional. The DER files exported from your Jamf supervision identity (see the README). "
                     + "The key can manage every device it supervises - keep it only on this Mac.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Jamf Pro (optional)") {
                Toggle("Fill in missing details from Jamf", isOn: $useJamf)
                Text("Read-only lookup by UDID or serial, using the Jamf login in your keychain. Fills blanks only "
                     + "(phone number, assigned user); the device's own values always win. Off = the app only uses the device itself.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("General") {
                Toggle("Play sounds", isOn: $sounds)
                LabeledContent("Saved in") {
                    HStack {
                        Text(store.folder.path).font(.caption).textSelection(.enabled).lineLimit(1).truncationMode(.middle)
                        Button("Show") { NSWorkspace.shared.activateFileViewerSelecting([store.folder]) }
                    }
                }
                LabeledContent("Activity log") {
                    Button("Open") { NSWorkspace.shared.open(ActivityLog.url) }
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 560, height: 620)
    }

    private func fileRow(_ label: String, _ value: Binding<String>) -> some View {
        LabeledContent(label) {
            HStack {
                Text(value.wrappedValue.isEmpty ? "Not set" : (value.wrappedValue as NSString).lastPathComponent)
                    .foregroundStyle(value.wrappedValue.isEmpty ? .secondary : .primary)
                Button("Choose…") {
                    let p = NSOpenPanel()
                    p.canChooseFiles = true
                    p.canChooseDirectories = false
                    if p.runModal() == .OK, let u = p.url { value.wrappedValue = u.path }
                }
                if !value.wrappedValue.isEmpty {
                    Button("Clear") { value.wrappedValue = "" }
                }
            }
        }
    }
}
