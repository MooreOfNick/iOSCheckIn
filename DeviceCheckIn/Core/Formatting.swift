import Foundation

/// Small helpers for cleaning up identifiers so values from different sources compare equal.
enum Fmt {
    static func digits(_ s: String?) -> String {
        (s ?? "").filter(\.isNumber)
    }

    /// "17635551234" / "+1 (763) 555-1234" -> "763-555-1234"
    static func phone(_ s: String?) -> String {
        var d = digits(s)
        if d.count == 11, d.hasPrefix("1") { d.removeFirst() }
        guard d.count == 10 else { return d }
        let a = Array(d)
        return String(a[0..<3]) + "-" + String(a[3..<6]) + "-" + String(a[6...])
    }

    /// IMEI / ICCID: drop spaces and other separators.
    static func id(_ s: String?) -> String {
        (s ?? "").filter { $0.isLetter || $0.isNumber }.uppercased()
    }

    /// ECID as uppercase hex without 0x or leading zeros. Accepts "0x1A2B", "001A2B", or a decimal number.
    static func ecid(_ s: String?) -> String {
        var v = (s ?? "").trimmingCharacters(in: .whitespaces).uppercased()
        if v.hasPrefix("0X") { v.removeFirst(2) }
        while v.hasPrefix("0") && v.count > 1 { v.removeFirst() }
        return v
    }

    static func ecid(_ n: UInt64) -> String { String(n, radix: 16).uppercased() }

    /// UDIDs show up with and without the dash ("00008030-001A..." vs "00008030001A...").
    static func udidKey(_ s: String?) -> String {
        (s ?? "").replacingOccurrences(of: "-", with: "").uppercased()
    }

    /// Put the dash back for 24-character UDIDs (iPhone XS and later).
    static func udid(_ s: String?) -> String {
        let k = udidKey(s)
        if k.count == 24 { return String(k.prefix(8)) + "-" + String(k.dropFirst(8)) }
        return k
    }

    static func looksLikeUDID(_ s: String) -> Bool {
        let k = udidKey(s)
        return (k.count == 24 || k.count == 40) && k.allSatisfy(\.isHexDigit)
    }
}

/// Marketing names for the hardware we see most. Anything else shows its identifier (e.g. "iPad14,1").
enum DeviceNames {
    static let table: [String: String] = [
        "iPhone10,1": "iPhone 8", "iPhone10,4": "iPhone 8", "iPhone10,2": "iPhone 8 Plus", "iPhone10,5": "iPhone 8 Plus",
        "iPhone10,3": "iPhone X", "iPhone10,6": "iPhone X", "iPhone11,2": "iPhone XS", "iPhone11,4": "iPhone XS Max",
        "iPhone11,6": "iPhone XS Max", "iPhone11,8": "iPhone XR", "iPhone12,1": "iPhone 11", "iPhone12,3": "iPhone 11 Pro",
        "iPhone12,5": "iPhone 11 Pro Max", "iPhone12,8": "iPhone SE (2nd gen)", "iPhone13,1": "iPhone 12 mini",
        "iPhone13,2": "iPhone 12", "iPhone13,3": "iPhone 12 Pro", "iPhone13,4": "iPhone 12 Pro Max",
        "iPhone14,4": "iPhone 13 mini", "iPhone14,5": "iPhone 13", "iPhone14,2": "iPhone 13 Pro",
        "iPhone14,3": "iPhone 13 Pro Max", "iPhone14,6": "iPhone SE (3rd gen)", "iPhone14,7": "iPhone 14",
        "iPhone14,8": "iPhone 14 Plus", "iPhone15,2": "iPhone 14 Pro", "iPhone15,3": "iPhone 14 Pro Max",
        "iPhone15,4": "iPhone 15", "iPhone15,5": "iPhone 15 Plus", "iPhone16,1": "iPhone 15 Pro",
        "iPhone16,2": "iPhone 15 Pro Max", "iPhone17,3": "iPhone 16", "iPhone17,4": "iPhone 16 Plus",
        "iPhone17,1": "iPhone 16 Pro", "iPhone17,2": "iPhone 16 Pro Max", "iPhone17,5": "iPhone 16e",
        "iPhone18,3": "iPhone 17", "iPhone18,1": "iPhone 17 Pro", "iPhone18,2": "iPhone 17 Pro Max",
        "iPhone18,4": "iPhone Air", "iPhone18,5": "iPhone 17e",
        "iPad6,11": "iPad (5th gen)", "iPad6,12": "iPad (5th gen)", "iPad7,5": "iPad (6th gen)", "iPad7,6": "iPad (6th gen)",
        "iPad7,11": "iPad (7th gen)", "iPad7,12": "iPad (7th gen)", "iPad11,6": "iPad (8th gen)", "iPad11,7": "iPad (8th gen)",
        "iPad12,1": "iPad (9th gen)", "iPad12,2": "iPad (9th gen)", "iPad13,18": "iPad (10th gen)",
        "iPad13,19": "iPad (10th gen)", "iPad15,7": "iPad (A16)", "iPad15,8": "iPad (A16)",
    ]

    static func name(_ productType: String) -> String {
        table[productType] ?? productType
    }
}
