import CryptoKit
import Foundation

/// Optional, read-only Apple Business Manager API lookup by serial number. Fills in the IMEI
/// (which newer devices don't show in recovery mode), the model, and whether the device is
/// still in ABM and which MDM server it's assigned to. Set up in Settings > Apple Business Manager.
///
/// ABM setup: Preferences > API > create an API account, download its private key (.pem) and
/// note the Client ID ("BUSINESSAPI.…") and Key ID.
final class ABM {
    static let tokenURL = URL(string: "https://account.apple.com/auth/oauth2/token")!
    static let audience = "https://account.apple.com/auth/oauth2/v2/token"
    static let apiURL = "https://api-business.apple.com"
    static let scope = "business.api"

    let clientID: String
    let keyID: String
    private let key: P256.Signing.PrivateKey
    private var token: String?
    private var tokenUntil = Date.distantPast
    private let lock = NSLock()

    init(clientID: String, keyID: String, privateKeyPEM: String) throws {
        self.clientID = clientID.trimmingCharacters(in: .whitespacesAndNewlines)
        self.keyID = keyID.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            key = try P256.Signing.PrivateKey(pemRepresentation: privateKeyPEM)
        } catch {
            throw IntegrationError("That file isn't an Apple Business Manager private key (expected a P-256 .pem).")
        }
    }

    static func base64url(_ d: Data) -> String {
        d.base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    /// The signed JWT (ES256) that Apple exchanges for an access token.
    func clientAssertion(now: Date = Date()) throws -> String {
        let iat = Int(now.timeIntervalSince1970)
        let header: [String: Any] = ["alg": "ES256", "kid": keyID, "typ": "JWT"]
        let payload: [String: Any] = ["sub": clientID, "iss": clientID, "aud": Self.audience,
                                      "iat": iat, "exp": iat + 15 * 60, "jti": UUID().uuidString]
        let h = Self.base64url(try JSONSerialization.data(withJSONObject: header, options: .sortedKeys))
        let p = Self.base64url(try JSONSerialization.data(withJSONObject: payload, options: .sortedKeys))
        let input = h + "." + p
        let sig = try key.signature(for: Data(input.utf8)).rawRepresentation   // r||s, as JWS wants
        return input + "." + Self.base64url(sig)
    }

    private func bearer() throws -> String {
        lock.lock(); defer { lock.unlock() }
        if let t = token, tokenUntil > Date().addingTimeInterval(60) { return t }
        var req = URLRequest(url: Self.tokenURL)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.httpBody = HTTP.form([
            ("grant_type", "client_credentials"), ("client_id", clientID), ("scope", Self.scope),
            ("client_assertion_type", "urn:ietf:params:oauth:client-assertion-type:jwt-bearer"),
            ("client_assertion", try clientAssertion()),
        ])
        let (data, code, _) = try HTTP.send(req)
        guard code == 200, let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let t = j["access_token"] as? String else {
            throw IntegrationError("Apple Business Manager sign-in failed (HTTP \(code)): \(HTTP.snippet(data))")
        }
        token = t
        tokenUntil = Date().addingTimeInterval((j["expires_in"] as? NSNumber)?.doubleValue ?? 3600)
        return t
    }

    /// GET with one re-sign-in on 401 and a short wait on rate limiting. Returns nil on 404.
    private func get(_ path: String) throws -> [String: Any]? {
        for attempt in 0..<4 {
            var req = URLRequest(url: URL(string: Self.apiURL + path)!)
            req.setValue("Bearer " + (try bearer()), forHTTPHeaderField: "Authorization")
            req.setValue("application/json", forHTTPHeaderField: "Accept")
            let (data, code, resp) = try HTTP.send(req)
            switch code {
            case 200: return try JSONSerialization.jsonObject(with: data) as? [String: Any]
            case 404: return nil
            case 401 where attempt == 0:
                lock.lock(); token = nil; lock.unlock()
            case 429, 500, 502, 503, 504:
                let wait = Double(resp?.value(forHTTPHeaderField: "Retry-After") ?? "") ?? pow(2, Double(attempt))
                Thread.sleep(forTimeInterval: min(wait, 10))
            case 403:
                throw IntegrationError("Apple Business Manager: no permission (HTTP 403). Check the API account's access.")
            default:
                throw IntegrationError("Apple Business Manager HTTP \(code): \(HTTP.snippet(data))")
            }
        }
        throw IntegrationError("Apple Business Manager is busy; try again in a minute.")
    }

    func testConnection() -> Result<String, Error> {
        do {
            _ = try bearer()
            _ = try get("/v1/orgDevices?limit=1")
            return .success("Connected to Apple Business Manager.")
        } catch { return .failure(error) }
    }

    /// Blocking; call off the main thread. ABM device IDs are the serial numbers.
    func lookup(serial: String) -> LookupResult {
        let sn = serial.trimmingCharacters(in: .whitespaces).uppercased()
        guard !sn.isEmpty, let enc = sn.addingPercentEncoding(withAllowedCharacters: .alphanumerics) else { return .notFound }
        do {
            guard let j = try get("/v1/orgDevices/\(enc)"), let data = j["data"] as? [String: Any] else { return .notFound }
            var f = Self.facts(data)
            if f.abmStatus == "ASSIGNED",
               let s = try? get("/v1/orgDevices/\(enc)/assignedServer"),
               let name = ((s["data"] as? [String: Any])?["attributes"] as? [String: Any])?["serverName"] as? String {
                f.abmServer = name
            }
            return .found(f)
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    /// orgDevice resource -> facts. IMEI/MEID come as arrays (handled as strings too).
    static func facts(_ device: [String: Any]) -> DeviceFacts {
        let a = device["attributes"] as? [String: Any] ?? [:]
        func list(_ k: String) -> [String] {
            if let arr = a[k] as? [String] { return arr }
            if let s = a[k] as? String { return s.split(separator: ",").map { String($0) } }
            return []
        }
        var f = DeviceFacts()
        f.inABM = true
        f.serial = ((a["serialNumber"] as? String) ?? (device["id"] as? String) ?? "").uppercased()
        f.model = (a["deviceModel"] as? String) ?? ""
        let imeis = list("imei").map { Fmt.id($0) }.filter { !$0.isEmpty }
        f.imei = imeis.first ?? ""
        f.imei2 = imeis.count > 1 ? imeis[1] : ""
        if f.imei.isEmpty, let meid = list("meid").first { f.imei = Fmt.id(meid) }
        if !imeis.isEmpty { f.cellular = true }
        f.abmStatus = (a["status"] as? String) ?? ""
        return f
    }
}
