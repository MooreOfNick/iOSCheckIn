import Foundation

/// Result of looking a device up in an online service.
enum LookupResult {
    case found(DeviceFacts)
    case notFound
    case failed(String)
}

struct IntegrationError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

/// Small synchronous HTTP helper. Call it off the main thread.
enum HTTP {
    static func send(_ request: URLRequest, timeout: TimeInterval = 30) throws -> (Data, Int, HTTPURLResponse?) {
        var req = request
        req.timeoutInterval = timeout
        var result: (Data, Int, HTTPURLResponse?)?
        var failure: Error?
        let done = DispatchSemaphore(value: 0)
        URLSession.shared.dataTask(with: req) { data, resp, error in
            if let error { failure = error } else {
                let http = resp as? HTTPURLResponse
                result = (data ?? Data(), http?.statusCode ?? 0, http)
            }
            done.signal()
        }.resume()
        done.wait()
        if let failure { throw failure }
        return result!
    }

    static func form(_ fields: [(String, String)]) -> Data {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        let body = fields.map { k, v in
            "\(k.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")=\(v.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")"
        }.joined(separator: "&")
        return Data(body.utf8)
    }

    /// First part of an error body, for messages (never contains our secrets).
    static func snippet(_ data: Data) -> String {
        String(decoding: data.prefix(200), as: UTF8.self).replacingOccurrences(of: "\n", with: " ")
    }
}

// MARK: - Settings (non-secret values in UserDefaults, secrets in the Keychain)

enum JamfAuthMode: String, CaseIterable, Identifiable {
    case apiClient, account
    var id: String { rawValue }
    var label: String { self == .apiClient ? "API client (recommended)" : "User account" }
}

struct JamfSettings {
    static let enabledKey = "jamf.enabled"
    static let urlKey = "jamf.url"
    static let authKey = "jamf.auth"
    static let clientIDKey = "jamf.clientID"
    static let usernameKey = "jamf.username"
    static let secretAccount = "jamf.secret"   // Keychain: client secret or password

    var enabled: Bool
    var url: String
    var auth: JamfAuthMode
    var clientID: String
    var username: String

    static func load(_ d: UserDefaults = .standard) -> JamfSettings {
        JamfSettings(enabled: d.bool(forKey: enabledKey),
                     url: d.string(forKey: urlKey) ?? "",
                     auth: JamfAuthMode(rawValue: d.string(forKey: authKey) ?? "") ?? .apiClient,
                     clientID: d.string(forKey: clientIDKey) ?? "",
                     username: d.string(forKey: usernameKey) ?? "")
    }

    var identity: String { auth == .apiClient ? clientID : username }
    var isConfigured: Bool { !url.isEmpty && !identity.isEmpty && Keychain.has(Self.secretAccount) }
    var fingerprint: String { "\(enabled)|\(url)|\(auth.rawValue)|\(identity)" }

    /// A ready client, or nil when switched off or not set up.
    func client() -> Jamf? {
        guard enabled, isConfigured, let secret = Keychain.get(Self.secretAccount) else { return nil }
        return Jamf(url: url, credentials: auth == .apiClient ? .apiClient(id: clientID, secret: secret)
                                                              : .account(user: username, password: secret))
    }
}

struct ABMSettings {
    static let enabledKey = "abm.enabled"
    static let clientIDKey = "abm.clientID"
    static let keyIDKey = "abm.keyID"
    static let privateKeyAccount = "abm.privateKey"   // Keychain: contents of the .pem file

    var enabled: Bool
    var clientID: String
    var keyID: String

    static func load(_ d: UserDefaults = .standard) -> ABMSettings {
        ABMSettings(enabled: d.bool(forKey: enabledKey),
                    clientID: d.string(forKey: clientIDKey) ?? "",
                    keyID: d.string(forKey: keyIDKey) ?? "")
    }

    var isConfigured: Bool { !clientID.isEmpty && !keyID.isEmpty && Keychain.has(Self.privateKeyAccount) }
    var fingerprint: String { "\(enabled)|\(clientID)|\(keyID)" }

    func client() -> ABM? {
        guard enabled, isConfigured, let pem = Keychain.get(Self.privateKeyAccount) else { return nil }
        return try? ABM(clientID: clientID, keyID: keyID, privateKeyPEM: pem)
    }
}
