import ServiceManagement
import SwiftUI

/// macOS remembers this setting, so it is read from there and off until the learner turns it on.
struct LaunchAtLoginRow: View {
    @State private var status = SMAppService.mainApp.status
    @State private var problem: String?

    var body: some View {
        Toggle("Open at login", isOn: Binding(get: { status == .enabled || status == .requiresApproval }, set: { set($0) }))
            // The learner can also change it in System Settings.
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                status = SMAppService.mainApp.status
            }
        if status == .requiresApproval {
            HStack {
                Text("Allow Smart Lookup in System Settings › General › Login Items.").foregroundStyle(.secondary)
                Button("Open") { SMAppService.openSystemSettingsLoginItems() }
            }
        }
        if let problem { Text(problem).foregroundStyle(.red) }
    }

    private func set(_ isOn: Bool) {
        do {
            problem = nil
            try isOn ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister()
        } catch {
            problem = "macOS refused: \(error.localizedDescription)"
        }
        status = SMAppService.mainApp.status
    }
}
