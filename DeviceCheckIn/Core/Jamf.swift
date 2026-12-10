import Foundation

/// Optional, read-only Jamf Pro lookup to fill in what the device can't tell us (mainly the phone
/// number and assigned user). Off by default. Uses the keychain items jamf_url / jamf_username /
/// jamf_password that are already on this Mac.
final class Jamf {
    enum Result {
        case found(DeviceFacts)
        case notFound
        case failed(String)
    }

    private var token: String?
    private var tokenUntil = Date.distantPast
    private let lock = NSLock()

    static func keychain(_ service: String) -> String? {
        let (rc, out, _) = Shell.run("/usr/bin/security", ["find-generic-password", "-s", service, "-w"], timeout: 15)
        let v = out.trimmingCharacters(in: .whitespacesAndNewlines)
        return rc == 0 && !v.isEmpty ? v : nil
    }

    private func baseURL() throws -> String {
        guard let u = Self.keychain("jamf_url") else { throw err("keychain item jamf_url not found") }
        return u.hasSuffix("/") ? String(u.dropLast()) : u
    }

    private func err(_ s: String) -> NSError { NSError(domain: "Jamf", code: 1, userInfo: [NSLocalizedDescriptionKey: s]) }

    private func bearer(_ base: String) throws -> String {
        lock.lock(); defer { lock.unlock() }
        if let t = token, tokenUntil > Date().addingTimeInterval(60) { return t }
        guard let user = Self.keychain("jamf_username"), let pw = Self.keychain("jamf_password") else {
            throw err("Jamf username/password not in keychain")
        }
        var req = URLRequest(url: URL(string: base + "/api/v1/auth/token")!)
        req.httpMethod = "POST"
        req.setValue("Basic " + Data("\(user):\(pw)".utf8).base64EncodedString(), forHTTPHeaderField: "Authorization")
        let (data, code) = try Self.send(req)
        guard code == 200, let j = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let t = j["token"] as? String else { throw err("Jamf login failed (HTTP \(code))") }
        token = t
        tokenUntil = Date().addingTimeInterval(20 * 60)
        return t
    }

    private static func send(_ req: URLRequest) throws -> (Data, Int) {
        var result: (Data, Int)?
        var failure: Error?
        let sem = DispatchSemaphore(value: 0)
        var r = req
        r.timeoutInterval = 30
        URLSession.shared.dataTask(with: r) { data, resp, error in
            if let error { failure = error } else { result = (data ?? Data(), (resp as? HTTPURLResponse)?.statusCode ?? 0) }
            sem.signal()
        }.resume()
        sem.wait()
        if let failure { throw failure }
        return result!
    }

    private func get(_ base: String, _ path: String) throws -> [String: Any]? {
        var req = URLRequest(url: URL(string: base + path)!)
        req.setValue("Bearer " + (try bearer(base)), forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, code) = try Self.send(req)
        if code == 404 { return nil }
        guard code == 200 else { throw err("Jamf HTTP \(code)") }
        return try JSONSerialization.jsonObject(with: data) as? [String: Any]
    }

    /// Blocking; call off the main thread.
    func lookup(udid: String, serial: String) -> Result {
        do {
            let base = try baseURL()
            var rec: [String: Any]?
            if !udid.isEmpty {
                rec = try get(base, "/JSSResource/mobiledevices/udid/\(Fmt.udid(udid))/subset/General")
            }
            if rec == nil, !serial.isEmpty, let enc = serial.addingPercentEncoding(withAllowedCharacters: .alphanumerics) {
                rec = try get(base, "/JSSResource/mobiledevices/serialnumber/\(enc)/subset/General")
            }
            guard let general = (rec?["mobile_device"] as? [String: Any])?["general"] as? [String: Any],
                  let id = general["id"] else { return .notFound }
            guard let d = try get(base, "/api/v2/mobile-devices/\(id)/detail") else { return .notFound }
            return .found(Self.facts(d))
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    static func facts(_ d: [String: Any]) -> DeviceFacts {
        let ios = d["ios"] as? [String: Any] ?? [:]
        let net = ios["network"] as? [String: Any] ?? [:]
        let sec = ios["security"] as? [String: Any] ?? [:]
        let loc = d["location"] as? [String: Any] ?? [:]
        let subs = ios["serviceSubscriptions"] as? [[String: Any]] ?? []
        func s(_ dict: [String: Any], _ k: String) -> String { dict[k] as? String ?? "" }

        var f = DeviceFacts()
        f.serial = s(d, "serialNumber")
        f.udid = s(d, "udid")
        f.model = s(ios, "model")
        f.productType = s(ios, "modelIdentifier")
        f.deviceName = s(d, "name")
        f.osVersion = s(d, "osVersion")
        f.supervised = ios["supervised"] as? Bool
        f.jamfID = (d["id"] as? String) ?? (d["id"].map { "\($0)" } ?? "")
        f.assignedUser = [s(loc, "realName"), s(loc, "username")].first { !$0.isEmpty } ?? ""
        if let al = sec["activationLockEnabled"] as? Bool { f.activationLock = al ? "ON" : "Off" }

        var phones = [s(net, "phoneNumber")], imeis = [s(net, "imei")], iccids = [s(net, "iccid")]
        for sub in subs {
            phones.append(s(sub, "phoneNumber")); imeis.append(s(sub, "imei")); iccids.append(s(sub, "iccid"))
        }
        func firstTwo(_ list: [String], _ clean: (String) -> String) -> [String] {
            var out: [String] = []
            for v in list.map(clean) where !v.isEmpty && !out.contains(where: { $0.prefix(19) == v.prefix(19) }) { out.append(v) }
            return out + ["", ""]
        }
        let p = firstTwo(phones, { Fmt.phone($0) }), i = firstTwo(imeis, { Fmt.id($0) }), c = firstTwo(iccids, { Fmt.id($0) })
        (f.phone, f.phone2, f.imei, f.imei2, f.iccid, f.iccid2) = (p[0], p[1], i[0], i[1], c[0], c[1])
        if f.activationLock == "ON" { f.notes.append("Activation Lock is ON (Jamf) - clear it before recycling.") }
        return f
    }
}
