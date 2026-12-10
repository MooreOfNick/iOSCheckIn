import SwiftUI

@main
struct DeviceCheckInApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var store: CheckInStore
    @StateObject private var manager: DeviceManager

    init() {
        Pref.register()
        let s = CheckInStore()
        _store = StateObject(wrappedValue: s)
        _manager = StateObject(wrappedValue: DeviceManager(store: s))
    }

    var body: some Scene {
        Window("Device Check-In", id: "main") {
            ContentView()
                .environmentObject(store)
                .environmentObject(manager)
                .frame(minWidth: 980, minHeight: 560)
                .onAppear {
                    manager.start()
                    #if DEBUG
                    DebugPreview.run(manager)
                    #endif
                }
        }
        .defaultSize(width: 1250, height: 780)
        .commands {
            CommandGroup(after: .help) {
                Button("Show Activity Log") { NSWorkspace.shared.open(ActivityLog.url) }
            }
        }

        Settings {
            SettingsView().environmentObject(store)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
