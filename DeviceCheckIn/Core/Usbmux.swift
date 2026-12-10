import Foundation

/// Talks to macOS's usbmuxd (the service Finder and Apple Configurator use to reach iPhones/iPads)
/// and, through it, to the device's lockdownd. Without pairing, lockdownd still answers basic
/// questions (model, iOS version, UDID, ECID, ...) and accepts "EnterRecovery", even when the
/// device is passcode-locked.
enum UsbmuxError: LocalizedError {
    case socket(String)
    case protocolError(String)
    case deviceNotFound
    case refused(String)

    var errorDescription: String? {
        switch self {
        case .socket(let s): return "Connection problem: \(s)"
        case .protocolError(let s): return "Unexpected reply: \(s)"
        case .deviceNotFound: return "The Mac's device service doesn't see this device (yet)."
        case .refused(let s): return "The device said no: \(s)"
        }
    }
}

final class UsbmuxConnection {
    static var socketPath = "/var/run/usbmuxd"
    private let fd: Int32
    private var tag: UInt32 = 1

    init(timeout: TimeInterval = 10) throws {
        fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw UsbmuxError.socket("socket() failed") }
        var one: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
        var tv = timeval(tv_sec: Int(timeout), tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let path = Array(Self.socketPath.utf8)
        withUnsafeMutableBytes(of: &addr.sun_path) { raw in
            for (i, b) in path.prefix(raw.count - 1).enumerated() { raw[i] = b }
        }
        let rc = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard rc == 0 else {
            close(fd)
            throw UsbmuxError.socket("can't reach \(Self.socketPath) (errno \(errno))")
        }
    }

    deinit { close(fd) }

    // MARK: raw IO

    private func writeAll(_ data: Data) throws {
        try data.withUnsafeBytes { (buf: UnsafeRawBufferPointer) in
            var off = 0
            while off < buf.count {
                let n = Darwin.write(fd, buf.baseAddress! + off, buf.count - off)
                guard n > 0 else { throw UsbmuxError.socket("write failed (errno \(errno))") }
                off += n
            }
        }
    }

    private func readExactly(_ count: Int) throws -> Data {
        var data = Data(count: count)
        var off = 0
        try data.withUnsafeMutableBytes { (buf: UnsafeMutableRawBufferPointer) in
            while off < count {
                let n = Darwin.read(fd, buf.baseAddress! + off, count - off)
                if n == 0 { throw UsbmuxError.socket("connection closed") }
                if n < 0 { throw UsbmuxError.socket(errno == EAGAIN ? "timed out" : "read failed (errno \(errno))") }
                off += n
            }
        }
        return data
    }

    // MARK: usbmuxd messages: 16-byte little-endian header (length, version 1, type 8 = plist, tag) + XML plist

    func sendMux(_ dict: [String: Any]) throws {
        var msg = dict
        msg["ClientVersionString"] = "DeviceCheckIn"
        msg["ProgName"] = "DeviceCheckIn"
        let body = try PropertyListSerialization.data(fromPropertyList: msg, format: .xml, options: 0)
        var header = Data()
        for v in [UInt32(16 + body.count), 1, 8, tag] {
            withUnsafeBytes(of: v.littleEndian) { header.append(contentsOf: $0) }
        }
        tag += 1
        try writeAll(header + body)
    }

    func readMux() throws -> [String: Any] {
        let header = try readExactly(16)
        let length = header.withUnsafeBytes { UInt32(littleEndian: $0.loadUnaligned(fromByteOffset: 0, as: UInt32.self)) }
        guard length >= 16, length < 16 * 1024 * 1024 else { throw UsbmuxError.protocolError("bad length \(length)") }
        let body = try readExactly(Int(length) - 16)
        return try Self.plist(body)
    }

    // MARK: lockdownd messages: 4-byte big-endian length + XML plist

    func sendLockdown(_ dict: [String: Any]) throws {
        var msg = dict
        msg["Label"] = "DeviceCheckIn"
        let body = try PropertyListSerialization.data(fromPropertyList: msg, format: .xml, options: 0)
        var header = Data()
        withUnsafeBytes(of: UInt32(body.count).bigEndian) { header.append(contentsOf: $0) }
        try writeAll(header + body)
    }

    func readLockdown() throws -> [String: Any] {
        let header = try readExactly(4)
        let length = header.withUnsafeBytes { UInt32(bigEndian: $0.loadUnaligned(as: UInt32.self)) }
        guard length < 16 * 1024 * 1024 else { throw UsbmuxError.protocolError("bad length \(length)") }
        return try Self.plist(try readExactly(Int(length)))
    }

    func lockdownRequest(_ dict: [String: Any]) throws -> [String: Any] {
        try sendLockdown(dict)
        return try readLockdown()
    }

