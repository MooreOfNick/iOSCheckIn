import SwiftUI

/// Every check-in, with tick boxes for the three removal steps.
struct HistoryTable: View {
    @EnvironmentObject var store: CheckInStore
    let rows: [CheckIn]
    @Binding var selection: Set<UUID>
    @Binding var sortOrder: [KeyPathComparator<CheckIn>]
    var onDelete: (Set<UUID>) -> Void

    var body: some View {
        Table(rows, selection: $selection, sortOrder: $sortOrder) {
            TableColumn("Checked In", value: \.checkedInAt) { r in
                Text(r.checkedInAt, format: .dateTime.month(.abbreviated).day().hour().minute())
            }
            .width(min: 100, ideal: 120)

            TableColumn("", value: \.completeRank) { r in
                Image(systemName: r.isComplete ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(r.isComplete ? .green : .orange)
                    .help(r.isComplete ? "Has the serial and IMEI" : "Missing " + r.missing.joined(separator: ", "))
            }
            .width(22)

            TableColumn("Model", value: \.displayModel) { r in Text(r.displayModel) }
                .width(min: 90, ideal: 130)

            TableColumn("Serial", value: \.serial) { r in mono(r.serial) }
                .width(min: 100, ideal: 125)

            TableColumn("IMEI", value: \.imei) { r in
                mono(r.imei2.isEmpty ? r.imei : r.imei + " +1").help(r.imei2.isEmpty ? r.imei : "\(r.imei)\n\(r.imei2)")
            }
            .width(min: 120, ideal: 160)

            TableColumn("Phone", value: \.phone) { r in mono(r.phone) }
                .width(min: 90, ideal: 110)

            TableColumn("Carrier") { r in tick(r, \.carrierDone, "Line cancelled with the carrier") }
                .width(52)
            TableColumn("Jamf") { r in tick(r, \.jamfDone, "Removed from Jamf") }
                .width(40)
            TableColumn("ABM") { r in tick(r, \.abmDone, "Released from Apple Business Manager") }
                .width(40)

            TableColumn("Notes", value: \.notes) { r in
                Text(r.notes).lineLimit(1).foregroundStyle(.secondary).help(r.notes)
            }
        }
        .contextMenu(forSelectionType: UUID.self) { ids in
            let chosen = store.records.filter { ids.contains($0.id) }
            Button("Copy Serial Numbers") { copy(chosen.map(\.serial)) }
            Button("Copy IMEIs") { copy(chosen.flatMap { [$0.imei, $0.imei2] }) }
            Button("Copy Phone Numbers") { copy(chosen.flatMap { [$0.phone, $0.phone2] }) }
            Divider()
            Menu("Mark As") {
                Button("Carrier Line Cancelled") { mark(ids, \.carrierDone) }
                Button("Removed from Jamf") { mark(ids, \.jamfDone) }
                Button("Released from ABM") { mark(ids, \.abmDone) }
            }
            Divider()
            Button("Delete…", role: .destructive) { onDelete(ids) }
        }
        .onDeleteCommand { if !selection.isEmpty { onDelete(selection) } }
    }

    private func mono(_ s: String) -> Text {
        Text(s).font(.body.monospaced())
    }

    private func tick(_ r: CheckIn, _ kp: WritableKeyPath<CheckIn, Bool>, _ help: String) -> some View {
        Toggle(help, isOn: Binding(get: { r[keyPath: kp] }, set: { v in store.update(r.id) { $0[keyPath: kp] = v } }))
            .toggleStyle(.checkbox)
            .labelsHidden()
            .help(help)
    }

    private func copy(_ values: [String]) {
        let text = values.filter { !$0.isEmpty }.joined(separator: "\n")
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    private func mark(_ ids: Set<UUID>, _ kp: WritableKeyPath<CheckIn, Bool>) {
        for id in ids { store.update(id) { $0[keyPath: kp] = true } }
    }
}
