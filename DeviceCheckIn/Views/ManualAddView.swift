import SwiftUI

/// Check in a device by typing (or scanning) its details: devices that won't connect, DFU mode, etc.
struct ManualAddView: View {
    @EnvironmentObject var manager: DeviceManager
    @Environment(\.dismiss) private var dismiss
    var onAdded: (UUID) -> Void

    @State private var serial = ""
    @State private var imei = ""
    @State private var phone = ""
    @State private var model = ""
    @State private var notes = ""

    private var canAdd: Bool { !serial.trimmingCharacters(in: .whitespaces).isEmpty || !Fmt.id(imei).isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Add a Device by Hand").font(.title2.weight(.semibold))
            Text("The serial is on the SIM tray, in Settings > General > About, or on the box. A barcode scanner works in these fields.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Form {
                TextField("Serial number", text: $serial)
                TextField("IMEI", text: $imei)
                TextField("Phone number", text: $phone)
                TextField("Model (optional)", text: $model)
                TextField("Notes (optional)", text: $notes)
            }
            .formStyle(.grouped)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Add") {
                    var f = DeviceFacts()
                    f.serial = serial.trimmingCharacters(in: .whitespaces).uppercased()
                    f.imei = imei
                    f.phone = phone
                    f.model = model.trimmingCharacters(in: .whitespaces)
                    onAdded(manager.addManually(f, notes: notes.trimmingCharacters(in: .whitespaces)))
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!canAdd)
            }
        }
        .padding(20)
        .frame(width: 460)
    }
}
