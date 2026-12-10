import Foundation
import SwiftUI

/// All check-ins, saved as JSON in ~/Library/Application Support/Device Check-In/. Use on the main thread.
final class CheckInStore: ObservableObject {
    @Published private(set) var records: [CheckIn] = []
    @Published var loadError: String?

    let folder: URL
    private var fileURL: URL { folder.appendingPathComponent("checkins.json") }

    init(folder: URL? = nil) {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        // DEVICECHECKIN_FOLDER lets a test run use a scratch folder instead of the real data
        let override = ProcessInfo.processInfo.environment["DEVICECHECKIN_FOLDER"].map { URL(fileURLWithPath: $0, isDirectory: true) }
        self.folder = folder ?? override ?? base.appendingPathComponent("Device Check-In", isDirectory: true)
        try? FileManager.default.createDirectory(at: self.folder, withIntermediateDirectories: true)
        load()
    }

    private static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return e
    }()

    private static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    func load() {
        guard let data = try? Data(contentsOf: fileURL) else { return }
        do {
            records = try Self.decoder.decode([CheckIn].self, from: data)
        } catch {
            // Keep the unreadable file aside instead of overwriting it
            let aside = folder.appendingPathComponent("checkins-unreadable-\(Int(Date().timeIntervalSince1970)).json")
            try? FileManager.default.copyItem(at: fileURL, to: aside)
            loadError = "Couldn't read saved check-ins (a copy was kept as \(aside.lastPathComponent)): \(error.localizedDescription)"
        }
    }

    private func save() {
        do {
            let data = try Self.encoder.encode(records)
            // One rolling backup of the previous version
            let bak = folder.appendingPathComponent("checkins.backup.json")
            if FileManager.default.fileExists(atPath: fileURL.path) {
                try? FileManager.default.removeItem(at: bak)
                try? FileManager.default.copyItem(at: fileURL, to: bak)
            }
            try data.write(to: fileURL, options: .atomic)
        } catch {
            loadError = "Couldn't save check-ins: \(error.localizedDescription)"
        }
    }

    func record(_ id: UUID) -> CheckIn? { records.first { $0.id == id } }

    func update(_ id: UUID, _ change: (inout CheckIn) -> Void) {
        guard let i = records.firstIndex(where: { $0.id == id }) else { return }
        change(&records[i])
        records[i].updatedAt = Date()
        save()
    }

    func add(_ r: CheckIn) {
        records.append(r)
        save()
    }

    func delete(_ ids: Set<UUID>) {
        records.removeAll { ids.contains($0.id) }
        save()
    }

    /// Same device already checked in today? Matched by ECID, UDID or serial.
    func todaysRecord(ecid: String, udid: String, serial: String) -> UUID? {
        let cal = Calendar.current
        let e = Fmt.ecid(ecid), u = Fmt.udidKey(udid), s = serial.uppercased()
        return records.last { r in
            cal.isDateInToday(r.checkedInAt) &&
            ((!e.isEmpty && r.ecid == e) || (!u.isEmpty && Fmt.udidKey(r.udid) == u) || (!s.isEmpty && r.serial == s))
        }?.id
    }

    /// Most recent earlier check-in of the same device (not today).
    func previousCheckIn(of r: CheckIn) -> CheckIn? {
        records.filter { o in
            o.id != r.id && !Calendar.current.isDateInToday(o.checkedInAt) &&
            ((!r.serial.isEmpty && o.serial == r.serial) || (!r.ecid.isEmpty && o.ecid == r.ecid))
        }.max { $0.checkedInAt < $1.checkedInAt }
    }

    /// Find today's record for this device or start a new one, then merge the facts in.
    @discardableResult
    func upsert(_ f: DeviceFacts, source: String) -> UUID {
        if let id = todaysRecord(ecid: f.ecid, udid: f.udid, serial: f.serial) {
            update(id) { $0.merge(f, source: source) }
            return id
        }
        var r = CheckIn()
        r.merge(f, source: source)
        if let prev = previousCheckIn(of: r) {
            r.addNote("Checked in before on \(Exporter.dateFormat.string(from: prev.checkedInAt)).")
        }
        add(r)
        return r.id
    }
}