    static func plist(_ data: Data) throws -> [String: Any] {
        guard let d = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
            throw UsbmuxError.protocolError("not a dictionary")
        }
        return d
    }
}

enum Usbmux {
    struct Device {
        let deviceID: Int
        let udid: String
        let locationID: Int
    }

    /// USB-connected devices usbmuxd knows about (Wi-Fi-synced ones are skipped).
    static func listDevices() throws -> [Device] {
        let c = try UsbmuxConnection()
        try c.sendMux(["MessageType": "ListDevices"])
        let reply = try c.readMux()
        guard let list = reply["DeviceList"] as? [[String: Any]] else {
            throw UsbmuxError.protocolError("no DeviceList")
        }
        return list.compactMap { entry in
            guard let p = entry["Properties"] as? [String: Any],
                  (p["ConnectionType"] as? String ?? "USB") == "USB",
                  let id = (entry["DeviceID"] ?? p["DeviceID"]) as? Int,
                  let sn = p["SerialNumber"] as? String else { return nil }
            return Device(deviceID: id, udid: sn, locationID: p["LocationID"] as? Int ?? 0)
        }
    }

    /// Wait for usbmuxd to see the device (it can lag the USB attach by a few seconds).
    static func find(udid: String, waitUpTo seconds: Double = 12) throws -> Device {
        let key = Fmt.udidKey(udid)
        let deadline = Date().addingTimeInterval(seconds)
        var lastError: Error = UsbmuxError.deviceNotFound
        repeat {
            do {
                if let d = try listDevices().first(where: { Fmt.udidKey($0.udid) == key }) { return d }
                lastError = UsbmuxError.deviceNotFound
            } catch { lastError = error }
            Thread.sleep(forTimeInterval: 0.5)
        } while Date() < deadline
        throw lastError
    }

    /// Open a connection to the device's lockdownd (port 62078).
    static func connectLockdown(_ device: Device) throws -> UsbmuxConnection {
        let c = try UsbmuxConnection()
        try c.sendMux(["MessageType": "Connect", "DeviceID": device.deviceID,
                       "PortNumber": Int(UInt16(62078).byteSwapped)])
        let r = try c.readMux()
        let code = r["Number"] as? Int ?? -1
        guard code == 0 else { throw UsbmuxError.refused("connect result \(code)") }
        return c
    }
}

enum Lockdown {
    /// Keys we ask for one by one in case the full dump leaves them out. Most are only answered
    /// for a paired (trusted) Mac, so on a locked device expect them to be missing.
    static let extraKeys = ["SerialNumber", "InternationalMobileEquipmentIdentity",
                            "InternationalMobileEquipmentIdentity2", "PhoneNumber",
                            "IntegratedCircuitCardIdentity", "ProductType", "UniqueChipID"]

    static func read(udid: String) throws -> (facts: DeviceFacts, raw: [String: Any]) {
        let dev = try Usbmux.find(udid: udid)
        let c = try Usbmux.connectLockdown(dev)
        var values: [String: Any] = [:]
        let all = try c.lockdownRequest(["Request": "GetValue"])
        if let v = all["Value"] as? [String: Any] { values = v }
        for key in extraKeys where values[key] == nil {
            if let r = try? c.lockdownRequest(["Request": "GetValue", "Key": key]), let v = r["Value"] {
                values[key] = v
            }
        }
        return (facts(values, udid: udid), values)
    }

    static func facts(_ v: [String: Any], udid: String) -> DeviceFacts {
        func s(_ k: String) -> String { (v[k] as? String) ?? (v[k].map { "\($0)" } ?? "") }
        var f = DeviceFacts()
        f.udid = s("UniqueDeviceID").isEmpty ? udid : s("UniqueDeviceID")
        if let n = v["UniqueChipID"] as? NSNumber { f.ecid = Fmt.ecid(n.uint64Value) }
        f.serial = s("SerialNumber")
        f.productType = s("ProductType")
        f.deviceName = s("DeviceName")
        f.osVersion = s("ProductVersion")
        f.imei = s("InternationalMobileEquipmentIdentity")
        f.imei2 = s("InternationalMobileEquipmentIdentity2")
        f.phone = s("PhoneNumber")
        f.iccid = s("IntegratedCircuitCardIdentity")
        if let t = v["TelephonyCapability"] as? Bool { f.cellular = t }
        return f
    }

    /// Ask the device to restart into recovery mode. Works without pairing or unlocking.
    static func enterRecovery(udid: String) throws {
        let dev = try Usbmux.find(udid: udid, waitUpTo: 5)
        let c = try Usbmux.connectLockdown(dev)
        let r = try c.lockdownRequest(["Request": "EnterRecovery"])
        if let err = r["Error"] as? String { throw UsbmuxError.refused(err) }
    }
}
