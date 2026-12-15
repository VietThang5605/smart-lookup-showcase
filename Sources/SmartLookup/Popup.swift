import AppKit
import Carbon.HIToolbox
import SwiftUI

/// A panel that never becomes key, so focus stays in the app being read.
private final class PopupPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Shows the popup beside the selection and closes it on Escape, a click outside, or a switch
/// to another app. Its keys are captured only while it is open.
@MainActor
final class Popup {
    private var panel: PopupPanel?
    /// Captured from every app, so registered only while the popup is open.
    private var keys: [HotKey] = []
    private var actions: PopupActions?
    private var clickMonitors: [Any] = []
    private var activationObserver: NSObjectProtocol?
    private var hosting: NSHostingView<PopupView>?
    var isOpen: Bool { panel != nil }
    /// Called when the popup closes, so that the lookup it was showing can stop.
    var onClose: () -> Void = {}

    /// Opens the popup, or updates it when it is open. `anchor` is the selection, or the mouse
    /// pointer when that is unknown, in AppKit screen coordinates.
    func show(_ content: PopupContent, anchor: CGRect, actions: PopupActions) {
        self.actions = actions
        let view = PopupView(content: content, actions: actions)
        let panel = self.panel ?? makePanel()
        let hosting = self.hosting ?? NSHostingView(rootView: view)
        hosting.rootView = view
        if self.hosting == nil { panel.contentView = hosting }
        self.hosting = hosting
        let size = hosting.fittingSize
        let origin = Self.origin(for: size, beside: anchor, on: NSScreen.screens.map(\.visibleFrame))
        panel.setFrame(CGRect(origin: origin, size: size), display: true)
        panel.orderFrontRegardless()
        if self.panel == nil { startCapturingKeys() }
        self.panel = panel
    }

    func close() {
        guard let panel else { return }
        panel.orderOut(nil)
        self.panel = nil
        hosting = nil
        keys.forEach { $0.unregister() }
        keys = []
        actions = nil
        clickMonitors.forEach(NSEvent.removeMonitor)
        clickMonitors = []
        if let activationObserver { NSWorkspace.shared.notificationCenter.removeObserver(activationObserver) }
        activationObserver = nil
        onClose()
    }

    private func makePanel() -> PopupPanel {
        let panel = PopupPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.isReleasedWhenClosed = false
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        return panel
    }

    private func startCapturingKeys() {
        keys = [
            HotKey(keyCode: kVK_Escape) { [weak self] in self?.close() },
            HotKey(keyCode: kVK_ANSI_S, modifiers: cmdKey) { [weak self] in self?.actions?.save() },
        ].compactMap { $0 } + PopupTab.allCases.compactMap { tab in
            HotKey(keyCode: tab.keyCode, modifiers: controlKey) { [weak self] in self?.actions?.select(tab) }
        }
        // The global monitor sees clicks in other apps; the local one sees this app's own windows.
        let clicks: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        clickMonitors = [
            NSEvent.addGlobalMonitorForEvents(matching: clicks) { [weak self] _ in
                MainActor.assumeIsolated { self?.close() }
            },
            NSEvent.addLocalMonitorForEvents(matching: clicks) { [weak self] event in
                MainActor.assumeIsolated {
                    if let self, event.windowNumber != self.panel?.windowNumber { self.close() }
                }
                return event
            },
        ].compactMap { $0 }
        activationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.close() }
        }
    }

    static let gap: CGFloat = 8

    /// Room for a full explanation. The side is chosen for at least this height, so the popup does
    /// not jump to the other side of the selection while the answer grows.
    static let expectedHeight: CGFloat = 220

    /// Below the anchor, or above it when there is no room below, kept inside the screen that
    /// holds the anchor. All rectangles are in AppKit screen coordinates.
    static func origin(for size: CGSize, beside anchor: CGRect, on screens: [CGRect]) -> CGPoint {
        let centre = CGPoint(x: anchor.midX, y: anchor.midY)
        let screen = screens.first { $0.insetBy(dx: -1, dy: -1).contains(centre) }
            ?? screens.min { distance($0, centre) < distance($1, centre) }
            ?? CGRect(origin: .zero, size: size)
        var y = anchor.minY - gap - size.height
        if anchor.minY - gap - max(size.height, expectedHeight) < screen.minY { y = anchor.maxY + gap }
        let x = min(max(anchor.minX, screen.minX), screen.maxX - size.width)
        y = min(max(y, screen.minY), screen.maxY - size.height)
        return CGPoint(x: x, y: y)
    }

    private static func distance(_ r: CGRect, _ p: CGPoint) -> CGFloat {
        hypot(max(r.minX - p.x, 0, p.x - r.maxX), max(r.minY - p.y, 0, p.y - r.maxY))
    }
}
