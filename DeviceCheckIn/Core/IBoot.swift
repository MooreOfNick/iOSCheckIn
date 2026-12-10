import Foundation

/// A device in recovery mode (iBoot) puts its details in the USB serial-number string, e.g.
/// "SDOM:01 CPID:8030 CPRV:11 CPFM:03 SCEP:01 BDID:0C ECID:001A2B3C4D5E6F70 IBFL:3C SRNM:[F2LXK1ABCD12] IMEI:[351234567890123]"
/// SRNM is the serial number. DFU mode has the same format but without SRNM/IMEI.
enum IBoot {
    static func parse(_ s: String) -> [String: String] {
        var out: [String: String] = [:]
        let re = try! NSRegularExpression(pattern: #"([A-Z]{4}):(\[[^\]]*\]|\S+)"#)
        let ns = s as NSString
        for m in re.matches(in: s, range: NSRange(location: 0, length: ns.length)) {
            let key = ns.substring(with: m.range(at: 1))
            var val = ns.substring(with: m.range(at: 2))
            if val.hasPrefix("[") && val.hasSuffix("]") { val = String(val.dropFirst().dropLast()) }
            out[key] = val
        }
        return out
    }

    static func isIBootString(_ s: String) -> Bool {
        let p = parse(s)
        return p["CPID"] != nil && p["ECID"] != nil
    }

    static func facts(_ s: String) -> DeviceFacts {
        let p = parse(s)
        var f = DeviceFacts()
        f.ecid = Fmt.ecid(p["ECID"])
        f.serial = (p["SRNM"] ?? "").uppercased()
        f.imei = Fmt.id(p["IMEI"])
        if !f.imei.isEmpty { f.cellular = true }
        return f
    }
}

/// USB product IDs Apple uses for iPhone/iPad in their different modes.
enum USBMode: String {
    case normal = "Normal"
    case recovery = "Recovery mode"
    case dfu = "DFU mode"

    static func from(productID: Int, serial: String) -> USBMode? {
        switch productID {
        case 0x1280...0x1283: return .recovery
        case 0x1222, 0x1227: return .dfu
        case 0x1290...0x12AF: return IBoot.isIBootString(serial) ? .recovery : .normal
        default:
            if IBoot.isIBootString(serial) { return IBoot.parse(serial)["SRNM"] == nil ? .dfu : .recovery }
            return nil   // keyboards, displays, chargers, ...
        }
    }
}
