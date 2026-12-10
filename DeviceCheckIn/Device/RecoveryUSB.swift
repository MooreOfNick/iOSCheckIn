import Foundation
import IOKit
import IOUSBHost

/// Gets a device out of recovery mode without erasing it: tells iBoot "auto-boot true", saves
/// that, and reboots (the same commands as `irecovery -n`). Sent as USB control requests.
enum RecoveryUSB {
    #if DEBUG
    static var simulate = false   // debug scenario: pretend the USB commands worked
    #endif

    enum Failure: LocalizedError {
        case gone
        case busy(String)
        var errorDescription: String? {
            switch self {
            case .gone: return "The device isn't connected in recovery mode any more."
            case .busy(let s): return "Another app is using the device (\(s)). Close Finder's “update or restore” "
                + "message and quit Apple Configurator, then try again."
            }
        }
    }

    static func restartNormally(registryID: UInt64) throws {
        #if DEBUG
        if simulate { return }
        #endif
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IORegistryEntryIDMatching(registryID))
        guard service != 0 else { throw Failure.gone }
        defer { IOObjectRelease(service) }

        let dev: IOUSBHostDevice
        do {
            dev = try IOUSBHostDevice(__ioService: service, options: [], queue: nil, interestHandler: nil)
        } catch {
            // Someone else (Finder / Apple Configurator) has it open: politely ask them to let go
            do {
                dev = try IOUSBHostDevice(__ioService: service, options: [.deviceSeize], queue: nil, interestHandler: nil)
            } catch {
                throw Failure.busy(error.localizedDescription)
            }
        }
        defer { dev.destroy() }

        try send(dev, "setenv auto-boot true")
        try send(dev, "saveenv")
        try? send(dev, "reboot")   // the device drops off the bus as it reboots, so errors here are expected
    }

    private static func send(_ dev: IOUSBHostDevice, _ command: String) throws {
        let bytes = Array(command.utf8) + [0]
        let data = NSMutableData(bytes: bytes, length: bytes.count)
        let req = IOUSBDeviceRequest(bmRequestType: 0x40, bRequest: 0, wValue: 0, wIndex: 0, wLength: UInt16(bytes.count))
        var sent = 0
        try dev.__send(req, data: data, bytesTransferred: &sent, completionTimeout: 5)
    }

    /// Fallback using libirecovery's command-line tool if it's installed (brew install libirecovery).
    static var irecoveryPath: String? {
        ["/opt/homebrew/bin/irecovery", "/usr/local/bin/irecovery"].first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    static func restartWithIrecovery(ecid: String) -> (Bool, String) {
        guard let tool = irecoveryPath else { return (false, "irecovery not installed") }
        let (rc, out, err) = Shell.run(tool, ["-i", "0x" + ecid, "-n"], timeout: 30)
        return (rc == 0, out + err)
    }
}
