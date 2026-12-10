import Foundation

/// What one source (the device, recovery mode, Apple Configurator, Jamf, typing) told us.
struct DeviceFacts {
    var ecid = ""
    var udid = ""
    var serial = ""
    var productType = ""     // "iPhone14,5"
    var model = ""           // "iPhone 13" (Jamf gives this directly)
    var deviceName = ""
    var osVersion = ""
    var imei = ""
    var imei2 = ""
    var phone = ""
    var phone2 = ""
    var iccid = ""
    var iccid2 = ""
    var cellular: Bool?
    var supervised: Bool?
    var assignedUser = ""
    var jamfID = ""
    var activationLock = ""  // "ON" / "Off" / ""
    var jamfLink = ""
    var inJamf: Bool?        // set only by a Jamf lookup
    var inABM: Bool?         // set only by an ABM lookup
    var abmStatus = ""       // "ASSIGNED" / "UNASSIGNED" / ...
    var abmServer = ""       // MDM server the device is assigned to in ABM
    var notes: [String] = []

    var isEmpty: Bool {
        serial.isEmpty && imei.isEmpty && udid.isEmpty && ecid.isEmpty && phone.isEmpty && productType.isEmpty
    }
}

/// One returned device. Saved to disk; the tick boxes are filled in by hand.
struct CheckIn: Identifiable, Codable, Hashable {
    var id = UUID()
    var checkedInAt = Date()
    var updatedAt = Date()

    var ecid = ""
    var udid = ""
    var serial = ""
    var productType = ""
    var model = ""
    var deviceName = ""
    var osVersion = ""
    var imei = ""
    var imei2 = ""
    var phone = ""
    var phone2 = ""
    var iccid = ""
    var iccid2 = ""
    var cellular: Bool?
    var supervised: Bool?
    var assignedUser = ""
    var jamfID = ""
    var activationLock = ""
    var jamfLink = ""
    var inJamf: Bool?
    var inABM: Bool?
    var abmStatus = ""
    var abmServer = ""

    var sources: [String] = []
    var notes = ""

    var carrierDone = false
    var jamfDone = false
    var abmDone = false

    /// Does this look like a phone/cellular device (needs an IMEI)?
    var needsIMEI: Bool {
        if let c = cellular { return c }
        return productType.hasPrefix("iPhone") || model.hasPrefix("iPhone")
    }

    /// Have we got what's needed to cancel the line and remove the device?
    var isComplete: Bool {
        !serial.isEmpty && (!needsIMEI || !imei.isEmpty)
    }

    var missing: [String] {
        var m: [String] = []
        if serial.isEmpty { m.append("serial") }
        if needsIMEI && imei.isEmpty { m.append("IMEI") }
        return m
    }

    var displayModel: String {
        if !model.isEmpty { return model }
        if !productType.isEmpty { return DeviceNames.name(productType) }
        return "Unknown device"
    }

    var allDone: Bool { carrierDone && jamfDone && abmDone }

    /// Merge new facts in. Blank fields get filled; when a source disagrees about an identifier
    /// that's already known, the first value stays and a note explains the difference.
    @discardableResult
    mutating func merge(_ f: DeviceFacts, source: String) -> [String] {
        var conflicts: [String] = []

        func put(_ kp: WritableKeyPath<CheckIn, String>, _ value: String, label: String? = nil) {
            let v = value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !v.isEmpty else { return }
            let old = self[keyPath: kp]
            if old.isEmpty {
                self[keyPath: kp] = v
            } else if let label, old != v {
                conflicts.append("\(label): \(source) says \(v), earlier \(old).")
            }
        }

        put(\.ecid, Fmt.ecid(f.ecid))
        put(\.udid, Fmt.udid(f.udid))
        put(\.serial, f.serial.uppercased(), label: "Serial")
        put(\.productType, f.productType)
        put(\.model, f.model)
        put(\.deviceName, f.deviceName)
        put(\.osVersion, f.osVersion)
        mergeList([\.imei, \.imei2], [Fmt.id(f.imei), Fmt.id(f.imei2)], label: "IMEI", source: source, conflicts: &conflicts)
        mergeList([\.phone, \.phone2], [Fmt.phone(f.phone), Fmt.phone(f.phone2)], label: nil, source: source, conflicts: &conflicts)
        mergeList([\.iccid, \.iccid2], [Fmt.id(f.iccid), Fmt.id(f.iccid2)], label: nil, source: source, conflicts: &conflicts)
        put(\.assignedUser, f.assignedUser)
        put(\.jamfID, f.jamfID)
        if !f.activationLock.isEmpty { activationLock = f.activationLock }
        if !f.jamfLink.isEmpty { jamfLink = f.jamfLink }
        if let v = f.inJamf { inJamf = v }
        if let v = f.inABM { inABM = v }
        if !f.abmStatus.isEmpty { abmStatus = f.abmStatus }
        if f.inABM != nil { abmServer = f.abmServer }   // a fresh ABM answer replaces the server (may be blank)
        // A locked device can report "not supervised"/"no cellular" wrongly; a later "yes" wins.
        if cellular == nil || f.cellular == true { cellular = f.cellular ?? cellular }
        if supervised == nil || f.supervised == true { supervised = f.supervised ?? supervised }

        let gotSomething = !f.isEmpty || !f.assignedUser.isEmpty || !f.jamfID.isEmpty || f.inABM == true || f.inJamf == true
        if gotSomething && !sources.contains(source) { sources.append(source) }
        for n in f.notes + conflicts { addNote(n) }
        updatedAt = Date()
        return conflicts
    }

