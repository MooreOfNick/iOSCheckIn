import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    #if DEBUG
    @State private var tab = ProcessInfo.processInfo.environment["DEVICECHECKIN_SETTINGS_TAB"] ?? "general"   // debug screenshots
    #else
    @State private var tab = "general"
    #endif

    var body: some View {
        TabView(selection: $tab) {
            GeneralSettings().tabItem { Label("General", systemImage: "gearshape") }.tag("general")
            JamfSettingsView().tabItem { Label("Jamf Pro", systemImage: "server.rack") }.tag("jamf")
            ABMSettingsView().tabItem { Label("Apple Business Manager", systemImage: "building.2") }.tag("abm")
        }
        .frame(width: 600, height: 600)
    }
}

/// Lets the device manager know credentials changed (so it rebuilds its clients).
private func bumpRevision() {
    UserDefaults.standard.set(UUID().uuidString, forKey: "integrations.revision")
}

private func note(_ text: String) -> some View {
    Text(text).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
}

// MARK: - General (USB)

struct GeneralSettings: View {
    @EnvironmentObject var store: CheckInStore
    @AppStorage(Pref.autoRecovery) private var autoRecovery = false
    @AppStorage(Pref.useConfigurator) private var useConfigurator = true
    @AppStorage(Pref.supervisionCert) private var cert = ""
    @AppStorage(Pref.supervisionKey) private var key = ""
    @AppStorage(Pref.sounds) private var sounds = true

    var body: some View {
        Form {
            Section("Locked devices") {
                Toggle("Use recovery mode automatically", isOn: $autoRecovery)
                note("When a locked device won't give its serial or IMEI, restart it into recovery mode, read them, and "
                     + "restart it normally - without asking first. Nothing is erased.")
            }

            Section("Apple Configurator") {
                Toggle("Ask the device through Apple Configurator", isOn: $useConfigurator)
                note(Configurator.isInstalled
                     ? "Gets the phone number and ICCID too, when the device is unlocked and trusts this Mac, or when the supervision identity below is set."
                     : "Apple Configurator isn't installed (free on the Mac App Store). Without it the app still reads devices, just with fewer details.")
                fileRow("Supervision certificate", $cert)
                fileRow("Supervision private key", $key)
                note("Optional. DER files exported from your organization's supervision identity. "
                     + "The key can manage every device it supervises - keep it only on this Mac.")
            }

            Section("General") {
                Toggle("Play sounds", isOn: $sounds)
                LabeledContent("Check-ins saved in") {
                    HStack {
                        Text(store.folder.path).font(.caption).textSelection(.enabled).lineLimit(1).truncationMode(.middle)
                        Button("Show") { NSWorkspace.shared.activateFileViewerSelecting([store.folder]) }
                    }
                }
                LabeledContent("Activity log") { Button("Open") { NSWorkspace.shared.open(ActivityLog.url) } }
            }
        }
        .formStyle(.grouped)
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
                if !value.wrappedValue.isEmpty { Button("Clear") { value.wrappedValue = "" } }
            }
        }
    }
}

// MARK: - Jamf Pro

struct JamfSettingsView: View {
    @AppStorage(JamfSettings.enabledKey) private var enabled = false
    @AppStorage(JamfSettings.urlKey) private var url = ""
    @AppStorage(JamfSettings.authKey) private var authRaw = JamfAuthMode.apiClient.rawValue
    @AppStorage(JamfSettings.clientIDKey) private var clientID = ""
    @AppStorage(JamfSettings.usernameKey) private var username = ""
    @State private var secret = ""
    @State private var hasSecret = Keychain.has(JamfSettings.secretAccount)
    @State private var status: (ok: Bool, text: String)?
    @State private var testing = false

    private var auth: JamfAuthMode { JamfAuthMode(rawValue: authRaw) ?? .apiClient }
    private var secretLabel: String { auth == .apiClient ? "Client secret" : "Password" }

