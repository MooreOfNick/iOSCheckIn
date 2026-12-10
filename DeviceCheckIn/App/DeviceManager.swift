import AppKit
import Foundation

enum Pref {
    static let autoRecovery = "autoRecovery"
    static let useConfigurator = "useConfigurator"
    static let supervisionCert = "supervisionCert"
    static let supervisionKey = "supervisionKey"
    static let sounds = "sounds"

    static func register() {
        UserDefaults.standard.register(defaults: [autoRecovery: false, useConfigurator: true, sounds: true])
    }
    static func bool(_ k: String) -> Bool { UserDefaults.standard.bool(forKey: k) }
    static func string(_ k: String) -> String { UserDefaults.standard.string(forKey: k) ?? "" }
}

/// Plain-text log of everything the app saw and did, for troubleshooting.
enum ActivityLog {
    static let url: URL = {
        if let f = ProcessInfo.processInfo.environment["DEVICECHECKIN_FOLDER"] {   // test runs keep their own log
            return URL(fileURLWithPath: f).appendingPathComponent("activity.log")
        }
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Device Check-In/activity.log")
    }()
    private static let queue = DispatchQueue(label: "activity-log")
    private static let stamp: DateFormatter = { let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH:mm:ss"; return f }()

    static func write(_ s: String) {
        let line = "\(stamp.string(from: Date()))  \(s)\n"
        queue.async {
            let fm = FileManager.default
            try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            if let size = (try? fm.attributesOfItem(atPath: url.path))?[.size] as? Int, size > 5_000_000 {
                let old = url.deletingPathExtension().appendingPathExtension("old.log")
                try? fm.removeItem(at: old)
                try? fm.moveItem(at: url, to: old)
            }
            if let h = try? FileHandle(forWritingTo: url) {
                h.seekToEndOfFile(); h.write(Data(line.utf8)); try? h.close()
            } else {
                try? Data(line.utf8).write(to: url)
            }
        }
    }
}

enum DeviceState: Equatable {
    case reading, done, needsRecovery, enteringRecovery, inRecovery, exitingRecovery, attention
    var busy: Bool { [.reading, .enteringRecovery, .exitingRecovery].contains(self) }
}

/// A device on the "Connected" strip. Stays put while the device restarts (registryID = nil).
struct ConnectedDevice: Identifiable {
    let id = UUID()
    var registryID: UInt64?
    var mode: USBMode
    var ecid = ""
    var udidKey = ""
    var title: String
    var checkInID: UUID?
    var state: DeviceState = .reading
    var message = ""
    var weStartedRecovery = false
    var restartedNormally = false
}

/// Ties it together: USB events -> read the device -> save the check-in -> recovery round trip.
/// All state changes happen on the main thread; device IO runs in the background.
final class DeviceManager: ObservableObject {
    @Published var devices: [ConnectedDevice] = []

    let store: CheckInStore
    private let watcher = USBWatcher()
    private var started = false

    init(store: CheckInStore) { self.store = store }

    func start() {
        guard !started else { return }
        started = true
        watcher.onAttach = { [weak self] in self?.attached($0) }
        watcher.onDetach = { [weak self] in self?.detached($0) }
        watcher.start()
        ActivityLog.write("App started. Apple Configurator \(Configurator.isInstalled ? "found" : "NOT found").")
    }

    // MARK: helpers

    private func index(_ id: UUID) -> Int? { devices.firstIndex { $0.id == id } }

    private func mutate(_ id: UUID, _ change: (inout ConnectedDevice) -> Void) {
        if let i = index(id) { change(&devices[i]) }
    }

    func record(for d: ConnectedDevice) -> CheckIn? { d.checkInID.flatMap { store.record($0) } }

    private func background(_ work: @escaping () -> Void) {
        DispatchQueue.global(qos: .userInitiated).async(execute: work)
    }

    private func main(_ work: @escaping () -> Void) { DispatchQueue.main.async(execute: work) }

    private func play(_ good: Bool) {
        guard Pref.bool(Pref.sounds) else { return }
        NSSound(named: good ? "Glass" : "Basso")?.play()
    }

