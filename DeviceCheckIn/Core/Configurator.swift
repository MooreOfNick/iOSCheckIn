import Foundation

/// Runs a command with a time limit and returns (exit code, stdout, stderr).
enum Shell {
    static func run(_ exe: String, _ args: [String], timeout: TimeInterval = 30) -> (Int32, String, String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: exe)
        p.arguments = args
        let out = Pipe(), err = Pipe()
        p.standardOutput = out
        p.standardError = err
        do { try p.run() } catch { return (-1, "", error.localizedDescription) }
        // Read while it runs so a big output can't block the pipe
        var outData = Data(), errData = Data()
        let group = DispatchGroup()
        group.enter(); DispatchQueue.global().async { outData = out.fileHandleForReading.readDataToEndOfFile(); group.leave() }
        group.enter(); DispatchQueue.global().async { errData = err.fileHandleForReading.readDataToEndOfFile(); group.leave() }
        let timer = DispatchWorkItem { if p.isRunning { p.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: timer)
        p.waitUntilExit()
        timer.cancel()
        group.wait()
        return (p.terminationStatus, String(decoding: outData, as: UTF8.self), String(decoding: errData, as: UTF8.self))
    }
}

/// Apple Configurator's command-line tool. Gets the full details (serial, IMEI, phone, ICCID) when
/// the Mac is trusted by the device, or when the device is supervised and we hold its supervision
/// identity. On a locked, untrusted device it simply returns nothing useful.
enum Configurator {
    static let path = "/Applications/Apple Configurator.app/Contents/MacOS/cfgutil"
    static var isInstalled: Bool { FileManager.default.isExecutableFile(atPath: path) }

    static let props = ["serialNumber", "IMEI", "IMEI2", "phoneNumber", "phoneNumber2", "ICCID", "ICCID2",
                        "deviceType", "name", "firmwareVersion", "isSupervised", "UDID"]

    static func read(ecid: String, cert: String, key: String, timeout: TimeInterval = 20) -> (facts: DeviceFacts, log: String) {
        guard isInstalled, !ecid.isEmpty else { return (DeviceFacts(), "cfgutil not available") }
        var args = ["--format", "JSON"]
        if !cert.isEmpty, !key.isEmpty {
            args += ["-C", (cert as NSString).expandingTildeInPath, "-K", (key as NSString).expandingTildeInPath]
        }
        args += ["-e", "0x" + ecid, "get"] + props
        let (rc, out, err) = Shell.run(path, args, timeout: timeout)
        let log = "cfgutil rc=\(rc) out=\(out.prefix(1500)) err=\(err.prefix(300))"
        return (facts(fromJSON: out, ecid: ecid), log)
    }

    /// cfgutil JSON looks like {"Command":"get","Output":{"0x1A2B…":{"serialNumber":"…",…}},"Type":"CommandOutput"}.
    /// Be forgiving about the exact shape.
    static func facts(fromJSON json: String, ecid: String) -> DeviceFacts {
        guard let data = json.data(using: .utf8),
              let top = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let output = top["Output"] as? [String: Any] else { return DeviceFacts() }
        let devices = output.compactMap { (k, v) -> (String, [String: Any])? in
            guard k != "Errors", let d = v as? [String: Any] else { return nil }   // errors sit inside Output
            return (k, d)
        }
        let mine = devices.first { Fmt.ecid($0.0) == Fmt.ecid(ecid) }?.1 ?? (devices.count == 1 ? devices[0].1 : [:])
        func s(_ k: String) -> String {
            if let v = mine[k] as? String { return v }
            if let v = mine[k] as? NSNumber, !(mine[k] is Bool) { return v.stringValue }
            return ""   // errors come back as dictionaries; ignore them
        }
        var f = DeviceFacts()
        f.serial = s("serialNumber")
        f.imei = s("IMEI"); f.imei2 = s("IMEI2")
        f.phone = s("phoneNumber"); f.phone2 = s("phoneNumber2")
        f.iccid = s("ICCID"); f.iccid2 = s("ICCID2")
        f.productType = s("deviceType")
        f.deviceName = s("name")
        f.osVersion = s("firmwareVersion")
        f.udid = s("UDID")
        f.supervised = mine["isSupervised"] as? Bool
        return f
    }
}