    var body: some View {
        Form {
            Section {
                Toggle("Look devices up in Jamf Pro", isOn: $enabled)
                if enabled && (url.isEmpty || (auth == .apiClient ? clientID : username).isEmpty || !hasSecret) {
                    Label("Not set up yet - fill in the fields below and click Save.", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
                note("Optional and read-only. When on, each checked-in device is looked up by UDID or serial to fill in "
                     + "what the device can't tell (phone number, assigned user, Activation Lock), and to show whether "
                     + "it's still in Jamf. Off = the app only reads devices over USB.")
            }

            Section("Server") {
                TextField("Jamf Pro URL", text: $url, prompt: Text("https://yourcompany.jamfcloud.com"))
                Picker("Sign in with", selection: $authRaw) {
                    ForEach(JamfAuthMode.allCases) { Text($0.label).tag($0.rawValue) }
                }
                if auth == .apiClient {
                    TextField("Client ID", text: $clientID)
                } else {
                    TextField("Username", text: $username)
                }
                SecureField(secretLabel, text: $secret, prompt: Text(hasSecret ? "Saved in Keychain - type to replace" : ""))
                note(auth == .apiClient
                     ? "In Jamf Pro: Settings > System > API roles and clients. Create a role with only \"Read Mobile Devices\", "
                       + "then an API client using that role, and copy its client ID and secret."
                     : "A Jamf Pro account that can read mobile devices. An API client with a read-only role is safer.")
            }

            Section {
                HStack {
                    Button("Save") { save() }.disabled(secret.isEmpty && !hasSecret)
                    Button("Test Connection") { test() }.disabled(testing || url.isEmpty)
                    if testing { ProgressView().controlSize(.small) }
                    Spacer()
                    Button("Remove Credentials", role: .destructive) {
                        Keychain.delete(JamfSettings.secretAccount)
                        hasSecret = false; secret = ""; enabled = false
                        bumpRevision()
                        status = (true, "Removed from the Keychain.")
                    }
                    .disabled(!hasSecret)
                }
                if let status {
                    Label(status.text, systemImage: status.ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(status.ok ? .green : .orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
                note("The \(secretLabel.lowercased()) is stored in your login keychain (item \"Device Check-In (\(JamfSettings.secretAccount))\"), never in a file.")
            }
        }
        .formStyle(.grouped)
    }

    private func save() {
        url = Jamf.normalize(url)
        if !secret.isEmpty {
            guard Keychain.set(JamfSettings.secretAccount, secret) else { status = (false, "Couldn't save to the Keychain."); return }
            hasSecret = true
            secret = ""
        }
        bumpRevision()
        status = (true, "Saved.")
    }

    private func test() {
        let s = secret.isEmpty ? Keychain.get(JamfSettings.secretAccount) ?? "" : secret
        guard !s.isEmpty else { status = (false, "Enter the \(secretLabel.lowercased()) first."); return }
        let creds: Jamf.Credentials = auth == .apiClient ? .apiClient(id: clientID, secret: s) : .account(user: username, password: s)
        let client = Jamf(url: url, credentials: creds)
        testing = true
        status = nil
        DispatchQueue.global().async {
            let r = client.testConnection()
            DispatchQueue.main.async {
                testing = false
                switch r {
                case .success(let msg): status = (true, msg + (secret.isEmpty ? "" : " Click Save to keep these settings."))
                case .failure(let e): status = (false, e.localizedDescription)
                }
            }
        }
    }
}

// MARK: - Apple Business Manager

struct ABMSettingsView: View {
    @AppStorage(ABMSettings.enabledKey) private var enabled = false
    @AppStorage(ABMSettings.clientIDKey) private var clientID = ""
    @AppStorage(ABMSettings.keyIDKey) private var keyID = ""
    @State private var hasKey = Keychain.has(ABMSettings.privateKeyAccount)
    @State private var pendingKey: String?      // chosen but not saved yet
    @State private var status: (ok: Bool, text: String)?
    @State private var testing = false

    var body: some View {
        Form {
            Section {
                Toggle("Look devices up in Apple Business Manager", isOn: $enabled)
                if enabled && (clientID.isEmpty || keyID.isEmpty || !hasKey) {
                    Label("Not set up yet - fill in the fields below and click Save.", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
                note("Optional and read-only. When on, each device is looked up by serial number to fill in its IMEI "
                     + "(newer devices don't show it in recovery mode) and model, and to show whether it's still in ABM "
                     + "and which MDM server it's assigned to.")
            }

            Section("API account") {
                TextField("Client ID", text: $clientID, prompt: Text("BUSINESSAPI.…"))
                TextField("Key ID", text: $keyID)
                LabeledContent("Private key") {
                    HStack {
                        Text(pendingKey != nil ? "Chosen - click Save" : hasKey ? "Saved in Keychain" : "Not set")
                            .foregroundStyle(hasKey || pendingKey != nil ? .primary : .secondary)
                        Button("Choose .pem File…") { chooseKey() }
                    }
                }
                note("In Apple Business Manager: your name > Preferences > API. Create an API account, download its private "
                     + "key (.pem), and copy the Client ID and Key ID. The key is copied into your login keychain, so you can "
                     + "delete the downloaded file afterwards.")
            }

            Section {
                HStack {
                    Button("Save") { save() }.disabled(pendingKey == nil && !hasKey)
                    Button("Test Connection") { test() }.disabled(testing || clientID.isEmpty || keyID.isEmpty)
                    if testing { ProgressView().controlSize(.small) }
                    Spacer()
                    Button("Remove Key", role: .destructive) {
                        Keychain.delete(ABMSettings.privateKeyAccount)
                        hasKey = false; pendingKey = nil; enabled = false
                        bumpRevision()
                        status = (true, "Removed from the Keychain.")
                    }
                    .disabled(!hasKey)
                }
                if let status {
                    Label(status.text, systemImage: status.ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(status.ok ? .green : .orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .formStyle(.grouped)
    }

    private func chooseKey() {
        let p = NSOpenPanel()
        p.canChooseFiles = true
        p.canChooseDirectories = false
        p.allowedContentTypes = [UTType(filenameExtension: "pem") ?? .data, .data]
        guard p.runModal() == .OK, let u = p.url else { return }
        guard let pem = try? String(contentsOf: u, encoding: .utf8) else { status = (false, "Couldn't read that file."); return }
        do {
            _ = try ABM(clientID: "x", keyID: "x", privateKeyPEM: pem)   // validates the key
            pendingKey = pem
            status = (true, "Key looks right. Click Save to store it in the Keychain.")
        } catch {
            status = (false, error.localizedDescription)
        }
    }

    private func save() {
        clientID = clientID.trimmingCharacters(in: .whitespacesAndNewlines)
        keyID = keyID.trimmingCharacters(in: .whitespacesAndNewlines)
        if let pem = pendingKey {
            guard Keychain.set(ABMSettings.privateKeyAccount, pem) else { status = (false, "Couldn't save to the Keychain."); return }
            hasKey = true
            pendingKey = nil
        }
        bumpRevision()
        status = (true, "Saved.")
    }

    private func test() {
        guard let pem = pendingKey ?? Keychain.get(ABMSettings.privateKeyAccount) else {
            status = (false, "Choose the private key (.pem) first."); return
        }
        let client: ABM
        do { client = try ABM(clientID: clientID, keyID: keyID, privateKeyPEM: pem) }
        catch { status = (false, error.localizedDescription); return }
        testing = true
        status = nil
        DispatchQueue.global().async {
            let r = client.testConnection()
            DispatchQueue.main.async {
                testing = false
                switch r {
                case .success(let msg): status = (true, msg)
                case .failure(let e): status = (false, e.localizedDescription)
                }
            }
        }
    }
}