    /// Reuse the card of a device that's coming back from a restart, else add a new one.
    private func card(matching match: (ConnectedDevice) -> Bool, mode: USBMode, title: String) -> UUID {
        if let i = devices.firstIndex(where: { $0.registryID == nil && match($0) }) ?? devices.firstIndex(where: match) {
            devices[i].mode = mode
            return devices[i].id
        }
        let d = ConnectedDevice(mode: mode, title: title)
        devices.append(d)
        return d.id
    }

    // MARK: USB events

    func attached(_ usb: USBDevice) {
        ActivityLog.write("USB attach: \(usb.mode.rawValue), product 0x\(String(usb.productID, radix: 16)), "
                          + "name \"\(usb.productName)\", serial \"\(usb.serialString)\", location 0x\(String(usb.locationID, radix: 16))")
        switch usb.mode {
        case .normal:
            let key = Fmt.udidKey(usb.serialString)
            let id = card(matching: { !key.isEmpty && $0.udidKey == key }, mode: .normal,
                          title: usb.productName.isEmpty ? "iPhone / iPad" : usb.productName)
            mutate(id) {
                $0.registryID = usb.registryID; $0.udidKey = key; $0.state = .reading
                $0.message = $0.weStartedRecovery ? "Back from recovery mode, checking…" : "Reading the device…"
            }
            readNormal(id, udid: usb.serialString)

        case .recovery:
            let f = IBoot.facts(usb.serialString)
            let id = card(matching: { !f.ecid.isEmpty && $0.ecid == f.ecid }, mode: .recovery, title: "Device in recovery mode")
            mutate(id) { $0.registryID = usb.registryID; $0.ecid = f.ecid }
            recoveryArrived(id, facts: f)

        case .dfu:
            let f = IBoot.facts(usb.serialString)
            let id = card(matching: { !f.ecid.isEmpty && $0.ecid == f.ecid }, mode: .dfu, title: "Device in DFU mode")
            let recID = f.ecid.isEmpty ? nil : store.upsert(f, source: "DFU mode")
            mutate(id) {
                $0.registryID = usb.registryID; $0.ecid = f.ecid; $0.checkInID = recID ?? $0.checkInID
                $0.state = .attention
                $0.message = "DFU mode doesn't show the serial or IMEI. Force-restart the device (Volume Up, Volume Down, "
                    + "then hold the Side button) and it will be read when it comes back."
            }
            play(false)
        }
    }

    func detached(_ registryID: UInt64) {
        guard let i = devices.firstIndex(where: { $0.registryID == registryID }) else { return }
        ActivityLog.write("USB detach: \(devices[i].title) (\(devices[i].mode.rawValue))")
        if devices[i].state == .enteringRecovery || devices[i].state == .exitingRecovery {
            devices[i].registryID = nil       // it's restarting; keep the card
        } else {
            devices.remove(at: i)
        }
    }

    // MARK: normal mode

    private func readNormal(_ id: UUID, udid: String) {
        background {
            var facts = DeviceFacts()
            var problem: String?
            do {
                let (f, raw) = try Lockdown.read(udid: udid)
                facts = f
                ActivityLog.write("Lockdown (unpaired) for \(udid): " + raw.keys.sorted().map { "\($0)=\(raw[$0]!)" }.joined(separator: ", "))
            } catch {
                problem = error.localizedDescription
                facts.udid = udid
                ActivityLog.write("Lockdown read failed for \(udid): \(error)")
            }
            self.main { self.basicReadDone(id, facts: facts, problem: problem) }
        }
    }

    private func basicReadDone(_ id: UUID, facts: DeviceFacts, problem: String?) {
        let recID = store.upsert(facts, source: "Device (USB)")
        guard let rec = store.record(recID) else { return }
        // A card left over from a restart through recovery mode (matched by ECID) becomes this one
        if !rec.ecid.isEmpty, let g = devices.firstIndex(where: { $0.id != id && $0.registryID == nil && $0.ecid == rec.ecid }) {
            let ghost = devices.remove(at: g)
            mutate(id) {
                $0.weStartedRecovery = $0.weStartedRecovery || ghost.weStartedRecovery
                $0.restartedNormally = $0.restartedNormally || ghost.state == .exitingRecovery
            }
        }
        mutate(id) {
            $0.checkInID = recID; $0.ecid = rec.ecid; $0.title = rec.displayModel
            if let problem { $0.message = "Couldn't talk to the device yet (\(problem))." }
        }
        askConfigurator(id)
    }

