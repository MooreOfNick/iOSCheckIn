import Foundation

/// Optional, read-only Jamf Pro lookup: fills in what the device itself can't tell us (phone
/// number, assigned user, Activation Lock, ...). Set up in Settings > Jamf Pro.
///
/// Needs an API role with "Read Mobile Devices". An API client (client ID + secret) is
/// recommended; a Jamf user account also works.
final class Jamf {
    enum Credentials {
        case apiClient(id: String, secret: String)
        case account(user: String, password: String)
    }

    let baseURL: String
    private let credentials: Credentials
    private var token: String?
    private var tokenUntil = Date.distantPast
    private let lock = NSLock()

    init(url: String, credentials: Credentials) {
        self.baseURL = Jamf.normalize(url)
        self.credentials = credentials
    }

    /// "yourco.jamfcloud.com/" -> "https://yourco.jamfcloud.com"
    static func normalize(_ url: String) -> String {
        var u = url.trimmingCharacters(in: .whitespacesAndNewlines)
        if !u.isEmpty, !u.lowercased().hasPrefix("http") { u = "https://" + u }
        while u.hasSuffix("/") { u.removeLast() }
        return u
    }

    private func url(_ path: String) throws -> URL {
        guard let u = URL(string: baseURL + path), u.host != nil else { throw IntegrationError("The Jamf Pro URL isn't valid.") }
        return u
    }

    private func bearer() throws -> String {
        lock.lock(); defer { lock.unlock() }
        if let t = token, tokenUntil > Date().addingTimeInterval(10) { return t }
        var req: URLRequest
        switch credentials {
        case .apiClient(let id, let secret):
            req = URLRequest(url: try url("/api/oauth/token"))
            req.httpMethod = "POST"
            req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            req.httpBody = HTTP.form([("client_id", id), ("client_secret", secret), ("grant_type", "client_credentials")])
        case .account(let user, let password):
            req = URLRequest(url: try url("/api/v1/auth/token"))
            req.httpMethod = "POST"
            req.setValue("Basic " + Data("\(user):\(password)".utf8).base64EncodedString(), forHTTPHeaderField: "Authorization")
        }
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, code, _) = try HTTP.send(req)
        guard code == 200, let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw IntegrationError(code == 401 || code == 400
                ? "Jamf Pro sign-in was refused (HTTP \(code)). Check the client ID/secret or username/password."
                : "Jamf Pro sign-in failed (HTTP \(code)).")
        }
        let t = (j["access_token"] ?? j["token"]) as? String
        guard let t else { throw IntegrationError("Jamf Pro sign-in returned no token.") }
        let lifetime = (j["expires_in"] as? NSNumber)?.doubleValue ?? 20 * 60   // API clients say; accounts get ~30 min
        token = t
        tokenUntil = Date().addingTimeInterval(lifetime)
        return t
    }

    private func get(_ path: String) throws -> [String: Any]? {
        for attempt in 0..<2 {
            var req = URLRequest(url: try url(path))
            req.setValue("Bearer " + (try bearer()), forHTTPHeaderField: "Authorization")
            req.setValue("application/json", forHTTPHeaderField: "Accept")
            let (data, code, _) = try HTTP.send(req)
            if code == 404 { return nil }
            if code == 401, attempt == 0 { lock.lock(); token = nil; lock.unlock(); continue }
            if code == 403 { throw IntegrationError("Jamf Pro: no permission (HTTP 403). The API role needs \"Read Mobile Devices\".") }
            guard code == 200 else { throw IntegrationError("Jamf Pro HTTP \(code) on \(path.split(separator: "?")[0])") }
            return try JSONSerialization.jsonObject(with: data) as? [String: Any]
        }
        return nil
    }

    /// Sign in and read the server version. Blocking.
    func testConnection() -> Result<String, Error> {
        do {
            _ = try bearer()
            let v = (try? get("/api/v1/jamf-pro-version"))??["version"] as? String
            return .success("Connected to Jamf Pro\(v.map { " \($0)" } ?? "").")
        } catch { return .failure(error) }
    }

    /// Blocking; call off the main thread.
    func lookup(udid: String, serial: String) -> LookupResult {
        do {
            var rec: [String: Any]?
            if !udid.isEmpty {
                rec = try get("/JSSResource/mobiledevices/udid/\(Fmt.udid(udid))/subset/General")
            }
            if rec == nil, !serial.isEmpty, let enc = serial.addingPercentEncoding(withAllowedCharacters: .alphanumerics) {
                rec = try get("/JSSResource/mobiledevices/serialnumber/\(enc)/subset/General")
            }
            guard let general = (rec?["mobile_device"] as? [String: Any])?["general"] as? [String: Any],
                  let id = general["id"] else { return .notFound }
            guard let d = try get("/api/v2/mobile-devices/\(id)/detail") else { return .notFound }
            return .found(Self.facts(d, link: baseURL + "/mobileDevices.html?id=\(id)&o=r"))
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    static func facts(_ d: [String: Any], link: String = "") -> DeviceFacts {
        let ios = d["ios"] as? [String: Any] ?? [:]
        let net = ios["network"] as? [String: Any] ?? [:]
        let sec = ios["security"] as? [String: Any] ?? [:]
        let loc = d["location"] as? [String: Any] ?? [:]
        let subs = ios["serviceSubscriptions"] as? [[String: Any]] ?? []
        func s(_ dict: [String: Any], _ k: String) -> String { dict[k] as? String ?? "" }

        var f = DeviceFacts()
        f.inJamf = true
        f.jamfLink = link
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
        if f.activationLock == "ON" { f.notes.append("Activation Lock is ON (Jamf Pro) - clear it before recycling.") }
        return f
    }
}
