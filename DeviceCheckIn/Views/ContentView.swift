import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @EnvironmentObject var store: CheckInStore
    @EnvironmentObject var manager: DeviceManager

    enum Show: String, CaseIterable, Identifiable {
        case today = "Today", week = "Last 7 Days", open = "Not Finished", all = "All"
        var id: Self { self }
    }

    @State private var show: Show = .today
    @State private var search = ""
    @State private var selection = Set<UUID>()
    @State private var sortOrder = [KeyPathComparator(\CheckIn.checkedInAt, order: .reverse)]
    @State private var showAdd = false
    @State private var confirmDelete: Set<UUID>?
    @State private var message: String?
    @State private var pendingExportXLSX: Bool?
    #if DEBUG
    @Environment(\.openSettings) private var openSettings
    #endif

    var rows: [CheckIn] {
        let cal = Calendar.current
        let weekAgo = cal.date(byAdding: .day, value: -7, to: Date())!
        let q = search.trimmingCharacters(in: .whitespaces).lowercased()
        let qDigits = Fmt.digits(q)
        return store.records.filter { r in
            switch show {
            case .today: if !cal.isDateInToday(r.checkedInAt) { return false }
            case .week: if r.checkedInAt < weekAgo { return false }
            case .open: if r.allDone { return false }
            case .all: break
            }
            guard !q.isEmpty else { return true }
            let text = [r.serial, r.displayModel, r.deviceName, r.assignedUser, r.notes, r.udid].joined(separator: " ").lowercased()
            if text.contains(q) { return true }
            if qDigits.count >= 4 {
                return [r.imei, r.imei2, r.phone, r.phone2, r.iccid, r.iccid2].contains { Fmt.digits($0).contains(qDigits) }
            }
            return false
        }.sorted(using: sortOrder)
    }

    var body: some View {
        VStack(spacing: 0) {
            ConnectedDevicesView()
            Divider()
            HStack(spacing: 0) {
                HistoryTable(rows: rows, selection: $selection, sortOrder: $sortOrder, onDelete: { confirmDelete = $0 })
                if selection.count == 1, let id = selection.first, store.record(id) != nil {
                    Divider()
                    DetailView(recordID: id, onDelete: { confirmDelete = [id] })
                        .frame(width: 360)
                        .id(id)
                }
            }
            Divider()
            statusBar
        }
        .searchable(text: $search, placement: .toolbar, prompt: "Serial, IMEI, phone, user")
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Picker("Show", selection: $show) {
                    ForEach(Show.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
            ToolbarItemGroup(placement: .primaryAction) {
                Button { showAdd = true } label: { Label("Add Manually", systemImage: "square.and.pencil") }
                    .help("Check in a device by typing its serial / IMEI")
                Menu {
                    Button("Excel Workbook (.xlsx)…") { pendingExportXLSX = true }
                    Button("CSV File…") { pendingExportXLSX = false }
                } label: { Label("Export", systemImage: "square.and.arrow.up") }
                    .help("Export the devices shown in the list")
            }
        }
        .sheet(isPresented: $showAdd) { ManualAddView { selection = [$0] } }
        #if DEBUG
        .onAppear {
            if ProcessInfo.processInfo.environment["DEVICECHECKIN_SHOW_ALL"] != nil { show = .all }
            if ProcessInfo.processInfo.environment["DEVICECHECKIN_SETTINGS_TAB"] != nil { openSettings() }
            if ProcessInfo.processInfo.environment["DEVICECHECKIN_SELECT_FIRST"] != nil, let f = rows.first { selection = [f.id] }
        }
        #endif
        .confirmationDialog("Export device identifiers?", isPresented: Binding(get: { pendingExportXLSX != nil }, set: { if !$0 { pendingExportXLSX = nil } })) {
            Button("Continue to Save") {
                guard let xlsx = pendingExportXLSX else { return }
                pendingExportXLSX = nil
                export(xlsx: xlsx)
            }
            Button("Cancel", role: .cancel) { pendingExportXLSX = nil }
        } message: {
            Text("The export includes device and personal data such as serial numbers, IMEIs, phone numbers, SIM identifiers, UDIDs, and assigned users. Save and share the file carefully.")
        }
        .confirmationDialog(deleteTitle, isPresented: Binding(get: { confirmDelete != nil }, set: { if !$0 { confirmDelete = nil } })) {
            Button("Delete", role: .destructive) {
                if let ids = confirmDelete { store.delete(ids); selection.subtract(ids) }
                confirmDelete = nil
            }
        } message: { Text("This can't be undone.") }
        .alert("Device Check-In", isPresented: Binding(get: { message != nil || store.loadError != nil },
                                                      set: { if !$0 { message = nil; store.loadError = nil } })) {
            Button("OK") {}
        } message: { Text(message ?? store.loadError ?? "") }
    }

    private var deleteTitle: String {
        let n = confirmDelete?.count ?? 0
        return n == 1 ? "Delete this check-in?" : "Delete \(n) check-ins?"
    }

    private var statusBar: some View {
        let today = store.records.filter { Calendar.current.isDateInToday($0.checkedInAt) }
        return HStack(spacing: 16) {
            Label("\(today.count) checked in today", systemImage: "tray.and.arrow.down")
            Label("\(today.filter { !$0.isComplete }.count) missing serial / IMEI", systemImage: "exclamationmark.triangle")
            Label("\(store.records.filter { !$0.allDone }.count) not finished (carrier / Jamf / ABM)", systemImage: "checklist")
            Spacer()
            Text("\(rows.count) shown")
        }
        .font(.callout)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }

    private func export(xlsx: Bool) {
        let list = rows.sorted { $0.checkedInAt < $1.checkedInAt }
        guard !list.isEmpty else { message = "Nothing to export - the list is empty."; return }
        let panel = NSSavePanel()
        let day = Exporter.dateFormat.string(from: Date()).prefix(10)
        panel.nameFieldStringValue = "Device Check-ins \(day).\(xlsx ? "xlsx" : "csv")"
        panel.allowedContentTypes = [xlsx ? UTType(filenameExtension: "xlsx")! : .commaSeparatedText]
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            if xlsx { try Exporter.writeXLSX(list, to: url) } else { try Exporter.writeCSV(list, to: url) }
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } catch {
            message = "Export failed: \(error.localizedDescription)"
        }
    }
}

extension CheckIn {
    var completeRank: Int { isComplete ? 1 : 0 }
}