    private func askConfigurator(_ id: UUID) {
        guard let d = devices.first(where: { $0.id == id }), let rec = record(for: d) else { return }
        // Asked on every (re)connect: unlocking + tapping Trust makes the device reconnect, and only then
        // does Apple Configurator get the serial / IMEI / phone number.
        guard !rec.isComplete || rec.phone.isEmpty, Pref.bool(Pref.useConfigurator), Configurator.isInstalled, !rec.ecid.isEmpty else {
            return lookUpOnline(id)
        }
        mutate(id) { $0.message = "Asking the device through Apple Configurator…" }
        let ecid = rec.ecid, cert = Pref.string(Pref.supervisionCert), key = Pref.string(Pref.supervisionKey)
        background {
            let (f, log) = Configurator.read(ecid: ecid, cert: cert, key: key)
            ActivityLog.write("Apple Configurator for 0x\(ecid): \(log)")
            self.main {
                if !f.isEmpty, let recID = self.devices.first(where: { $0.id == id })?.checkInID {
                    self.store.update(recID) { $0.merge(f, source: "Apple Configurator") }
                }
                self.lookUpOnline(id)
            }
        }
    }

    /// After reading the device: the optional Jamf Pro / ABM lookups, then decide what the card says.
    private func lookUpOnline(_ id: UUID) {
        guard let recID = devices.first(where: { $0.id == id })?.checkInID else { return }
        let started = enrich(recID) { errors in
            self.evaluate(id)
            if !errors.isEmpty { self.mutate(id) { $0.message += " (" + errors.joined(separator: " ") + ")" } }
        }
        if started { mutate(id) { $0.message = "Looking it up in Jamf Pro / Apple Business Manager…" } }
    }

    // MARK: optional online lookups (off unless set up in Settings)

    private var clientKey = ""
    private var jamfClient: Jamf?
    private var abmClient: ABM?
    private var lookedUp: Set<String> = []   // "jamf:<serial|udid>" / "abm:<serial>" already asked this session

    /// Clients for whatever is switched on and set up; rebuilt when the settings change.
    private func clients() -> (Jamf?, ABM?) {
        let j = JamfSettings.load(), a = ABMSettings.load()
        let key = j.fingerprint + "#" + a.fingerprint + "#" + (UserDefaults.standard.string(forKey: "integrations.revision") ?? "")
        if key != clientKey {
            clientKey = key
            jamfClient = j.client()
            abmClient = a.client()
            lookedUp.removeAll()
        }
        return (jamfClient, abmClient)
    }

    var hasOnlineLookups: Bool { let (j, a) = clients(); return j != nil || a != nil }

    /// Fill in blanks from Jamf Pro (by UDID/serial) and ABM (by serial). Each lookup runs once per
    /// identifier per session unless forced (the details panel's button). Returns whether anything
    /// was started; `then` gets any error messages.
    @discardableResult
    func enrich(_ recID: UUID, force: Bool = false, then: (([String]) -> Void)? = nil) -> Bool {
        guard let rec = store.record(recID) else { then?([]); return false }
        let (jamf, abm) = clients()
        var jobs: [(key: String, name: String, run: () -> LookupResult)] = []
        if let jamf, !(rec.udid.isEmpty && rec.serial.isEmpty) {
            let key = "jamf:" + (rec.serial.isEmpty ? Fmt.udidKey(rec.udid) : rec.serial)
            let udid = rec.udid, serial = rec.serial
            if force || !lookedUp.contains(key) { jobs.append((key, "Jamf Pro", { jamf.lookup(udid: udid, serial: serial) })) }
        }
        if let abm, !rec.serial.isEmpty {
            let key = "abm:" + rec.serial, serial = rec.serial
            if force || !lookedUp.contains(key) { jobs.append((key, "Apple Business Manager", { abm.lookup(serial: serial) })) }
        }
        guard !jobs.isEmpty else { then?([]); return false }
        jobs.forEach { lookedUp.insert($0.key) }
        background {
            let results = jobs.map { ($0.key, $0.name, $0.run()) }
            self.main {
                var errors: [String] = []
                for (key, name, result) in results {
                    if let e = self.apply(result, from: name, to: recID, key: key) { errors.append(e) }
                }
                self.refreshCards(for: recID)
                then?(errors)
            }
        }
        return true
    }

