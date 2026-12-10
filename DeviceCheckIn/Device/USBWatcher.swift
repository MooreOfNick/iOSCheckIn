import Foundation
import IOKit
import IOKit.usb

/// An Apple iPhone/iPad seen on USB, in any mode.
struct USBDevice {
    let registryID: UInt64
    let productID: Int
    let serialString: String   // UDID in normal mode; "CPID:… ECID:… SRNM:[…]" in recovery/DFU
    let productName: String
    let locationID: UInt32
    let mode: USBMode
}

/// Watches the USB bus (IOKit) for iPhones/iPads being plugged in and unplugged, in normal,
/// recovery and DFU mode. Calls back on the main queue.
final class USBWatcher {
    var onAttach: ((USBDevice) -> Void)?
    var onDetach: ((UInt64) -> Void)?

    private var port: IONotificationPortRef?
    private var addedIter: io_iterator_t = 0
    private var removedIter: io_iterator_t = 0
    private var known: Set<UInt64> = []

    /// All USB devices. (USB matching rules don't allow idVendor on its own - it silently matches
    /// nothing - so Apple devices are picked out in describe() instead.)
    private static func matching() -> CFMutableDictionary {
        IOServiceMatching("IOUSBHostDevice")
    }

    func start() {
        guard port == nil else { return }
        port = IONotificationPortCreate(kIOMainPortDefault)
        IONotificationPortSetDispatchQueue(port, .main)
        let me = Unmanaged.passUnretained(self).toOpaque()

        IOServiceAddMatchingNotification(port, kIOFirstMatchNotification, Self.matching(), { ctx, iter in
            Unmanaged<USBWatcher>.fromOpaque(ctx!).takeUnretainedValue().added(iter)
        }, me, &addedIter)
        added(addedIter)   // devices already plugged in + arm the notification

        IOServiceAddMatchingNotification(port, kIOTerminatedNotification, Self.matching(), { ctx, iter in
            Unmanaged<USBWatcher>.fromOpaque(ctx!).takeUnretainedValue().removed(iter)
        }, me, &removedIter)
        removed(removedIter)
    }

    private func added(_ iter: io_iterator_t) {
        while case let s = IOIteratorNext(iter), s != 0 {
            defer { IOObjectRelease(s) }
            guard let d = Self.describe(s) else { continue }
            known.insert(d.registryID)
            onAttach?(d)
        }
    }

    private func removed(_ iter: io_iterator_t) {
        while case let s = IOIteratorNext(iter), s != 0 {
            defer { IOObjectRelease(s) }
            var id: UInt64 = 0
            IORegistryEntryGetRegistryEntryID(s, &id)
            if known.remove(id) != nil { onDetach?(id) }
        }
    }

    static func prop(_ s: io_service_t, _ key: String) -> Any? {
        IORegistryEntryCreateCFProperty(s, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
    }

    static func describe(_ s: io_service_t) -> USBDevice? {
        guard (prop(s, "idVendor") as? NSNumber)?.intValue == 0x05AC else { return nil }   // Apple only
        let pid = (prop(s, "idProduct") as? NSNumber)?.intValue ?? 0
        let serial = (prop(s, "USB Serial Number") ?? prop(s, "kUSBSerialNumberString")) as? String ?? ""
        let name = (prop(s, "USB Product Name") ?? prop(s, "kUSBProductString")) as? String ?? ""
        guard let mode = USBMode.from(productID: pid, serial: serial) else { return nil }
        var id: UInt64 = 0
        IORegistryEntryGetRegistryEntryID(s, &id)
        let loc = (prop(s, "locationID") as? NSNumber)?.uint32Value ?? 0
        return USBDevice(registryID: id, productID: pid, serialString: serial, productName: name, locationID: loc, mode: mode)
    }
}