    /// Fill a pair of slots (IMEI/IMEI 2 etc.) without duplicating values. ICCIDs can come as
    /// 19 or 20 digits for the same SIM, so the first 19 are compared.
    private mutating func mergeList(_ slots: [WritableKeyPath<CheckIn, String>], _ values: [String],
                                    label: String?, source: String, conflicts: inout [String]) {
        // Dual-SIM phones have two IMEIs, so a second value is normal; only a third is a conflict.
        func same(_ a: String, _ b: String) -> Bool { !a.isEmpty && a.prefix(19) == b.prefix(19) }
        for v in values where !v.isEmpty {
            if let i = slots.firstIndex(where: { same(self[keyPath: $0], v) }) {
                if v.count > self[keyPath: slots[i]].count { self[keyPath: slots[i]] = v }
                continue
            }
            if let free = slots.first(where: { self[keyPath: $0].isEmpty }) {
                self[keyPath: free] = v
            } else if let label {
                conflicts.append("\(label): \(source) says \(v), not matching what was recorded.")
            }
        }
    }

    mutating func addNote(_ n: String) {
        guard !n.isEmpty, !notes.contains(n) else { return }
        notes = notes.isEmpty ? n : notes + " " + n
    }
}

// Tolerant loading: a field missing from the saved file (e.g. one added in a later version)
// gets its default instead of making the whole file unreadable.
extension CheckIn {
    private enum K: String, CodingKey {
        case id, checkedInAt, updatedAt, ecid, udid, serial, productType, model, deviceName, osVersion,
             imei, imei2, phone, phone2, iccid, iccid2, cellular, supervised, assignedUser, jamfID,
             activationLock, jamfLink, inJamf, inABM, abmStatus, abmServer, sources, notes, carrierDone, jamfDone, abmDone
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        func s(_ k: K) -> String { (try? c.decodeIfPresent(String.self, forKey: k)) ?? nil ?? "" }
        func b(_ k: K) -> Bool { (try? c.decodeIfPresent(Bool.self, forKey: k)) ?? nil ?? false }
        id = try c.decode(UUID.self, forKey: .id)
        checkedInAt = try c.decode(Date.self, forKey: .checkedInAt)
        updatedAt = (try? c.decodeIfPresent(Date.self, forKey: .updatedAt)) ?? nil ?? checkedInAt
        ecid = s(.ecid); udid = s(.udid); serial = s(.serial); productType = s(.productType); model = s(.model)
        deviceName = s(.deviceName); osVersion = s(.osVersion); imei = s(.imei); imei2 = s(.imei2)
        phone = s(.phone); phone2 = s(.phone2); iccid = s(.iccid); iccid2 = s(.iccid2)
        cellular = (try? c.decodeIfPresent(Bool.self, forKey: .cellular)) ?? nil
        supervised = (try? c.decodeIfPresent(Bool.self, forKey: .supervised)) ?? nil
        assignedUser = s(.assignedUser); jamfID = s(.jamfID); activationLock = s(.activationLock)
        jamfLink = s(.jamfLink); abmStatus = s(.abmStatus); abmServer = s(.abmServer)
        inJamf = (try? c.decodeIfPresent(Bool.self, forKey: .inJamf)) ?? nil
        inABM = (try? c.decodeIfPresent(Bool.self, forKey: .inABM)) ?? nil
        sources = (try? c.decodeIfPresent([String].self, forKey: .sources)) ?? nil ?? []
        notes = s(.notes)
        carrierDone = b(.carrierDone); jamfDone = b(.jamfDone); abmDone = b(.abmDone)
    }
}