    /// Returns an error message when the lookup failed.
    private func apply(_ result: LookupResult, from name: String, to recID: UUID, key: String) -> String? {
        let what = store.record(recID).map { $0.serial.isEmpty ? $0.udid : $0.serial } ?? ""
        switch result {
        case .found(let f):
            store.update(recID) { $0.merge(f, source: name) }
            ActivityLog.write("\(name): found \(what)")
        case .notFound:
            store.update(recID) { r in
                if name == "Jamf Pro" { r.inJamf = false } else { r.inABM = false; r.abmStatus = ""; r.abmServer = "" }
            }
            ActivityLog.write("\(name): \(what) not found")
        case .failed(let e):
            lookedUp.remove(key)   // allow another try
            ActivityLog.write("\(name) lookup failed for \(what): \(e)")
            return "\(name) lookup failed: \(e)"
        }
        return nil
    }

    /// A lookup can complete a record whose card is waiting (e.g. ABM supplying the IMEI that
    /// recovery mode didn't show): update those cards.
    private func refreshCards(for recID: UUID) {
        guard store.record(recID)?.isComplete == true else { return }
        for d in devices where d.checkInID == recID && d.mode == .normal
            && (d.state == .needsRecovery || d.state == .attention) {
            evaluate(d.id)
        }
    }

    private func evaluate(_ id: UUID) {
        guard let d = devices.first(where: { $0.id == id }), let rec = record(for: d) else { return }
        if rec.isComplete {
            let wasDone = d.state == .done
            mutate(id) {
                $0.state = .done
                var m = $0.weStartedRecovery || $0.restartedNormally ? "Done. It restarted normally - you can unplug it." : "Checked in."
                if rec.needsIMEI && rec.phone.isEmpty { m += " No phone number from the device - look the IMEI up with the carrier." }
                $0.message = m
            }
            if !wasDone { play(true) }
        } else if d.weStartedRecovery {
            mutate(id) {
                $0.state = .attention
                $0.message = "Recovery mode didn't give the \(rec.missing.joined(separator: " or ")). Add it by hand in the details panel."
            }
            play(false)
        } else if Pref.bool(Pref.autoRecovery) {
            readViaRecovery(id)
        } else {
            mutate(id) {
                $0.state = .needsRecovery
                let m = rec.missing
                $0.message = "Locked: the \(m.joined(separator: " and ")) \(m.count > 1 ? "aren't" : "isn't") available. "
                    + "Read \(m.count > 1 ? "them" : "it") in recovery mode - the device restarts, nothing is erased. "
                    + "Or, if you know the passcode, unlock it and tap Trust."
            }
            play(false)
        }
    }

    // MARK: recovery round trip

