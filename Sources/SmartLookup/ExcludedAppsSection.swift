import AppKit
import LookupCore
import SwiftUI
import UniformTypeIdentifiers

/// The apps that are never read.
struct ExcludedAppsSection: View {
    private struct ExcludedApp: Identifiable {
        var id, name: String
    }

    let preferences: Preferences

    @State private var problem: String?

    /// Password managers that are not installed would only make the list long.
    private var apps: [ExcludedApp] {
        preferences.excludedApps.compactMap { id in
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
                return ExcludedApp(id: id, name: FileManager.default.displayName(atPath: url.path(percentEncoded: false)))
            }
            return Preferences.passwordManagers.contains(id) ? nil : ExcludedApp(id: id, name: id)
        }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    var body: some View {
        Section {
            ForEach(apps) { app in
                LabeledContent(app.name) {
                    Button("Remove") { preferences.allow(app.id) }.accessibilityLabel("Remove \(app.name)")
                }
            }
            HStack {
                Button("Add App…", action: add)
                if let problem { Text(problem).foregroundStyle(.red) }
            }
        } header: {
            Text("Apps that are never read")
        } footer: {
            Text("Common password managers are on this list from the start. The ones you have installed are shown.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func add() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = true
        panel.directoryURL = URL(filePath: "/Applications")
        panel.prompt = "Add"
        guard panel.runModal() == .OK else { return }
        let ids = panel.urls.map { Bundle(url: $0)?.bundleIdentifier }
        ids.compactMap { $0 }.forEach(preferences.exclude)
        problem = ids.contains(nil) ? "An app without a bundle ID cannot be excluded." : nil
    }
}
