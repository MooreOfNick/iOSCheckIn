#if DEBUG
import AppKit

/// Debug builds only: fake device cards and a self-screenshot, for checking the layout without
/// a device. Set DEVICECHECKIN_DEMO=1 and/or DEVICECHECKIN_SNAPSHOT=/path/shot.png.
enum DebugPreview {
    static func run(_ manager: DeviceManager) {
        let env = ProcessInfo.processInfo.environment
        if env["DEVICECHECKIN_DEMO"] != nil { manager.injectDemoDevices() }
        if let sock = env["DEVICECHECKIN_SIMULATE"] { simulate(manager, socket: sock) }
        if let path = env["DEVICECHECKIN_SNAPSHOT"] {
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
                for (i, w) in NSApp.windows.enumerated() where w.isVisible {
                    guard let v = w.contentView?.superview ?? w.contentView,
                          let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { continue }
                    v.cacheDisplay(in: v.bounds, to: rep)
                    let url = URL(fileURLWithPath: i == 0 ? path : path.replacingOccurrences(of: ".png", with: "-\(i).png"))
                    try? rep.representation(using: .png, properties: [:])?.write(to: url)
                    // Second capture straight from the layer tree (catches layer-only content)
                    if let layer = v.layer {
                        let scale = w.backingScaleFactor
                        let px = NSSize(width: v.bounds.width * scale, height: v.bounds.height * scale)
                        if let ctx = CGContext(data: nil, width: Int(px.width), height: Int(px.height), bitsPerComponent: 8,
                                               bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                               bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) {
                            ctx.scaleBy(x: scale, y: scale)
                            if !v.isFlipped { } else { ctx.translateBy(x: 0, y: v.bounds.height); ctx.scaleBy(x: 1, y: -1) }
                            layer.render(in: ctx)
                            if let cg = ctx.makeImage() {
                                let r2 = NSBitmapImageRep(cgImage: cg)
                                try? r2.representation(using: .png, properties: [:])?
                                    .write(to: URL(fileURLWithPath: url.path.replacingOccurrences(of: ".png", with: "-layer.png")))
                            }
                        }
                    }
                }
                if env["DEVICECHECKIN_QUIT"] != nil { NSApp.terminate(nil) }
            }
        }
    }
}

extension DebugPreview {
    /// Scripted run of a locked iPhone going through the recovery round trip, against
    /// Tests/fake_usbmuxd.py. Writes each step to the activity log.
    static func simulate(_ m: DeviceManager, socket: String) {
        UsbmuxConnection.socketPath = socket
        RecoveryUSB.simulate = true
        let udid = "00008110001A2B3C4D5E6F70"
        let rec = "SDOM:01 CPID:8110 CPRV:11 CPFM:03 SCEP:01 BDID:0C ECID:001A2B3C4D5E6F70 IBFL:3C SRNM:[F2LXK1ABCD12] IMEI:[351234567890123]"
        // Only the simulated device's card (a real device may be plugged in too)
        let simIDs: Set<UInt64> = [1001, 1002, 1003]
        var simCard: UUID?
        func card() -> ConnectedDevice? { m.devices.first { $0.id == simCard } ?? m.devices.first { simIDs.contains($0.registryID ?? 0) } }
        func step(_ name: String) {
            if simCard == nil { simCard = card()?.id }
            let d = m.devices.filter { $0.id == simCard }.map { "\($0.title) [\($0.state)] reg=\($0.registryID.map(String.init) ?? "nil") msg=\($0.message)" }
            ActivityLog.write("SIM \(name): \(d.joined(separator: " | "))")
        }
        func wait(_ cond: @escaping () -> Bool, then: @escaping () -> Void, tries: Int = 120) {
            if cond() || tries == 0 { then() } else {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { wait(cond, then: then, tries: tries - 1) }
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            m.attached(USBDevice(registryID: 1001, productID: 0x12A8, serialString: udid, productName: "iPhone", locationID: 0x01100000, mode: .normal))
            wait({ card()?.state == .needsRecovery }) {
                step("1 locked device read")
                m.readViaRecovery(simCard!)
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                    step("2 asked to enter recovery")
                    m.detached(1001)
                    step("3 unplugged by reboot")
                    m.attached(USBDevice(registryID: 1002, productID: 0x1281, serialString: rec, productName: "Apple Mobile Device (Recovery Mode)", locationID: 0x01100000, mode: .recovery))
                    step("4 arrived in recovery")
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                        step("5 restart sent")
                        m.detached(1002)
                        m.attached(USBDevice(registryID: 1003, productID: 0x12A8, serialString: udid, productName: "iPhone", locationID: 0x01100000, mode: .normal))
                        wait({ card()?.state == .done || card()?.state == .attention }) {
                            step("6 back in normal mode")
                            let simCards = m.devices.filter { simIDs.contains($0.registryID ?? 0) || $0.id == simCard }.count
                            ActivityLog.write("SIM cards=\(simCards) records=\(m.store.records.filter { $0.serial == "F2LXK1ABCD12" }.count)")
                        }
                    }
                }
            }
        }
    }
}

extension DeviceManager {
    func injectDemoDevices() {
        let recs = store.records
        func card(_ title: String, _ mode: USBMode, _ state: DeviceState, _ msg: String, _ rec: CheckIn?) -> ConnectedDevice {
            var d = ConnectedDevice(registryID: 1, mode: mode, title: title)
            d.state = state; d.message = msg; d.checkInID = rec?.id; d.ecid = rec?.ecid ?? ""
            return d
        }
        devices = [
            card("iPhone", .normal, .done, "Done. It restarted normally - you can unplug it.", recs.first),
            card("iPhone", .normal, .needsRecovery, "Locked: the serial and IMEI aren't available. Read them in recovery mode - the device restarts, nothing is erased.", recs.count > 1 ? recs[1] : nil),
            card("Device in recovery mode", .recovery, .exitingRecovery, "Serial and IMEI read. Restarting it normally…", nil),
            card("iPhone / iPad", .normal, .reading, "Reading the device…", nil),
        ]
    }
}
#endif