    func readViaRecovery(_ id: UUID) {
        guard let d = devices.first(where: { $0.id == id }), let rec = record(for: d), !rec.udid.isEmpty else { return }
        mutate(id) {
            $0.state = .enteringRecovery; $0.weStartedRecovery = true
            $0.message = "Restarting into recovery mode (about 20-40 seconds)…"
        }
        let udid = rec.udid
        ActivityLog.write("Asking \(udid) to enter recovery mode")
        background {
            var failure: String?
            do { try Lockdown.enterRecovery(udid: udid) } catch { failure = error.localizedDescription }
            self.main {
                if let failure {
                    ActivityLog.write("EnterRecovery failed for \(udid): \(failure)")
                    self.mutate(id) {
                        $0.state = .attention; $0.weStartedRecovery = false
                        $0.message = "Couldn't switch it to recovery mode (\(failure)). You can do it with the buttons: "
                            + Self.recoveryButtonsHelp
                    }
                    self.play(false)
                }
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 120) {
            guard let d = self.devices.first(where: { $0.id == id }), d.state == .enteringRecovery else { return }
            self.mutate(id) {
                $0.state = .attention
                $0.message = "It didn't show up in recovery mode within 2 minutes. If the screen shows a computer and cable, "
                    + "unplug it and plug it back in. Otherwise: " + Self.recoveryButtonsHelp
            }
            self.play(false)
        }
    }

    static let recoveryButtonsHelp = "press and release Volume Up, then Volume Down, then hold the Side button until "
        + "the computer-and-cable screen appears (iPads with a Home button: hold Home + Top button)."

    private func recoveryArrived(_ id: UUID, facts f: DeviceFacts) {
        let recID = store.upsert(f, source: "Recovery mode")
        let rec = store.record(recID)
        ActivityLog.write("Recovery mode: ECID 0x\(f.ecid), serial \(f.serial.isEmpty ? "(none)" : f.serial), IMEI \(f.imei.isEmpty ? "(none)" : f.imei)")
        guard let d = devices.first(where: { $0.id == id }) else { return }
        mutate(id) {
            $0.checkInID = recID
            if let rec, rec.displayModel != "Unknown device" { $0.title = rec.displayModel }
        }
        enrich(recID) { _ in   // e.g. ABM supplies the IMEI that recovery mode leaves out
            if let r = self.store.record(recID), r.displayModel != "Unknown device" {
                for d in self.devices where d.checkInID == recID { self.mutate(d.id) { $0.title = r.displayModel } }
            }
        }
        // Say exactly what recovery mode gave: newer models show the serial but not the IMEI
        let got = f.serial.isEmpty && f.imei.isEmpty ? "It didn't show a serial or IMEI."
            : f.imei.isEmpty ? "Serial read (this model doesn't show its IMEI in recovery mode)."
            : f.serial.isEmpty ? "IMEI read, but no serial."
            : "Serial and IMEI read."
        if d.weStartedRecovery {
            mutate(id) { $0.message = got + " Restarting it normally…" }
            restartNormally(id)
        } else {
            mutate(id) {
                $0.state = .inRecovery
                $0.message = got + " Click Restart Normally to get it out of recovery mode (nothing is erased)."
            }
            play(!f.serial.isEmpty)
        }
    }

    func restartNormally(_ id: UUID) {
        guard let d = devices.first(where: { $0.id == id }), let reg = d.registryID else { return }
        let ecid = d.ecid
        mutate(id) { $0.state = .exitingRecovery; $0.message = "Restarting normally (this can take a minute)…" }
        ActivityLog.write("Restarting 0x\(ecid) out of recovery mode")
        background {
            var failure: String?
            do {
                try RecoveryUSB.restartNormally(registryID: reg)
            } catch {
                failure = error.localizedDescription
                if RecoveryUSB.irecoveryPath != nil {
                    let (ok, out) = RecoveryUSB.restartWithIrecovery(ecid: ecid)
                    ActivityLog.write("irecovery fallback: ok=\(ok) \(out)")
                    if ok { failure = nil }
                }
            }
            self.main {
                guard let failure else { return }
                ActivityLog.write("Restart normally failed for 0x\(ecid): \(failure)")
                self.mutate(id) {
                    $0.state = .attention
                    $0.message = "Couldn't restart it normally: \(failure) Try Restart Normally again."
                }
                self.play(false)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 180) {
            guard let d = self.devices.first(where: { $0.id == id }), d.state == .exitingRecovery else { return }
            self.mutate(id) {
                $0.state = .attention
                $0.message = "It hasn't come back after 3 minutes. If it's still on the recovery screen, plug it back in "
                    + "and click Restart Normally again. Its serial and IMEI are already saved."
            }
            self.play(false)
        }
    }

    func retry(_ id: UUID) {
        guard let d = devices.first(where: { $0.id == id }) else { return }
        if d.mode == .recovery, d.registryID != nil {
            restartNormally(id)
        } else if d.mode == .normal, !d.udidKey.isEmpty, d.registryID != nil {
            mutate(id) { $0.state = .reading; $0.message = "Reading the device…" }
            readNormal(id, udid: d.udidKey)
        }
    }

    func dismiss(_ id: UUID) { devices.removeAll { $0.id == id } }

    // MARK: typed in

    @discardableResult
    func addManually(_ f: DeviceFacts, notes: String) -> UUID {
        let id = store.upsert(f, source: "Typed in")
        if !notes.isEmpty { store.update(id) { $0.addNote(notes) } }
        enrich(id)
        return id
    }
}
